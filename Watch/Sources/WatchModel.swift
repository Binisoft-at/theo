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

    /// The task just added (on Today or a group page), with what was understood
    /// ("Added: Work · due Fri · on today"): a row with Off Plan and Undo for a few seconds.
    var lastAdded: TaskItem?
    var lastAddedText = ""
    /// Checked off a moment ago: Today offers to take it back for a few seconds.
    var lastChecked: TaskItem?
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

    /// `-TheoScreen lists|upcoming|priority|tomorrow|detail|focus` opens a page directly
    /// (screenshots).
    private func applyLaunchArguments() {
        switch UserDefaults.standard.string(forKey: "TheoScreen") {
        case "lists": path = [.lists]
        case "upcoming": path = [.lists, .upcoming]
        case "priority": path = [.lists, .priority]
        case "tomorrow": path = [.lists, .tomorrow]
        case "detail": opensFirstTask = true
        case "focus": opensFocus = true
        default: break
        }
    }
}
