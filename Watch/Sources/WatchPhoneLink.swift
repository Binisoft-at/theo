import Foundation
import CoreData
import SwiftData
import WatchConnectivity
import WatchKit
import TheoCore

/// The watch's end of the iPhone's push (`PhoneWatchLink` on the iPhone): a snapshot of today's
/// page sent the moment the iPhone wrote it. watchOS wakes Theo for it while one of its
/// complications is on the face (without one, as in the Smart Stack, it comes as the
/// application context, whenever watchOS hands that over); it's written where the complications
/// read it and they reload at once, so a change made on the iPhone shows on the wrist within
/// seconds. iCloud brings the same change into the watch's own copy of the tasks a little later,
/// and the watch's own snapshot follows from there.
///
/// Taken only while it knows more than the watch's own copy (`PhoneSnapshot`): something just
/// changed on the wrist wins until the iPhone has it, and the watch never replaces the iPhone's
/// snapshot with an older picture of its own (`WidgetSnapshotWriter.shouldYield`). Only for the
/// real iCloud store, never the demo data or a store kept in memory, and the watch never sends
/// anything back.
@MainActor
enum WatchPhoneLink {
    private static var delegate: WatchPhoneSessionDelegate?
    private static var observers: [NSObjectProtocol] = []
    private static var contentObservation: NSKeyValueObservation?
    /// watchOS's background tasks for the iPhone's transfers, finished once everything that
    /// came has been written.
    private static var backgroundTasks: [WKWatchConnectivityRefreshBackgroundTask] = []
    /// Finishes them anyway after a while, whatever happens.
    private static var deadline: Task<Void, Never>?

    /// When something was last saved on the watch, and when that reached iCloud.
    private static let lastSaveKey = "watchLink.lastSave"
    private static let uploadedKey = "watchLink.lastSaveUploaded"
    /// When the iPhone made the last snapshot the face took (an older one arriving late is left
    /// alone).
    private static let takenKey = "watchLink.taken"
    /// The iPhone's snapshot the face shows now (when it was made, when its day ends), until
    /// the watch writes its own again.
    private static let shownKey = "watchLink.shown"
    private static let shownDayEndKey = "watchLink.shownDayEnd"

