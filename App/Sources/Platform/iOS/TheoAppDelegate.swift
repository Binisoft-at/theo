#if os(iOS)
import TheoCore
import UIKit

/// Handles the Home Screen quick actions (Quick Entry, Focus Timer, Plan), and registers for the
/// silent pushes CloudKit sends when something changed on another device, so changes arrive
/// right away.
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
        if let item = options.shortcutItem, let url = QuickActions.link(for: item.type) {
            QuickActions.pendingLink = url
        }
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = TheoSceneDelegate.self
        return configuration
    }
}

extension QuickActions {
    /// The link a quick action opens (Info.plist's types end in ".focus" and ".plan"); nil for
    /// Quick Entry, which has its own way in.
    static func link(for type: String) -> URL? {
        if type.hasSuffix(".focus") { return TheoLink.focus.url }
        if type.hasSuffix(".plan") { return TheoLink.page(.plan).url }
        return nil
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
                // For today, not a day Today was stepped to earlier; a sheet left open closes
                // first.
                app.stepToday(by: 0)
                app.requestQuickEntryFromOutside()
            } else {
                QuickActions.pendingQuickEntry = true
            }
        }
        // Focus Timer and Plan: as their links open them (sheets on top are closed first).
        if let url = QuickActions.link(for: shortcutItem.type) {
            if let app = AppModel.shared {
                app.openLink(url)
            } else {
                QuickActions.pendingLink = url
            }
        }
        completionHandler(true)
    }
}
#endif
