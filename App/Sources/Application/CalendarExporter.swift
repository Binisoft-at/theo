import Foundation
import CoreData
import EventKit
import Observation
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Settings → Calendar → Add Tasks with a Time: every task with a deadline and a time gets an
/// appointment in the calendar picked there (`CalendarExport` decides what changes). Any
/// calendar the device's Calendar app has works: a Google calendar comes along once the Google
/// account is added in the system's settings, and Google then shows it on every device and on
/// the web.
///
/// One device writes, so nothing is added twice: which one is in iCloud, and turning it on
/// on another device hands it over. The picked calendar and what was written stay on the
/// writing device (calendar IDs differ per device); the link in each appointment's notes lets
/// the next writer find and take over what the last one wrote.
@MainActor
@Observable
final class CalendarExporter {
    static let enabledKey = "calendarExport.enabled"
    static let calendarKey = "calendarExport.calendar"
    private static let linksKey = "calendarExport.links"
    /// In iCloud: "<device id>|<device name>" of the device that writes.
    private static let writerKey = "calendarExport.writer"
    /// In iCloud: when the writing device last brought the calendar in line (seconds since
    /// 1970), so the others can tell when it went quiet (Theo reinstalled there, a new iPhone).
    private static let writerSeenKey = "calendarExport.writerSeen"
    /// The writer notes that it's alive at most this often.
    private static let writerSeenInterval: TimeInterval = 12 * 3600

    /// Adds tasks to the calendar from this device.
    private(set) var isEnabled: Bool
    /// Another device writes ("Mac"); nil when it's this one or none.
    private(set) var otherWriter: String?
    /// When that device last brought the calendar in line (nil: not known).
    private(set) var otherWriterSeen: Date?
    /// The picked calendar is gone (deleted, its account removed) or no longer takes
    /// appointments: nothing is written until another is picked or it comes back.
    private(set) var calendarMissing = false
    /// The last write the calendar refused, shown in Settings.
    private(set) var problem: String?
    /// Redraws Settings after the calendars changed (EventKit's aren't observable).
    private(set) var ticks = 0

    private let inert: Bool
    private let isDemo: Bool
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var links: [UUID: CalendarExport.Link] = [:]
    /// The calendar the wide look (every calendar, 400 days ahead, for appointments another
    /// device or an older install wrote) last ran for. After that, a sync looks in the picked
    /// calendar only, up to the last timed deadline: that runs after saves, so it stays light.
    @ObservationIgnored private var lookedEverywhereFor: String?
    /// When the last sync went through without a refusal (nil: none yet, or the last one
    /// failed).
    @ObservationIgnored private var lastSyncAt: Date?
    /// A save since the last settled pass touched an appointment's task.
    @ObservationIgnored private var savedSinceSync = false
    /// When Theo last wrote to the calendar: the calendar's own "changed" a moment later is
    /// that write coming back, not something to bring in line.
    @ObservationIgnored private var lastCommitAt: Date?
    /// Coming back to Theo syncs only after this long: saves, iCloud imports and calendar
    /// changes sync on their own.
    private static let activationInterval: TimeInterval = 5 * 60

    init(inert: Bool) {
        self.inert = inert
        self.isDemo = Persistence.isDemo && !inert
        self.isEnabled = !inert && (Persistence.isDemo || UserDefaults.standard.bool(forKey: Self.enabledKey))
        links = Self.loadLinks()
    }

    private var eventStore: EKEventStore? { app?.calendar.eventStore }

    private static var hasAccess: Bool {
        EKEventStore.authorizationStatus(for: .event) == .fullAccess
    }

