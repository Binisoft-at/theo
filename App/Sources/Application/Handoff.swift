import AppIntents
import SwiftUI
import TheoCore

/// Handoff between iPhone, iPad and Mac (same Apple Account, Bluetooth and Wi-Fi on, Handoff
/// allowed in the system settings): the task whose details are open, or else the page in front,
/// shows up on the other device (the Mac's Dock, the iPhone's App Switcher) and opens there in
/// the same place. Both are continued through `AppModel.openLink(_:)`, like a widget's link.
/// The activity types are listed under `NSUserActivityTypes` in Info.plist. The watch hands the
/// task whose details are open on it to the iPhone the same way (`WatchTaskHandoff`).
struct HandoffActivities: ViewModifier {
    @Environment(AppModel.self) private var app

    /// The task whose details are open: the details sheet on iPhone and iPad, the inspector with
    /// one task selected on the Mac.
    private var shownTask: TaskItem? {
        #if os(macOS)
        guard app.showInspector else { return nil }
        let selected = app.selectedTasks
        return selected.count == 1 ? selected.first : nil
        #else
        return app.detailTask
        #endif
    }

    func body(content: Content) -> some View {
        // Plain values, so the closures below don't hold on to a task that may be deleted.
        let task = shownTask.flatMap { $0.deletedAt == nil ? $0 : nil }
        let taskID = task?.uuid
        let taskTitle = task.map { $0.trimmedTitle.isEmpty ? "Task" : $0.trimmedTitle } ?? ""
        let page = app.selection
        let pagePath = page?.linkPath
        let pageTitle = page.map { title($0) } ?? "Theo"
        return content
            .userActivity(AppIdentifiers.taskActivity, isActive: taskID != nil) { activity in
                guard let taskID else { return }
                activity.title = taskTitle
                activity.userInfo = [HandoffKey.task: taskID.uuidString]
                activity.requiredUserInfoKeys = [HandoffKey.task]
                activity.isEligibleForHandoff = true
                // Spotlight has the open tasks already (`TaskSpotlight`).
                activity.isEligibleForSearch = false
                // Siri and Apple Intelligence know which task is on screen ("check this off"):
                // the identifier names the `TaskEntity` by its ID, the rest is left empty.
                activity.appEntityIdentifier = EntityIdentifier(for: TaskEntity(
                    id: taskID, title: taskTitle, groupPath: "", idLabel: "", tags: [],
                    due: nil, priority: 0, isPlannedToday: false
                ))
            }
            .userActivity(AppIdentifiers.pageActivity, isActive: taskID == nil && pagePath != nil) { activity in
                guard let pagePath else { return }
                activity.title = pageTitle
                activity.userInfo = [HandoffKey.page: pagePath]
                activity.requiredUserInfoKeys = [HandoffKey.page]
                activity.isEligibleForHandoff = true
                activity.isEligibleForSearch = false
                // A group's page: Siri knows which group is on screen ("add … to this list").
                if case .group(let id)? = page {
                    activity.appEntityIdentifier = EntityIdentifier(for: GroupEntity(id: id, name: pageTitle, path: pageTitle, symbol: "folder"))
                } else {
                    activity.appEntityIdentifier = nil
                }
            }
            .onContinueUserActivity(AppIdentifiers.taskActivity) { activity in
                guard let text = activity.userInfo?[HandoffKey.task] as? String,
                      let id = UUID(uuidString: text),
                      let url = TheoLink.task(id).url else { return }
                continueTask(id, url: url)
            }
            .onContinueUserActivity(AppIdentifiers.pageActivity) { activity in
                guard let path = activity.userInfo?[HandoffKey.page] as? String,
                      let url = TheoLink(path: path)?.url else { return }
                app.openLink(url)
            }
    }

    /// Opens the task handed over. One made on the other device a moment ago (on the watch,
    /// often) may still be on its way through iCloud: then it opens as soon as it has arrived
    /// (ten seconds at most). If it still isn't there, Theo stays where it is: by then the user
    /// may be doing something else, and a jump to Today would only get in the way.
    @MainActor
    private func continueTask(_ id: UUID, url: URL) {
        guard app.store.task(id: id) == nil else {
            app.openLink(url)
            return
        }
        let model = app
        Task { @MainActor in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(500))
                if model.store.task(id: id) != nil {
                    model.openLink(url)
                    return
                }
            }
        }
    }

    /// The name the other device shows for a page.
    private func title(_ item: SidebarItem) -> String {
        switch item {
        case .today: return "Today"
        case .plan: return "Plan"
        case .overview: return "Overview"
        case .mail: return "Mail"
        case .buddy: return "Buddy"
        case .allTasks: return "All Tasks"
        case .view(let id): return app.store.liveViews().first { $0.uuid == id }?.displayName ?? "Saved View"
        case .upcoming: return "Upcoming"
        case .priority: return "Priority"
        case .matrix: return "Matrix"
        case .quickEntry: return "Quick Entry"
        case .history: return "History"
        case .trash: return "Trash"
        case .group(let id): return app.store.group(id: id)?.displayName ?? "Group"
        case .tag(let tag): return "#" + tag
        }
    }
}

/// The keys in a Handoff activity's `userInfo`.
private enum HandoffKey {
    static let task = "task"
    static let page = "page"
}
