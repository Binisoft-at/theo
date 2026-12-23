import AppIntents
import Foundation

/// The widgets' check-off button, as it runs inside Theo. The widget extension has its own
/// `CheckOffTaskFromWidgetIntent` with the same name and parameter (Widgets/Sources/Extension):
/// the system finds this one by that name. On iPhone and iPad it's a `LiveActivityIntent`, so
/// the system runs it here, in the app's process (starting Theo in the background if needed),
/// and the task is checked off in the one store right away, then reaches iCloud. The widget
/// views use the type in both places (the app draws them for its widget gallery).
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

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: taskID) else { return .result() }
        guard let app = AppModel.shared, !app.isSandbox, !Persistence.isDemo, Persistence.storeKind != .memory else {
            // No real store open: noted like in the widget, checked off once Theo can.
            if !Persistence.isDemo { WidgetCheckOffs.add(id) }
            return .result()
        }
        let store = app.store
        if let task = store.task(id: id), task.deletedAt == nil, !task.isDone {
            // An ongoing task stays in the widget (logged, not finished): a second tap right
            // after the first isn't another log.
            let justLogged = task.isOngoing
                && (task.lastDoneAt.map { Date().timeIntervalSince($0) < WidgetCheckOffs.repeatTapWindow } ?? false)
            if !justLogged {
                store.setDone([task], true)
                app.reminders?.cancelSnooze(taskID: id)
            }
        }
        // The widget reloads as soon as this returns: the snapshot is written now, not after
        // the usual pause.
        NotificationCenter.default.post(name: WidgetSnapshotWriter.refreshRequest, object: nil)
        #if os(iOS)
        // Theo may have been started in the background just for this: keep it running a little,
        // so the change reaches iCloud and the reminders are rebuilt.
        IntentBackgroundHold.begin()
        #endif
        return .result()
    }
}

#if os(iOS)
extension CheckOffTaskFromWidgetIntent: LiveActivityIntent {}
#endif
