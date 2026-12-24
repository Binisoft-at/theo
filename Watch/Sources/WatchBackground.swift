import Foundation
import CloudKit
import CoreData
import SwiftData
import Observation
import UserNotifications
import WatchKit
import TheoCore

/// Keeps the watch current while Theo isn't open on it: iCloud's silent pushes (a change on the
/// iPhone or Mac) and a refresh about every half hour wake it, let the store bring in the
/// changes and rebuild the complications. Also follows iCloud's events for the line on Today:
/// when iCloud last delivered ("Synced 18:32"), and what keeps failing (`WatchSyncState`).
@MainActor
enum WatchBackground {
    /// The complications' writer (nil for the demo and a store that couldn't be opened).
    static var writer: WidgetSnapshotWriter?
    static let lastSyncKey = "watch.lastSync"
    /// When that delivery began (`PhoneSnapshot` counts one only from its beginning).
    static let lastSyncStartedKey = "watch.lastSyncStarted"
    private static var observer: NSObjectProtocol?

    static func start(writer: WidgetSnapshotWriter?) {
        self.writer = writer
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                                          object: nil, queue: .main) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            // Read here, so only plain values cross into the main actor.
            let type = event.type
            let began = event.startDate
            let end = event.endDate
            let succeeded = event.succeeded
            let diagnosis = event.error.map { SyncDiagnosis.diagnose($0) }
            MainActor.assumeIsolated {
                let sync = WatchSyncState.shared
                if type == .import {
                    sync.importChanged(running: end == nil)
                    if let end, succeeded {
                        UserDefaults.standard.set(began, forKey: lastSyncStartedKey)
                        UserDefaults.standard.set(end, forKey: lastSyncKey)
                        sync.lastSync = end
                    }
                }
                guard end != nil else { return }
                sync.eventEnded(type, succeeded: succeeded, diagnosis: diagnosis)
            }
        }
    }

    /// When iCloud last brought this watch up to date.
    static var lastSync: Date? { UserDefaults.standard.object(forKey: lastSyncKey) as? Date }
    /// When that delivery began.
    static var lastSyncStarted: Date? { UserDefaults.standard.object(forKey: lastSyncStartedKey) as? Date }

    /// The next background refresh, in about half an hour (watchOS decides exactly when).
    static func scheduleNext() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(30 * 60), userInfo: nil) { _ in }
    }

    /// A background refresh (about every half hour): no push says anything changed, so it
    /// doesn't wait for an import that usually never comes. Only one that is already running
    /// (a launch in the background starts one) gets to finish first; otherwise the
    /// complications are written right away, and only when a rebuild waits or it's a new day.
    /// Something saved here that hasn't reached iCloud yet (ticked off on a walk without the
    /// iPhone) gets the rest of the 10 seconds to go up, so the iPhone and Mac see it without
    /// Theo being opened on the watch again.
    static func refresh() async {
        let deadline = Date().addingTimeInterval(10)
        // A launch in the background starts iCloud's import within a moment.
        try? await Task.sleep(for: .seconds(1))
        if WatchSyncState.shared.importing {
            await catchUp()
        } else {
            writer?.flushIfPending()
        }
        await sendUnsent(until: deadline)
    }

    /// Something saved on this watch hasn't reached iCloud ("Waiting to sync"): a wake in the
    /// background waits for the upload that takes it, until `deadline` at most. Only for the
    /// real iCloud store.
    static func sendUnsent(until deadline: Date) async {
        guard Persistence.storeKind == .cloud, !Persistence.isDemo else { return }
        while WatchSyncState.shared.hasUnsentChanges && Date() < deadline {
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Gives iCloud a moment to bring in what changed, then rebuilds the complications: as soon
    /// as an import has finished (the background time is short), at most after 10 seconds.
    /// Without an import the snapshot is only written when a rebuild is waiting or it's a new
    /// day, so a wake that brought nothing costs next to nothing.
    static func catchUp() async {
        let before = lastSync
        var imported = false
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(500))
            if lastSync != before {
                imported = true
                // Merged into the store a moment after the import ends.
                try? await Task.sleep(for: .milliseconds(500))
                break
            }
        }
        if imported {
            writer?.writeNow()
        } else {
            writer?.flushIfPending()
        }
    }
}

