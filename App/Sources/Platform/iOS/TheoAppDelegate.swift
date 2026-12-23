#if os(iOS)
import UIKit

/// Handles the Home Screen quick action ("Quick Entry"), and registers for the silent pushes
/// CloudKit sends when something changed on another device, so changes arrive right away.
final class TheoAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        application.registerForRemoteNotifications()
        return true
    }

    /// iCloud's silent push: something changed on another device. Core Data brings the change
    /// in by itself; this gives it a moment and then rewrites the widgets, as the watch does.
    /// (If iOS hands Core Data's pushes only to Core Data, nothing is lost: the import's own
    /// watcher in `WidgetBridge` writes them too.)
    func application(
        _ application: UIApplication,
        didReceiveRemoteNotification userInfo: [AnyHashable: Any],
        fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
    ) {
        Task { @MainActor in
            await WidgetBridge.catchUp()
            completionHandler(.newData)
        }
    }

    func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        if let item = options.shortcutItem, item.type.hasSuffix("quickentry") {
            QuickActions.pendingQuickEntry = true
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = TheoSceneDelegate.self
        return configuration
    }
}

final class TheoSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        if shortcutItem.type.hasSuffix("quickentry") {
            if let app = AppModel.shared {
                // For today, not a day Today was stepped to earlier.
                app.stepToday(by: 0)
                app.requestQuickEntry()
            } else {
                QuickActions.pendingQuickEntry = true
            }
        }
        completionHandler(true)
    }
}
#endif
