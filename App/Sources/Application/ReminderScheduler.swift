import Foundation
import CoreData
import Observation
import SwiftData
import UserNotifications
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// This device's reminder settings. Not synced: each device decides for itself.
enum ReminderPrefs {
    /// Settings → Reminders → "Remind on this device". Off: this device schedules no task
    /// reminders (the others still do), so a reminder rings on the iPhone only, say, and not on
    /// the Mac as well. On by default.
    static let thisDeviceKey = "reminders.thisDevice"
    /// The morning summary (off by default) and its time in minutes after midnight.
    static let summaryKey = "summary.enabled"
    static let summaryTimeKey = "summary.minutes"
    static let defaultSummaryMinutes = 8 * 60

    static var remindsOnThisDevice: Bool {
        UserDefaults.standard.object(forKey: thisDeviceKey) as? Bool ?? true
    }

    static var summaryOn: Bool {
        UserDefaults.standard.bool(forKey: summaryKey)
    }

    static var summaryMinutes: Int {
        let stored = UserDefaults.standard.object(forKey: summaryTimeKey) as? Int ?? defaultSummaryMinutes
        return min(max(stored, 0), 24 * 60 - 1)
    }
}

/// Whether Theo may notify. The question is asked when something that needs it was just set up
/// here (a reminder, the badge, the morning summary) with Theo in front, never out of the blue
/// after a sync. `status` is kept current for Settings and the details sheet, which warn when
/// notifications are off.
@MainActor
@Observable
final class NotificationAccess {
    static let shared = NotificationAccess()

    /// nil until first read.
    private(set) var status: UNAuthorizationStatus?
    /// Theo has the Time Sensitive Notifications capability, so its reminders may come through
    /// a Focus. Without it the level isn't used at all (the system might not deliver them).
    private(set) var timeSensitiveAvailable = false

    var isDenied: Bool { status == .denied }
    /// The question was just asked and answered "Don't Allow" (`reschedule` says so once).
    @ObservationIgnored var refusedJustNow = false

    func refresh() async {
        apply(await UNUserNotificationCenter.current().notificationSettings())
    }

    /// Whether Theo may notify; asks first when Theo never asked and `ask` is set.
    func isAllowed(asking ask: Bool) async -> Bool {
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        // The demo (`-TheoDemo`, the screenshots) never asks: its prompt covered the pages.
        if settings.authorizationStatus == .notDetermined && ask && !Persistence.isDemo {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            settings = await center.notificationSettings()
            if settings.authorizationStatus == .denied { refusedJustNow = true }
        }
        apply(settings)
        let current = settings.authorizationStatus
        #if os(iOS)
        if current == .ephemeral { return true }
        #endif
        return current == .authorized || current == .provisional
    }

    private func apply(_ settings: UNNotificationSettings) {
        let current = settings.authorizationStatus
        if current != status { status = current }
        let timeSensitive = settings.timeSensitiveSetting != .notSupported
        if timeSensitive != timeSensitiveAvailable { timeSensitiveAvailable = timeSensitive }
    }

    /// `.timeSensitive` where Theo may use it, otherwise the usual level.
    var urgentLevel: UNNotificationInterruptionLevel {
        timeSensitiveAvailable ? .timeSensitive : .active
    }

    /// The system's notification settings for Theo.
    static func openSystemSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
            UIApplication.shared.open(url)
        }
        #elseif os(macOS)
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=" + id) {
            NSWorkspace.shared.open(url)
        }
        #endif
    }

    /// Theo is in front, so whoever sees the question knows what it's for.
    static var appIsActive: Bool {
        #if os(iOS)
        return UIApplication.shared.applicationState == .active
        #elseif os(macOS)
        return NSApp.isActive
        #else
        return false
        #endif
    }
}

/// Keeps local notifications in step with timed tasks: whenever the store saves (here or, through
/// sync, on another device), the next reminders (at most 60 with the morning summaries, the
/// system allows 64) are rebuilt from the tasks' deadlines and reminder offsets, and the snoozes
/// and delivered banners of tasks that are done, deleted, without a time or in a switched-off
/// group go away. It also keeps the optional app icon badge (today's open tasks) current and
/// schedules the optional morning summary. Banners offer Done, Snooze 10 Min, Snooze 1 Hour and
/// Move to Tomorrow; "Still open" nudges offer Done, Move to Tomorrow and Move to Next Week.
///
/// Each banner names where the task is ("SL-3 · Work › Admin · in: Plan the trip") and, once Theo
/// has the Time Sensitive Notifications capability, comes through a Focus that allows those.
/// With "Remind on this device" off, this device schedules no reminders.
@MainActor
final class ReminderScheduler: NSObject, UNUserNotificationCenterDelegate {
    static let idPrefix = Reminders.idPrefix
    static let category = "theo.task"
    /// Follow-up nudges after the time ("Still open · was due …").
    static let lateCategory = "theo.task.late"
    /// The morning summary: no buttons, a tap opens Today.
    static let summaryCategory = "theo.summary"
    /// "theo.summary.<day>": one morning summary per day.
    nonisolated static let summaryPrefix = "theo.summary."
    /// "theo.badge.<day>": the badge alone, set when the day starts (badge on, summary off).
    nonisolated static let badgePrefix = "theo.badge."
    static let doneAction = "theo.done"
    static let snoozeAction = "theo.snooze"
    static let hourAction = "theo.snooze.hour"
    static let tomorrowAction = "theo.tomorrow"
    static let nextWeekAction = "theo.nextweek"
    /// Settings → App icon badge: "today" shows today's open tasks, "off" (the default) nothing.
    static let badgeModeKey = "badge.mode"
    /// Pending requests Theo keeps: reminders plus the coming days' summaries (snoozes, one per
    /// task, come on top; the system keeps 64).
    private static let requestLimit = 60
    /// Days ahead the morning summary (or the badge alone) is scheduled for: Theo needn't run
    /// in between.
    private static let morningDays = 4