/// How current the watch is, for the line at the bottom of Today: when iCloud last brought
/// changes, whether it is bringing some right now, and what keeps going wrong: the account
/// (signed out, needs attention), changes made here that don't reach iCloud, or a save that
/// failed on the watch itself. The watch writes to iCloud on its own (check-offs, new tasks),
/// so "Synced 18:32" alone could hide that. Observed, so the line follows along while Today is
/// on screen. Read the same way as on iPhone and Mac (`SyncState.resolve`, `SyncDiagnosis`).
@MainActor
@Observable
final class WatchSyncState {
    static let shared = WatchSyncState()

    /// An iCloud import is running.
    var importing = false
    /// When iCloud last brought this watch up to date.
    var lastSync: Date? = UserDefaults.standard.object(forKey: WatchBackground.lastSyncKey) as? Date
    /// Something saved on the watch hasn't reached iCloud yet ("Waiting to sync"); kept by
    /// `WatchPhoneLink`, which follows the saves and uploads.
    var hasUnsentChanges = false
    /// The iCloud account, as CloudKit reports it for Theo's container.
    private(set) var account: SyncSignals.Account = .unknown
    /// Problems of each side; only lasting ones show (`SyncTrouble`).
    private(set) var uploads = SyncTrouble()
    private(set) var downloads = SyncTrouble()
    private(set) var setup = SyncTrouble()
    /// A save on the watch failed (Apple's words), until a save works again.
    private(set) var saveError: String?
    /// When the wait for the first delivery began: the launch, or an account switch.
    private(set) var firstSyncWaitStart = Date()
    /// When the running import began.
    @ObservationIgnored private var importStarted: Date?
    @ObservationIgnored private var cloudContainer: CKContainer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastAccountCheck: Date?
    /// An account switch was announced; the next iCloud setup announces it once more.
    @ObservationIgnored private var resetFollowUpPending = false

    private init() {}

    /// Screenshots (`-TheoFirstSync` with the demo data): a new watch before the first delivery.
    private static var demoFirstSync: Bool {
        Persistence.isDemo && ProcessInfo.processInfo.arguments.contains("-TheoFirstSync")
    }

