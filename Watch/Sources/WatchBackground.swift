import Foundation
import CoreData
import SwiftData
import Observation
import WatchKit
import TheoCore

/// Keeps the watch current while Theo isn't open on it: iCloud's silent pushes (a change on the
/// iPhone or Mac) and a refresh about every half hour wake it, let the store bring in the
/// changes and rebuild the complications. Also remembers when iCloud last delivered, for the
/// "Synced 18:32" line on Today.
@MainActor
enum WatchBackground {
    /// The complications' writer (nil for the demo and a store that couldn't be opened).
    static var writer: WidgetSnapshotWriter?
    static let lastSyncKey = "watch.lastSync"
    private static var observer: NSObjectProtocol?

    static func start(writer: WidgetSnapshotWriter?) {
        self.writer = writer
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                                          object: nil, queue: .main) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import else { return }
            // Read here, so only plain values cross into the main actor.
            let end = event.endDate
            let succeeded = event.succeeded
            MainActor.assumeIsolated {
                WatchSyncState.shared.importChanged(running: end == nil)
                guard let end, succeeded else { return }
                UserDefaults.standard.set(end, forKey: lastSyncKey)
                WatchSyncState.shared.lastSync = end
            }
        }
    }

    /// When iCloud last brought this watch up to date.
    static var lastSync: Date? { UserDefaults.standard.object(forKey: lastSyncKey) as? Date }

    /// The next background refresh, in about half an hour (watchOS decides exactly when).
    static func scheduleNext() {
        WKApplication.shared().scheduleBackgroundRefresh(withPreferredDate: Date().addingTimeInterval(30 * 60), userInfo: nil) { _ in }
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
/// changes, and whether it is bringing some right now. Observed, so the line follows along
/// while Today is on screen.
@MainActor
@Observable
final class WatchSyncState {
    static let shared = WatchSyncState()

    /// An iCloud import is running.
    var importing = false
    /// When iCloud last brought this watch up to date.
    var lastSync: Date? = UserDefaults.standard.object(forKey: WatchBackground.lastSyncKey) as? Date
    /// When the running import began.
    @ObservationIgnored private var importStarted: Date?

    private init() {}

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
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { note in
            MainActor.assumeIsolated {
                guard let saved = note.object as? ModelContext, saved.container === container else { return }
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
                    await WatchBackground.catchUp()
                    refresh.setTaskCompletedWithSnapshot(false)
                }
            } else {
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}