    private let container: ModelContainer
    private var pending: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// Counts rebuilds, so an older one still waiting on the notification center stops
    /// instead of adding reminders a newer one already dropped.
    private var generation = 0
    /// The badge as last set on the Mac's Dock (nil until the first rebuild).
    private var shownBadge: Int?
    /// The settings the last rebuild used; a change in Settings rebuilds.
    private var appliedSettings: String?
    /// With the badge or the summary on: a rebuild when the next day starts.
    private var dayChange: Task<Void, Never>?
    /// Something was saved here (not synced in) since the last rebuild.
    private var savedHere = false
    /// What each reminder and summary looked like when this run of Theo last added it, by
    /// identifier: one still pending exactly as wanted isn't added again (a settled save or an
    /// iCloud delivery would otherwise hand dozens of unchanged requests to the system each
    /// time). Empty at launch, so the first rebuild adds everything.
    private var addedSignatures: [String: String] = [:]
    #if os(iOS)
    /// Keeps Theo running briefly after a banner action, so the change reaches iCloud.
    private var backgroundWork: UIBackgroundTaskIdentifier = .invalid
    /// Keeps Theo running while the reminders are rebuilt as it leaves the screen.
    private var leaveWork: UIBackgroundTaskIdentifier = .invalid
    private var leaveRun = 0
    #endif

