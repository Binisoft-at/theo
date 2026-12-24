import SwiftUI
import SwiftData
import TheoCore
#if os(macOS)
import AppKit
import Combine
#endif

/// The list of pages — like the folder list in Notes.
struct SidebarView: View {
    /// Split view (iPad/Mac) drives the detail through selection; the iPhone stack pushes links.
    var usesSelection = true
    /// Today and Plan rows (the iPhone has them as tabs instead).
    var showsDayPages = true

    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
    private var allOpen: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @Query(filter: #Predicate<SavedView> { $0.deletedAt == nil }, sort: \SavedView.sortOrder)
    private var views: [SavedView]
    @State private var groupPendingDelete: TaskGroup?
    /// Rename Tag… is open from a tag's row (the tag), and the new name typed there.
    @State private var tagPendingRename: String?
    @State private var tagNewName = ""
    /// The iPad's and Mac's sidebar: Tags and Views fold away under their headings (remembered),
    /// so a long list of tags doesn't push History and Recently Deleted out of sight.
    @AppStorage("sidebar.tagsOpen") private var tagsOpen = true
    @AppStorage("sidebar.viewsOpen") private var viewsOpen = true
    #if os(macOS)
    /// ⌘ held for a moment: the pages show their shortcuts in place of their counts.
    @State private var showsShortcutHints = false
    /// Waits out a quick ⌘ press (a shortcut being typed), so the counts don't flicker.
    @State private var hintTask: Task<Void, Never>?
    #endif

    var body: some View {
        @Bindable var app = app
        let today = app.dayStart
        let openTasks = allOpen.activeOnly(groups)
        // Today and Plan follow a system Focus's groups (until Today's Show All), so do their counts.
        let focusTasks = openTasks.focusFiltered(groups, ids: app.focusFilterShown)
        let todayCount = focusTasks.filter { PageBuilder.isOnToday($0, dayStart: today) }.count
        let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: today)
        let tomorrowCount = focusTasks.filter { $0.isPlanned(for: tomorrow) }.count
        let dueCount = Sections.dueByTodayCount(openTasks, today: today)
        let priorityCount = openTasks.filter { $0.priority != .normal }.count
        let quickCount = openTasks.filter { $0.groupID == nil }.count
        let tags = Sections.tags(in: openTasks)
        let tree = GroupTree.ordered(groups)
        let off = GroupTree.inactiveIDs(groups)
        let viewCounts = openCounts(of: views, today: today)
        // Counts per group and per tag in one pass each, not one pass over every task per row.
        let groupCounts = Dictionary(grouping: allOpen, by: \.groupID).mapValues(\.count)
        let tagCounts = Self.tagCounts(openTasks)

        let favoriteGroups = tree.map(\.group).filter(\.isFavorite)
        let favoriteViews = views.filter(\.isFavorite)
        // What the Go menu's favorites show: a rename or a new order changes it too.
        let favoritesSignature: [String] = Self.favoritesKey(groups: favoriteGroups, views: favoriteViews)

        sidebarList(selection: usesSelection ? $app.selection : nil) {
            if !showsDayPages {
                // Buttons, not NavigationLinks: a link in a list row gets the row's chevron,
                // which stood beside each card. They push onto the Lists tab's stack the same way.
                Section {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible(), spacing: Space.m)],
                              spacing: Space.m) {
                        Button { app.phonePath.append(SidebarItem.allTasks) } label: {
                            SmartListCard(title: "All Tasks", symbol: "tray.full.fill", color: .blue, count: openTasks.count)
                        }
                        Button { app.phonePath.append(SidebarItem.upcoming) } label: {
                            SmartListCard(title: "Upcoming", symbol: "calendar", color: .red, count: dueCount, alert: dueCount > 0)
                        }
                        Button { app.phonePath.append(SidebarItem.priority) } label: {
                            SmartListCard(title: "Priority", symbol: "exclamationmark.3", color: .pink, count: priorityCount)
                        }
                        Button { app.phonePath.append(SidebarItem.quickEntry) } label: {
                            SmartListCard(title: "Quick Entry", symbol: "tray.and.arrow.down.fill", color: .teal, count: quickCount)
                                .modifier(taskDrop(on: .quickEntry))
                        }
                        Button { app.phonePath.append(SidebarItem.matrix) } label: {
                            SmartListCard(title: "Matrix", symbol: "square.grid.3x3.fill", color: .purple, count: nil)
                        }
                        Button { app.phonePath.append(SidebarItem.history) } label: {
                            SmartListCard(title: "History", symbol: "clock.arrow.circlepath", color: .indigo, count: nil)
                        }
                        pageCards
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: Space.xs, leading: 0, bottom: Space.xs, trailing: 0))
                    .listRowBackground(Color.clear)
                }
            }
            if !favoriteGroups.isEmpty || !favoriteViews.isEmpty {
                favoritesSection(groups: favoriteGroups, views: favoriteViews,
                                 groupCounts: groupCounts, viewCounts: viewCounts)
            }
            // Theo's own pages: rounded-square tiles, each in its page's colour. What you made
            // (groups, views, tags) gets round ones below, like the lists in Reminders. On the
            // iPhone they're cards with their counts, two by two, like Reminders' smart lists.
            if showsDayPages {
            Section {
                if showsDayPages {
                    NavigationLink(value: SidebarItem.today) {
                        SidebarRow(title: "Today", symbol: "sun.max.fill", color: Tint.today, count: todayCount, shortcut: "⌘1")
                            .modifier(taskDrop(on: .today))
                    }
                    NavigationLink(value: SidebarItem.plan) {
                        SidebarRow(title: "Plan", symbol: "calendar.badge.plus", color: Tint.planned, count: tomorrowCount, shortcut: "⌘2")
                            .modifier(taskDrop(on: .plan))
                    }
                    // The number is what's planned for tomorrow.
                    .help("Planned for tomorrow")
                }
                if showsDayPages {
                    pageRows
                }
                NavigationLink(value: SidebarItem.allTasks) {
                    SidebarRow(title: "All Tasks", symbol: "tray.full.fill", color: .blue, count: openTasks.count, shortcut: "⇧⌘A")
                }
                NavigationLink(value: SidebarItem.upcoming) {
                    SidebarRow(title: "Upcoming", symbol: "calendar", color: .red, count: dueCount, countIsAlert: dueCount > 0, shortcut: "⌘3")
                }
                NavigationLink(value: SidebarItem.matrix) {
                    SidebarRow(title: "Matrix", symbol: "square.grid.3x3.fill", color: .purple, count: 0, shortcut: "⌘4")
                }
                NavigationLink(value: SidebarItem.quickEntry) {
                    SidebarRow(title: "Quick Entry", symbol: "tray.and.arrow.down.fill", color: .teal, count: quickCount, shortcut: "⌘5")
                        .modifier(taskDrop(on: .quickEntry))
                }
                NavigationLink(value: SidebarItem.priority) {
                    SidebarRow(title: "Priority", symbol: "exclamationmark.3", color: .pink, count: priorityCount, shortcut: "⌘8")
                }
            }
            }

            groupsSection(tree: tree, off: off, groupCounts: groupCounts)

            if !tags.isEmpty {
                tagsSection(tags, counts: tagCounts)
            }

            if !views.isEmpty {
                viewsSection(counts: viewCounts)
            }

            Section {
                if showsDayPages {
                    NavigationLink(value: SidebarItem.history) {
                        SidebarRow(title: "History", symbol: "clock.arrow.circlepath", color: .indigo, count: 0, shortcut: "⌘6")
                    }
                }
                NavigationLink(value: SidebarItem.trash) {
                    SidebarRow(title: "Recently Deleted", symbol: "trash", color: .gray, count: 0, shortcut: "⌘7")
                }
            }

            #if os(iOS)
            // The sync state at the foot of the list (the Mac has it under the sidebar).
            SyncFooterSection(showsDayPages: showsDayPages)
            #endif
        }
        .navigationTitle("Theo")
        .modifier(TagRenameAlert(tag: $tagPendingRename, name: $tagNewName,
                                 follows: { tag in usesSelection && app.selection == .tag(tag) }))
        // The Go menu's Favorites (⌃⌘1–9) follow the sidebar's: added, removed, renamed, moved.
        .onChange(of: favoritesSignature, initial: true) { _, _ in
            app.favoritePages = Self.favoritePages(groups: favoriteGroups, views: favoriteViews)
        }
        // A group deleted on another device: its page goes, like one deleted here.
        .onChange(of: groups.map(\.uuid)) { _, ids in
            if case .group(let id)? = app.selection, !ids.contains(id) { app.leaveDeletedGroup(id) }
        }
        #if os(macOS)
        // Calm by default: each page shows only its count. Holding ⌘ for a moment crossfades
        // the counts into the pages' shortcuts (Help → Keyboard Shortcuts lists the rest).
        .environment(\.sidebarShortcutHints, showsShortcutHints)
        .onModifierKeysChanged(mask: .command, initial: false) { _, keys in
            commandKey(isDown: keys.contains(.command))
        }
        // ⌘-Tab away never delivers the key going up.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            commandKey(isDown: false)
        }
        .safeAreaInset(edge: .bottom) {
            // On its own background, so the list never shows through it.
            SyncFooter()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    app.showSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
            }
            #endif
            #if os(macOS)
            // On iPad and iPhone the "New Group" line under the groups is the one way in, so the
            // header stays calm.
            ToolbarItem(placement: .primaryAction) {
                Button {
                    app.groupEditor = .new
                } label: {
                    Label("New Group", systemImage: "folder.badge.plus")
                }
                .help("New Group (⇧⌘N)")
            }
            #endif
        }
        .confirmationDialog(
            "Delete Group",
            isPresented: Binding(get: { groupPendingDelete != nil }, set: { if !$0 { groupPendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: groupPendingDelete
        ) { group in
            Button("Delete Group and Its Open Tasks", role: .destructive) {
                deleteGroup(group, keepTasks: false)
            }
            Button("Delete Group, Keep Open Tasks") {
                deleteGroup(group, keepTasks: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text(GroupTree.deleteMessage(for: group))
        }
    }

    /// Overview, Mail and Buddy in the iPad's and the Mac's sidebar. Outside `body`, which is
    /// close to the most Xcode 26.0's type checker takes in one expression.
    @ViewBuilder
    private var pageRows: some View {
        NavigationLink(value: SidebarItem.overview) {
            SidebarRow(title: "Overview", symbol: "chart.pie.fill", color: .mint, count: 0, shortcut: "⇧⌘O")
        }
        NavigationLink(value: SidebarItem.mail) {
            MailSidebarRow()
        }
        NavigationLink(value: SidebarItem.buddy) {
            SidebarRow(title: "Buddy", symbol: "sparkles", color: Tint.buddy, count: 0, shortcut: "⇧⌘B")
        }
    }

    /// The iPhone's Overview and Theo's take on the tasks: pages, not lists, so no count. Mail
    /// has a tab of its own.
    @ViewBuilder
    private var pageCards: some View {
        Button { app.phonePath.append(SidebarItem.overview) } label: {
            SmartListCard(title: "Overview", symbol: "chart.pie.fill", color: .mint, count: nil)
        }
        Button { app.phonePath.append(SidebarItem.buddy) } label: {
            SmartListCard(title: "Buddy", symbol: "sparkles", color: .green, count: nil)
        }
    }

    #if os(macOS)
    /// ⌘ went down or up. The shortcuts come in only once it has been held for a moment and is
    /// still down; they go as soon as it's let go.
    private func commandKey(isDown: Bool) {
        hintTask?.cancel()
        hintTask = nil
        guard isDown else {
            if showsShortcutHints {
                Motion.animate(Motion.hover) { showsShortcutHints = false }
            }
            return
        }
        hintTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled, NSEvent.modifierFlags.contains(.command) else { return }
            Motion.animate(Motion.hover) { showsShortcutHints = true }
        }
    }
    #endif

    /// Deletes a group with an Undo that brings back the group, its tasks and its subgroups.
    private func deleteGroup(_ group: TaskGroup, keepTasks: Bool) {
        // As from the editor and a section header: the split view opens Today when the group
        // was open, the Lists tab goes back to its list, and its stack (also kept while the
        // split view shows, for a window narrowed later) lets go of the group's page.
        app.leaveDeletedGroup(group.uuid)
        let model = app
        Motion.animate(Motion.list) { model.store.deleteGroup(group, keepTasks: keepTasks) }
        let message = keepTasks ? "Deleted “\(group.displayName)” · tasks moved to Quick Entry" : "Deleted “\(group.displayName)”"
        model.show(message, symbol: "trash.fill") {
            Motion.animate(Motion.list) { model.store.restoreGroup(group) }
        }
    }
}

extension SidebarView {
    /// Open tasks per tag, in one pass.
    static func tagCounts(_ tasks: [TaskItem]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for task in tasks {
            for tag in task.tags { counts[tag, default: 0] += 1 }
        }
        return counts
    }

    /// What each saved view shows open, found the way its page finds it.
    private func openCounts(of views: [SavedView], today: Date) -> [UUID: Int] {
        var counts: [UUID: Int] = [:]
        for view in views where counts[view.uuid] == nil {
            counts[view.uuid] = QueryBuilder.matchCount(tasks: allOpen, groups: groups, query: view.query, today: today)
        }
        return counts
    }

    @ViewBuilder
    func viewMenu(_ view: SavedView) -> some View {
        Button {
            Motion.animate(Motion.list) { app.store.setFavorite(view, !view.isFavorite) }
        } label: {
            Label(view.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: view.isFavorite ? "star.slash" : "star")
        }
        Button(role: .destructive) {
            if app.selection == .view(view.uuid) { app.go(.allTasks) }
            Motion.animate(Motion.list) { app.store.deleteView(view) }
        } label: {
            Label("Delete View", systemImage: "trash")
        }
    }

    /// The Groups section, in the groups' tree order. Its own function, like `favoritesSection`.
    func groupsSection(tree: [(group: TaskGroup, level: Int)], off: Set<UUID>, groupCounts: [UUID?: Int]) -> some View {
        Section("Groups") {
            ForEach(tree, id: \.group.uuid) { item in
                let group = item.group
                NavigationLink(value: SidebarItem.group(group.uuid)) {
                    SidebarRow(
                        title: group.displayName,
                        symbol: group.symbol,
                        color: group.color.color,
                        count: groupCounts[group.uuid] ?? 0,
                        isOwn: true,
                        // Switched off: a pause mark before the count.
                        isPaused: !group.isActive
                    )
                    .padding(.leading, CGFloat(item.level) * 16)
                    // Switched off (or inside a group that is): dimmed.
                    .opacity(off.contains(group.uuid) ? 0.45 : 1)
                    .modifier(taskDrop(on: .group(group.uuid)))
                }
                #if os(iOS)
                .swipeActions(edge: .leading) {
                    Button {
                        Motion.animate(Motion.list) { app.store.setActive(group, !group.isActive) }
                    } label: {
                        Label(group.isActive ? "Off" : "On", systemImage: group.isActive ? "pause.circle" : "play.circle")
                    }
                    .tint(group.isActive ? .gray : .green)
                }
                #endif
                .contextMenu {
                    Button {
                        Motion.animate(Motion.list) { app.store.setActive(group, !group.isActive) }
                    } label: {
                        Label(group.isActive ? "Switch Off" : "Switch On", systemImage: group.isActive ? "pause.circle" : "play.circle")
                    }
                    Button {
                        Motion.animate(Motion.list) { app.store.setFavorite(group, !group.isFavorite) }
                    } label: {
                        Label(group.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: group.isFavorite ? "star.slash" : "star")
                    }
                    Button {
                        app.groupEditor = .edit(group)
                    } label: {
                        Label("Edit Group…", systemImage: "pencil")
                    }
                    Button {
                        app.groupEditor = .subgroup(group)
                    } label: {
                        Label("New Subgroup…", systemImage: "folder.badge.plus")
                    }
                    Button(role: .destructive) {
                        groupPendingDelete = group
                    } label: {
                        Label("Delete Group…", systemImage: "trash")
                    }
                }
            }
            .onMove { source, destination in
                moveGroup(in: tree, from: source, to: destination)
            }
            Button {
                app.groupEditor = .new
            } label: {
                // An action, not a place: the accent's + in the icons' column.
                Label {
                    Text("New Group")
                        .theoFont(.body)
                } icon: {
                    IconTile(symbol: "plus", kind: .bare)
                }
                .foregroundStyle(.tint)
            }
            .buttonStyle(.borderless)
        }
    }

    /// A group dragged to another place. A subgroup dragged out of its parent's block takes the
    /// level of where it lands (beside the group above it, or inside it when it lands between a
    /// group and its first subgroup), as in Finder; within its parent's block it only moves
    /// among its siblings. Top-level groups only change their order.
    private func moveGroup(in tree: [(group: TaskGroup, level: Int)], from source: IndexSet, to destination: Int) {
        let flat = tree.map(\.group)
        var reordered = flat
        reordered.move(fromOffsets: source, toOffset: destination)
        if source.count == 1, let from = source.first, destination != from, destination != from + 1,
           tree[from].level > 0, let oldParent = flat[from].parentUUID,
           let at = reordered.firstIndex(where: { $0 === flat[from] }) {
            let moved = flat[from]
            let above: TaskGroup? = at > 0 ? reordered[at - 1] : nil
            let below: TaskGroup? = at + 1 < reordered.count ? reordered[at + 1] : nil
            let oldBlock = Set([oldParent] + GroupTree.descendants(of: oldParent, in: groups).map(\.uuid))
            let staysInside = above.map { oldBlock.contains($0.uuid) } ?? false
            if !staysInside {
                var parent: UUID? = above?.parentUUID
                if let above, let below, below.parentUUID == above.uuid { parent = above.uuid }
                if parent != moved.parentUUID { app.store.setParent(moved, parent) }
            }
        }
        app.store.reorderGroups(reordered)
    }

    /// The Tags section. On the iPad's and Mac's sidebar it folds under its heading; the
    /// iPhone's Lists page keeps it open. A function of its own, like `favoritesSection`.
    @ViewBuilder
    func tagsSection(_ tags: [String], counts tagCounts: [String: Int]) -> some View {
        if usesSelection {
            Section("Tags", isExpanded: $tagsOpen) {
                tagRows(tags, counts: tagCounts)
            }
        } else {
            Section("Tags") {
                tagRows(tags, counts: tagCounts)
            }
        }
    }

    private func tagRows(_ tags: [String], counts tagCounts: [String: Int]) -> some View {
        ForEach(tags, id: \.self) { tag in
            NavigationLink(value: SidebarItem.tag(tag)) {
                SidebarRow(
                    title: "#" + tag,
                    symbol: "number",
                    color: TheoColor.forTag(tag).color,
                    count: tagCounts[tag] ?? 0,
                    isOwn: true
                )
            }
            // On every task with it (finished ones too), in group defaults and views.
            .contextMenu {
                Button {
                    tagNewName = tag
                    tagPendingRename = tag
                } label: {
                    Label("Rename Tag…", systemImage: "pencil")
                }
                Button(role: .destructive) {
                    let onIt = usesSelection && app.selection == .tag(tag)
                    Motion.animate(Motion.list) { app.removeTagEverywhere(tag, follow: onIt) }
                } label: {
                    Label("Remove Tag from All Tasks", systemImage: "trash")
                }
            }
        }
    }

    /// The saved views. Folds like `tagsSection`.
    @ViewBuilder
    func viewsSection(counts viewCounts: [UUID: Int]) -> some View {
        if usesSelection {
            Section("Views", isExpanded: $viewsOpen) {
                viewRows(counts: viewCounts)
            }
        } else {
            Section("Views") {
                viewRows(counts: viewCounts)
            }
        }
    }

    private func viewRows(counts viewCounts: [UUID: Int]) -> some View {
        ForEach(views, id: \.uuid) { view in
            NavigationLink(value: SidebarItem.view(view.uuid)) {
                SidebarRow(
                    title: view.displayName,
                    symbol: view.isFavorite ? "star.fill" : view.symbol,
                    color: view.color.color,
                    count: viewCounts[view.uuid] ?? 0,
                    isOwn: true
                )
            }
            .contextMenu { viewMenu(view) }
        }
    }

    /// The Favorites section. A function of its own: inside `body` it made the sidebar one
    /// expression too big for Xcode 26.0's type checker.
    func favoritesSection(groups favoriteGroups: [TaskGroup], views favoriteViews: [SavedView],
                          groupCounts: [UUID?: Int], viewCounts: [UUID: Int]) -> some View {
        Section("Favorites") {
            // The first nine have ⌃⌘1–9 (Go menu), shown while ⌘ is held.
            ForEach(Array(favoriteGroups.enumerated()), id: \.element.uuid) { (index: Int, group: TaskGroup) in
                NavigationLink(value: SidebarItem.group(group.uuid)) {
                    SidebarRow(title: group.displayName, symbol: group.symbol, color: group.color.color,
                               count: groupCounts[group.uuid] ?? 0, shortcut: Self.favoriteShortcut(index),
                               isOwn: true)
                        .modifier(taskDrop(on: .group(group.uuid)))
                }
                .contextMenu {
                    Button {
                        Motion.animate(Motion.list) { app.store.setFavorite(group, false) }
                    } label: {
                        Label("Remove from Favorites", systemImage: "star.slash")
                    }
                }
            }
            ForEach(Array(favoriteViews.enumerated()), id: \.element.uuid) { (index: Int, view: SavedView) in
                NavigationLink(value: SidebarItem.view(view.uuid)) {
                    SidebarRow(title: view.displayName, symbol: view.symbol, color: view.color.color,
                               count: viewCounts[view.uuid] ?? 0,
                               shortcut: Self.favoriteShortcut(favoriteGroups.count + index), isOwn: true)
                }
                .contextMenu { viewMenu(view) }
            }
        }
    }

    /// ⌃⌘1 to ⌃⌘9 for the first nine favorites (groups first, then views, as listed).
    static func favoriteShortcut(_ index: Int) -> String? {
        index < 9 ? "⌃⌘\(index + 1)" : nil
    }

    /// The favorites in the sidebar's order, for the Go menu.
    static func favoritePages(groups: [TaskGroup], views: [SavedView]) -> [FavoritePage] {
        groups.map { FavoritePage(item: .group($0.uuid), title: $0.displayName) }
            + views.map { FavoritePage(item: .view($0.uuid), title: $0.displayName) }
    }

    /// Which favorites there are, in order, with their names: the Go menu is rebuilt when it
    /// changes.
    static func favoritesKey(groups: [TaskGroup], views: [SavedView]) -> [String] {
        groups.map { "g|\($0.uuid)|\($0.displayName)" } + views.map { "v|\($0.uuid)|\($0.displayName)" }
    }

    @ViewBuilder
    func sidebarList<Content: View>(selection: Binding<SidebarItem?>?, @ViewBuilder content: () -> Content) -> some View {
        if let selection {
            List(selection: selection, content: content)
        } else {
            List(content: content)
        }
    }

    /// A row that takes tasks dragged from the list beside it, and text dragged from another
    /// app, which becomes new tasks there (Mac and iPad; see `TaskDrag`). The iPhone's Lists
    /// page has no list beside it, so its rows take none.
    func taskDrop(on item: SidebarItem) -> TaskDropTarget {
        let model = app
        return TaskDropTarget(isEnabled: usesSelection, onDrop: { texts in
            TaskDrag.drop(texts, on: item, app: model)
        }, onText: { text in
            TaskDrag.dropText(text, on: item, app: model)
        })
    }
}

/// While tasks (or text from another app) are dragged over a sidebar row, it lights up in the
/// accent colour and fades when they move on. Dropped there, `onDrop` gets the dragged tasks'
/// texts, or `onText` the dropped text, and says whether it took them. A drop it took makes
/// the row's icon bounce once, with a light tap where there's a finger.
struct TaskDropTarget: ViewModifier {
    let isEnabled: Bool
    let onDrop: ([String]) -> Bool
    let onText: (String) -> Bool

    @State private var isTargeted = false
    /// Drops the row took: each one bounces its icon.
    @State private var drops = 0

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .contentShape(Rectangle())
                .background { highlight }
                .symbolEffect(.bounce, value: drops)
                .dropDestination(for: SidebarDropItem.self, action: { items, _ in
                    let took = take(items)
                    if took { drops += 1 }
                    return took
                }, isTargeted: { targeted in
                    // Lights up at once; fades out a little slower.
                    Motion.animate(targeted ? Motion.hover : Motion.list) { isTargeted = targeted }
                })
                .sensoryFeedback(.impact(weight: .light), trigger: drops)
        } else {
            content
        }
    }

    /// Theo's own lines move or get planned; text from elsewhere becomes tasks (several dragged
    /// texts one after the other, a line each).
    private func take(_ items: [SidebarDropItem]) -> Bool {
        var payloads: [String] = []
        var texts: [String] = []
        for item in items {
            switch item {
            case .tasks(let drag):
                payloads.append(drag.payload)
            case .text(let text):
                // A task's id as plain text (what the Matrix's tray chips carried before they
                // dragged their task like a list line) is one of Theo's own tasks, never a new
                // one titled with an id.
                if let id = UUID(uuidString: text.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    payloads.append(TaskDrag.payload([id]))
                } else {
                    texts.append(text)
                }
            }
        }
        if !payloads.isEmpty { return onDrop(payloads) }
        guard !texts.isEmpty else { return false }
        return onText(texts.joined(separator: "\n"))
    }

    @ViewBuilder
    private var highlight: some View {
        if isTargeted {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.tint)
                    .opacity(0.16)
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(.tint, lineWidth: 1.5)
            }
            .padding(.horizontal, -6)
            .padding(.vertical, -3)
            .transition(.scale(scale: 0.97).combined(with: .opacity))
        }
    }
}

