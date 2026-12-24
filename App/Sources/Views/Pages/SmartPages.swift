import SwiftUI
import SwiftData
import TheoCore

/// A single group (or Quick Entry) as its own page: every task in it, planned or not.
struct GroupPageView: View {
    let groupID: UUID?

    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @AppStorage(Prefs.completedMode) private var completedRaw = CompletedMode.bottom.rawValue
    @State private var showAllCompleted = false

    var body: some View {
        let group = groups.first { $0.uuid == groupID }
        if groupID != nil && group == nil {
            PageEmptyState(title: "Group Not Found", symbol: "folder", color: Color.secondary,
                           message: "It may have been deleted on another device. If so, Recently Deleted keeps it for 30 days.")
        } else {
            let inside = insideIDs
            // A group reads only its own lines (all of them, finished ones of any age: the page
            // shows them); with subgroups one level down, its own and theirs. Deeper trees and
            // Quick Entry read every live line (Quick Entry also holds what a deleted group left
            // behind). Always one GroupPageTasks in the same place, whose query alone changes:
            // switching a subgroup on or off, or one arriving by sync, slides rows in and out
            // instead of rebuilding the page with its bar and the line being typed.
            let children = inside.count > 1 && onlyDirectChildren(inside)
            GroupPageTasks(ownGroup: inside.count == 1 || children ? groupID : nil, withChildren: children) { tasks in
                content(group: group, inside: inside, tasks: tasks)
            }
        }
    }

    /// Every group shown is the page's group or one directly inside it.
    private func onlyDirectChildren(_ inside: Set<UUID>) -> Bool {
        guard let id = groupID else { return false }
        return inside.allSatisfy { member in
            member == id || groups.first(where: { $0.uuid == member })?.parentUUID == id
        }
    }

    /// The group's own tasks plus those of its subgroups, leaving out subgroups switched off
    /// (the page's own group always shows, on or off). Empty for Quick Entry.
    private var insideIDs: Set<UUID> {
        let offBelow = GroupTree.inactiveIDs(groups.filter { $0.uuid != groupID })
        return groupID.map { id in
            Set([id] + GroupTree.descendants(of: id, in: groups).map(\.uuid).filter { !offBelow.contains($0) })
        } ?? []
    }