    init(container: ModelContainer) {
        self.container = container
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.category,
                actions: [
                    Self.action(Self.doneAction, "Done", symbol: "checkmark"),
                    Self.action(Self.snoozeAction, "Snooze 10 Min", symbol: "zzz"),
                    Self.action(Self.hourAction, "Snooze 1 Hour", symbol: "clock"),
                    // It moves the deadline and the plan, not only the reminder.
                    Self.action(Self.tomorrowAction, "Move to Tomorrow", symbol: "moon.zzz.fill"),
                ],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(
                identifier: Self.lateCategory,
                actions: [
                    Self.action(Self.doneAction, "Done", symbol: "checkmark"),
                    Self.action(Self.tomorrowAction, "Move to Tomorrow", symbol: "moon.zzz.fill"),
                    Self.action(Self.nextWeekAction, "Move to Next Week", symbol: "calendar"),
                ],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(identifier: Self.summaryCategory, actions: [], intentIdentifiers: [], options: []),
            // The focus timer's banners (`FocusAlerts`). Their buttons work from the Apple Watch
            // too, where the iPhone's banners show.
            UNNotificationCategory(
                identifier: FocusAlerts.doneCategory,
                actions: [
                    Self.action(FocusAlerts.nextAction, "Skip Break", symbol: "forward.fill"),
                    Self.action(FocusAlerts.stopAction, "Stop Focus", symbol: "stop.fill"),
                ],
                intentIdentifiers: [],
                options: []
            ),
            UNNotificationCategory(identifier: FocusAlerts.quietDoneCategory, actions: [], intentIdentifiers: [], options: []),
            UNNotificationCategory(
                identifier: FocusAlerts.breakCategory,
                actions: [
                    Self.action(FocusAlerts.nextAction, "Start Focus", symbol: "play.fill"),
                    Self.action(FocusAlerts.stopAction, "Stop Focus", symbol: "stop.fill"),
                ],
                intentIdentifiers: [],
                options: []
            ),
        ])
        let context = container.mainContext
        // A save here (not one synced in) may ask for permission at the rebuild.
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            guard (note.object as? ModelContext) === context else { return }
            MainActor.assumeIsolated { self?.savedHere = true }
        })
        // Saves here and iCloud imports, once they've settled (`StoreSettled`, together with
        // the widgets and Spotlight).
        observers.append(StoreSettled.observe(.reminders, in: container) { [weak self] _ in self?.scheduleSoon(after: 0) })
        // Signed out of iCloud or into another account: the old account's reminders stop ringing.
        observers.append(NotificationCenter.default.addObserver(forName: StoreReset.notification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSoon() }
        })
        // Another time zone (travelling) or a clock change: the reminders are set again.
        for name in [Notification.Name.NSSystemTimeZoneDidChange, Notification.Name.NSSystemClockDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSoon() }
            })
        }
        // A change in Settings (badge, day start, this device, the summary) shows at once.
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.appliedSettings != ReminderScheduler.settingsSignature else { return }
                self.scheduleSoon()
            }
        })
        #if os(iOS)
        // A change made right before leaving Theo mustn't wait for the pause before a rebuild:
        // iOS may suspend Theo first, and the old reminder would still ring.
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rescheduleOnLeave() }
            })
        }
        #endif
        // The permission and the time-sensitive level are known before the first rebuild.
        Task { await NotificationAccess.shared.refresh() }
        scheduleSoon()
    }

    /// A banner button that runs in the background, with its SF Symbol.
    private static func action(_ identifier: String, _ title: String, symbol: String) -> UNNotificationAction {
        UNNotificationAction(identifier: identifier, title: title, options: [], icon: UNNotificationActionIcon(systemImageName: symbol))
    }

    private static var badgeShowsToday: Bool {
        UserDefaults.standard.string(forKey: badgeModeKey) == "today"
    }

    private static var settingsSignature: String {
        [
            UserDefaults.standard.string(forKey: badgeModeKey) ?? "off",
            String(DayBoundary.storedStartHour),
            ReminderPrefs.remindsOnThisDevice ? "here" : "elsewhere",
            ReminderPrefs.summaryOn ? "summary" : "no-summary",
            String(ReminderPrefs.summaryMinutes),
        ].joined(separator: "|")
    }

    /// Rebuilds the reminders shortly (by default after a second), once a burst of changes has
    /// settled.
    func scheduleSoon(after seconds: Double = 1) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            await self?.reschedule()
        }
    }

    /// Rebuilds right away, e.g. before a banner action returns and iOS may suspend Theo.
    /// The delivered banners of the tasks in `cleared` leave Notification Center as well.
    func rescheduleNow(clearingDeliveredOf cleared: Set<UUID> = []) async {
        pending?.cancel()
        pending = nil
        await reschedule(clearingDeliveredOf: cleared)
    }

    private func reschedule(clearingDeliveredOf cleared: Set<UUID> = []) async {
        #if os(iOS)
        // A rebuild started while Theo is in the background (a change arriving from iCloud)
        // gets to finish before iOS suspends Theo.
        let work = BackgroundWork.begin("Theo reminders rebuild")
        defer { work.end() }
        #endif
        generation += 1
        let run = generation
        let settings = Self.settingsSignature
        let settingsChanged = appliedSettings != nil && appliedSettings != settings
        appliedSettings = settings
        let editedHere = savedHere
        savedHere = false
        let center = UNUserNotificationCenter.current()
        let now = Date()
        let context = container.mainContext
        let store = TaskStore(context: context)
        // Tasks in switched-off groups stay quiet, as on every list.
        let groups = store.liveGroups()
        var tasks: [TaskItem] = []
        if ReminderPrefs.remindsOnThisDevice {
            let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && task.isDone == false && task.dueHasTime == true
            })
            tasks = ((try? context.fetch(descriptor)) ?? []).activeOnly(groups)
        }

        // Everything is read from the tasks before the first await: the store can change
        // while this waits on the notification center.
        var keep = Set<UUID>()
        var upcoming: [(date: Date, task: TaskItem, offset: Int)] = []
        // Each timed task's deadline now, for the snoozes made for an earlier one.
        var dueByTask: [UUID: Double] = [:]
        for task in tasks {
            guard let due = task.dueLocal else { continue }
            dueByTask[task.uuid] = due.timeIntervalSince1970
            let offsets = task.reminderOffsets
            guard !offsets.isEmpty else { continue }
            // An ongoing task checked off for this deadline already: no more nudges for it.
            // (With a repeat, checking it off moves the deadline on, so its reminders follow.)
            if task.isOngoing && task.recurrenceRaw.isEmpty
                && Reminders.isSettled(lastDone: task.lastDoneAt, due: due, offsets: offsets) { continue }
            keep.insert(task.uuid)
            for offset in offsets {
                let date = Reminders.fireDate(due: due, offset: offset, calendar: .current)
                if date > now { upcoming.append((date, task, offset)) }
            }
        }
        upcoming.sort { $0.date < $1.date }
        let badgeOn = Self.badgeShowsToday
        let mornings = morningRequests(now: now, store: store, groups: groups, badgeOn: badgeOn)
        let labels = ReminderLabels(store: store, groups: groups)
        let requests = upcoming.prefix(max(0, Self.requestLimit - mornings.count)).map { item in
            UNNotificationRequest(
                identifier: Reminders.identifier(task: item.task.uuid, offset: item.offset),
                content: content(for: item.task, offset: item.offset, firing: item.date, subtitle: labels.subtitle(for: item.task),
                                 criteria: labels.focusCriteria(for: item.task)),
                trigger: trigger(at: item.date, fixed: true)
            )
        }
        let badge = badgeOn ? todayOpenCount(groups: groups) : 0
        let todaySummary = Self.summaryPrefix + Self.dayKey(DayBoundary.current.start(of: now))

        // The permission question only for something just set up here, with Theo in front: a
        // reminder on a task changed in the last two minutes, or the badge or the summary just
        // turned on. Otherwise (a reminder that came with a sync, say) Settings offers it.
        let reminderJustSet = editedHere && upcoming.contains { now.timeIntervalSince($0.task.modifiedAt) < 120 }
        #if os(iOS)
        let settingJustOn = settingsChanged && (badgeOn || ReminderPrefs.summaryOn)
        #else
        let settingJustOn = settingsChanged && ReminderPrefs.summaryOn
        #endif
        let mayAsk = (reminderJustSet || settingJustOn) && NotificationAccess.appIsActive

        // Pending: the reminders and summaries are added again below; snoozes stay while their
        // task is open (and this device reminds).
        // Only what's no longer wanted goes: a request added again under the same identifier
        // replaces the pending one, so no reminder is ever missing between the two steps (iOS
        // may suspend Theo right in between).
        let wanted = Set((mornings + requests).map(\.identifier))
        let pendingRequests = await center.pendingNotificationRequests()
        let pendingIDs = pendingRequests.map(\.identifier)
        guard run == generation else { return }
        var removing = Reminders.pendingToRemove(pendingIDs, keep: keep).filter { !wanted.contains($0) }
        removing += pendingIDs.filter { id in
            (id.hasPrefix(Self.summaryPrefix) || id.hasPrefix(Self.badgePrefix)) && !wanted.contains(id)
        }
        // A snooze made for a deadline the task no longer has (moved here or on another device)
        // would ring with the old time, or for a task now due another day.
        let snoozes: [(id: String, taskID: UUID?, due: Double?)] = pendingRequests
            .filter { Reminders.isSnooze($0.identifier) }
            .map { request in
                (id: request.identifier, taskID: Reminders.taskID(in: request.identifier), due: request.content.userInfo["due"] as? Double)
            }
        removing += Reminders.outdatedSnoozes(snoozes, currentDue: dueByTask)
        if !removing.isEmpty { center.removePendingNotificationRequests(withIdentifiers: removing) }
        for id in removing { addedSignatures[id] = nil }

        // Delivered: banners of finished, deleted or untimed tasks leave Notification Center
        // (on every device, as each one rebuilds after a sync), and so do earlier days'
        // summaries.
        let deliveredIDs = await center.deliveredNotifications().map(\.request.identifier)
        guard run == generation else { return }
        let delivered = deliveredIDs.map { (id: $0, taskID: Reminders.taskID(in: $0)) }
        var stale = Reminders.staleIdentifiers(delivered, keep: keep.subtracting(cleared))
        stale += deliveredIDs.filter { id in
            (id.hasPrefix(Self.summaryPrefix) && id != todaySummary) || id.hasPrefix(Self.badgePrefix)
        }
        if !stale.isEmpty { center.removeDeliveredNotifications(withIdentifiers: stale) }

        // A reminder or summary, or on iPhone and iPad the badge, needs permission (the Mac's
        // Dock badge needs none).
        #if os(iOS)
        let needsPermission = !requests.isEmpty || !mornings.isEmpty || badgeOn
        #else
        let needsPermission = !requests.isEmpty || !mornings.isEmpty
        #endif
        var allowed = false
        if needsPermission {
            // Settings shows its own note when asked there: only this ask's answer counts. The
            // toast is one line (a longer one is cut short on iPhone); the crossed-out bells and
            // Settings → Reminders & Focus say the rest.
            NotificationAccess.shared.refusedJustNow = false
            allowed = await NotificationAccess.shared.isAllowed(asking: mayAsk)
            if NotificationAccess.shared.refusedJustNow {
                NotificationAccess.shared.refusedJustNow = false
                AppModel.shared?.show("Notifications off: reminders won't ring", symbol: "bell.slash.fill")
            }
        } else {
            await NotificationAccess.shared.refresh()
        }
        guard run == generation else { return }
        await updateBadge(badge)
        refreshAtNextDay(badgeOn || ReminderPrefs.summaryOn)
        guard allowed else { return }
        // Pending as last added and unchanged: left alone. Anything else (new, changed, already
        // delivered, or gone from the system's list) is added, which replaces a pending one.
        let stillPending = Set(pendingIDs).subtracting(removing)
        for request in mornings + requests {
            guard run == generation else { return }
            let signature = Self.signature(of: request)
            if stillPending.contains(request.identifier), addedSignatures[request.identifier] == signature { continue }
            // Forgotten while the add is under way: a newer rebuild that overtakes this one must
            // not take an older add for its own.
            addedSignatures[request.identifier] = nil
            do {
                try await center.add(request)
                if run == generation { addedSignatures[request.identifier] = signature }
            } catch {
                addedSignatures[request.identifier] = nil
            }
        }
    }

    /// Everything a reminder or summary request carries, as one string: two requests with the
    /// same signature ring the same way at the same moment (the badge-only morning ones differ
    /// only in their number, a reminder's Focus filter only in its criteria).
    private static func signature(of request: UNNotificationRequest) -> String {
        let content = request.content
        let info = content.userInfo.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: "&")
        let when: String
        if let calendar = request.trigger as? UNCalendarNotificationTrigger {
            when = "\(calendar.dateComponents)|\(calendar.repeats)"
        } else {
            when = request.trigger.map { String(describing: $0) } ?? "-"
        }
        let badge: String = content.badge?.stringValue ?? "-"
        let criteria: String = content.filterCriteria ?? "-"
        let sound: String = content.sound == nil ? "silent" : "sound"
        let target: String = content.targetContentIdentifier ?? "-"
        var parts: [String] = [content.title, content.subtitle, content.body]
        parts += [content.threadIdentifier, content.categoryIdentifier, String(content.interruptionLevel.rawValue)]
        parts += [badge, criteria, sound, target, String(content.relevanceScore), info, when]
        return parts.joined(separator: "\u{1F}")
    }

    /// `criteria`: the task's groups for a Focus filter (`ReminderLabels.focusCriteria(for:)`).
    private func content(for task: TaskItem, offset: Int, firing date: Date, subtitle: String, criteria: String) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = task.trimmedTitle.isEmpty ? "Task" : task.trimmedTitle
        if !subtitle.isEmpty { content.subtitle = subtitle }
        // "1 day left · Tomorrow 16:00", "Still open · was due Yesterday 16:00".
        content.body = Reminders.bodyText(offset: offset, due: task.dueLocal ?? date, firing: date)
        content.sound = .default
        // Reminders up to the time come through a Focus that lets time-sensitive notifications
        // in; the "still open" nudges after it wait like other notifications.
        content.interruptionLevel = offset < 0 ? .active : NotificationAccess.shared.urgentLevel
        content.categoryIdentifier = offset < 0 ? Self.lateCategory : Self.category
        content.threadIdentifier = task.uuid.uuidString
        content.userInfo = ["task": task.uuid.uuidString]
        // A Focus that shows only some groups lets only their reminders through (`TheoFocusFilter`).
        content.filterCriteria = criteria
        return content
    }

    /// `fixed`: at that moment wherever the device is (a 15:00 deadline set in Vienna reminds at
    /// 09:00 in New York). Otherwise at that clock time in the zone the device is in (the
    /// morning summary).
    private func trigger(at date: Date, fixed: Bool = false) -> UNCalendarNotificationTrigger {
        var parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        if fixed { parts.timeZone = TimeZone.current }
        return UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
    }

    /// One more reminder in `seconds` (10 minutes or an hour). One per task: a second snooze
    /// replaces the first, and the rebuild drops it once the task is done, deleted or untimed,
    /// or its deadline moved.
    func snooze(taskID: UUID, title: String, subtitle: String = "", due: Date?, seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = title
        if !subtitle.isEmpty { content.subtitle = subtitle }
        let fire = Date().addingTimeInterval(seconds)
        if let due {
            content.body = Reminders.snoozeText(due: due, firing: fire)
        } else {
            content.body = "Snoozed reminder"
        }
        content.sound = .default
        content.interruptionLevel = NotificationAccess.shared.urgentLevel
        content.categoryIdentifier = Self.category
        content.threadIdentifier = taskID.uuidString
        content.userInfo = ["task": taskID.uuidString]
        // The deadline it was made for: the rebuild takes it back once the task's deadline moves
        // (`Reminders.outdatedSnoozes`).
        if let due { content.userInfo["due"] = due.timeIntervalSince1970 }
        content.filterCriteria = focusCriteria(forTask: taskID)
        let request = UNNotificationRequest(
            identifier: Reminders.snoozeIdentifier(task: taskID),
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        )
        UNUserNotificationCenter.current().add(request)
    }

    /// Takes back a task's waiting snooze (old-style ones too) once a banner's Done, Move to
    /// Tomorrow or Move to Next Week has dealt with the task. The rebuild alone keeps it while the
    /// task stays open with the deadline it was made for.
    func cancelSnooze(taskID: UUID) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [
            Reminders.snoozeIdentifier(task: taskID),
            Reminders.legacySnoozePrefix + taskID.uuidString,
        ])
    }

    /// The groups a task's banner names for a Focus filter (`FocusGroups.criteria`), as the
    /// rebuild sets them.
    private func focusCriteria(forTask id: UUID) -> String {
        let store = TaskStore(context: container.mainContext)
        let parents = FocusGroups.parents(store.liveGroups().map { $0.focusNode })
        return FocusGroups.criteria(forGroup: store.task(id: id)?.groupID, parents: parents)
    }

    /// Where a task is, for its banners: "SL-3 · Work › Admin · in: Plan the trip".
    func subtitle(for task: TaskItem) -> String {
        let store = TaskStore(context: container.mainContext)
        return ReminderLabels(store: store, groups: store.liveGroups()).subtitle(for: task)
    }

    // MARK: - Morning summary

    /// The morning summary for today (when its time is still ahead) and the next days:
    /// "Today: 5 planned · 3 left from earlier · 2 due · 3,5 PH", with the day's all-day
    /// deadlines by name (they get no reminder of their own). With the badge on it also sets the
    /// app icon's number for that morning. Summary off but badge on (iPhone and iPad): the badge
    /// alone, as each day starts, so the icon doesn't show yesterday's number until Theo is
    /// opened.
    private func morningRequests(now: Date, store: TaskStore, groups: [TaskGroup], badgeOn: Bool) -> [UNNotificationRequest] {
        let summaryOn = ReminderPrefs.summaryOn
        #if os(iOS)
        let badgeAlone = badgeOn && !summaryOn
        #else
        let badgeAlone = false
        #endif
        guard summaryOn || badgeAlone else { return [] }
        let boundary = DayBoundary.current
        let calendar = Calendar.current
        let open = store.openTasks().activeOnly(groups)
        let order = Sections.pageOrder(groups)
        let minutes = ReminderPrefs.summaryMinutes
        let today = boundary.start(of: now)
        let days = (0..<Self.morningDays).map { boundary.dayStart(byAdding: $0, to: today) }
        let plans = days.map { day in open.filter { $0.isPlanned(for: day) } }
        // The whole groups of what's planned (their nesting decides how the Power Hours count),
        // read once for all the days: not the whole history.
        let sections: [UUID?: [TaskItem]] = summaryOn ? PageBuilder.sections(containing: plans.flatMap { $0 }) : [:]
        var result: [UNNotificationRequest] = []
        for (day, planned) in zip(days, plans) {
            var fire = day
            if summaryOn {
                let midnight = calendar.startOfDay(for: day)
                let chosen = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: midnight) ?? day
                // A time before the new day starts ("New day starts at") waits for it.
                fire = max(chosen, day)
            }
            guard fire > now else { continue }
            let content = summaryOn
                ? summaryContent(day: day, open: open, planned: planned, sections: sections, order: order)
                : UNMutableNotificationContent()
            #if os(iOS)
            if badgeOn { content.badge = NSNumber(value: planned.count) }
            #endif
            let prefix = summaryOn ? Self.summaryPrefix : Self.badgePrefix
            result.append(UNNotificationRequest(identifier: prefix + Self.dayKey(day), content: content, trigger: trigger(at: fire)))
        }
        return result
    }

    private func summaryContent(
        day: Date,
        open: [TaskItem],
        planned: [TaskItem],
        sections: [UUID?: [TaskItem]],
        order: (TaskItem, TaskItem) -> Bool
    ) -> UNMutableNotificationContent {
        let due = open.filter { task in
            guard let date = task.dueLocal else { return false }
            return DateText.dayDelta(date, today: day) == 0
        }
        let overdue = open.filter { task in
            guard let date = task.dueLocal else { return false }
            return DateText.dayDelta(date, today: day) < 0
        }.count
        let hours = PageBuilder.estimateTotals(planned, fullSections: sections).open
        // Planned for an earlier day and still open: what Today's "things waiting" counts. For a
        // later day, what would be left by then (every change rebuilds the summaries).
        let carried = CarryOver.compute(open: open, dayStart: day).leftOver.count
        var parts = [planned.isEmpty ? "nothing planned" : "\(planned.count) planned"]
        if carried > 0 { parts.append("\(carried) left from earlier") }
        if !due.isEmpty { parts.append("\(due.count) due") }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        if hours > 0 { parts.append(PowerHours.format(hours)) }

        let content = UNMutableNotificationContent()
        content.title = "Today: " + parts.joined(separator: " · ")
        let allDay = due.filter { !$0.dueHasTime }.sorted(by: order).map(\.trimmedTitle).filter { !$0.isEmpty }
        if !allDay.isEmpty {
            let named = allDay.prefix(4).joined(separator: ", ")
            let more = allDay.count > 4 ? " +\(allDay.count - 4) more" : ""
            content.body = "Due today: " + named + more
        } else if let first = Self.topRanked(planned, order: order, day: day) {
            content.body = "First up: " + first.trimmedTitle
        } else if planned.isEmpty && carried > 0 {
            content.body = "Bring them over in Theo."
        } else {
            content.body = "Plan your day in Theo."
        }
        content.sound = .default
        content.interruptionLevel = .active
        content.categoryIdentifier = Self.summaryCategory
        content.threadIdentifier = Self.summaryCategory
        content.userInfo = ["summary": Self.dayKey(day)]
        return content
    }

    /// The open task Today ranks first: highest matrix score, equal scores in page order.
    private static func topRanked(_ tasks: [TaskItem], order: (TaskItem, TaskItem) -> Bool, day: Date) -> TaskItem? {
        var best: TaskItem?
        var bestScore = -Double.infinity
        for task in tasks.sorted(by: order) where !task.trimmedTitle.isEmpty {
            let score = task.matrixScore(today: day)
            if score > bestScore {
                best = task
                bestScore = score
            }
        }
        return best
    }

    /// "2026-12-04" for the logical day starting at `dayStart`.
    private static func dayKey(_ dayStart: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: dayStart)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    // MARK: - App icon badge

    /// Open tasks on today's page in groups that are on: the number next to Today.
    private func todayOpenCount(groups: [TaskGroup]) -> Int {
        // The day as of now: a rebuild in the background can come before the app's own refresh.
        let today = DayBoundary.current.start(of: Date())
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { task in
            task.deletedAt == nil && task.isDone == false && task.plannedDay != nil
        })
        // During a system Focus only its groups, as Today shows them (until Today's Show All).
        let focus: Set<UUID>?
        if let app = AppModel.shared { focus = app.focusFilterShown } else { focus = FocusFilterState.groupIDs }
        let planned = ((try? container.mainContext.fetch(descriptor)) ?? []).activeOnly(groups).focusFiltered(groups, ids: focus)
        return planned.filter { $0.isPlanned(for: today) }.count
    }

    /// iPhone and iPad: the app icon's badge. Mac: the Dock icon's. 0 clears it.
    private func updateBadge(_ count: Int) async {
        #if os(iOS)
        // Every time: a morning summary or the day's badge may have changed it meanwhile.
        shownBadge = count
        try? await UNUserNotificationCenter.current().setBadgeCount(count)
        #elseif os(macOS)
        guard count != shownBadge else { return }
        shownBadge = count
        NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
        #endif
    }

    /// The Mac stays open for days: with the badge or the summary on, rebuild when the next day
    /// starts. (On iPhone, opening Theo or a sync rebuilds anyway.)
    private func refreshAtNextDay(_ needed: Bool) {
        dayChange?.cancel()
        dayChange = nil
        guard needed else { return }
        let boundary = DayBoundary.current
        let next = boundary.end(ofDayStarting: boundary.start(of: Date()))
        let seconds = max(60, next.timeIntervalSinceNow + 5)
        dayChange = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.scheduleSoon()
        }
    }

    // MARK: - Background time

    #if os(iOS)
    /// A banner action can run while Theo is in the background; iOS may suspend it as soon as
    /// the action returns. Twenty more seconds let the change go out to iCloud, so the Mac stops
    /// reminding too.
    private func holdForSync() {
        guard backgroundWork == .invalid else { return }
        backgroundWork = UIApplication.shared.beginBackgroundTask(withName: "Theo reminder action") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundWork() }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.endBackgroundWork()
        }
    }

    private func endBackgroundWork() {
        guard backgroundWork != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundWork)
        backgroundWork = .invalid
    }

    /// Theo leaves the screen: the reminders are rebuilt now (not after the usual pause), with
    /// the background time that takes.
    private func rescheduleOnLeave() {
        if leaveWork == .invalid {
            leaveWork = UIApplication.shared.beginBackgroundTask(withName: "Theo reminders") { [weak self] in
                MainActor.assumeIsolated { self?.endLeaveWork() }
            }
        }
        leaveRun += 1
        let run = leaveRun
        Task { @MainActor [weak self] in
            await self?.rescheduleNow()
            guard let self, run == self.leaveRun else { return }
            self.endLeaveWork()
        }
    }

    private func endLeaveWork() {
        guard leaveWork != .invalid else { return }
        UIApplication.shared.endBackgroundTask(leaveWork)
        leaveWork = .invalid
    }
    #endif

    // MARK: - UNUserNotificationCenterDelegate

    // The completion-handler forms, answered on the main thread. The `async` forms hand the
    // answer back on a background thread once they return, and opening Theo from a banner
    // then crashed: the system goes on with the app's window from that answer.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // The day's badge alone: only the number changes.
        let options: UNNotificationPresentationOptions = notification.request.identifier.hasPrefix(ReminderScheduler.badgePrefix)
            ? [.badge] : [.banner, .sound, .list, .badge]
        #if os(iOS)
        // Another device's break while Theo is on the iPhone's screen: Maria's Ultra-Rest opens
        // at once, with the banner's sound, unless that break began a while ago.
        let info = notification.request.content.userInfo
        if info[FocusAlerts.userInfoKey] as? String == FocusAlerts.remoteKind {
            let start = (info[FocusAlerts.breakAtKey] as? Double).map(Date.init(timeIntervalSince1970:)) ?? Date()
            let done = MainThreadCompletion { completionHandler(options) }
            let quiet = MainThreadCompletion { completionHandler([.sound, .list]) }
            Task { @MainActor in
                guard MariaLink.opensBreaks, Date().timeIntervalSince(start) < 120 else {
                    done.call()
                    return
                }
                MariaLink.openUltraRest()
                quiet.call()
            }
            return
        }
        #endif
        #if os(macOS)
        // "Focus done" while Theo runs with the break screen on: the screen says it.
        if notification.request.content.categoryIdentifier == FocusAlerts.quietDoneCategory {
            MainThreadCompletion { completionHandler([.list]) }.call()
            return
        }
        #endif
        MainThreadCompletion { completionHandler(options) }.call()
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let content = response.notification.request.content
        let taskID = content.userInfo["task"] as? String
        let isSummary = content.userInfo["summary"] != nil
        let isFocus = content.userInfo[FocusAlerts.userInfoKey] != nil
        let focusKind = content.userInfo[FocusAlerts.userInfoKey] as? String
        let title = content.title
        let delivered = response.notification.date
        let done = MainThreadCompletion(completionHandler)
        Task { @MainActor in
            if isFocus {
                // The focus timer's banners: no task, no reminders to rebuild. A button books
                // the time focused so far, which then goes out to iCloud.
                #if os(iOS)
                if action != UNNotificationDefaultActionIdentifier { self.holdForSync() }
                #endif
                AppModel.shared?.handleFocusNotification(action: action, kind: focusKind)
                #if os(iOS)
                // The Lock Screen's timer follows before Theo may be suspended again.
                await FocusActivityBridge.settle()
                #endif
                done.call()
                return
            }
            if isSummary {
                // The morning summary opens Today.
                if action == UNNotificationDefaultActionIdentifier {
                    AppModel.shared?.openLink(WidgetLinks.today)
                }
            } else {
                #if os(iOS)
                if action != UNNotificationDefaultActionIdentifier { self.holdForSync() }
                #endif
                AppModel.shared?.handleNotification(action: action, taskID: taskID, title: title, delivered: delivered)
            }
            // Before answering, as Theo may be suspended right after: the task's other
            // reminders (and the next repeat's) are rebuilt now and its banners leave
            // Notification Center.
            var cleared = Set<UUID>()
            if let taskID, let uuid = UUID(uuidString: taskID) { cleared.insert(uuid) }
            await self.rescheduleNow(clearingDeliveredOf: cleared)
            done.call()
        }
    }
}