private struct SidebarShortcutHintsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// ⌘ is held over the Mac's sidebar: its pages show their shortcuts instead of their counts.
    var sidebarShortcutHints: Bool {
        get { self[SidebarShortcutHintsKey.self] }
        set { self[SidebarShortcutHintsKey.self] = newValue }
    }
}

/// A line in the sidebar: the page's icon on its tile, its name, and how many open tasks it
/// holds (the number rolls when it changes, and fades in and out at zero). On the Mac, while ⌘
/// is held, the count crossfades into the page's shortcut.
struct SidebarRow: View {
    let title: String
    let symbol: String
    let color: Color
    let count: Int
    /// Something is due today or late: the count in the overdue colour, a little bolder.
    var countIsAlert = false
    /// Shown in place of the count on the Mac while ⌘ is held.
    var shortcut: String?
    /// Something you made (a group, view or tag): a round tile. Theo's own pages keep the
    /// rounded square.
    var isOwn = false
    /// A switched-off group: a pause mark before the count.
    var isPaused = false

    @Environment(\.sidebarShortcutHints) private var showsShortcutHints
    /// At accessibility sizes a long name may take a second line instead of ending in "…".
    @Environment(\.dynamicTypeSize) private var typeSize
    /// On the selected row's accent highlight (the Mac's sidebar in a key window), the alert
    /// count turns white like the title: deep orange on blue would hardly read.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        HStack {
            Label {
                Text(title)
                    .theoFont(.body)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            } icon: {
                IconTile(symbol: symbol, color: color, kind: isOwn ? .circle : .square)
            }
            Spacer(minLength: 4)
            if isPaused {
                Image(systemName: "pause.circle")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Off")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            #if os(macOS)
            // One slot for both, so the title never moves as they cross over.
            ZStack(alignment: .trailing) {
                if showsShortcutHints, let shortcut {
                    Text(shortcut)
                        .theoFont(.body)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Shortcut \(shortcut)")
                        .transition(.opacity)
                } else if count > 0 {
                    countText
                }
            }
            .frame(minWidth: 22, alignment: .trailing)
            #else
            if count > 0 {
                countText
            }
            #endif
        }
        .animation(Motion.resolved(Motion.tap), value: count == 0)
        .animation(Motion.resolved(Motion.tap), value: isPaused)
    }

    private var countText: some View {
        Text("\(count)")
            .theoFont(.body, weight: countIsAlert ? .semibold : .regular)
            .monospacedDigit()
            .rollingNumber(count)
            .foregroundStyle(countIsAlert ? (prominence == .increased ? Color.primary : Tint.todayInk) : Color.secondary)
            .transition(.opacity)
    }
}

