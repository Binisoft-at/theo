import Foundation
import EventKit
import Observation
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Theo's side of the calendar (`CalendarAssign`): reads the appointments of the calendars the
/// device's Calendar app has (a Google account added under Settings → Calendar → Accounts shows
/// up there, so does iCloud or Exchange), asks what the finished ones were, and turns the work
/// among them into finished tasks, counted in lessons as Power Hours.
///
/// Per device: whether it's on and which calendars it reads (calendar IDs differ per device).
/// In iCloud: the remembered answers (rules) and which appointments were answered (the
/// ledger), so a Mac and an iPhone ask once between them.
@MainActor
@Observable
final class CalendarBridge {
    enum Access: Equatable {
        case notAsked, granted, denied
    }

    static let enabledKey = "calendar.enabled"
    static let calendarsKey = "calendar.calendars"
    static let daysKey = "calendar.days"
    private static let rulesKey = "calendar.rules"
    private static let ledgerKey = "calendar.ledger"
    /// How far back Theo asks, unless Settings says otherwise.
    static let defaultDays = 7

    /// Finished appointments nobody answered yet, oldest first.
    private(set) var pending: [CalendarAssign.Event] = []
    private(set) var rules: [CalendarAssign.Rule] = []
    private(set) var access: Access = .notAsked
    /// Theo asks about appointments on this device (Settings → Calendar).
    private(set) var isEnabled: Bool

    /// Where calendar access is allowed once it was refused: Theo's page in the Settings app on
    /// iPhone and iPad, System Settings → Privacy & Security → Calendars on the Mac.
    static func openPrivacySettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    func setEnabled(_ on: Bool) {
        guard !inert, isEnabled != on else { return }
        isEnabled = on
        UserDefaults.standard.set(on, forKey: Self.enabledKey)
        refresh()
    }

    /// The practice page and the in-memory fallback: never reads or writes anything.
    private let inert: Bool
    private let isDemo: Bool
    /// Shared with `CalendarExporter`: one permission, one view of the calendars.
    let eventStore = EKEventStore()
    @ObservationIgnored private var ledger = CalendarAssign.Ledger()
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// Appointments a rule answered and Undo took back: asked about instead while Theo runs.
    @ObservationIgnored private var askInstead: Set<String> = []
    @ObservationIgnored private var lastLook: Date?
    /// The look after a burst of calendar changes (its own sync, Theo's appointments written).
    @ObservationIgnored private var changeRefresh: Task<Void, Never>?

    init(inert: Bool) {
        self.inert = inert
        self.isDemo = Persistence.isDemo && !inert
        self.isEnabled = !inert && (Persistence.isDemo || UserDefaults.standard.bool(forKey: Self.enabledKey))
    }