/// The system's completion handler, called once, always on the main thread.
private final class MainThreadCompletion: @unchecked Sendable {
    private var handler: (() -> Void)?

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func call() {
        if Thread.isMainThread {
            fire()
        } else {
            DispatchQueue.main.async { self.fire() }
        }
    }

    private func fire() {
        let handler = self.handler
        self.handler = nil
        handler?()
    }
}

/// Where a task is, for its reminder's subtitle: its ID, its group's path and, for a subtask,
/// its parent ("SL-3 · Work › Admin · in: Plan the trip"). A section is read only when a
/// subtask in it needs its parent, and once per rebuild.
@MainActor
private final class ReminderLabels {
    private let store: TaskStore
    private let groups: [TaskGroup]
    /// Each group's parent, for the Focus filter's criteria.
    private let parents: [UUID: UUID]
    private var layouts: [UUID?: SectionLayout] = [:]
    private var known: [UUID: String] = [:]

    init(store: TaskStore, groups: [TaskGroup]) {
        self.store = store
        self.groups = groups
        self.parents = FocusGroups.parents(groups.map { $0.focusNode })
    }

    /// The task's group and every group it sits in, for a Focus filter: a Focus that shows
    /// "Work" lets the reminders of "Work › Clients" through too; Quick Entry's stay quiet.
    func focusCriteria(for task: TaskItem) -> String {
        FocusGroups.criteria(forGroup: task.groupID, parents: parents)
    }