    /// Starts following the account and the saves of `container`. Only for the real iCloud
    /// store (never the demo data or a store kept in memory); iCloud's events come through
    /// `WatchBackground`.
    func start(container: ModelContainer) {
        guard observers.isEmpty else { return }
        if let identifier = AppIdentifiers.appCloudKitContainer {
            cloudContainer = CKContainer(identifier: identifier)
        }
        let center = NotificationCenter.default
        // Signed in or out, into another account, or the account needs confirming.
        observers.append(center.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccount(force: true) }
        })
        // `TaskStore.save()` failed: what was just done here may be lost, so Today says so.
        observers.append(center.addObserver(forName: Notification.Name("TheoSaveFailed"), object: nil, queue: .main) { [weak self] note in
            let message = note.userInfo?["message"] as? String
            MainActor.assumeIsolated { self?.saveFailed(message) }
        })
        // A save that went through: the store works again.
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, self.saveError != nil, let saved = note.object as? ModelContext,
                      saved.container === container else { return }
                self.saveError = nil
            }
        })
        refreshAccount(force: true)
    }

    // MARK: What Today shows

    /// The one sync state, worked out as on iPhone and Mac. The watch doesn't follow the
    /// connection: trouble from being offline passes by itself and never shows anyway.
    var state: SyncState {
        if Self.demoFirstSync { return .waitingForFirstSync }
        guard !Persistence.isDemo else { return .demo }
        let store: SyncSignals.Store
        switch Persistence.storeKind {
        case .cloud: store = .cloud
        case .local: store = .local
        case .memory: store = .memory
        }
        return SyncState.resolve(SyncSignals(
            store: store,
            account: account,
            isOnline: true,
            showsActivity: importing,
            lastImport: lastSync,
            uploadFailure: uploads.lasting,
            downloadFailure: downloads.lasting ?? setup.lasting,
            firstImportDone: lastSync != nil
        ))
    }

    /// An empty Today on a new watch (or after an account switch) says the tasks are on their
    /// way instead of "Nothing Planned", for 45 seconds at most after the wait began.
    func waitsForFirstSync(hasTasks: Bool, at now: Date = Date()) -> Bool {
        FirstSyncWait.showsPlaceholder(state: state, hasTasks: hasTasks, since: firstSyncWaitStart, now: now,
                                       limit: FirstSyncWait.watchLimit)
    }

    /// When an empty Today stops waiting for the first delivery (it redraws then).
    var firstSyncDeadline: Date { firstSyncWaitStart.addingTimeInterval(FirstSyncWait.watchLimit) }

    // MARK: Following iCloud

    /// An iCloud event ended (`WatchBackground` follows them). Only lasting trouble shows: a
    /// definitive problem at once, others after two failures in a row, passing ones never.
    func eventEnded(_ type: NSPersistentCloudKitContainer.EventType, succeeded: Bool, diagnosis: SyncDiagnosis.Result?) {
        switch type {
        case .import:
            if succeeded {
                downloads.succeeded()
            } else if let diagnosis {
                downloads.failed(diagnosis.message, passing: diagnosis.passing, definitive: diagnosis.definitive)
            }
        case .export:
            if succeeded {
                uploads.succeeded()
            } else if let diagnosis {
                uploads.failed(diagnosis.message, passing: diagnosis.passing, definitive: diagnosis.definitive)
            }
        case .setup:
            if resetFollowUpPending {
                // iCloud has set up after an account switch: the complications look once more.
                resetFollowUpPending = false
                StoreReset.announce(after: 2)
            }
            if succeeded {
                setup.succeeded()
            } else if let diagnosis {
                // Sync didn't start: worth saying at once, unless it's only the connection.
                setup.failed(diagnosis.message, passing: diagnosis.passing, definitive: true)
            }
        @unknown default:
            break
        }
    }

    /// Asks CloudKit about the account (at most every five minutes unless `force`), and notices
    /// a sign-out or another account since the last look (`StoreReset`). "Couldn't tell" keeps
    /// what was known.
    func refreshAccount(force: Bool = false) {
        guard let cloudContainer else { return }
        let now = Date()
        if !force, let lastAccountCheck, now.timeIntervalSince(lastAccountCheck) < 5 * 60 { return }
        lastAccountCheck = now
        Task { @MainActor [weak self] in
            guard let status = try? await cloudContainer.accountStatus() else { return }
            self?.apply(status)
            if await StoreReset.isSwitch(status, container: cloudContainer) {
                self?.accountSwitched()
            }
        }
    }

    private func apply(_ status: CKAccountStatus) {
        let next: SyncSignals.Account
        switch status {
        case .available: next = .available
        case .noAccount: next = .noAccount
        case .restricted, .temporarilyUnavailable: next = .needsAttention
        case .couldNotDetermine: return
        @unknown default: return
        }
        if account != next { account = next }
    }

    /// Signed out or into another account: the watch waits for the new account's first
    /// delivery, and the complications let go of the old account's tasks (`StoreReset`).
    private func accountSwitched() {
        lastSync = nil
        UserDefaults.standard.removeObject(forKey: WatchBackground.lastSyncKey)
        UserDefaults.standard.removeObject(forKey: WatchBackground.lastSyncStartedKey)
        // What the iPhone sent belonged to the old account: the widgets don't keep it.
        WatchPhoneLink.forgetPhoneSnapshot()
        uploads = SyncTrouble()
        downloads = SyncTrouble()
        setup = SyncTrouble()
        firstSyncWaitStart = Date()
        resetFollowUpPending = true
        StoreReset.announce(after: 5)
    }

    /// A save failed: Today's line says so, and the watch buzzes once (not again while saves
    /// keep failing).
    private func saveFailed(_ message: String?) {
        let first = saveError == nil
        saveError = message ?? "Unknown error"
        if first { WKInterfaceDevice.current().play(.failure) }
    }

    /// An iCloud import began or ended. One whose end never arrives (Theo was suspended
    /// meanwhile) stops showing "Updating…" after a minute.
    func importChanged(running: Bool) {
        importing = running
        guard running else { return }
        let started = Date()
        importStarted = started
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, self.importing, self.importStarted == started else { return }
            self.importing = false
        }
    }
}

/// Gets what was just changed on the watch to iCloud before watchOS suspends Theo. The usual
/// visit is short: raise the wrist, tick a task off, lower the wrist. iCloud sends the change a
/// moment after it's saved, and by then the app is often suspended, so the iPhone and Mac
/// wouldn't see it until Theo next runs. While something saved hasn't gone out yet, leaving the
/// app keeps it running until the next upload to iCloud has finished (20 seconds at most).
@MainActor
enum WatchUploadHold {
    /// The last save of Theo's store that no finished upload has covered yet.
    private static var lastSave: Date?
    /// Signalled when the upload is through; set while a hold runs.
    private static var semaphore: DispatchSemaphore?
    private static var observers: [NSObjectProtocol] = []