    /// `tasks`: the live tasks `GroupPageTasks` read (at least every line of the groups in
    /// `inside`, or every live line).
    @ViewBuilder
    private func content(group: TaskGroup?, inside: Set<UUID>, tasks: [TaskItem]) -> some View {
        let completed = showAllCompleted ? CompletedMode.bottom : (CompletedMode(rawValue: completedRaw) ?? .bottom)
        let mine = tasks.filter { task in
            if let groupID = task.groupID {
                guard inside.contains(groupID) else { return false }
            } else if groupID != nil {
                return false
            }
            if task.isDone { return showAllCompleted || (task.completedAt ?? .distantPast) >= app.dayStart }
            return true
        }
        // Every live line by group, once: the rows nest by it and the figures count with it.
        let full = Dictionary(grouping: tasks, by: \.groupID)
        let rows = pageRows(mine, completed: completed, full: full)
        let open = mine.filter { !$0.isDone }.count
        // Ongoing tasks never finish (checking one off only logs it), so they stay out.
        let toComplete = mine.filter { !$0.isDone && !$0.isOngoing }
        let name = group?.displayName ?? "Quick Entry"

        TaskListView(rows: rows, allowsReorder: true, defaultGroupID: groupID) {
            GroupPageHeader(group: group, open: open, done: mine.count - open, today: app.dayStart, groups: groups,
                            stats: TaskStats(mine, today: app.dayStart, fullSections: full))
            // Nothing open and no subgroups: the page says so, with Theo, instead of staying blank.
            if rows.isEmpty {
                FirstSyncGate {
                    EmptyHint(symbol: "checklist", title: "No Open Tasks",
                              message: "What would you like to note down next? Add one below.", buddy: .neutral)
                }
                .transition(.opacity)
            }
        }
        .theoPageBackground()
        .navigationTitle(name)
        .toolbar {
            // While selecting, Select's own items have the bar (beside these, at large text
            // sizes iOS folded its Done into a second ⋯).
            if let group, !app.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        app.groupEditor = .edit(group)
                    } label: {
                        Label("Edit Group", systemImage: "pencil")
                    }
                }
            }
            if !app.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Toggle(isOn: $showAllCompleted.animation(Motion.resolved(Motion.list))) {
                            Label("Show All Finished", systemImage: "clock.arrow.circlepath")
                        }
                        Button {
                            app.complete(toComplete)
                        } label: {
                            Label("Complete All Open", systemImage: "checkmark.circle")
                        }
                        .disabled(toComplete.isEmpty)
                        Button {
                            app.standOverview = StandScope(groupID: groupID)
                        } label: {
                            Label("Stand Overview", systemImage: "flag.checkered")
                        }
                        if let group {
                            Button {
                                app.groupEditor = .subgroup(group)
                            } label: {
                                Label("New Subgroup…", systemImage: "folder.badge.plus")
                            }
                            Button {
                                app.store.setFavorite(group, !group.isFavorite)
                            } label: {
                                Label(group.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: group.isFavorite ? "star.slash" : "star")
                            }
                        }
                        #if os(iOS)
                        Button {
                            app.isSelecting = true
                        } label: {
                            Label("Select Tasks", systemImage: "checklist")
                        }
                        #endif
                        #if os(macOS)
                        // The system's share menu, made only when chosen (see `MacShare`).
                        Button {
                            MacShare.text(TextExport.markdown(title: name, rows: rows))
                        } label: {
                            Label("Share as Text", systemImage: "square.and.arrow.up")
                        }
                        #else
                        ShareLink(item: LazyShareText { TextExport.markdown(title: name, rows: rows) }, preview: SharePreview(name)) {
                            Label("Share as Text", systemImage: "square.and.arrow.up")
                        }
                        #endif
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
        }
        .composerBar {
            if !app.isSelecting {
                QuickEntryBar(defaultGroupID: groupID, placeholder: "Add to \(name)")
                    .stepsAsideWhileEditing()
            }
        }
    }

    /// The page's rows. Nesting comes from each group's whole stored list (every live task, open
    /// or done), so a subtask whose parent isn't shown here isn't drawn under another task.
    private func pageRows(_ mine: [TaskItem], completed: CompletedMode, full: [UUID?: [TaskItem]]) -> [ListRow] {
        var options = PageBuilder.Options(completed: completed, style: RowStyle(showDeferred: true), collapsedTasks: app.collapsedTaskIDs, rankDay: app.dayStart)
        options.fullSections = full
        return PageBuilder.groupPage(groupID: groupID, tasks: mine, groups: groups, options: options)
    }
}

/// The live tasks a group's page reads: with `ownGroup`, that group's own lines (every one,
/// finished ones of any age), not every task ever made, and with `withChildren` also the lines
/// of the groups directly inside it; without `ownGroup`, every live line (Quick Entry, which
/// also holds what a deleted group left behind, and groups with deeper subgroups). A query of
/// its own, so the page's choice can change it.
private struct GroupPageTasks<Content: View>: View {
    @Query private var tasks: [TaskItem]
    private let content: ([TaskItem]) -> Content

    init(ownGroup: UUID?, withChildren: Bool = false, @ViewBuilder content: @escaping ([TaskItem]) -> Content) {
        if let id = ownGroup, withChildren {
            _tasks = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && ($0.group?.uuid == id || $0.group?.parentUUID == id) }, sort: \TaskItem.sortOrder)
        } else if let id = ownGroup {
            _tasks = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group?.uuid == id }, sort: \TaskItem.sortOrder)
        } else {
            _tasks = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
        }
        self.content = content
    }

    var body: some View {
        content(tasks)
    }
}

