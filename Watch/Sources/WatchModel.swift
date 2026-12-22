import Foundation
import Observation
import SwiftUI
import TheoCore

/// Screens the watch app can push.
enum WatchRoute: Hashable {
    case lists
    case upcoming
    case priority
    /// Tomorrow's plan, ranked like Today (the evening check).
    case tomorrow
    /// The focus timer (`WatchModel.focus`).
    case focus
    /// A group page; `nil` is Quick Entry.
    case group(UUID?)
    case task(TaskItem)
}

@MainActor
@Observable
final class WatchModel {
    /// Start of the current logical day, refreshed whenever the app becomes active.
    var dayStart: Date
    var path: [WatchRoute] = []
    /// `-TheoScreen detail`: Today opens its first task once it has loaded (screenshots).
    var opensFirstTask = false
    /// `-TheoScreen group` or `project`: Lists opens the first group, or the first project, once
    /// it has loaded (screenshots).
    var opensFirstGroup: GroupPick?
    /// `-TheoAlwaysOn` with the demo data: every page as in Always On (screenshots).
    static let forcesAlwaysOn = Persistence.isDemo && ProcessInfo.processInfo.arguments.contains("-TheoAlwaysOn")

    /// Which group the screenshots open.
    enum GroupPick {
        case first
        case project
    }

    /// The task just added (on Today or a group page), with what was understood
    /// ("Added: Work · due Fri · on today"): a row with Off Plan and Undo for a few seconds.
    var lastAdded: TaskItem?
    var lastAddedText = ""
    /// Checked off a moment ago: the page offers to take it back for a few seconds
    /// (`WatchUndoRow`).
    var lastChecked: TaskItem?
    /// Deleted with a swipe a moment ago: the page offers to bring it back for a few seconds.
    var lastDeleted: [TaskItem] = []
    /// The focus timer running on this watch (kept across launches; see `WatchFocus.swift`).
    var focus: WatchFocusSession? = WatchFocusSession.load()
    /// `-TheoScreen focus`: Today starts a timer on its first task once it has loaded (screenshots).
    var opensFocus = false

    init() {
        dayStart = DayBoundary.current.start(of: Date())
        applyLaunchArguments()
    }

    func refreshDay() {
        let start = DayBoundary.current.start(of: Date())
        if start != dayStart { dayStart = start }
    }

    func show(_ route: WatchRoute) {
        path.append(route)
    }

    /// Shows what was understood for a task just added, for 8 seconds (or until the next one).
    func noteAdded(_ task: TaskItem, summary: String) {
        lastAddedText = summary
        lastAdded = task
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, self.lastAdded === task else { return }
            Motion.animate { self.lastAdded = nil }
        }
    }

    /// Offers Undo for a task just checked off, for 5 seconds. Not for an ongoing task: it
    /// logged a finished copy and stays open, so there's nothing to bring back.
    func noteChecked(_ task: TaskItem) {
        guard !task.isOngoing else { return }
        lastChecked = task
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.lastChecked === task else { return }
            Motion.animate { self.lastChecked = nil }
        }
    }

    /// Offers Undo for tasks just deleted with a swipe, for 5 seconds (or until the next).
    func noteDeleted(_ tasks: [TaskItem]) {
        guard !tasks.isEmpty else { return }
        lastDeleted = tasks
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.lastDeleted.elementsEqual(tasks, by: { $0 === $1 }) else { return }
            Motion.animate { self.lastDeleted = [] }
        }
    }

    /// The task checked off a moment ago, while it's still done and here (not taken back on
    /// another device or synced away meanwhile).
    var undoableChecked: TaskItem? {
        lastChecked.flatMap { $0.modelContext != nil && $0.deletedAt == nil && $0.isDone ? $0 : nil }
    }

    /// The tasks deleted a moment ago, while they're all still deleted and here.
    var undoableDeleted: [TaskItem] {
        lastDeleted.allSatisfy { $0.modelContext != nil && $0.deletedAt != nil } ? lastDeleted : []
    }

    /// Something to take back: a page shows `WatchUndoRow` first.
    var offersUndo: Bool {
        undoableChecked != nil || !undoableDeleted.isEmpty
    }

    /// `-TheoScreen lists|upcoming|priority|tomorrow|group|project|detail|focus` opens a page
    /// directly (screenshots).
    private func applyLaunchArguments() {
        // Theo, the task buddy: -TheoBuddyQuiet sets Quiet for the run, every other demo run
        // starts from the standard again. (-TheoDayDone is made with the demo data.)
        if Persistence.isDemo {
            let quiet = ProcessInfo.processInfo.arguments.contains("-TheoBuddyQuiet")
            UserDefaults.standard.set((quiet ? BuddyPresence.quiet : .standard).rawValue, forKey: Prefs.buddyPresence)
        }
        switch UserDefaults.standard.string(forKey: "TheoScreen") {
        case "lists": path = [.lists]
        case "upcoming": path = [.lists, .upcoming]
        case "priority": path = [.lists, .priority]
        case "tomorrow": path = [.lists, .tomorrow]
        case "group":
            path = [.lists]
            opensFirstGroup = .first
        case "project":
            path = [.lists]
            opensFirstGroup = .project
        case "detail": opensFirstTask = true
        case "focus": opensFocus = true
        default: break
        }
    }
}