    /// Follows the saves of `container` and iCloud's uploads. Only for the real iCloud store
    /// (never the demo data or a store kept in memory).
    static func start(container: ModelContainer) {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Only a save that changed something: an empty one starts no upload, and the next
        // wrist-down would keep Theo running for nothing.
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let saved = note.object as? ModelContext, saved.container === container,
                      StoreSettled.changedSomething(note) else { return }
                WatchUploadHold.lastSave = Date()
            }
        })
        observers.append(center.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                            object: nil, queue: .main) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .export, event.endDate != nil else { return }
            let started = event.startDate
            let succeeded = event.succeeded
            MainActor.assumeIsolated { WatchUploadHold.exportFinished(started: started, succeeded: succeeded) }
        })
    }

    /// An upload that began after the last save covers it. One that failed leaves it waiting,
    /// so the next hold tries again.
    private static func exportFinished(started: Date, succeeded: Bool) {
        if succeeded, let saved = lastSave, started >= saved { lastSave = nil }
        guard lastSave == nil, let waiting = semaphore else { return }
        semaphore = nil
        waiting.signal()
    }

    /// Theo is leaving the screen: if something saved hasn't reached iCloud yet, keep running
    /// until it has (or watchOS needs the time back). Never blocks the main thread. Only for a
    /// save in the last few minutes: without a network the uploads keep failing, and holding
    /// on every wrist-down would only cost battery (iCloud sends it at the next chance anyway).
    static func holdIfNeeded() {
        guard let saved = lastSave, Date().timeIntervalSince(saved) < 10 * 60,
              semaphore == nil, Persistence.storeKind == .cloud, !Persistence.isDemo else { return }
        let hold = DispatchSemaphore(value: 0)
        semaphore = hold
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Theo: send changes to iCloud") { expired in
            // Called a second time with `expired` when watchOS wants the time back (or only
            // that way, when it grants none): the wait below ends, and so does the hold.
            if expired {
                hold.signal()
                Task { @MainActor in WatchUploadHold.release(hold) }
                return
            }
            _ = hold.wait(timeout: .now() + 20)
            Task { @MainActor in WatchUploadHold.release(hold) }
        }
    }

    /// Siri just saved a task while Theo runs in the background: hold right away, without
    /// waiting for the save's notice to arrive.
    static func holdAfterSave() {
        lastSave = Date()
        holdIfNeeded()
    }

    /// The hold is over (the upload went through, or the time ran out): the next one may start.
    private static func release(_ hold: DispatchSemaphore) {
        if semaphore === hold { semaphore = nil }
    }
}

/// Where the watch keeps its tasks, for what runs outside the views (Siri and the focus timer):
/// set at launch, and only for a store that is really kept (never the demo data or a store held
/// in memory), so nothing is ever written to those.
@MainActor
enum WatchStore {
    static var container: ModelContainer?
}

final class TheoWatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WKApplication.shared().registerForRemoteNotifications()
        MainActor.assumeIsolated { WatchBackground.scheduleNext() }
        // "Focus done" (and any other banner for Theo) also shows while Theo is in front; the
        // demo asks for nothing.
        if !Persistence.isDemo {
            UNUserNotificationCenter.current().delegate = WatchNotificationPresenter.shared
        }
    }

    /// iCloud's silent push: something changed on another device.
    func didReceiveRemoteNotification(_ userInfo: [AnyHashable: Any],
                                      fetchCompletionHandler completionHandler: @escaping (WKBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            await WatchBackground.catchUp()
            completionHandler(.newData)
        }
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        for task in backgroundTasks {
            if let refresh = task as? WKApplicationRefreshBackgroundTask {
                Task { @MainActor in
                    // The next one is booked first: if watchOS ends this one early, the chain
                    // of refreshes doesn't break.
                    WatchBackground.scheduleNext()
                    await WatchBackground.refresh()
                    refresh.setTaskCompletedWithSnapshot(false)
                }
            } else if let connectivity = task as? WKWatchConnectivityRefreshBackgroundTask {
                // The iPhone sent today's page for the complications: kept open until it's
                // written (`WatchPhoneLink`).
                Task { @MainActor in WatchPhoneLink.handle(connectivity) }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