/// The top of a group's page: its icon on a disc of its colour, its deadline and figures, then
/// what it hands to new tasks and its subgroups. Quick Entry has the figures and what it's for.
struct GroupPageHeader: View {
    let group: TaskGroup?
    let open: Int
    let done: Int
    let today: Date
    var groups: [TaskGroup] = []
    var stats: TaskStats?

    @Environment(AppModel.self) private var app

    /// Off by itself, or with a group it sits in.
    private var isOff: Bool {
        guard let group else { return false }
        return GroupTree.isOff(group, in: groups)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let group, isOff {
                OffBanner(group: group, groups: groups)
                    .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
            if let group {
                groupSummary(group)
            } else {
                quickEntrySummary
            }
        }
        .padding(.vertical, 4)
        .animation(Motion.resolved(Motion.layout), value: isOff)
    }

    /// The counts live in the figures; next to the icon only what they don't say.
    @ViewBuilder
    private func groupSummary(_ group: TaskGroup) -> some View {
        HStack(spacing: 12) {
            groupIcon(group)
            VStack(alignment: .leading, spacing: 6) {
                if let due = group.dueDate {
                    deadline(due)
                }
                if let stats {
                    figuresBesideIcon(stats)
                }
            }
        }
        if !group.notes.isEmpty {
            Text(group.notes)
                .theoFont(.callout)
                .foregroundStyle(.secondary)
        }
        traitsButton(group)
        SubgroupSwitches(parent: group, groups: groups)
    }

    /// A project wears its progress as a ring around its icon, the way a line with subtasks
    /// shows its ring; any other group shows just the icon.
    @ViewBuilder
    private func groupIcon(_ group: TaskGroup) -> some View {
        if group.isProject, open + done > 0 {
            iconTile(group)
                .padding(4)
                .overlay {
                    MiniRing(fraction: Double(done) / Double(open + done), tint: group.color.color, lineWidth: 3)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Project progress")
                .accessibilityValue("\(done) of \(open + done) done")
        } else {
            iconTile(group)
        }
    }

    /// The group's icon on a disc of its colour, like a list in Reminders. The glyph is white,
    /// and dark on yellow, where white wouldn't read.
    private func iconTile(_ group: TaskGroup) -> some View {
        let glyph: Color = group.color == .yellow ? Color.black.opacity(0.75) : Color.white
        return Image(systemName: group.symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(glyph)
            .frame(width: 44, height: 44)
            .background(Circle().fill(group.color.color.gradient))
            .accessibilityHidden(true)
    }

    /// A project's deadline in the deadline's blue, calm orange once it's today or past.
    private func deadline(_ due: Date) -> some View {
        let reached = DateText.dayDelta(due, today: today) <= 0
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "calendar")
                .imageScale(.small)
                .accessibilityHidden(true)
            Text("Deadline \(DateText.due(due, hasTime: false, today: today))")
        }
        .theoFont(.caption, weight: .semibold)
        .foregroundStyle(reached ? Tint.overdue : Tint.deadline)
    }

    /// The figures beside the icon, going on below when they don't fit on one line.
    private func figuresBesideIcon(_ stats: TaskStats) -> some View {
        TaskStatsBar(stats: stats)
    }

