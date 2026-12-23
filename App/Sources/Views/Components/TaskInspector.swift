import SwiftUI
import SwiftData
import TheoCore

/// The column on the right of the Mac window: the selected task's details, editable in place,
/// with a slim row of its actions on top, so changing a task never needs a sheet. With several
/// selected, the quick actions for all of them; with none, the day at a glance.
struct TaskInspector: View {
    @Environment(AppModel.self) private var app
    /// Open tasks, plus the ones finished in the last day and a half: all the glance needs,
    /// without fetching every finished task and log ever made.
    @Query private var openTasks: [TaskItem]
    @Query private var recentlyDone: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil })
    private var groups: [TaskGroup]

    init() {
        // Whole hours, so the window redrawing doesn't hand the queries a new date each time.
        let hour = (Date().timeIntervalSinceReferenceDate / 3600).rounded(.down) * 3600
        let since = Date(timeIntervalSinceReferenceDate: hour - 36 * 3600)
        let past = Date.distantPast
        _openTasks = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
        _recentlyDone = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && task.isDone == true && (task.completedAt ?? past) >= since
        })
    }

    var body: some View {
        // Nothing selected (most of the time): no fetch at all.
        let selected = app.hasSelectedTasks ? app.selectedTasks : []
        Group {
            if selected.count == 1, let task = selected.first {
                VStack(spacing: 0) {
                    // Done, Subtask, Ongoing, Focus, Stand and Delete one click away; planning
                    // is in the form's own Plan section.
                    InspectorActionBar(task: task)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    Divider()
                    TaskDetailView(task: task, embedded: true)
                }
                .id(task.uuid)
            } else if selected.count > 1 {
                ScrollView {
                    TaskActionPanel(tasks: selected, fillsWidth: true)
                }
            } else {
                glance
            }
        }
    }

    /// Today's page is the one beside the column (not another day, and no search over it): its
    /// card already shows today's figures.
    private var pageIsToday: Bool {
        let onToday = app.selection == .today || app.selection == nil
        return onToday && app.todayOffset == 0 && app.detailPath.isEmpty
            && app.searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Nothing selected: today's numbers and what's coming. The day's title, two figures side
    /// by side (open and done, each with its Power Hours) whose numbers roll as the day goes,
    /// or, beside Today's page and its card (which already says the date), a quiet "At a
    /// Glance" and just tomorrow's plan in one line; what's overdue, then the deadlines ahead
    /// with their dates lined up on the right.
    private var glance: some View {
        let today = app.dayStart
        // During a system Focus, only its groups, as on Today, in the sidebar and the menu bar.
        let open = openTasks.activeOnly(groups).focusFiltered(groups, ids: app.focusFilterShown)
        // Every line by group, as Today has them, so the Power Hours are added up without a
        // fetch on each redraw.
        let full = Dictionary(grouping: openTasks + recentlyDone, by: \.groupID)
        // Overdue means the same here as on Today and in the widgets: every open task (in
        // groups that are on, and a Focus shows) whose deadline day has passed.
        let overdueCount = open.filter { task in task.dueLocal.map { DateText.dayDelta($0, today: today) < 0 } ?? false }.count
        // Today and later (what's overdue has its own line above), soonest first.
        let upcoming = open
            .filter { task in task.dueLocal.map { DateText.dayDelta($0, today: today) >= 0 } ?? false }
            .sorted { ($0.dueLocal ?? .distantFuture) < ($1.dueLocal ?? .distantFuture) }
            .prefix(8)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if pageIsToday {
                    Text("At a Glance")
                        .theoFont(.headline)
                } else {
                    Text(DateText.pageTitle(today))
                        .theoFont(.title3, weight: .bold)
                }
                if pageIsToday {
                    tomorrowLine(open, today: today, full: full)
                        .transition(.opacity)
                } else {
                    todayFigures(today: today, full: full)
                        .transition(.opacity)
                }
                if overdueCount > 0 {
                    // Calm, like the lines themselves: they're at the top of their pages anyway.
                    Label("\(overdueCount) overdue", systemImage: "clock.arrow.circlepath")
                        .theoFont(.subheadline, weight: .medium)
                        .foregroundStyle(Tint.overdue)
                        .transition(.opacity)
                }
                if !upcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Coming Up")
                            .theoFont(.headline)
                            .padding(.bottom, 4)
                        ForEach(Array(upcoming), id: \.uuid) { task in
                            GlanceLine(task: task, today: today) {
                                // Its page, with the row selected and its details here.
                                app.reveal(task)
                            }
                        }
                    }
                }
                Text("Select a task to see and change everything about it here. Right-click a task for quick actions.")
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(Motion.resolved(Motion.list), value: overdueCount > 0)
            .animation(Motion.resolved(Motion.list), value: pageIsToday)
        }
    }

    /// Open and done today, each with its Power Hours, side by side.
    private func todayFigures(today: Date, full: [UUID?: [TaskItem]]) -> some View {
        let planned = (openTasks + recentlyDone).activeOnly(groups).focusFiltered(groups, ids: app.focusFilterShown)
            .filter { PageBuilder.isOnToday($0, dayStart: today) }
        let stats = TaskStats(planned, today: today, fullSections: full)
        return HStack(spacing: 8) {
            GlanceFigure(title: "Open today", symbol: "sun.max.fill", tint: Tint.today, value: stats.open,
                         hours: stats.openHours, detail: "\(PowerHours.number(stats.openHours)) PH left")
            GlanceFigure(title: "Done", symbol: "checkmark", tint: Tint.done, value: stats.doneToday,
                         hours: stats.doneTodayHours, detail: PowerHours.format(stats.doneTodayHours))
        }
    }

    /// "Tomorrow: 3 planned · 1,5 PH", one calm line; a click opens Plan.
    private func tomorrowLine(_ open: [TaskItem], today: Date, full: [UUID?: [TaskItem]]) -> some View {
        let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: today)
        let planned = open.filter { $0.isPlanned(for: tomorrow) }
        let hours = PageBuilder.estimateTotals(planned, fullSections: full).open
        var words = planned.isEmpty ? "Tomorrow: nothing planned yet" : "Tomorrow: \(planned.count) planned"
        if hours > 0 { words += " · " + PowerHours.format(hours) }
        return Button {
            app.openPlan(on: tomorrow)
        } label: {
            Label {
                Text(words)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(Tint.tomorrow)
            }
            .theoFont(.subheadline, weight: .medium)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Plan (⌘2)")
    }
}