    func start(app: AppModel) {
        guard !inert, observers.isEmpty else { return }
        self.app = app
        guard !isDemo else {
            // Screenshots: Settings with the picked calendar gone (`-TheoCalendarGone`).
            calendarMissing = ProcessInfo.processInfo.arguments.contains("-TheoCalendarGone")
            return
        }
        readWriter()
        let center = NotificationCenter.default
        let context = app.container.mainContext
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            guard let saved = note.object as? ModelContext, saved === context else { return }
            MainActor.assumeIsolated {
                // Only a save that touched an appointment's task (a time, a linked one, a group).
                guard let self, self.concerns(note, in: saved) else { return }
                self.savedSinceSync = true
            }
        })
        // Such saves, and what other devices changed (an iCloud import), once they've settled
        // (`StoreSettled`, after everything else that follows the store).
        observers.append(StoreSettled.observe(.calendar, in: app.container) { [weak self] burst in
            self?.storeSettled(burst)
        })
        observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if let last = self?.lastCommitAt, Date().timeIntervalSince(last) < 3 { return }
                self?.syncSoon()
            }
        })
        observers.append(center.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                            object: NSUbiquitousKeyValueStore.default, queue: .main) { [weak self] note in
            // Only another device's focus time or mail lists: no appointments came with it.
            if MailCloudKeys.onlyMailOrFocus(note) { return }
            MainActor.assumeIsolated {
                self?.readWriter()
                // Another device may have written appointments: look everywhere once more.
                self?.lookedEverywhereFor = nil
                self?.syncSoon()
            }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncOnActivation() }
        })
        #endif
        syncSoon()
    }

    /// Theo came to the front: a sync when the last one is a few minutes old (or failed).
    private func syncOnActivation() {
        guard Date().timeIntervalSince(lastSyncAt ?? .distantPast) > Self.activationInterval else { return }
        syncSoon()
    }

    // MARK: - This device

    private static var deviceID: String {
        let key = "device.id"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    private static var deviceName: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        "Mac"
        #endif
    }

    /// Which device writes, from iCloud. Another one taking over turns it off here; what this
    /// device wrote stays in the calendar for the other one to take over.
    private func readWriter() {
        let value = NSUbiquitousKeyValueStore.default.string(forKey: Self.writerKey) ?? ""
        let parts = value.split(separator: "|", maxSplits: 1).map(String.init)
        let id = parts.first ?? ""
        if !id.isEmpty, id != Self.deviceID {
            otherWriter = parts.count > 1 ? parts[1] : "another device"
            let seen = NSUbiquitousKeyValueStore.default.double(forKey: Self.writerSeenKey)
            otherWriterSeen = seen > 0 ? Date(timeIntervalSince1970: seen) : nil
            if isEnabled {
                isEnabled = false
                UserDefaults.standard.set(false, forKey: Self.enabledKey)
                links = [:]
                saveLinks()
            }
        } else {
            otherWriter = nil
            otherWriterSeen = nil
        }
    }

    /// Settings' line while another device adds the appointments: whether it still does, as far
    /// as iCloud tells.
    var otherWriterNote: String? {
        guard let otherWriter else { return nil }
        return CalendarExport.otherWriterNote(name: otherWriter, lastSeen: otherWriterSeen, now: Date(),
                                              sameKind: otherWriter == Self.deviceName)
    }

    /// After a sync that went through: tells the other devices this one still writes, at most
    /// every 12 hours (not at every launch: each write wakes the other devices' iCloud readers).
    private func noteWriterSeen(_ now: Date) {
        let cloud = NSUbiquitousKeyValueStore.default
        guard now.timeIntervalSince1970 - cloud.double(forKey: Self.writerSeenKey) >= Self.writerSeenInterval else { return }
        cloud.set(now.timeIntervalSince1970, forKey: Self.writerSeenKey)
    }

    /// An iCloud change that brought only that sign of life: no rules or answers for
    /// `CalendarBridge` to read again.
    static func onlyWriterSeen(_ keys: [String]) -> Bool {
        !keys.isEmpty && keys.allSatisfy { $0 == writerSeenKey }
    }

    // MARK: - Settings

    func setEnabled(_ on: Bool) {
        guard !inert, !isDemo, isEnabled != on else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        if on {
            cloud.set(Self.deviceID + "|" + Self.deviceName, forKey: Self.writerKey)
            otherWriter = nil
            otherWriterSeen = nil
            isEnabled = true
            UserDefaults.standard.set(true, forKey: Self.enabledKey)
            if Self.hasAccess {
                pickDefaultCalendarIfNeeded()
                syncSoon()
            } else if let bridge = app?.calendar, bridge.access == .notAsked {
                Task { await bridge.requestAccess() }
            }
        } else {
            removeUpcoming()
            isEnabled = false
            UserDefaults.standard.set(false, forKey: Self.enabledKey)
            if (cloud.string(forKey: Self.writerKey) ?? "").hasPrefix(Self.deviceID) {
                cloud.removeObject(forKey: Self.writerKey)
            }
        }
    }

    /// The calendar permission was just answered (`CalendarBridge.requestAccess`), or changed in
    /// the system's settings while Theo ran.
    func accessChanged() {
        // Settings redraws either way: the "Allow Calendar Access…" row comes or goes.
        ticks += 1
        guard isEnabled, Self.hasAccess else { return }
        pickDefaultCalendarIfNeeded()
        syncSoon()
    }

    /// Settings shows the calendar choice: Theo may use the calendar (or it's the demo's).
    var showsCalendar: Bool { isDemo || Self.hasAccess }

    /// The calendar permission was refused (only the system's settings can change that).
    var isDenied: Bool {
        guard !isDemo else { return false }
        let status = EKEventStore.authorizationStatus(for: .event)
        return status != .fullAccess && status != .notDetermined
    }

    /// The calendars that can take appointments, by account (iCloud, a Google address, …).
    func writableCalendars() -> [CalendarBridge.Account] {
        guard !inert, !isDemo, Self.hasAccess, let eventStore else { return [] }
        let calendars = eventStore.calendars(for: .event).filter(\.allowsContentModifications)
        let grouped = Dictionary(grouping: calendars) { $0.source?.title ?? "" }
        return grouped.keys.sorted().map { name in
            CalendarBridge.Account(name: name, calendars: grouped[name, default: []].sorted {
                $0.title.localizedStandardCompare($1.title) == .orderedAscending
            })
        }
    }

    /// The picked calendar, while it still exists and takes appointments.
    var calendar: EKCalendar? {
        guard !isDemo, let id = UserDefaults.standard.string(forKey: Self.calendarKey),
              let calendar = eventStore?.calendar(withIdentifier: id), calendar.allowsContentModifications else { return nil }
        return calendar
    }

    /// "Work · name@gmail.com" for Settings ("Work" on the practice and demo data).
    var calendarName: String? {
        if isDemo { return "Work" }
        guard let calendar else { return nil }
        let account = calendar.source?.title ?? ""
        return account.isEmpty ? calendar.title : calendar.title + " · " + account
    }

    var calendarID: String? {
        UserDefaults.standard.string(forKey: Self.calendarKey)
    }

    /// Another calendar: Theo's upcoming appointments leave the old one and come back in the new.
    func setCalendar(_ id: String) {
        guard !inert, !isDemo, id != calendarID else { return }
        removeUpcoming()
        UserDefaults.standard.set(id, forKey: Self.calendarKey)
        calendarMissing = false
        ticks += 1
        syncSoon()
    }

    /// Only when none is picked yet: a picked calendar that's gone is said in Settings, not
    /// quietly replaced.
    private func pickDefaultCalendarIfNeeded() {
        guard (calendarID ?? "").isEmpty, let eventStore else { return }
        let fallback = eventStore.defaultCalendarForNewEvents.flatMap { $0.allowsContentModifications ? $0 : nil }
            ?? eventStore.calendars(for: .event).first(where: \.allowsContentModifications)
        if let fallback { UserDefaults.standard.set(fallback.calendarIdentifier, forKey: Self.calendarKey) }
    }

    /// Turning off or picking another calendar: the appointments still ahead go (what's past
    /// stays as a record), and Theo forgets what it wrote.
    private func removeUpcoming() {
        guard let eventStore, Self.hasAccess else {
            links = [:]
            saveLinks()
            return
        }
        let todayStart = Calendar.current.startOfDay(for: Date())
        for link in links.values {
            guard let event = eventStore.event(withIdentifier: link.eventID), event.startDate >= todayStart else { continue }
            try? eventStore.remove(event, span: .thisEvent, commit: false)
        }
        try? eventStore.commit()
        links = [:]
        saveLinks()
    }

    // MARK: - Writing

    /// Whether a save changed anything the calendar shows: a task with a time, one that has an
    /// appointment (its time may just have gone), a deleted record, or a group (switched off).
    private func concerns(_ note: Notification, in context: ModelContext) -> Bool {
        let info = note.userInfo ?? [:]
        if let deleted = info[ModelContext.NotificationKey.deletedIdentifiers.rawValue] as? [PersistentIdentifier], !deleted.isEmpty {
            return true
        }
        for key in [ModelContext.NotificationKey.insertedIdentifiers, .updatedIdentifiers] {
            for id in (info[key.rawValue] as? [PersistentIdentifier]) ?? [] {
                let model = context.model(for: id)
                if let task = model as? TaskItem {
                    if task.dueHasTime || links[task.uuid] != nil { return true }
                } else if model is TaskGroup {
                    return true
                }
            }
        }
        return false
    }

    /// Saves and imports have settled: one sync when they brought other devices' changes or
    /// touched an appointment's task here.
    private func storeSettled(_ burst: StoreSettled.Burst) {
        let touched = savedSinceSync
        savedSinceSync = false
        guard burst.imported || touched, !inert, !isDemo, isEnabled else { return }
        pending?.cancel()
        pending = nil
        sync()
    }

    /// Brings the calendar in line shortly, once a burst of changes has settled.
    func syncSoon() {
        guard !inert, !isDemo, isEnabled else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.sync()
        }
    }

    private func sync() {
        guard isEnabled, otherWriter == nil, Self.hasAccess, let app, let eventStore else { return }
        // The picked calendar first, before anything is looked at or removed: when it's gone,
        // nothing is written (and nothing taken out of the other calendars) until another is
        // picked or it comes back, its links still valid.
        let writable = eventStore.calendars(for: .event).filter(\.allowsContentModifications)
        switch CalendarExport.choice(picked: calendarID, usable: Set(writable.map(\.calendarIdentifier))) {
        case .missing:
            if !calendarMissing { calendarMissing = true }
            return
        case .pickDefault:
            pickDefaultCalendarIfNeeded()
        case .use:
            break
        }
        if calendarMissing { calendarMissing = false }
        guard let calendar else { return }
        let now = Date()
        let context = app.container.mainContext
        let store = TaskStore(context: context)
        let off = GroupTree.inactiveIDs(store.liveGroups())
        // Only tasks with a time get appointments: those are read first, not years of history
        // (deleted ones too). Every other task an appointment names is read below, once the
        // calendar has been looked through. Everything, when the narrow read fails.
        let timed = try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.dueHasTime == true }))
        let readEverything = timed == nil
        let tasks = timed ?? ((try? context.fetch(FetchDescriptor<TaskItem>())) ?? [])
        var sources = tasks.compactMap { Self.source(of: $0, off: off) }

        // Theo's appointments: the linked ones wherever they are, and any with a task link in
        // the coming months (written by another device, or before a reinstall).
        var found: [CalendarExport.Found] = []
        var seen = Set<String>()
        // In another calendar than the picked one, still ahead: removed below if Theo knows its task.
        var leftBehind: [(event: EKEvent, taskID: UUID)] = []
        for (taskID, link) in links {
            guard let event = eventStore.event(withIdentifier: link.eventID) else { continue }
            seen.insert(link.eventID)
            found.append(.init(eventID: link.eventID, taskID: taskID, title: event.title ?? "",
                               start: event.startDate, end: event.endDate))
        }
        let from = now.addingTimeInterval(-2 * 86_400)
        let wide = lookedEverywhereFor != calendar.calendarIdentifier
        let lastTimed = sources.compactMap { $0.dueHasTime && !$0.isDone && !$0.isDeleted ? $0.due : nil }.max() ?? now
        let until = wide ? now.addingTimeInterval(400 * 86_400) : max(now, lastTimed).addingTimeInterval(2 * 86_400)
        lookedEverywhereFor = calendar.calendarIdentifier
        // The wide look reads the calendars that take appointments only: Theo's can't be in a
        // read-only one (birthdays, holidays, subscriptions), and those would be most of 400 days.
        var searched: [EKCalendar] = [calendar]
        if wide {
            searched += writable.filter { $0.calendarIdentifier != calendar.calendarIdentifier }
        }
        let predicate = eventStore.predicateForEvents(withStart: from, end: until, calendars: searched)
        for event in eventStore.events(matching: predicate) {
            guard let eventID = event.eventIdentifier, !seen.contains(eventID),
                  let taskID = CalendarExport.taskID(in: event.url?.absoluteString) ?? CalendarExport.taskID(in: event.notes) else { continue }
            seen.insert(eventID)
            if event.calendar?.calendarIdentifier == calendar.calendarIdentifier {
                found.append(.init(eventID: eventID, taskID: taskID, title: event.title ?? "", start: event.startDate, end: event.endDate))
            } else if event.startDate >= now, event.calendar?.allowsContentModifications == true {
                leftBehind.append((event, taskID))
            }
        }

        // The tasks without a time that an appointment or a link names (one that lost its time,
        // or was deleted): the plan removes their appointments, as before.
        if !readEverything {
            var named = Set(links.keys)
            named.formUnion(found.map { $0.taskID })
            named.formUnion(leftBehind.map { $0.taskID })
            named.subtract(tasks.map { $0.uuid })
            if !named.isEmpty {
                let ids = Array(named)
                let byID = try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { ids.contains($0.uuid) }))
                let more = byID ?? ((try? context.fetch(FetchDescriptor<TaskItem>())) ?? []).filter { named.contains($0.uuid) }
                sources += more.compactMap { Self.source(of: $0, off: off) }
            }
        }
        let known = Set(sources.map(\.taskID))
        // Left in a calendar picked before (here or on another device): the picked one has it.
        let elsewhere = leftBehind.filter { known.contains($0.taskID) }.map { $0.event }

        let plan = CalendarExport.plan(sources, links: links, found: found, now: now)
        var newLinks = plan.links
        var added: [(event: EKEvent, entry: CalendarExport.Entry)] = []
        var failure: String?
        for change in plan.changes {
            do {
                switch change {
                case .add(let entry):
                    let event = EKEvent(eventStore: eventStore)
                    event.calendar = calendar
                    fill(event, with: entry)
                    try eventStore.save(event, span: .thisEvent, commit: false)
                    added.append((event, entry))
                case .update(let eventID, let entry):
                    guard let event = eventStore.event(withIdentifier: eventID) else { continue }
                    fill(event, with: entry)
                    try eventStore.save(event, span: .thisEvent, commit: false)
                case .remove(let eventID):
                    guard let event = eventStore.event(withIdentifier: eventID) else { continue }
                    try eventStore.remove(event, span: .thisEvent, commit: false)
                }
            } catch {
                failure = error.localizedDescription
            }
        }
        for event in elsewhere {
            try? eventStore.remove(event, span: .thisEvent, commit: false)
        }
        // Nothing to write: no commit, so the calendar doesn't announce a change of its own.
        if !plan.changes.isEmpty || !elsewhere.isEmpty {
            do {
                try eventStore.commit()
                lastCommitAt = Date()
            } catch {
                failure = error.localizedDescription
                eventStore.reset()
            }
        }
        for item in added {
            guard let eventID = item.event.eventIdentifier else { continue }
            newLinks[item.entry.taskID] = CalendarExport.Link(eventID: eventID, start: item.entry.start,
                                                              written: item.entry.fingerprint)
        }
        if newLinks != links {
            links = newLinks
            saveLinks()
        }
        if problem != failure { problem = failure }
        lastSyncAt = failure == nil ? Date() : nil
        if failure == nil { noteWriterSeen(Date()) }
    }

    /// A task as the export reads it; nil for a finished copy (an ongoing task's log, a stand's
    /// finished part), which is a record, not a plan.
    private static func source(of task: TaskItem, off: Set<UUID>) -> CalendarExport.Source? {
        guard task.loggedFor == nil && task.partOf == nil else { return nil }
        let quiet = task.groupID.map { off.contains($0) } ?? false
        return CalendarExport.Source(taskID: task.uuid, title: task.title, description: task.notes,
                                     due: task.dueLocal, dueHasTime: task.dueHasTime && !quiet,
                                     estimate: task.estimate, isDone: task.isDone, isDeleted: task.deletedAt != nil)
    }

    private func fill(_ event: EKEvent, with entry: CalendarExport.Entry) {
        event.title = entry.title
        event.startDate = entry.start
        event.endDate = entry.end
        event.isAllDay = false
        event.notes = entry.notes
        event.url = URL(string: CalendarExport.link(for: entry.taskID))
        // Theo's own reminders ring for the task: the appointment stays quiet.
        event.alarms = []
    }

    // MARK: - Links

    private static func loadLinks() -> [UUID: CalendarExport.Link] {
        guard let data = UserDefaults.standard.data(forKey: linksKey),
              let stored = try? JSONDecoder().decode([String: CalendarExport.Link].self, from: data) else { return [:] }
        var links: [UUID: CalendarExport.Link] = [:]
        for (key, link) in stored {
            if let id = UUID(uuidString: key) { links[id] = link }
        }
        return links
    }

    private func saveLinks() {
        let stored = Dictionary(uniqueKeysWithValues: links.map { ($0.key.uuidString, $0.value) })
        if let data = try? JSONEncoder().encode(stored) {
            UserDefaults.standard.set(data, forKey: Self.linksKey)
        }
    }
}