/// The sidebar's Mail line: its count is the important mail not dealt with yet (a suggestion
/// still open, or sorted since the owner last looked at the Mail page), in the alert colour. A
/// view of its own, so only this line redraws when mail comes in.
struct MailSidebarRow: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let count = app.mail.importantCount
        SidebarRow(title: "Mail", symbol: "envelope.fill", color: .cyan, count: count, countIsAlert: count > 0, shortcut: "⇧⌘E")
    }
}

/// One of Theo's own pages as a card on the iPhone's Lists page, like the smart lists in
/// Reminders: its icon and how many open tasks it has, big, with its name under them.
struct SmartListCard: View {
    let title: String
    let symbol: String
    let color: Color
    /// nil: a page that isn't a count of tasks (Matrix, History).
    let count: Int?
    var alert = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(alignment: .top) {
                IconTile(symbol: symbol, color: color, kind: .circle, size: 1.05)
                Spacer(minLength: Space.xs)
                if let count {
                    Text("\(count)")
                        .theoFont(.title2, weight: .bold, design: .rounded)
                        .rollingNumber(count)
                        .foregroundStyle(alert ? Tint.todayInk : Color.primary)
                } else {
                    Image(systemName: "chevron.right")
                        .theoFont(.footnote, weight: .semibold)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 6)
                }
            }
            Text(title)
                .theoFont(.subheadline, weight: .semibold)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(Space.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(Palette.card))
        .contentShape(shape)
        .accessibilityElement(children: .combine)
    }
}

