import Foundation
import SwiftData
import TheoCore
import UserNotifications
#if os(iOS)
import UIKit
#endif

/// The focus timer's next break, told to the owner's other devices (`FocusBeacon`): the timer
/// mostly runs on the Mac, and the iPhone in the pocket then rings when the break starts and
/// opens Maria's short Ultra-Rest (`MariaLink`). Each device writes its own key in iCloud's
/// key-value store and puts the same word on the timer's task (`extrasRaw`, no new CloudKit
/// field): a changed task is what wakes the iPhone in the background, the key-value store is
/// read whenever Theo runs there. The newest word wins. Only the real store takes part, never
/// the tour's practice page, the screenshot demo or the in-memory store.
@MainActor
enum FocusBreakShare {
    /// On the timer's task.
    static let extrasKey = "focusBreak"
    /// One key per device in the key-value store: devices never overwrite each other.
    private static let cloudPrefix = "focusBreak."
    /// The task this device last put its word on (this device only).
    private static let carrierKey = "focusBreak.carrier"
    /// The break start this iPhone already booked a banner for or announced.
    private static let alertedKey = "focusBreak.alerted"
    static let notificationID = "theo.focus.remote"

    private static var observers: [NSObjectProtocol] = []

    static var deviceID: String { FocusLog.deviceID }

    private static var place: String {
        #if os(macOS)
        return "Mac"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    /// When the session's break starts or started; nil when none is coming. A running break
    /// keeps its first start across Pause, Resume and +5 min (`FocusPhaseClock` keeps its full
    /// length), so the iPhone doesn't take it for a new one.
    static func breakStart(of session: FocusSession?) -> Date? {
        guard let session, !session.isPaused else { return nil }
        switch session.phase {
        case .focus: return session.startedAt.addingTimeInterval(session.duration)
        case .rest: return session.startedAt.addingTimeInterval(session.duration - FocusPhaseClock.length(of: session))
        }
    }

    // MARK: - Telling the other devices

    /// After every change of this device's timer (`saveFocus`). Writes only what changed.
    static func publish(for app: AppModel) {
        guard app.mirrorsFocus else { return }
        let session = app.focus
        let minutes: Int
        if let session, session.phase == .rest {
            minutes = max(1, Int((FocusPhaseClock.length(of: session) / 60).rounded()))
        } else {
            minutes = Int(app.breakMinutes)
        }
        let beacon = FocusBeacon(device: deviceID, place: place, breakAt: breakStart(of: session),
                                 breakMinutes: minutes, title: session?.title ?? "Focus", updatedAt: Date())

        let cloud = NSUbiquitousKeyValueStore.default
        let key = cloudPrefix + deviceID
        let stored = cloud.string(forKey: key).flatMap(FocusBeacon.init(raw:))
        // Never written and nothing coming: nothing to say.
        if !beacon.samePlan(as: stored) && (stored != nil || beacon.breakAt != nil) {
            cloud.set(beacon.raw, forKey: key)
            cloud.synchronize()
        }

        // The timer's task carries it; with none (stopped, or a timer on nothing in particular)
        // the task that carried the last word does, so "stopped" reaches the iPhone the same way.
        let store = app.store
        let defaults = UserDefaults.standard
        let previous = defaults.string(forKey: carrierKey).flatMap(UUID.init(uuidString:)).flatMap { store.task(id: $0) }
        guard let carrier = app.currentFocusTask() ?? previous else { return }
        let onCarrier = carrier.extras[extrasKey].flatMap(FocusBeacon.init(raw:))
        let writesCarrier = !beacon.samePlan(as: onCarrier) && (onCarrier != nil || beacon.breakAt != nil)
        let clearsPrevious = previous.map { $0.uuid != carrier.uuid && isOwn($0) } ?? false
        guard writesCarrier || clearsPrevious else {
            defaults.set(carrier.uuid.uuidString, forKey: carrierKey)
            return
        }
        store.withoutUndo {
            if writesCarrier { carrier.setExtra(extrasKey, beacon.raw) }
            // Moved on to another task: the newer word sits there, the old one goes.
            if clearsPrevious, let previous { previous.setExtra(extrasKey, nil) }
        }
        store.save()
        defaults.set(carrier.uuid.uuidString, forKey: carrierKey)
    }

    private static func isOwn(_ task: TaskItem) -> Bool {
        task.extras[extrasKey].flatMap(FocusBeacon.init(raw:))?.device == deviceID
    }

    // MARK: - Hearing from them (iPhone)

    #if os(iOS)
    /// Follows the other devices' breaks: after iCloud brought changes (also in the
    /// background, woken by its push), when the key-value store changes and when Theo comes up.
    static func start(app: AppModel) {
        guard observers.isEmpty, follows(app) else { return }
        observers.append(StoreSettled.observe(.widgets, in: app.container) { [weak app] burst in
            guard burst.imported, let app else { return }
            follow(app: app)
        })
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                            object: NSUbiquitousKeyValueStore.default, queue: .main) { note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String] ?? []
            guard keys.contains(where: { $0.hasPrefix(cloudPrefix) }) else { return }
            MainActor.assumeIsolated {
                if let app = AppModel.shared { follow(app: app) }
            }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                if let app = AppModel.shared { follow(app: app) }
            }
        })
        follow(app: app)
    }

    /// The iPhone only: an iPad on the desk stays quiet (its own timer still rings).
    private static func follows(_ app: AppModel) -> Bool {
        app.mirrorsFocus && UIDevice.current.userInterfaceIdiom == .phone
    }

    /// Settings → Reminders & Focus → Focus Timer → Breaks from Other Devices (on unless off).
    static var isOn: Bool {
        UserDefaults.standard.object(forKey: Prefs.breaksFromOtherDevices) as? Bool ?? true
    }

    /// Books, moves or takes back the banner for the other devices' breaks (each device's
    /// newest word counts, `FocusBreakPlan.decide`).
    static func follow(app: AppModel) {
        guard follows(app) else { return }
        let center = UNUserNotificationCenter.current()
        guard isOn else {
            center.removePendingNotificationRequests(withIdentifiers: [notificationID])
            return
        }
        let beacons = cloudBeacons() + taskBeacons(app.store)
        let defaults = UserDefaults.standard
        let alerted = (defaults.array(forKey: alertedKey) as? [Double] ?? []).map(Date.init(timeIntervalSince1970:))
        let now = Date()
        let decision = FocusBreakPlan.decide(beacons, ownDevice: deviceID, now: now, alerted: alerted)
        func remember(_ start: Date) {
            let kept = FocusBreakPlan.remembering(start, in: alerted)
            defaults.set(kept.map(\.timeIntervalSince1970), forKey: alertedKey)
        }
        switch decision.alert {
        case .none:
            center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        case .at(let start):
            guard let beacon = decision.beacon else { return }
            remember(start)
            book(beacon, after: start.timeIntervalSince(now))
        case .now:
            guard let beacon = decision.beacon, let start = beacon.breakAt else { return }
            remember(start)
            if UIApplication.shared.applicationState == .active && MariaLink.opensBreaks {
                MariaLink.openUltraRest()
            } else {
                book(beacon, after: 1)
            }
        }
    }

    private static func book(_ beacon: FocusBeacon, after seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = "Time for a break"
        let done = beacon.title == "Focus" ? "Your focus on the \(beacon.place) is done" : "\(beacon.title) on the \(beacon.place): done"
        content.body = MariaLink.opensBreaks
            ? "\(done). Tap for Ultra-Rest in Maria."
            : "\(done). Time for a \(beacon.breakMinutes)-minute break."
        content.sound = .default
        content.threadIdentifier = FocusAlerts.thread
        content.userInfo = [FocusAlerts.userInfoKey: FocusAlerts.remoteKind,
                            FocusAlerts.breakAtKey: (beacon.breakAt ?? Date()).timeIntervalSince1970]
        let request = UNNotificationRequest(identifier: notificationID, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false))
        // Often woken in the background for this: the time to hand the banner over.
        let work = BackgroundWork.begin("Theo break")
        Task { @MainActor in
            try? await UNUserNotificationCenter.current().add(request)
            work.end()
        }
    }

    private static func cloudBeacons() -> [FocusBeacon] {
        NSUbiquitousKeyValueStore.default.dictionaryRepresentation.compactMap { entry -> FocusBeacon? in
            guard entry.key.hasPrefix(cloudPrefix), let raw = entry.value as? String else { return nil }
            return FocusBeacon(raw: raw)
        }
    }

    /// The words on tasks: only lines whose extras hold one are read.
    private static func taskBeacons(_ store: TaskStore) -> [FocusBeacon] {
        let key = extrasKey
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { task in
            task.extrasRaw.localizedStandardContains(key)
        })
        let tasks = (try? store.context.fetch(descriptor)) ?? []
        return tasks.compactMap { $0.extras[extrasKey].flatMap(FocusBeacon.init(raw:)) }
    }
    #endif
}