    /// What the group hands to tasks placed in it; tap to change it.
    @ViewBuilder
    private func traitsButton(_ group: TaskGroup) -> some View {
        let traits = app.store.traits(of: group)
        if !traits.isEmpty {
            Button {
                app.groupEditor = .edit(group)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                        .symbolRenderingMode(.hierarchical)
                    Text("New tasks get " + traits.summary.joined(separator: " · "))
                        .multilineTextAlignment(.leading)
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .foregroundStyle(.tertiary)
                }
                .theoFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.1)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(PowerHours.spoken("New tasks get " + traits.summary.joined(separator: " · ")))
            .help("New and moved tasks take these unless they have their own")
            .accessibilityHint("Opens the group's settings")
        }
    }

    private var quickEntrySummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let stats {
                TaskStatsBar(stats: stats)
            }
            Text(quickEntryHint)
                .theoFont(.callout)
                .foregroundStyle(.secondary)
        }
    }

    /// How tasks leave Quick Entry, in the platform's own gestures and keys.
    private var quickEntryHint: String {
        #if os(macOS)
        return "Everything you threw in quickly. Drag tasks onto a group in the sidebar, or press ⇧⌘M (Move to…)."
        #else
        return "Everything you threw in quickly. Drag tasks onto a group, or touch and hold one → Move to."
        #endif
    }
}

/// Everything with a deadline (or hidden until a later day), one section per day.
struct UpcomingView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        let sections = Sections.upcoming(tasks.activeOnly(groups), groups: groups, today: app.dayStart)
        let rows = PageBuilder.labeled(sections, options: PageBuilder.Options(style: RowStyle(showGroup: true, showDeferred: true, hidesDueDay: true), rankDay: app.dayStart))
        Group {
            if rows.isEmpty {
                FirstSyncGate {
                    PageEmptyState(title: "No Deadlines Ahead", symbol: "calendar", color: Tint.deadline,
                                   message: "Tasks with a deadline appear here. Try typing “Pay rent friday” below.",
                                   buddy: .neutral)
                }
                // The whole page, so its canvas does too while iCloud's note shows.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TaskListView(rows: rows, allowsReorder: false)
            }
        }
        .theoPageBackground()
        .animation(Motion.resolved(Motion.layout), value: rows.isEmpty)
        .navigationTitle("Upcoming")
        .composerBar {
            QuickEntryBar(defaultGroupID: nil, placeholder: "Add with a date: fri 3pm")
                .stepsAsideWhileEditing()
        }
    }
}

/// All open tasks with a priority, highest first.
struct PriorityView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        let sections = Sections.byPriority(tasks.activeOnly(groups), groups: groups, includeNone: false)
        let rows = PageBuilder.labeled(sections, options: PageBuilder.Options(style: RowStyle(showGroup: true), rankDay: app.dayStart))
        Group {
            if rows.isEmpty {
                FirstSyncGate {
                    PageEmptyState(title: "No Priorities Set", symbol: "exclamationmark", color: Tint.priority,
                                   message: emptyHint,
                                   buddy: .neutral)
                }
                // The whole page, so its canvas does too while iCloud's note shows.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TaskListView(rows: rows, allowsReorder: false)
            }
        }
        .theoPageBackground()
        .animation(Motion.resolved(Motion.layout), value: rows.isEmpty)
        .navigationTitle("Priority")
        .composerBar {
            QuickEntryBar(defaultGroupID: nil, placeholder: "Add an important task !!")
                .stepsAsideWhileEditing()
        }
    }

    /// How to give a task a priority, in the platform's own gestures and keys.
    private var emptyHint: String {
        #if os(macOS)
        return "Add !, !! or !!! when typing a task, or select one and press ⌥⌘1, 2 or 3."
        #else
        return "Add !, !! or !!! when typing a task, or touch and hold a task → Priority."
        #endif
    }
}

/// Every open task carrying one tag (plus those finished today), grouped by their group and
/// ranked, the same set the sidebar counts.
struct TagView: View {
    let tag: String

    @Environment(AppModel.self) private var app
    /// The open tasks and those finished since the day before: what the page shows, without
    /// reading (and following) the whole history.
    @Query private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    /// Rename Tag… is open (the tag), and the new name typed there.
    @State private var renaming: String?
    @State private var newName = ""