/// An icon on a small tile of its colour with the symbol in white, like the Settings app's: the
/// sidebar's pages and groups and the settings. Round for what you made, a rounded square for
/// Theo's own pages and settings; `bare` is the accent's symbol on its own, for an action in the
/// same column. It grows with the text (Theo's text size on the Mac, Dynamic Type elsewhere).
struct IconTile: View {
    enum Kind {
        case square, circle, bare
    }

    let symbol: String
    let color: Color
    let kind: Kind
    /// Smaller or larger than a sidebar's tile (a section heading's is a little smaller).
    var size: CGFloat = 1

    #if os(macOS)
    @Environment(\.textScale) private var scale
    #else
    @ScaledMetric(relativeTo: .body) private var scaledSide: CGFloat = 29
    #endif

    init(symbol: String, color: Color = .accentColor, kind: Kind = .square, size: CGFloat = 1) {
        self.symbol = symbol
        self.color = color
        self.kind = kind
        self.size = size
    }

    /// The Settings app's 29 pt on iPhone and iPad; System Settings' 20 pt on the Mac, times
    /// Theo's text size.
    private var side: CGFloat {
        #if os(macOS)
        20 * scale * size
        #else
        scaledSide * size
        #endif
    }

    var body: some View {
        glyph
            .frame(width: side, height: side)
            .background { backdrop }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        if kind == .bare {
            Image(systemName: symbol)
                .font(.system(size: side * 0.62))
                .foregroundStyle(.tint)
        } else {
            Image(systemName: symbol)
                .symbolVariant(.fill)
                .font(.system(size: side * (kind == .circle ? 0.5 : 0.56), weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    @ViewBuilder
    private var backdrop: some View {
        switch kind {
        case .square:
            RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
                .fill(color.gradient)
        case .circle:
            Circle()
                .fill(color.gradient)
        case .bare:
            EmptyView()
        }
    }
}

#if os(iOS)
/// The sidebar's last section on iPhone and iPad: the sync line. The iPhone's Lists page shows it
/// only when there's something to say, and then leaves no empty row. A view of its own, so a
/// change in the sync state (every save and every iCloud event) redraws only this section, not
/// the whole sidebar with its counts.
private struct SyncFooterSection: View {
    let showsDayPages: Bool

    @Environment(AppModel.self) private var app

    var body: some View {
        if showsDayPages || !app.sync.state.isQuiet(at: .now) {
            Section {
                SyncFooter(hidesWhenQuiet: !showsDayPages)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: Space.m, bottom: 0, trailing: Space.m))
            }
        }
    }
}
#endif

/// The sync state in one quiet line: under the Mac's sidebar (lined up with the line above it),
/// at the foot of the iPad's sidebar and the iPhone's Lists page, the way Mail says "Updated
/// Just Now". The cloud pulses only while Theo has been syncing for a moment, and turns into the
/// warning one when something needs a look. On the iPhone it stays out of sight while all is
/// well and the last sync is recent (`hidesWhenQuiet`).
struct SyncFooter: View {
    var hidesWhenQuiet = false

    @Environment(AppModel.self) private var app

    var body: some View {
        let sync = app.sync
        let state = sync.state
        // Redrawn every half minute, so "Synced 2 minutes ago" keeps up.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if !(hidesWhenQuiet && state.isQuiet(at: context.date)) {
                line(sync.statusText(at: context.date), state: state, pulses: sync.showsActivity)
            }
        }
        .animation(Motion.resolved(Motion.tap), value: state)
    }