    /// Starts listening (calendar changes, iCloud) and looks once.
    func start(app: AppModel) {
        guard !inert, observers.isEmpty else { return }
        self.app = app
        if isDemo {
            access = .granted
            refresh()
            return
        }
        access = Self.currentAccess()
        let cloud = NSUbiquitousKeyValueStore.default
        rules = CalendarAssign.decodeRules(cloud.string(forKey: Self.rulesKey))
        ledger = CalendarAssign.Ledger(encoded: cloud.string(forKey: Self.ledgerKey))
        observers.append(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAfterCalendarChange() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                                object: cloud, queue: .main) { [weak self] note in
            // Only another device's focus time or mail lists: no rules or ledger came with it.
            if MailCloudKeys.onlyMailOrFocus(note) { return }
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            MainActor.assumeIsolated {
                // Only the writing device's sign of life (twice a day): nothing to read again.
                if CalendarExporter.onlyWriterSeen(keys) { return }
                self?.pullFromCloud()
            }
        })
        // Access allowed (or taken away) in the system's settings while Theo ran: the Mac
        // doesn't relaunch Theo for it, and iOS doesn't always.
        #if os(iOS)
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheckAccess() }
        })
        #elseif os(macOS)
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil,
                                                                queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.recheckAccess() }
        })
        #endif
        // The first look waits until Today is on screen: reading the calendar (and what the
        // rules answer) is no part of the launch. Until then the clock's look waits too.
        lastLook = Date()
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(700))
            self?.refresh()
        }
    }

    /// The calendar changed: one look once the burst is over (a sync brings many at once).
    private func refreshAfterCalendarChange() {
        changeRefresh?.cancel()
        changeRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    // MARK: - Access

    private static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    /// Asks for the calendar (once; after a no, only Settings can change it).
    func requestAccess() async {
        guard !inert, !isDemo else { return }
        let granted = (try? await eventStore.requestFullAccessToEvents()) ?? false
        access = granted ? .granted : Self.currentAccess()
        // A store made before the answer may not list the calendars yet.
        if granted { eventStore.reset() }
        refresh()
        app?.calendarExport.accessChanged()
    }

    /// Theo came to the front: the answer may have changed in the system's settings meanwhile.
    private func recheckAccess() {
        guard !inert, !isDemo else { return }
        let now = Self.currentAccess()
        guard now != access else { return }
        access = now
        // A store made before the grant lists no calendars.
        if now == .granted { eventStore.reset() }
        refresh()
        app?.calendarExport.accessChanged()
    }

    // MARK: - Calendars

    /// The calendars of one account (iCloud, Google, …) on this device.
    struct Account: Identifiable {
        let name: String
        let calendars: [EKCalendar]
        var id: String { name }
    }

    /// The calendars that can hold appointments, by account.
    func calendarsByAccount() -> [Account] {
        guard !inert, !isDemo, access == .granted else { return [] }
        let calendars = eventStore.calendars(for: .event)
        let grouped = Dictionary(grouping: calendars) { $0.source?.title ?? "" }
        return grouped.keys.sorted().map { name in
            Account(name: name, calendars: grouped[name, default: []].sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            })
        }
    }

    /// Picked by hand in Settings, or else every calendar but birthdays and subscribed ones
    /// (holidays).
    func isRead(_ calendar: EKCalendar) -> Bool {
        if let picked = UserDefaults.standard.stringArray(forKey: Self.calendarsKey) {
            return picked.contains(calendar.calendarIdentifier)
        }
        return calendar.type != .birthday && calendar.type != .subscription
    }

    func setRead(_ calendar: EKCalendar, _ read: Bool) {
        var picked = Set(eventStore.calendars(for: .event).filter(isRead).map(\.calendarIdentifier))
        if read { picked.insert(calendar.calendarIdentifier) } else { picked.remove(calendar.calendarIdentifier) }
        UserDefaults.standard.set(Array(picked).sorted(), forKey: Self.calendarsKey)
        refresh()
    }

    /// How many days back Theo asks about.
    var days: Int {
        let stored = UserDefaults.standard.integer(forKey: Self.daysKey)
        return stored > 0 ? stored : Self.defaultDays
    }

    func setDays(_ value: Int) {
        UserDefaults.standard.set(min(max(value, 1), 31), forKey: Self.daysKey)
        refresh()
    }

    // MARK: - Looking

    /// `refresh()` unless Theo looked in the last five minutes (the 30-second clock calls this).
    func refreshIfStale() {
        if let lastLook, Date().timeIntervalSince(lastLook) < 300 { return }
        refresh()
    }

    /// Reads the appointments again, answers what the rules know, and keeps the rest to ask.
    func refresh() {
        guard !inert else { return }
        lastLook = Date()
        guard isEnabled, access == .granted || isDemo else {
            if !pending.isEmpty { pending = [] }
            return
        }
        let now = Date()
        let events = isDemo ? Self.demoEvents(now: now) : readEvents(now: now)
        let open = CalendarAssign.pending(events, ledger: ledger, now: now)
        let candidates = open.filter { !askInstead.contains($0.key) }
        let automatic: [(event: CalendarAssign.Event, target: CalendarAssign.Target)]
        if isDemo || candidates.isEmpty || rules.isEmpty {
            automatic = []
        } else {
            // A rule for a deleted group answers nothing: Theo asks instead of filing under Quick Entry.
            let live = app.map { Set($0.store.liveGroups().map(\.uuid)) }
            automatic = CalendarAssign.automatic(candidates, rules: rules, liveGroups: live)
        }
        guard !automatic.isEmpty else {
            // Only a real change redraws the pages that show the count.
            if pending != open { pending = open }
            return
        }
        // What the rules answer is done at once, all in one go with one Undo.
        var changes: [Change] = []
        for (target, items) in Dictionary(grouping: automatic, by: { $0.target }) {
            changes.append(record(items.map { $0.event }, as: target))
        }
        // The rules didn't change: a device that hasn't heard of a rule remembered elsewhere
        // mustn't write its older list over it.
        persist(rulesChanged: false)
        pending = CalendarAssign.pending(events, ledger: ledger, now: now)
        announce(changes, byRule: true, rulesBefore: rules)
    }

    private func readEvents(now: Date) -> [CalendarAssign.Event] {
        let calendars = eventStore.calendars(for: .event).filter(isRead)
        guard !calendars.isEmpty else { return [] }
        let start = Calendar.current.date(byAdding: .day, value: -days, to: Calendar.current.startOfDay(for: now)) ?? now
        let predicate = eventStore.predicateForEvents(withStart: start, end: now, calendars: calendars)
        return eventStore.events(matching: predicate).compactMap { event in
            guard event.status != .canceled else { return nil }
            // Theo's own appointments (tasks with a time, Settings → Add Tasks with a Time).
            if CalendarExport.taskID(in: event.url?.absoluteString) != nil || CalendarExport.taskID(in: event.notes) != nil {
                return nil
            }
            // Declined invitations weren't work.
            if let me = event.attendees?.first(where: \.isCurrentUser), me.participantStatus == .declined { return nil }
            return CalendarAssign.Event(
                key: CalendarAssign.key(serverID: event.calendarItemExternalIdentifier, localID: event.calendarItemIdentifier,
                                        start: event.startDate),
                title: event.title ?? "",
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                notes: event.notes ?? "",
                location: event.location ?? "",
                calendar: event.calendar?.title ?? ""
            )
        }
    }

    // MARK: - Answering

    /// What the appointments were: work for a group (finished tasks there) or not work.
    /// `remember`: words to answer later appointments the same way. Shows what happened, with
    /// Undo.
    func assign(_ events: [CalendarAssign.Event], as target: CalendarAssign.Target, remember keyword: String?) {
        guard !inert, !events.isEmpty else { return }
        let rulesBefore = rules
        var events = events
        if let keyword, !CalendarAssign.words(keyword).isEmpty {
            rules = CalendarAssign.remembering(keyword, as: target, in: rules)
            // Others waiting that the new rule answers come along, under the same Undo.
            let picked = Set(events.map(\.key))
            events += pending.filter { !picked.contains($0.key) && CalendarAssign.matches($0.title, keyword: keyword)
                && CalendarAssign.rule(for: $0.title, in: rules)?.target == target }
        }
        let change = record(events, as: target)
        persist(rulesChanged: rules != rulesBefore)
        refreshWithoutRules()
        announce([change], byRule: false, rulesBefore: rulesBefore)
    }

    /// One answer: the appointments, what they were, and the tasks made for them.
    private struct Change {
        let events: [CalendarAssign.Event]
        let target: CalendarAssign.Target
        let made: [TaskItem]
    }

    /// Notes the answer in the ledger and makes the tasks (saved).
    private func record(_ events: [CalendarAssign.Event], as target: CalendarAssign.Target) -> Change {
        var made: [TaskItem] = []
        if case .group(let groupID) = target, let store = app?.store {
            // One read of the tasks and groups for the whole answer, not one per appointment.
            var existing = store.calendarWorkByKey()
            let records = store.liveGroups().map(\.exchangeRecord)
            for event in events {
                guard let task = store.addCalendarWork(event, groupID: groupID, existing: existing, groups: records) else { continue }
                existing[event.key] = task
                made.append(task)
            }
            store.save()
        }
        for event in events { ledger.set(target, for: event) }
        return Change(events: events, target: target, made: made)
    }

    /// The toast, with Undo: the tasks go, the appointments are asked about again (also those a
    /// rule answered: they aren't answered again right away) and a rule just made is forgotten.
    private func announce(_ changes: [Change], byRule: Bool, rulesBefore: [CalendarAssign.Rule]) {
        guard let app, !changes.isEmpty else { return }
        let store = app.store
        let message: String
        if changes.count == 1, let change = changes.first {
            message = (byRule ? "From your calendar: " : "") + Self.message(for: change.events, target: change.target, store: store)
        } else {
            message = "From your calendar: \(changes.reduce(0) { $0 + $1.events.count }) appointments assigned"
        }
        let symbol = changes.allSatisfy { $0.target == .ignore } ? "calendar.badge.minus" : "calendar.badge.checkmark"
        app.show(message, symbol: symbol) { [weak self] in
            guard let self else { return }
            for task in changes.flatMap(\.made) {
                task.deletedAt = Date()
                task.touch()
            }
            store.save()
            for event in changes.flatMap(\.events) { self.ledger.set(nil, for: event) }
            if byRule { self.askInstead.formUnion(changes.flatMap(\.events).map(\.key)) }
            // Answers by rule changed no rule, so Undo leaves them (and what iCloud brought since).
            let rulesChanged = !byRule && self.rules != rulesBefore
            if rulesChanged { self.rules = rulesBefore }
            self.persist(rulesChanged: rulesChanged)
            self.refreshWithoutRules()
        }
    }

    /// After Undo: the appointments come back to be asked, not answered by a rule again.
    private func refreshWithoutRules() {
        guard isEnabled, access == .granted || isDemo else { return }
        let now = Date()
        let events = isDemo ? Self.demoEvents(now: now) : readEvents(now: now)
        pending = CalendarAssign.pending(events, ledger: ledger, now: now)
    }

    /// "3 appointments → Nachhilfe · 3,5 PH" (or "… · not work").
    private static func message(for events: [CalendarAssign.Event], target: CalendarAssign.Target, store: TaskStore) -> String {
        let count = events.count == 1 ? "“\(events[0].shownTitle)”" : "\(events.count) appointments"
        switch target {
        case .ignore:
            return count + " · not work"
        case .group(let id):
            let name = store.group(id: id)?.displayName ?? "Quick Entry"
            let hours = PowerHours.format(events.reduce(0) { $0 + $1.powerHours })
            return count + " → " + name + " · " + hours
        }
    }

    /// A rule made in Settings: waiting appointments it answers are assigned right away.
    func addRule(_ keyword: String, as target: CalendarAssign.Target) {
        guard !inert, !CalendarAssign.words(keyword).isEmpty else { return }
        rules = CalendarAssign.remembering(keyword, as: target, in: rules)
        persist()
        refresh()
    }

    /// Forgets a remembered answer (Settings).
    func forget(_ rule: CalendarAssign.Rule) {
        rules.removeAll { $0.id == rule.id }
        persist()
    }

    // MARK: - iCloud

    /// Saves the ledger to iCloud, and the rules when this device changed them (`rulesChanged`).
    private func persist(rulesChanged: Bool = true) {
        guard !isDemo else { return }
        // Answers older than the window plus a month are no longer needed.
        if let cutoff = Calendar.current.date(byAdding: .day, value: -(days + 31), to: Date()) {
            ledger.prune(before: cutoff)
        }
        let cloud = NSUbiquitousKeyValueStore.default
        if rulesChanged {
            cloud.set(CalendarAssign.encode(rules), forKey: Self.rulesKey)
        }
        cloud.set(ledger.encoded, forKey: Self.ledgerKey)
        cloud.synchronize()
    }

    private func pullFromCloud() {
        let cloud = NSUbiquitousKeyValueStore.default
        rules = CalendarAssign.decodeRules(cloud.string(forKey: Self.rulesKey))
        ledger = ledger.merged(with: CalendarAssign.Ledger(encoded: cloud.string(forKey: Self.ledgerKey)))
        app?.store.removeDuplicateCalendarWork()
        refresh()
    }

    // MARK: - Demo

    /// Made-up appointments for the screenshots (`-TheoDemo`).
    static func demoEvents(now: Date) -> [CalendarAssign.Event] {
        let today = Calendar.current.startOfDay(for: now)
        func at(_ day: Int, _ hour: Double) -> Date {
            (Calendar.current.date(byAdding: .day, value: day, to: today) ?? today).addingTimeInterval(hour * 3600)
        }
        return [
            CalendarAssign.Event(key: "demo-1", title: "Tutoring Max", start: at(-2, 15), end: at(-2, 16),
                                 notes: "Fractions, homework sheet 4", calendar: "Work"),
            CalendarAssign.Event(key: "demo-2", title: "Tutoring Anna", start: at(-1, 14), end: at(-1, 14.83),
                                 notes: "Essay outline", calendar: "Work"),
            CalendarAssign.Event(key: "demo-3", title: "Team sync", start: at(-1, 9), end: at(-1, 9.5), calendar: "Work"),
            CalendarAssign.Event(key: "demo-4", title: "Dentist", start: at(-1, 11), end: at(-1, 12), calendar: "Home"),
            CalendarAssign.Event(key: "demo-5", title: "Tutoring Max", start: now.addingTimeInterval(-3 * 3600),
                                 end: now.addingTimeInterval(-2 * 3600), notes: "Fractions, test prep", location: "Library",
                                 calendar: "Work"),
        ].filter { $0.end <= now }
    }
}