    func subtitle(for task: TaskItem) -> String {
        if let text = known[task.uuid] { return text }
        var parts: [String] = []
        if let label = task.idLabel { parts.append(label) }
        if let group = task.group, group.deletedAt == nil {
            parts.append(GroupTree.path(of: group, in: groups))
        }
        if let parent = parentTitle(of: task) {
            parts.append("in: " + parent)
        }
        let text = parts.joined(separator: " · ")
        known[task.uuid] = text
        return text
    }

    /// The line it's nested under on its page, as the lists nest it.
    private func parentTitle(of task: TaskItem) -> String? {
        guard task.indent > 0 else { return nil }
        let key = task.groupID
        let layout: SectionLayout
        if let cached = layouts[key] {
            layout = cached
        } else {
            // Only the subtask's own section, once per rebuild.
            layout = store.layout(for: key)
            layouts[key] = layout
        }
        guard let index = layout.index(of: task) else { return nil }
        let depth = layout.depths[index]
        guard depth > 0 else { return nil }
        var above = index - 1
        while above >= 0 {
            if layout.depths[above] < depth {
                let title = layout.items[above].trimmedTitle
                return title.isEmpty ? nil : title
            }
            above -= 1
        }
        return nil
    }
}

extension AppModel {
    /// A reminder's buttons (Done, Snooze 10 Min, Snooze 1 Hour, Move to Tomorrow, Move to Next
    /// Week), or a plain tap that opens the task. `delivered` is when the banner came.
    func handleNotification(action: String, taskID: String?, title: String, delivered: Date) {
        guard let taskID, let uuid = UUID(uuidString: taskID), let task = store.task(id: uuid), task.deletedAt == nil else { return }
        if action == UNNotificationDefaultActionIdentifier {
            openFromNotification(task)
            return
        }
        // Finished meanwhile (here or on another device): the buttons do nothing.
        guard !task.isDone else { return }
        // A banner action can come while Theo slept overnight: use the day as of now.
        let today = DayBoundary.current.start(of: Date())
        let name = task.trimmedTitle.isEmpty ? title : task.trimmedTitle
        switch action {
        case ReminderScheduler.doneAction:
            // An ongoing task already logged since this banner came isn't logged twice.
            if task.isOngoing, let last = task.lastDoneAt, last >= delivered { return }
            store.setDone([task], true)
            reminders?.cancelSnooze(taskID: uuid)
        case ReminderScheduler.snoozeAction:
            let subtitle = reminders?.subtitle(for: task) ?? ""
            reminders?.snooze(taskID: uuid, title: name, subtitle: subtitle, due: task.dueLocal, seconds: 600)
        case ReminderScheduler.hourAction:
            let subtitle = reminders?.subtitle(for: task) ?? ""
            reminders?.snooze(taskID: uuid, title: name, subtitle: subtitle, due: task.dueLocal, seconds: 3600)
        case ReminderScheduler.tomorrowAction:
            pushFromNotification(task, days: 1, today: today)
            reminders?.cancelSnooze(taskID: uuid)
        case ReminderScheduler.nextWeekAction:
            // Next Monday, as Next Week means everywhere else in Theo.
            pushFromNotification(task, days: max(1, DateText.dayDelta(QuickDate.nextWeek.date(from: today), today: today)), today: today)
            reminders?.cancelSnooze(taskID: uuid)
        default:
            break
        }
    }

