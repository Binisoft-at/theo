import Foundation
import CoreData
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
                  event.type == .import, event.succeeded, let end = event.endDate else { return }
            UserDefaults.standard.set(end, forKey: lastSyncKey)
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
    static func catchUp() async {
        let before = lastSync
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(500))
            if lastSync != before {
                // Merged into the store a moment after the import ends.
                try? await Task.sleep(for: .milliseconds(500))
                break
            }
        }
        writer?.writeNow()
    }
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
