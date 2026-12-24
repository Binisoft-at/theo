import Foundation
import Observation
import SwiftData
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
    /// The app's one model, for Siri and the Action button (`WatchStartFocusIntent`): set as
    /// Theo launches (`TheoWatchApp`).
    static var current: WatchModel?

    /// Which group the screenshots open.
    enum GroupPick {
        case first
        case project
    }

    /// The task just added (on Today or a group page), with what was understood
    /// ("Added: Work · due Fri · on today"): a row with Off Plan and Undo for a few seconds.
    var lastAdded: TaskItem?
    var lastAddedText = ""
    /// Checked off a moment ago, with what the check-off did: the page offers to take it back
    /// for a few seconds (`WatchUndoRow`).
    var lastChecked: CheckOffRecord?
    /// Moved to another day's plan a moment ago (Tomorrow, Today, Bring Over): the page offers
    /// to put it back for a few seconds.
    var lastPlanned: PlanRecord?
    /// Tap check-offs still in their short beat (`WatchTaskRow`), by task, with when they were
    /// tapped: saved at once when Theo leaves the screen first (`commitPendingChecks`).
    @ObservationIgnored private var pendingChecks: [UUID: (task: TaskItem, at: Date)] = [:]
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

    /// Offers Undo for a task just checked off, for 5 seconds (or until the next check-off or
    /// move). An ongoing task too: its row may leave Today, and Undo takes the log back.
    func noteChecked(_ record: CheckOffRecord) {
        lastChecked = record
        lastPlanned = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.lastChecked?.id == record.id else { return }
            Motion.animate { self.lastChecked = nil }
        }
    }

    /// Offers Undo for tasks just moved to another day's plan, for 5 seconds (or until the next
    /// move or check-off).
    func notePlanned(_ record: PlanRecord) {
        guard !record.tasks.isEmpty else { return }
        lastPlanned = record
        lastChecked = nil
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self, self.lastPlanned?.id == record.id else { return }
            Motion.animate { self.lastPlanned = nil }
        }
    }

    /// A tap check-off begins its short beat (tapped at `at`).
    func beginPendingCheck(_ task: TaskItem, at: Date) {
        pendingChecks[task.uuid] = (task: task, at: at)
    }

    /// The beat is over: when it was tapped, or nil when it was saved already (Theo left the
    /// screen meanwhile) and there's nothing left to do.
    func endPendingCheck(_ task: TaskItem) -> Date? {
        pendingChecks.removeValue(forKey: task.uuid)?.at
    }

    /// Theo leaves the screen: the check-offs still in their beat are saved now, at the time
    /// they were tapped, and go to iCloud before watchOS suspends Theo (otherwise they would
    /// wait for the next launch, and be stamped with that later time).
    func commitPendingChecks(in context: ModelContext) {
        guard !pendingChecks.isEmpty else { return }
        let pending = Array(pendingChecks.values)
        pendingChecks = [:]
        let store = TaskStore(context: context)
        var saved = false
        for item in pending where item.task.modelContext != nil && item.task.deletedAt == nil && !item.task.isDone {
            noteChecked(store.checkOff(item.task, at: item.at))
            saved = true
        }
        if saved { WatchUploadHold.holdAfterSave() }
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

    /// The check-off a moment ago, while it still stands and the task is here (not taken back
    /// on another device or synced away meanwhile): the task is done, or for an ongoing task,
    /// its new log is still there.
    var undoableChecked: CheckOffRecord? {
        guard let record = lastChecked, record.task.modelContext != nil, record.task.deletedAt == nil else { return nil }
        if record.ongoing {
            let logStands = record.newLogs.contains(where: { $0.modelContext != nil && $0.deletedAt == nil && $0.isDone })
            return logStands ? record : nil
        }
        return record.task.isDone ? record : nil
    }

    /// The move a moment ago, while its first task is still here, open and on that day's plan.
    var undoablePlanned: PlanRecord? {
        guard let record = lastPlanned, let first = record.tasks.first, first.modelContext != nil,
              first.deletedAt == nil, !first.isDone, first.plannedDay == record.day else { return nil }
        return record
    }

    /// The tasks deleted a moment ago, while they're all still deleted and here.
    var undoableDeleted: [TaskItem] {
        lastDeleted.allSatisfy { $0.modelContext != nil && $0.deletedAt != nil } ? lastDeleted : []
    }

    /// Something to take back: a page shows `WatchUndoRow` first.
    var offersUndo: Bool {
        undoableChecked != nil || !undoableDeleted.isEmpty || undoablePlanned != nil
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