    /// Opens the connection to the iPhone and starts following this watch's saves and uploads.
    /// Only for the real iCloud store (`TheoWatchApp`).
    static func start(container: ModelContainer) {
        guard delegate == nil, WCSession.isSupported() else { return }
        let center = NotificationCenter.default
        // Something changed on the wrist (not an empty save).
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let saved = note.object as? ModelContext, saved.container === container,
                      WatchPhoneLink.changedSomething(note) else { return }
                WatchPhoneLink.noteSave()
            }
        })
        // Uploads to iCloud: one that began after the last save took it up.
        observers.append(center.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                            object: nil, queue: .main) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .export, event.succeeded, let end = event.endDate else { return }
            let started = event.startDate
            MainActor.assumeIsolated { WatchPhoneLink.uploaded(started: started, end: end) }
        })
        // Signed out or into another account: what the iPhone sent belonged to the old one.
        observers.append(center.addObserver(forName: StoreReset.notification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WatchPhoneLink.forgetPhoneSnapshot() }
        })
        WidgetSnapshotWriter.shouldYield = { built in WatchPhoneLink.keepsPhoneSnapshot(instead: built) }
        WidgetSnapshotWriter.didWrite = { _ in WatchPhoneLink.ownSnapshotWritten() }

        let sessionDelegate = WatchPhoneSessionDelegate()
        delegate = sessionDelegate
        let session = WCSession.default
        session.delegate = sessionDelegate
        // Everything waiting has arrived: watchOS's background task can finish.
        // Called on the session's own queue: hands over to the main actor.
        contentObservation = session.observe(\.hasContentPending) { @Sendable (_, _) in
            Task { @MainActor in WatchPhoneLink.finishBackgroundTasksIfDone() }
        }
        session.activate()
        // A change from the last visit may still be waiting for iCloud (Today's sync line).
        WatchSyncState.shared.hasUnsentChanges = watchState.hasUnsentChanges
    }

    // MARK: The iPhone's snapshot

    /// A snapshot from the iPhone (`phoneImport`: when iCloud had last delivered to the iPhone
    /// as it made it). Written for the complications if it knows more than the watch's own copy.
    fileprivate static func received(_ snapshot: WidgetSnapshot, phoneImport: Date?) {
        guard let writer = WatchBackground.writer else { return }
        let defaults = UserDefaults.standard
        let made = snapshot.generatedAt
        guard PhoneSnapshot.accepts(made: made, dayEnd: snapshot.today.dayEnd, phoneImport: phoneImport,
                                    watch: watchState, lastTaken: defaults.object(forKey: takenKey) as? Date,
                                    now: Date()) else { return }
        defaults.set(made, forKey: takenKey)
        var forFace = snapshot
        // The watch has no "This Week" widget; without it, the watch's own snapshot reads the
        // same once it has caught up, and isn't written again.
        forFace.week = nil
        forFace.usualPowerHours = nil
        // Nor does it show Theo's figure (`WidgetSnapshot.currentBuddy` is nil there).
        forFace.buddy = nil
        // Written now, or the face already shows the same from an earlier one the iPhone sent.
        let showsPhoneSnapshot = defaults.object(forKey: shownKey) != nil
        if writer.writeReceived(forFace) || showsPhoneSnapshot {
            defaults.set(made, forKey: shownKey)
            defaults.set(snapshot.today.dayEnd, forKey: shownDayEndKey)
        }
        // iCloud brings the change into the watch's own copy too; its snapshot follows then.
        Task { @MainActor in await WatchBackground.catchUp() }
    }

    /// The writer is about to replace the face's snapshot with one built from the watch's own
    /// copy: not while the iPhone's still knows more.
    private static func keepsPhoneSnapshot(instead built: WidgetSnapshot) -> Bool {
        let defaults = UserDefaults.standard
        guard let made = defaults.object(forKey: shownKey) as? Date,
              let dayEnd = defaults.object(forKey: shownDayEndKey) as? Date else { return false }
        return PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: watchState, now: Date())
    }

    /// The face shows the watch's own snapshot again.
    private static func ownSnapshotWritten() {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: shownKey) != nil else { return }
        defaults.removeObject(forKey: shownKey)
        defaults.removeObject(forKey: shownDayEndKey)
    }

    /// Another iCloud account: nothing the iPhone sent before counts any more (`WatchSyncState`
    /// calls this as it notices the switch, before the widgets are cleared).
    static func forgetPhoneSnapshot() {
        let defaults = UserDefaults.standard
        for key in [takenKey, shownKey, shownDayEndKey, lastSaveKey, uploadedKey] where defaults.object(forKey: key) != nil {
            defaults.removeObject(forKey: key)
        }
        WatchSyncState.shared.hasUnsentChanges = false
    }

    /// What the watch knows about its own copy of the tasks.
    private static var watchState: PhoneSnapshot.WatchState {
        let defaults = UserDefaults.standard
        return PhoneSnapshot.WatchState(
            lastImport: WatchBackground.lastSync,
            lastSave: defaults.object(forKey: lastSaveKey) as? Date,
            lastSaveUploaded: defaults.object(forKey: uploadedKey) as? Date,
            lastImportStarted: WatchBackground.lastSyncStarted
        )
    }

    // MARK: Saves and uploads on the watch

    private static func noteSave() {
        let defaults = UserDefaults.standard
        defaults.set(Date(), forKey: lastSaveKey)
        if defaults.object(forKey: uploadedKey) != nil {
            defaults.removeObject(forKey: uploadedKey)
        }
        if !WatchSyncState.shared.hasUnsentChanges { WatchSyncState.shared.hasUnsentChanges = true }
    }

    /// An upload to iCloud went through; one that began after the last save took it up.
    private static func uploaded(started: Date, end: Date) {
        let defaults = UserDefaults.standard
        guard let saved = defaults.object(forKey: lastSaveKey) as? Date, started >= saved,
              defaults.object(forKey: uploadedKey) == nil else { return }
        defaults.set(end, forKey: uploadedKey)
        WatchSyncState.shared.hasUnsentChanges = false
        // A wake for the iPhone's transfer waited for this upload too.
        finishBackgroundTasksIfDone()
    }

    /// A save that inserted, changed or deleted something (as `StoreSettled` counts them); one
    /// that doesn't say counts as a change.
    private static func changedSomething(_ note: Notification) -> Bool {
        let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
        let lists = keys.compactMap { note.userInfo?[$0.rawValue] as? [PersistentIdentifier] }
        guard !lists.isEmpty else { return true }
        return lists.contains { !$0.isEmpty }
    }

    // MARK: watchOS's background tasks

    /// watchOS woke Theo for a transfer from the iPhone: the task stays open until everything
    /// waiting has arrived and been written (at most 10 seconds).
    static func handle(_ task: WKWatchConnectivityRefreshBackgroundTask) {
        guard delegate != nil else {
            // The demo data or a store in memory: nothing is taken.
            task.setTaskCompletedWithSnapshot(false)
            return
        }
        backgroundTasks.append(task)
        if deadline == nil {
            deadline = Task { @MainActor in
                try? await Task.sleep(for: .seconds(10))
                // Finished in time (`finishBackgroundTasks` cancels this): a task that came
                // since has a deadline of its own.
                guard !Task.isCancelled else { return }
                WatchPhoneLink.deadline = nil
                WatchPhoneLink.finishBackgroundTasks()
            }
        }
        finishBackgroundTasksIfDone()
    }

    /// Finishes the background tasks once the session is up, nothing more is on its way, what
    /// came has been written and nothing saved on the watch is still waiting for iCloud: the
    /// iPhone's wake comes when it is in range again, the best moment for a check-off made away
    /// from it to go up (the 10-second deadline ends the wake all the same).
    fileprivate static func finishBackgroundTasksIfDone() {
        guard !backgroundTasks.isEmpty, let delegate else { return }
        let session = WCSession.default
        guard session.activationState == .activated, !session.hasContentPending, !delegate.isReceiving,
              !WatchSyncState.shared.hasUnsentChanges else { return }
        finishBackgroundTasks()
    }

    private static func finishBackgroundTasks() {
        deadline?.cancel()
        deadline = nil
        let tasks = backgroundTasks
        backgroundTasks = []
        for task in tasks {
            task.setTaskCompletedWithSnapshot(false)
        }
    }
}

