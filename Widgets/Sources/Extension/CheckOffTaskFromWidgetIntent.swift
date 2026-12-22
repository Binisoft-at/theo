import AppIntents
import Foundation

/// The round button in front of a task in the Home Screen and desktop widgets: checks it off.
///
/// The app has its own `CheckOffTaskFromWidgetIntent` (App/Sources/Application/WidgetCheckOff.swift)
/// with the same name and parameter. On iPhone and iPad it's a `LiveActivityIntent`, so the
/// system runs the app's version inside Theo (starting it in the background if needed), which
/// checks the task off in the store right away. This version runs where that isn't possible
/// (the Mac's widgets, which run their buttons in the widget extension): the extension never
/// opens the task store, so it notes the task in the App Group (`WidgetCheckOffs`), shows the
/// widget without it at once and tells a running Theo, which checks it off.
struct CheckOffTaskFromWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Off Task"
    static let openAppWhenRun: Bool = false
    /// Only for the widgets' buttons; Shortcuts and Siri have "Complete Task".
    static let isDiscoverable: Bool = false

    @Parameter(title: "Task ID")
    var taskID: String

    init() {}

    init(taskID: String) {
        self.taskID = taskID
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: taskID) else { return .result() }
        WidgetCheckOffs.add(id)
        // The widget reloads as soon as this returns: without the task, until Theo has written
        // the real snapshot.
        if let snapshot = WidgetSnapshot.load(), let updated = snapshot.checkingOff(id) {
            try? updated.write()
        }
        // The "List" widget's file likewise.
        if let lists = WidgetLists.load(), let updated = lists.checkingOff(id) {
            try? updated.write()
        }
        WidgetCheckOffs.notifyApp()
        return .result()
    }
}

#if os(iOS)
extension CheckOffTaskFromWidgetIntent: LiveActivityIntent {}
#endif
