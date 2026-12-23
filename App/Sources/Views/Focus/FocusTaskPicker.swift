import SwiftUI
import SwiftData
import TheoCore

/// Today's top tasks, ranked the way Today ranks them (and the menu bar lists them), for the
/// focus timer opened without a task: the focused time is booked on the one picked.
enum FocusSuggestions {
    /// How many are offered.
    static let limit = 5

    /// The first open top-level lines on Today, best first.
    @MainActor
    static func topTasks(_ openTasks: [TaskItem], groups: [TaskGroup], app: AppModel) -> [TaskItem] {
        let today = openTasks.activeOnly(groups).filter { !$0.isDone && PageBuilder.isOnToday($0, dayStart: app.dayStart) }
        guard !today.isEmpty else { return [] }
        var options = PageBuilder.Options()
        options.rankDay = app.dayStart
        // Nested by the real parents, so a subtask planned without its parent stands on its own:
        // with no `fullSections`, the ranking reads the whole groups of today's tasks once (not
        // every task ever made on each redraw).
        var result: [TaskItem] = []
        for row in PageBuilder.rankedRows(today, options: options) {
            guard case .task(let task, let depth, _) = row, depth == 0, !task.isDone else { continue }
            result.append(task)
            if result.count == limit { break }
        }
        return result
    }

    /// A timer running on nothing in particular books its time on `task` from now on, the
    /// stretch already counted since the last start or Resume included (it's booked when the
    /// stretch ends).
    @MainActor
    static func book(on task: TaskItem, app: AppModel) {
        guard var session = app.focus else { return }
        session.taskID = task.uuid
        session.title = task.trimmedTitle.isEmpty ? "New Task" : task.trimmedTitle
        app.focus = session
        app.saveFocus()
    }

    static func title(_ task: TaskItem) -> String {
        task.trimmedTitle.isEmpty ? "New Task" : task.trimmedTitle
    }
}

/// The idle timer's picks: today's top tasks, a click starts the timer on one.
struct FocusTaskPicker: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false }, sort: \TaskItem.sortOrder)
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        let picks = FocusSuggestions.topTasks(openTasks, groups: groups, app: app)
        if !picks.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Focus on one of today's tasks")
                    .theoFont(.subheadline, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
                VStack(spacing: 0) {
                    ForEach(Array(picks.enumerated()), id: \.element.uuid) { index, task in
                        if index > 0 {
                            Divider()
                                .padding(.leading, 44)
                        }
                        pickRow(task)
                    }
                }
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.secondary.opacity(0.08))
                }
            }
            .frame(maxWidth: 400)
        }
    }

    /// The task's marks and title, its Power Hours on the right; a click starts the timer on it.
    private func pickRow(_ task: TaskItem) -> some View {
        Button {
            Motion.animate(Motion.layout) { app.startFocus(on: task) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "scope")
                    .foregroundStyle(.tint)
                    .frame(width: 22)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if task.priority != .normal {
                        Text(task.priority.marks)
                            .fontWeight(.heavy)
                            .foregroundStyle(task.priority.color)
                            .accessibilityLabel(task.priority.title + " priority")
                    }
                    Text(FocusSuggestions.title(task))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                if task.estimate > 0 {
                    Text(PowerHours.format(task.estimate))
                        .monospacedDigit()
                        .theoFont(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(PowerHours.spoken(PowerHours.format(task.estimate)))
                }
            }
            .theoFont(.body)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Starts the timer on this task")
    }
}

/// A timer running on nothing in particular: today's top tasks in a menu, to book its time on one.
struct FocusTaskMenu: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false }, sort: \TaskItem.sortOrder)
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        let picks = FocusSuggestions.topTasks(openTasks, groups: groups, app: app)
        if !picks.isEmpty {
            Menu {
                Section("Book this time on") {
                    ForEach(picks, id: \.uuid) { task in
                        Button {
                            Motion.animate(Motion.layout) { FocusSuggestions.book(on: task, app: app) }
                        } label: {
                            Text(task.priority == .normal ? FocusSuggestions.title(task) : task.priority.marks + " " + FocusSuggestions.title(task))
                                .accessibilityLabel(Self.spokenTitle(task))
                        }
                    }
                }
            } label: {
                Label("Choose Task", systemImage: "scope")
            }
            .menuStyle(.button)
            .buttonStyle(.glass)
            .fixedSize()
            .help("Book the focused time on one of today's tasks")
        }
    }

    /// The title for VoiceOver, its marks said as words (VoiceOver skips "!!!").
    private static func spokenTitle(_ task: TaskItem) -> String {
        let title = FocusSuggestions.title(task)
        guard task.priority != .normal else { return title }
        return title + ", " + task.priority.title.lowercased() + " priority"
    }
}