    init(tag: String) {
        self.tag = tag
        // A day before the start of Theo's day, so the window stays the same all day (a redraw
        // doesn't hand the query a new date) and always reaches back past today's start.
        let boundary = DayBoundary.current
        let since = boundary.dayStart(byAdding: -1, to: boundary.start(of: Date()))
        let past = Date.distantPast
        _tasks = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sort: \TaskItem.sortOrder)
    }

    var body: some View {
        let dayStart = app.dayStart
        let tagged = tasks.activeOnly(groups).filter { task in
            task.tags.contains(tag) && (!task.isDone || (task.completedAt ?? .distantPast) >= dayStart)
        }
        let rows = PageBuilder.labeled(Sections.byGroup(tagged, groups: groups),
                                       options: PageBuilder.Options(completed: .bottom, style: RowStyle(showDeferred: true, hiddenTag: tag), rankDay: dayStart))
        let toPlan = tagged.filter { !$0.isDone && !$0.isPlanned(for: dayStart) }
        Group {
            if rows.isEmpty {
                PageEmptyState(title: "No Tasks", symbol: "number", color: TheoColor.forTag(tag).color,
                               message: "No open tasks tagged #\(tag). Type one below and it gets the tag.",
                               buddy: .neutral)
            } else {
                TaskListView(rows: rows, allowsReorder: false)
            }
        }
        .theoPageBackground()
        .animation(Motion.resolved(Motion.layout), value: rows.isEmpty)
        .navigationTitle("#" + tag)
        // Typed here, a task gets the tag and shows up on this page. In Select mode the bar of
        // bulk actions takes its place, as on the other pages (and the Undo toast rises above
        // that bar alone, instead of landing on it).
        .composerBar {
            if !app.isSelecting {
                QuickEntryBar(defaultGroupID: nil, placeholder: "Add to #\(tag)", defaultTags: [tag])
                    .stepsAsideWhileEditing()
            }
        }
        .toolbar {
            // Away while selecting: Select's own items have the bar.
            if !app.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            Motion.animate(Motion.list) { app.plan(toPlan, for: dayStart) }
                        } label: {
                            Label("Plan All for Today", systemImage: "sun.max.fill")
                        }
                        .disabled(toPlan.isEmpty)
                        Button {
                            saveAsView()
                        } label: {
                            Label("Save as View", systemImage: "square.and.arrow.down")
                        }
                        #if os(iOS)
                        Button {
                            app.isSelecting = true
                        } label: {
                            Label("Select Tasks", systemImage: "checklist")
                        }
                        .disabled(rows.isEmpty)
                        #endif
                        Divider()
                        // On every task with it (finished ones too), in group defaults and views.
                        Button {
                            newName = tag
                            renaming = tag
                        } label: {
                            Label("Rename Tag…", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            Motion.animate(Motion.list) { app.removeTagEverywhere(tag, follow: true) }
                        } label: {
                            Label("Remove Tag from All Tasks", systemImage: "trash")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
        }
        .modifier(TagRenameAlert(tag: $renaming, name: $newName, follows: { _ in true }))
    }

    /// A saved view of this tag's open tasks, opened right away (it stays in the sidebar).
    private func saveAsView() {
        var query = TaskQuery.standard
        query.tags = [tag]
        let view = app.store.addView(name: "#" + tag, query: query)
        app.go(.view(view.uuid))
        app.show("Saved “\(view.displayName)” · it's in the sidebar", symbol: "square.and.arrow.down.fill")
    }
}

/// On the page of a group that's off: say so, and switch it back on in one tap.
struct OffBanner: View {
    let group: TaskGroup
    let groups: [TaskGroup]

    @Environment(AppModel.self) private var app

    /// The group above this one that's switched off.
    private var offAncestor: TaskGroup? {
        groups.first(where: { candidate in
            !candidate.isActive && GroupTree.descendants(of: candidate.uuid, in: groups).contains(where: { $0.uuid == group.uuid })
        })
    }