/// The session's messages arrive on a queue of its own. Each snapshot is read there and handed
/// to the main actor; the count of those still on their way keeps watchOS's background task open
/// until they're written.
private final class WatchPhoneSessionDelegate: NSObject, WCSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var receiving = 0

    /// A snapshot that arrived is still being written.
    var isReceiving: Bool {
        lock.lock()
        defer { lock.unlock() }
        return receiving > 0
    }

    private func changeReceiving(by delta: Int) {
        lock.lock()
        receiving = max(0, receiving + delta)
        lock.unlock()
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in WatchPhoneLink.finishBackgroundTasksIfDone() }
    }

    /// The iPhone's snapshot (`transferCurrentComplicationUserInfo` arrives here).
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        receive(userInfo)
    }

    /// The same snapshot as the application context: what the iPhone sends while no Theo
    /// complication is on the face (Theo only in the Smart Stack) or once the day's transfers
    /// are used up. One that arrives late is left alone (`PhoneSnapshot.accepts`).
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        receive(applicationContext)
    }

    private func receive(_ userInfo: [String: Any]) {
        guard let data = userInfo[WatchFacePush.snapshotKey] as? Data,
              let snapshot = WidgetSnapshot.decode(data) else { return }
        let phoneImport = userInfo[WatchFacePush.phoneImportKey] as? Date
        // Counted before this returns: the session may say nothing is pending right after.
        changeReceiving(by: 1)
        Task { @MainActor in
            WatchPhoneLink.received(snapshot, phoneImport: phoneImport)
            self.changeReceiving(by: -1)
            WatchPhoneLink.finishBackgroundTasksIfDone()
        }
    }
}