    /// Move to Tomorrow / Move to Next Week: on that day's plan, with the deadline moved there
    /// (keeping its time) unless it is already that late.
    private func pushFromNotification(_ task: TaskItem, days: Int, today: Date) {
        if Reminders.pushesDeadline(task.dueLocal, by: days, today: today) {
            store.postpone([task], days: days, today: today)
        }
        store.plan([task], for: DayBoundary.current.dayStart(byAdding: days, to: today))
    }

    /// iPhone and iPad: the details sheet. Mac: the main window (reopened when it was closed,
    /// Theo keeps running in the menu bar) with the task selected and the inspector open.
    private func openFromNotification(_ task: TaskItem) {
        // Theo may have slept overnight: reveal picks Today or the group page by the current day.
        refreshDay()
        #if os(macOS)
        let hadWindow = MainWindow.isVisible
        MainWindow.reopen()
        guard !hadWindow else {
            reveal(task)
            return
        }
        // A reopened window builds its pages first; the page change must reach them.
        Task { @MainActor [weak self] in
            var waited = 0
            while !MainWindow.isVisible && waited < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            try? await Task.sleep(for: .milliseconds(150))
            self?.reveal(task)
        }
        #else
        presentFromOutside(task)
        #endif
    }

    /// Shows a task from outside the lists (a reminder, Siri, Spotlight). iPhone and iPad: its
    /// details sheet, also while another sheet is open. SwiftUI can't put a sheet over another
    /// one (it silently does nothing), so open sheets close first and the details follow once
    /// they're gone. Mac: `reveal(_:)` (the row selected, the inspector open).
    func presentFromOutside(_ task: TaskItem) {
        #if os(iOS)
        if detailTask === task { return }
        guard hasOpenSheet else {
            reveal(task)
            return
        }
        // Never over half-written work (a stand, a group being edited, Import): the task opens
        // once that sheet has closed.
        guard !sheetHoldsWork else {
            holdFromOutside(.task(task.uuid))
            return
        }
        closeSheets()
        Task { @MainActor [weak self] in
            // Long enough for the sheet's closing animation.
            try? await Task.sleep(for: .milliseconds(700))
            self?.reveal(task)
        }
        #else
        reveal(task)
        #endif
    }

