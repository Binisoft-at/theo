import SwiftUI
import SwiftData
import TheoCore

/// Every other page: Tomorrow, Upcoming, Priority, Quick Entry and each group.
struct WatchListsView: View {
    @Environment(WatchModel.self) private var model
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && !$0.isDone })
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        // Switched off, or inside a group that is: dimmed, as in the iPhone's sidebar.
        let off = GroupTree.inactiveIDs(groups)
        // Worked out once per redraw: the open tasks outside switched-off groups, and how many
        // open tasks each group holds (one pass, not one per row).
        let active = openTasks.activeOnly(groups)
        let counts = Dictionary(grouping: openTasks, by: \.groupID).mapValues(\.count)
        let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart)
        List {
            Section {
                // Tomorrow's plan, ranked like Today: the evening check.
                link(.tomorrow, title: "Tomorrow", symbol: "moon.zzz", color: Tint.tomorrow,
                     count: active.filter { $0.isPlanned(for: tomorrow) }.count)
                // The same colours as these pages have in the iPhone's and Mac's sidebar. Upcoming
                // counts what's due by today, in orange, as on iPhone (switched-off groups don't count).
                link(.upcoming, title: "Upcoming", symbol: "calendar", color: .red,
                     count: Sections.dueByTodayCount(active, today: model.dayStart), countIsAlert: true)
                link(.priority, title: "Priority", symbol: "exclamationmark.3", color: .pink,
                     count: active.filter { $0.priority != .normal }.count)
            }
            Section("Groups") {
                link(.group(nil), title: String(localized: "Quick Entry"), symbol: "tray.and.arrow.down.fill", color: .teal,
                     count: counts[UUID?.none] ?? 0)
                // Page order, each subgroup indented right under its parent (as on iPhone).
                ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                    link(.group(item.group.uuid), title: item.group.displayName, symbol: item.group.symbol,
                         color: item.group.color.color, count: counts[item.group.uuid] ?? 0,
                         level: item.level)
                        .opacity(off.contains(item.group.uuid) ? 0.45 : 1)
                }
            }
        }
        .navigationTitle("Lists")
        .onAppear {
            // Screenshots: the first group's page (or the first project's).
            guard let pick = model.opensFirstGroup else { return }
            let ordered = GroupTree.ordered(groups)
            let item = pick == .project ? ordered.first(where: { $0.group.isProject }) : ordered.first
            guard let item else { return }
            model.opensFirstGroup = nil
            model.show(.group(item.group.uuid))
        }
    }

    /// `countIsAlert`: the count is something to act on (due by today), in orange.
    private func link(_ route: WatchRoute, title: String, symbol: String, color: Color, count: Int, countIsAlert: Bool = false,
                      level: Int = 0) -> some View {
        NavigationLink(value: route) {
            WatchListLabel(title: title, symbol: symbol, color: color, count: count, level: level, countIsAlert: countIsAlert)
        }
    }
}

/// A page in Lists: its icon white in a circle of its colour (like the watch's own Settings),
/// the name, and how many open tasks it holds. A subgroup is indented under its parent.
struct WatchListLabel: View {
    let title: String
    let symbol: String
    let color: Color
    let count: Int
    /// Subgroup depth (0 = top level).
    var level: Int = 0
    /// The count is something to act on (due by today): orange, as on iPhone.
    var countIsAlert = false

    /// The coloured circle grows with the watch's text size, and its icon with it.
    @ScaledMetric(relativeTo: .body) private var badge: CGFloat = 28

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .symbolVariant(.fill)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: badge, height: badge)
                .background(color.gradient, in: Circle())
                .accessibilityHidden(true)
            // At large text a one-word name shrinks a little to stay whole ("Upcomi…" before);
            // a longer one wraps at a space onto a second line.
            Text(title)
                .lineLimit(title.contains(" ") ? 2 : 1)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 4)
            if count > 0 {
                Text("\(count)")
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .foregroundStyle(countIsAlert ? AnyShapeStyle(Tint.overdue) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    // The count keeps every digit.
                    .fixedSize()
            }
        }
        .padding(.leading, CGFloat(min(level, 3)) * 12)
    }
}

/// The next seven days, by deadline or planned day.
struct WatchUpcomingView: View {
    @Environment(WatchModel.self) private var model
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && !$0.isDone }, sort: \TaskItem.sortOrder)
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        WatchSectionList(
            sections: Sections.upcoming(openTasks.activeOnly(groups), groups: groups, today: model.dayStart).filter { !$0.tasks.isEmpty },
            emptyTitle: "No Deadlines Ahead",
            emptyText: "Tasks with a deadline show up here.",
            emptySymbol: "calendar",
            emptyColor: .red,
            hidesDueDay: true
        )
        .navigationTitle("Upcoming")
    }
}

/// Open tasks with a priority, highest first.
struct WatchPriorityView: View {
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && !$0.isDone }, sort: \TaskItem.sortOrder)
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        WatchSectionList(
            sections: Sections.byPriority(openTasks.activeOnly(groups), groups: groups, includeNone: false).filter { !$0.tasks.isEmpty },
            emptyTitle: "No Priorities",
            emptyText: "Add “!!” to a new task, or set a priority in its details.",
            emptySymbol: "exclamationmark.3",
            emptyColor: .pink
        )
        .navigationTitle("Priority")
    }
}