    private func line(_ text: String, state: SyncState, pulses: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: state.symbolName)
                // Something to look at: the warning cloud in orange.
                .foregroundStyle(state.needsAttention ? AnyShapeStyle(Color.orange) : AnyShapeStyle(Self.ink))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.pulse, isActive: pulses)
                .accessibilityHidden(true)
            Text(text)
                .lineLimit(Self.lineLimit)
                .multilineTextAlignment(Self.textAlignment)
                .contentTransition(.opacity)
        }
        .theoFont(.caption)
        .foregroundStyle(Self.ink)
        .padding(.vertical, Self.verticalPadding)
        .frame(maxWidth: .infinity, alignment: Self.alignment)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("iCloud sync: \(text)")
    }

    #if os(macOS)
    private static let ink = HierarchicalShapeStyle.secondary
    private static let lineLimit = 1
    private static let textAlignment = TextAlignment.leading
    private static let alignment = Alignment.leading
    private static let verticalPadding: CGFloat = 2
    #else
    /// As quiet as Mail's "Updated Just Now", centred under the list; two lines at large sizes.
    private static let ink = HierarchicalShapeStyle.tertiary
    private static let lineLimit = 2
    private static let textAlignment = TextAlignment.center
    private static let alignment = Alignment.center
    private static let verticalPadding: CGFloat = 4
    #endif
}