    /// The focus timer from outside the window (a focus banner). iPhone and iPad: open sheets
    /// close first, as one can't open over another. Mac: the main window first (reopened when it
    /// was closed; Theo keeps running in the menu bar), the timer once it's up.
    func presentFocusFromOutside() {
        #if os(iOS)
        if showFocus { return }
        guard hasOpenSheet else {
            showFocus = true
            return
        }
        // Never over half-written work (a stand, a group being edited, Import): the timer opens
        // once that sheet has closed.
        guard !sheetHoldsWork else {
            holdFromOutside(.focus)
            return
        }
        closeSheets()
        Task { @MainActor [weak self] in
            // Long enough for the sheet's closing animation.
            try? await Task.sleep(for: .milliseconds(700))
            self?.showFocus = true
        }
        #elseif os(macOS)
        let hadWindow = MainWindow.isVisible
        MainWindow.reopen()
        guard !hadWindow else {
            showFocus = true
            return
        }
        // A reopened window builds its pages first; the sheet needs the window.
        Task { @MainActor [weak self] in
            var waited = 0
            while !MainWindow.isVisible && waited < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            try? await Task.sleep(for: .milliseconds(150))
            self?.showFocus = true
        }
        #endif
    }

    /// A new task from outside Theo (a widget's "+", the New Task control, the icon's Quick
    /// Entry, Quick Entry from Siri or the Action button). iPhone and iPad: an open sheet closes
    /// first, as for a link to a page, so the bar that takes the cursor is the one in sight, not
    /// one behind the sheet. A sheet holding typed work (`sheetHoldsWork`) stays, and the request
    /// waits until it has closed. The buttons inside Theo keep `requestQuickEntry()`; ⌘N closes
    /// only Details (`TheoCommands.newTask()`).
    func requestQuickEntryFromOutside() {
        #if os(iOS)
        guard hasOpenSheet else {
            requestQuickEntry()
            return
        }
        // Half-written work stays in front; the new task waits until it's saved or closed.
        guard !sheetHoldsWork else {
            holdFromOutside(.quickEntry)
            return
        }
        closeSheets()
        Task { @MainActor [weak self] in
            // Long enough for the sheet's closing animation.
            try? await Task.sleep(for: .milliseconds(700))
            self?.requestQuickEntry()
        }
        #else
        requestQuickEntry()
        #endif
    }