/// A list of labeled sections (Upcoming, Priority). Only open tasks: one checked off or
/// deleted leaves, with Undo at the top for a few seconds.
struct WatchSectionList: View {
    let sections: [LabeledSection]
    /// Shown with Theo (still, neutral) while the list is empty.
    let emptyTitle: LocalizedStringKey
    let emptyText: LocalizedStringKey
    /// The page's symbol and colour (as in Lists), shown instead of Theo when he's set to Quiet.
    var emptySymbol = "tray"
    var emptyColor: Color = .secondary
    /// Day sections (Upcoming): the heading names the day, so a line shows only a due time.
    var hidesDueDay = false

    @Environment(WatchModel.self) private var model

    var body: some View {
        let offersUndo = model.offersUndo
        List {
            if offersUndo {
                Section {
                    WatchUndoRow()
                }
            }
            ForEach(sections, id: \.key) { section in
                Section {
                    ForEach(section.tasks, id: \.uuid) { task in
                        WatchTaskRow(task: task, showGroup: true, hidesDueDay: hidesDueDay)
                    }
                } header: {
                    WatchSectionHeader(title: section.title, symbol: section.symbol, color: section.color)
                }
            }
        }
        .overlay {
            if sections.isEmpty && !offersUndo {
                ContentUnavailableView {
                    Label {
                        Text(emptyTitle)
                    } icon: {
                        WatchEmptyBuddy(symbol: emptySymbol, color: emptyColor)
                    }
                } description: {
                    Text(emptyText)
                }
                .transition(.opacity)
            }
        }
    }
}

/// One group (or Quick Entry), as the iPhone shows it: its own tasks, then each subgroup that's
/// switched on under a small header with its path ("Clients › Acme"). Open tasks are ranked by
/// importance and urgency, the ones finished today sit at the bottom of their level (a tap
/// takes one back). Projects show their progress. A task deleted with a swipe can be brought
/// back for a few seconds.
struct WatchGroupView: View {
    let groupID: UUID?

    @Environment(WatchModel.self) private var model
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    /// Open tasks and those finished in the last two weeks, as on Today: the page shows only
    /// open tasks and the ones finished today, and the nesting needs no older history.
    init(groupID: UUID?) {
        self.groupID = groupID
        let since = DayBoundary.current.dayStart(byAdding: -14, to: DayBoundary.current.start(of: Date()))
        let past = Date.distantPast
        _tasks = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sort: \TaskItem.sortOrder)
    }

    var body: some View {
        let group = groups.first { $0.uuid == groupID }
        // Every live task by group, so each line nests under its real parent.
        let sections = Dictionary(grouping: tasks, by: \.groupID)
        let rows = WatchPage.groupRows(tasks, groupID: groupID, sections: sections, dayStart: model.dayStart)
        let subgroups = WatchPage.subgroupSections(of: groupID, tasks: tasks, groups: groups, sections: sections, dayStart: model.dayStart)
        // Just added here: what was understood, with Off Plan and Undo, for a few seconds.
        let added = model.lastAdded.flatMap { $0.modelContext != nil && $0.deletedAt == nil ? $0 : nil }
        // Finished tasks stay on this page, so only a delete needs its Undo row.
        let offersUndo = !model.undoableDeleted.isEmpty
        List {
            if let group, group.isProject {
                Section {
                    projectProgress(group)
                }
            }
            Section {
                // A long name is cut short in the title between the back button and +: here
                // once in full (a project's sits on its progress row instead). Not over the
                // empty page's "No Open Tasks".
                if let group, !group.isProject, group.displayName.count > Self.longName,
                   !(rows.isEmpty && subgroups.isEmpty) {
                    Text(group.displayName)
                        .font(.headline)
                        .listRowBackground(Color.clear)
                        .accessibilityAddTraits(.isHeader)
                }
                if offersUndo {
                    WatchUndoRow(showsChecked: false)
                }
                if let added {
                    WatchAddedRow(task: added)
                }
                ForEach(rows) { row in
                    WatchTaskRow(task: row.task, depth: row.depth)
                }
            }
            ForEach(subgroups) { subgroup in
                Section {
                    ForEach(subgroup.rows) { row in
                        WatchTaskRow(task: row.task, depth: row.depth)
                    }
                } header: {
                    WatchSectionHeader(title: subgroup.title, symbol: subgroup.group.symbol, color: subgroup.group.color.color)
                }
            }
        }
        .navigationTitle(group?.displayName ?? String(localized: "Quick Entry"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                WatchAddButton(groupID: groupID)
            }
        }
        .overlay {
            if rows.isEmpty && subgroups.isEmpty && added == nil && !offersUndo && !(group?.isProject ?? false) {
                ContentUnavailableView {
                    Label {
                        Text("No Open Tasks")
                    } icon: {
                        WatchEmptyBuddy(symbol: group?.symbol ?? "tray.and.arrow.down.fill",
                                        color: group?.color.color ?? .teal)
                    }
                } description: {
                    Text("Tap + to add one.")
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    /// A name longer than this may not fit the title on a small watch.
    private static let longName = 10

    /// The project's whole name (the title cuts a long one short) and its deadline.
    private func projectProgress(_ group: TaskGroup) -> some View {
        let progress = GroupTree.progress(of: group, in: groups)
        // The date stays on one line ("1 Jan 2027"): a long name breaks after the "·" instead.
        let due = group.dueDate.map { DateText.due($0, hasTime: false, today: model.dayStart).replacingOccurrences(of: " ", with: "\u{00A0}") }
        let caption = due.map { group.displayName + " · " + $0 } ?? group.displayName
        return WatchProgressRow(caption: caption, done: progress.done, total: progress.total)
    }
}