/// The selected task's actions in one slim row of small glass circles, each symbol in its
/// colour, its name and shortcut as a tooltip; Delete on its own at the far end. The same
/// actions as the right-click panel's round buttons, without their weight above the details.
private struct InspectorActionBar: View {
    let task: TaskItem
    @Environment(AppModel.self) private var app

    var body: some View {
        let done = task.isDone
        let ongoing = task.isOngoing
        // The container's spacing is below the row's, so the circles stay apart instead of
        // melting into one another.
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 8) {
                InspectorActionButton(title: done ? "Reopen" : "Done", shortcut: "⌘↩",
                                      symbol: done ? "arrow.uturn.backward" : "checkmark", color: Tint.done) {
                    Motion.animate(Motion.list) { app.markDone([task], !done) }
                }
                InspectorActionButton(title: "Add Subtask", shortcut: "⌥⌘N", symbol: "arrow.turn.down.right", color: .gray) {
                    Motion.animate(Motion.list) { app.addSubtask(to: task) }
                }
                InspectorActionButton(title: ongoing ? "Not Ongoing" : "Ongoing", shortcut: nil,
                                      symbol: ongoing ? "infinity.circle" : "infinity", color: Tint.ongoing) {
                    Motion.animate(Motion.list) { app.store.setOngoing([task], !ongoing) }
                }
                if !done {
                    InspectorActionButton(title: "Start Focus", shortcut: "⌥⌘F", symbol: "scope", color: .pink) {
                        app.startFocus(on: task)
                    }
                    InspectorActionButton(title: "Record Stand…", shortcut: "⌥⌘S", symbol: "flag.checkered", color: .orange) {
                        app.standTask = task
                    }
                }
                Spacer(minLength: 0)
                InspectorActionButton(title: "Delete", shortcut: "⌘⌫", symbol: "trash", color: Tint.delete) {
                    Motion.animate(Motion.list) { app.delete([task]) }
                }
            }
        }
    }
}

/// A small glass circle with the action's symbol in its colour. Clear glass, not the accent's
/// tint, so the symbols read and the row stays quieter than the task's title. The tooltip names
/// it and its shortcut; the symbol morphs when the action turns into its opposite (Done and
/// Reopen).
private struct InspectorActionButton: View {
    let title: String
    let shortcut: String?
    let symbol: String
    let color: Color
    let action: () -> Void

    private var tooltip: String {
        guard let shortcut else { return title }
        return title + " (" + shortcut + ")"
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .contentTransition(.symbolEffect(.replace))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .help(tooltip)
        .accessibilityLabel(title)
    }
}

/// One of the glance's figures: what it counts (its symbol in its colour), the number in large
/// rounded digits that roll when it changes, and its Power Hours underneath.
private struct GlanceFigure: View {
    let title: LocalizedStringKey
    let symbol: String
    let tint: Color
    let value: Int
    let hours: Double
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
            }
            .theoFont(.caption, weight: .semibold)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            Text("\(value)")
                .theoFont(.title2, weight: .bold, design: .rounded)
                .rollingNumber(value)
            Text(detail)
                .theoFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .rollingNumber(hours)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

/// A line under "Coming Up": the title, and its deadline lined up on the right (orange when
/// it's today or has passed). It takes a soft fill under the pointer; a click opens the task's
/// page with the line selected.
private struct GlanceLine: View {
    let task: TaskItem
    let today: Date
    let action: () -> Void

    @State private var isHovered = false

    private var dueColor: Color {
        guard let due = task.dueLocal else { return .secondary }
        let delta = DateText.dayDelta(due, today: today)
        if delta < 0 { return Tint.overdue }
        return delta == 0 ? Tint.today : Color.secondary
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(task.trimmedTitle)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let due = task.dueLocal {
                    // The date never shortens; the title gives way first. Today at a set time
                    // is just the time: the orange already says it's today.
                    let text = task.dueHasTime && DateText.dayDelta(due, today: today) == 0
                        ? due.formatted(date: .omitted, time: .shortened)
                        : DateText.due(due, hasTime: task.dueHasTime, today: today)
                    Text(text)
                        .monospacedDigit()
                        .foregroundStyle(dueColor)
                        .fixedSize()
                }
            }
            .theoFont(.subheadline)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(isHovered ? 0.1 : 0))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // A long title is cut to one line: resting the pointer on it shows all of it.
        .help(task.trimmedTitle)
        .onHover { inside in
            Motion.animate(Motion.hover) { isHovered = inside }
        }
        // The fill reaches a little past the column; the text stays in line with the title.
        .padding(.horizontal, -8)
    }
}