    #if os(iOS)
    /// One of the sheets the window presents is up (the tour waits for it too).
    var hasOpenSheet: Bool {
        detailTask != nil || standTask != nil || standOverview != nil || moveBatch != nil
            || dateBatch != nil || tagBatch != nil || planBatch != nil || groupEditor != nil || reviewDay != nil
            || showImport || showFocus || showSettings || showCalendar || mailSheetOpen
    }

    /// A stand being written, a group being edited, Import or a mail editor is up (RootView
    /// carries out a request from outside once it has closed).
    var workSheetOpen: Bool {
        standTask != nil || groupEditor != nil || showImport || mailWorkSheetOpen
    }

    /// A sheet whose typed work a close from code would throw away (it keeps it only on Save or
    /// Done): a stand being written, a group being edited, Import, or anything presented over
    /// another sheet (a stand over Details or the focus timer, an alert).
    var sheetHoldsWork: Bool {
        if workSheetOpen { return true }
        return UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .contains { $0.rootViewController?.presentedViewController?.presentedViewController != nil }
    }

    /// A sheet that shows the toast itself (`sheetToast()`) is up: the page's copy under it
    /// would be a second, dimmed one.
    var sheetShowsToast: Bool {
        detailTask != nil || standOverview != nil || planBatch != nil || groupEditor != nil
            || showCalendar || showFocus || reviewDay != nil || mailDetailKey != nil
    }

    /// Keeps a request from outside that a sheet holding typed work turned away (a newer one
    /// takes its place); it's carried out once that sheet has closed (`runPendingFromOutside()`).
    func holdFromOutside(_ request: OutsideRequest) {
        pendingFromOutside = request
        pendingFromOutsideAt = Date()
    }

    /// A sheet closed (RootView): a request from outside that waited for it is carried out once
    /// the sheet's closing animation is over.
    func runPendingFromOutsideSoon() {
        guard pendingFromOutside != nil else { return }
        Task { @MainActor [weak self] in
            // Long enough for the sheet's closing animation.
            try? await Task.sleep(for: .milliseconds(700))
            self?.runPendingFromOutside()
        }
    }

    /// The request from outside that waited for a sheet holding typed work, through the same
    /// steps as when it came (they check again). One older than ten minutes is dropped: a task
    /// shouldn't open long after its reminder was tapped. Still held back while such a sheet is
    /// up (another window may have opened one, or this one still shows another over Details).
    func runPendingFromOutside() {
        guard let request = pendingFromOutside, !sheetHoldsWork else { return }
        let heldSince = pendingFromOutsideAt ?? .distantPast
        pendingFromOutside = nil
        pendingFromOutsideAt = nil
        guard Date().timeIntervalSince(heldSince) < 600 else { return }
        switch request {
        case .task(let id):
            // Theo may have slept meanwhile: reveal picks Today or the group page by the current day.
            refreshDay()
            if let task = store.task(id: id), task.deletedAt == nil {
                presentFromOutside(task)
            }
        case .focus:
            // A phase that ran out meanwhile is caught up first, as for the banner itself.
            tickFocus()
            presentFocusFromOutside()
        case .quickEntry:
            // A new task from outside Theo is for today.
            stepToday(by: 0)
            requestQuickEntryFromOutside()
        case .link(let url):
            openLink(url)
        }
    }

    /// Closes every sheet the window presents (a link or banner from outside wants the page).
    func closeSheets() {
        // Closed for something else: typing doesn't go on in the line (only a plain close
        // resumes it).
        resumeLineID = nil
        detailTask = nil
        standTask = nil
        standOverview = nil
        moveBatch = nil
        dateBatch = nil
        tagBatch = nil
        planBatch = nil
        groupEditor = nil
        reviewDay = nil
        showImport = false
        showFocus = false
        showSettings = false
        showCalendar = false
        closeMailSheets()
        matrixTask = nil
    }
    #endif
}

#if os(iOS)
/// Something from outside Theo that came while a sheet held typed work (`sheetHoldsWork`): kept
/// in `AppModel.pendingFromOutside` and carried out once that sheet has closed.
enum OutsideRequest: Equatable {
    /// A reminder tapped, Siri's or Spotlight's Open Task.
    case task(UUID)
    /// A focus banner tapped.
    case focus
    /// A new task from outside (the icon's Quick Entry, Siri, the Action button).
    case quickEntry
    /// A `theo://` link to a task, the new-task field or the focus timer (`openLink(_:)`).
    case link(URL)
}

/// Time iOS grants to finish a piece of work after Theo leaves the screen.
@MainActor
final class BackgroundWork {
    private var id: UIBackgroundTaskIdentifier = .invalid

    static func begin(_ name: String) -> BackgroundWork {
        let work = BackgroundWork()
        work.id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak work] in
            MainActor.assumeIsolated { work?.end() }
        }
        return work
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
#endif