    var body: some View {
        // Off because of the group itself, or a group it sits in.
        let switchedOff: TaskGroup? = group.isActive ? offAncestor : group
        HStack(spacing: 12) {
            Image(systemName: "pause.circle.fill")
                .theoFont(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
            Text(switchedOff === group
                 ? "Off: these tasks stay out of Today, Plan and the other lists."
                 : "Off with “\(switchedOff?.displayName ?? "its group")”: these tasks stay out of the other lists.")
                .theoFont(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if let switchedOff {
                Button {
                    Motion.animate(Motion.list) { app.store.setActive(switchedOff, true) }
                } label: {
                    Text("Turn On")
                        .theoFont(.footnote, weight: .semibold)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.secondary.opacity(0.1)))
    }
}

/// A group's subgroups as switches: tap one to turn it off (its tasks leave this page and every
/// list) or back on; touch and hold to open it.
struct SubgroupSwitches: View {
    let parent: TaskGroup
    let groups: [TaskGroup]

    @Environment(AppModel.self) private var app

    var body: some View {
        let children = groups.filter { $0.parentUUID == parent.uuid }.sorted(by: GroupTree.precedes)
        if !children.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(children, id: \.uuid) { child in
                        switchChip(child)
                    }
                }
                .padding(.vertical, 2)
                .padding(.horizontal, edgeBleed)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -edgeBleed)
        }
    }

    /// On: a filled dot in the subgroup's colour and its name in the text colour. Off: a hollow
    /// dot in a dashed outline, everything quieter.
    private func switchChip(_ child: TaskGroup) -> some View {
        let isOn = child.isActive
        return Button {
            Motion.animate(Motion.list) { app.store.setActive(child, !child.isActive) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "circle.inset.filled" : "circle")
                    .imageScale(.small)
                    .foregroundStyle(isOn ? child.color.color : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Text(child.displayName)
                    .lineLimit(1)
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
            }
            .theoFont(.caption, weight: .semibold)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(Color.secondary.opacity(isOn ? 0.12 : 0.05)))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(isOn ? 0 : 0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in app.open(.group(child.uuid)) })
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel(child.displayName)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityHint("Tap to switch it \(isOn ? "off" : "on"), touch and hold to open it")
    }
}

/// A page with nothing to show: a symbol in the colour of what the page is about (or Theo the
/// buddy, while he's shown), a title and one calm line, at Theo's text size. It fades in and out
/// as the page empties or fills.
struct PageEmptyState: View {
    let title: String
    let symbol: String
    /// The page's colour (deadlines blue, priority purple …); nil = the accent.
    var color: Color?
    let message: String
    /// Theo in the symbol's place, with this face, while the figure is shown (Settings). The
    /// title and the line say what the page means; he's decoration.
    var buddy: TheoBuddy.Mood? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Prefs.buddyPresence, store: UserDefaults.standard) private var presenceRaw = BuddyPresence.standard.rawValue

    private var presence: BuddyPresence { BuddyPresence(rawValue: presenceRaw) ?? .standard }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
                    .theoFont(.title3, weight: .semibold)
            } icon: {
                if let buddy, presence.showsFigure {
                    TheoBuddy(mood: buddy, detail: .full)
                        .frame(width: buddySide, height: buddySide)
                } else {
                    Image(systemName: symbol)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
                }
            }
        } description: {
            Text(message)
                .theoFont(.subheadline)
        }
        .transition(.opacity)
    }

    /// The figure's size: smaller at the largest text sizes, so the words keep their room.
    private var buddySide: CGFloat {
        typeSize.isAccessibilitySize ? 64 : presence.emptyPageSize
    }
}

/// How far a row of chips reaches past the list's side margin, so it scrolls from one edge of
/// the screen to the other (the Mac's list has narrower margins).
#if os(macOS)
private let edgeBleed: CGFloat = 8
#else
private let edgeBleed: CGFloat = 16
#endif