#if os(iOS)
/// Maria, the owner's app for breathing and rest: a break opens its short Ultra-Rest
/// (`maria://play/ultra-rest-short`) when Maria is on this iPhone and Settings → Reminders &
/// Focus → Focus Timer → Ultra-Rest in Maria is on. iOS lets Theo open another app only while
/// Theo is on screen: otherwise the break's banner asks for a tap.
@MainActor
enum MariaLink {
    static let ultraRest = URL(string: SiblingApps.mariaUltraRest)!

    /// Maria is installed (`LSApplicationQueriesSchemes` lists its scheme).
    static var isInstalled: Bool { UIApplication.shared.canOpenURL(ultraRest) }

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: Prefs.breakInMaria) as? Bool ?? true
    }

    /// Breaks open Maria here: an iPhone with Maria, the switch on, the real store.
    static var opensBreaks: Bool {
        UIDevice.current.userInterfaceIdiom == .phone && isOn && isInstalled
            && !Persistence.isDemo && Persistence.storeKind != .memory
    }

    /// Opens the short Ultra-Rest as soon as Theo is on screen (a banner's tap brings it up a
    /// moment after it answers).
    static func openUltraRest() {
        Task { @MainActor in
            var waited = 0
            while UIApplication.shared.applicationState != .active && waited < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            guard UIApplication.shared.applicationState == .active else { return }
            await UIApplication.shared.open(ultraRest)
        }
    }
}
#endif
