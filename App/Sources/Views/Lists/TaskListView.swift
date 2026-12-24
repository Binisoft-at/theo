import SwiftUI
#if os(macOS)
import AppKit
#endif
import SwiftData
import UniformTypeIdentifiers
import Accessibility
import TheoCore

/// The core list used by every page. It renders the flat row model (headings + tasks),
/// handles inline editing, drag-to-reorder across groups, swipes, context menus and
/// keyboard shortcuts.
struct TaskListView<Header: View>: View {
    let rows: [ListRow]
    var allowsReorder = true
    /// Group that receives drops when the page has no headings (single group pages).
    var defaultGroupID: UUID?
    /// New lines made here are planned for this day (Today).
    var plansFor: Date?
    /// A ranked list across groups (Today's default): dragging a line only changes how
    /// important it is, never its group, order or nesting.
    var rankOnly = false
    /// The filter the page shows (Today's chips): a new line made here gets what it asks for (the
    /// tag, a priority), so it doesn't vanish while being typed. Deadline filters take no new
    /// lines (an empty line with a date would be left behind).
    var newLines: TaskFilter = .all
    @ViewBuilder var header: () -> Header

    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.newTaskPlacement) private var placementRaw = NewTaskPlacement.bottom.rawValue
    @AppStorage(Prefs.quickEntryCollapsed) private var quickCollapsed = false
    /// The Mac's selected line is drawn in the accent's deeper shade in light mode, so its white
    /// words read; the lines themselves keep the accent. The app's own defaults, also inside
    /// the tour (its practice page has a store of its own).
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @FocusState private var focusedID: String?
    @State private var pendingEditID: String?
    /// A line left for a sheet about it (Details, Choose Date…, Tags…): it isn't thrown away
    /// for being empty, since the sheet is about to give it something.
    @State private var keptLineID: UUID?
    /// The one line shown in its editing shape (description field, ⓘ). It changes in one
    /// animated step: going from line to line, the old one closes as the new one opens, and the
    /// lines between glide instead of jumping twice.
    @State private var editingRowID: String?
    @State private var groupPendingDelete: TaskGroup?
    @State private var lastSplit: (id: String, time: Date)?
    /// The empty line a cut was pasted back into, and the cut's text (`pastesCut`).
    @State private var cutPasteLine: (id: String, text: String)?
    /// Row frames in global coordinates, for dropping the composer's + between rows.
    @State private var frames = RowFrames()
    @State private var insertAfterID: String?
    @State private var insertBeforeFirst = false
    @State private var isVisible = false
    @State private var token = UUID()
    /// The task whose quick-action panel is open (right-click on the Mac, Quick Edit on iPhone).
    @State private var actionTaskID: UUID?
    /// The rows' IDs as of the last change of the rows (see `followSelection`).
    @State private var listedIDs = ListedRowIDs()
    /// The check circle's side as Dynamic Type sizes the rows' text (see `TaskRowView`): where
    /// the insert line starts follows it.
    @ScaledMetric(relativeTo: .body) private var scaledCheck: CGFloat = 22
    #if os(macOS)
    @State private var rightClick = RightClickMonitor()
    /// The list has the keyboard: ↑ ↓, Space, Return, ⌫ and ← → act on its selection.
    @FocusState private var listFocused: Bool
    #else
    /// The page lies on Theo's canvas (`theoPageBackground`).
    @Environment(\.onTheoCanvas) private var onCanvas
    #endif

    private var placement: NewTaskPlacement { NewTaskPlacement(rawValue: placementRaw) ?? .bottom }
    private var accentChoice: AccentChoice { AccentChoice(rawValue: accentRaw) ?? .standard }

    #if os(iOS)
    /// On Theo's canvas the rows show it too, never a plain white or black of the system's own.
    /// While selecting, a picked line (`id`) gets a wash of the accent on the same paper, with
    /// its selection circle, instead of the system's cold grey. nil: the list's own.
    private func rowFill(_ id: String?) -> Color? {
        guard onCanvas else { return nil }
        if app.isSelecting, let id, app.selectedRowIDs.contains(id) { return accentChoice.color.opacity(0.16) }
        return Palette.canvas
    }
    #endif

    /// A row to bring into view (a new line, a revealed task).
    @State private var scrollTarget: String?

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: scrollTarget) { _, id in
                    guard let id else { return }
                    Motion.animate(Motion.layout) { proxy.scrollTo(id) }
                    scrollTarget = nil
                }
                .onChange(of: app.selectedRowIDs) { _, ids in
                    // One row picked from elsewhere (In Theo zeigen, search, a banner): into view.
                    guard ids.count == 1, let id = ids.first, rows.contains(where: { $0.id == id }) else { return }
                    // Only as far as needed (none for a row in view), and gliding.
                    Motion.animate(Motion.layout) { proxy.scrollTo(id) }
                }
        }
    }

    /// What the list selects. iPhone and iPad: only while selecting (⋯ → Select). Otherwise a
    /// tap beside a line's text picked the line, and its gray stayed until another was tapped.
    private var listSelection: Binding<Set<String>>? {
        @Bindable var app = app
        #if os(iOS)
        return app.isSelecting ? $app.selectedRowIDs : nil
        #else
        return $app.selectedRowIDs
        #endif
    }

    /// The list with what differs between iPhone/iPad and the Mac (split from `list`, so the
    /// compiler checks two shorter chains instead of one very long one).
    private var platformList: some View {
        return List(selection: listSelection) {
            header()
                #if os(macOS)
                // The accent itself inside the list (rings, check circles); only the selection
                // takes the deeper shade (see below).
                .tint(accentChoice.color)
                #else
                .listRowBackground(rowFill(nil))
                #endif
                .listRowSeparator(.hidden)
                .selectionDisabled()
            // Each row with its place in `rows`, so a row finds its neighbours without a search
            // (the swipe actions ask for the line above while the list draws). The ID stays the
            // row's own, so lines keep their identity and animations when the rows change.
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                decoratedRow(row, index: index)
                    #if os(macOS)
                    .tint(accentChoice.color)
                    #else
                    .listRowBackground(rowFill(row.id))
                    #endif
            }
            .onMove(perform: allowsReorder ? move : nil)
            // Text dragged in from another app (Mail, Notes, Safari) becomes lines where it's
            // dropped, on the Mac and the iPad (the iPhone's lists take no drops). Pages that
            // compute their lines take none.
            .onInsert(of: TaskDrag.isAvailable ? droppableTypes : []) { index, providers in
                receiveDrop(at: index, providers)
            }
        }
        #if os(iOS)
        .listStyle(.plain)
        // iPad: lines keep a readable width instead of running across the whole page.
        .modifier(ReadableListMargins())
        // Rows as tall as their content: their edges are where the dividers are.
        .environment(\.defaultMinListRowHeight, 1)
        .environment(\.editMode, .constant(app.isSelecting ? .active : .inactive))
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if let task = focusedTask {
                    keyboardTools(task)
                }
            }
            if app.isSelecting {
                ToolbarItemGroup(placement: .topBarLeading) {
                    selectAllButton
                    selectMenu
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { app.endSelection() }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if app.isSelecting {
                SelectionBar(rows: rows)
            }
        }
        #else
        .listStyle(.inset)
        // The selected line's highlight: the accent's deeper shade in light mode (white words
        // on Notes Yellow are hard to read); the same accent in dark mode.
        .tint(accentChoice.ink)
        .environment(\.defaultMinListRowHeight, 1)
        // Esc in a line, a page picked from the Go menu or a search sent hands the keyboard back
        // here (`AppModel.wantsListFocus`).
        .focused($listFocused)
        // A readable width on a big screen: lines don't stretch across the whole window.
        .frame(maxWidth: ReadableWidth.mac)
        .frame(maxWidth: .infinity)
        // The window the list is in: its right-click watcher only takes clicks there.
        .background(ListWindowReader(monitor: rightClick))
        .contextMenu(forSelectionType: String.self) { ids in
            selectionMenu(ids)
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first, let task = lookupTask(id) {
                beginEdit(task)
            }
        }
        .onDeleteCommand {
            Motion.animate(Motion.list) { app.delete(app.selectedTasks) }
        }
        .onKeyPress(.space) {
            guard focusedID == nil else { return .ignored }
            let tasks = app.selectedTasks
            guard !tasks.isEmpty else { return .ignored }
            let done = !tasks.allSatisfy(\.isDone)
            // Checking off moves the selection on to the next open line.
            let next = done ? nextOpenRow(afterChecking: tasks) : nil
            Motion.animate(Motion.list) { app.markDone(tasks, done) }
            if let next { app.selectedRowIDs = [next] }
            return .handled
        }
        .onKeyPress(.return) {
            guard focusedID == nil, app.selectedTasks.count == 1, let task = app.selectedTasks.first else { return .ignored }
            beginEdit(task)
            return .handled
        }
        .onKeyPress(.rightArrow) { foldKey(unfold: true) }
        .onKeyPress(.leftArrow) { foldKey(unfold: false) }
        #endif
    }

    private var list: some View {
        platformList
        .modifier(ListClipboard(copyText: selectionText, cut: cutSelection, paste: { pasteFromClipboard($0) }))
        .onChange(of: rowsSignature) {
            let newIDs = rows.map(\.id)
            followSelection(from: listedIDs.ids, to: newIDs)
            listedIDs.ids = newIDs
            if isVisible, app.insertHandlerOwner == token { app.rowIDsOnScreen = Set(newIDs) }
        }
        .onChange(of: focusedID) { oldValue, newValue in
            if newValue != nil { ShotLog.note("line typed in") }
            if let newValue, newValue == pendingEditID { pendingEditID = nil }
            // The editing shape follows the cursor (also a click straight into a title); with no
            // cursor and no line waiting for it, every line is back to its plain shape.
            let focusedRow = newValue.flatMap(lookupTask)?.rowID
            if focusedRow != nil || pendingEditID == nil, focusedRow != editingRowID {
                Motion.animate(Motion.list) { editingRowID = focusedRow }
            }
            if isVisible {
                let editing = newValue.flatMap(lookupTask)
                // Its title as typing begins (also kept between its title and its description).
                if editing?.uuid != app.editingTaskID { app.editingTaskTitle = editing?.trimmedTitle }
                app.editingTaskID = editing?.uuid
            } else if newValue == nil, let left = oldValue.flatMap(lookupTask)?.uuid, app.editingTaskID == left {
                // The cursor left this list's line after the page went (a tab switch): the
                // bottom bars, hidden on iPhone while a line is typed in, come back.
                app.editingTaskID = nil
            }
            if let oldValue, oldValue != newValue, let task = lookupTask(oldValue) {
                // Between a line's title and its description it's still the same line.
                let staysOnLine = newValue.flatMap(lookupTask)?.uuid == task.uuid
                if !staysOnLine {
                    let kept = keptLineID == task.uuid
                    keptLineID = nil
                    // An empty line closes up and the lines below glide back; a line its typed
                    // shortcuts moved glides to its new place.
                    Motion.animate(Motion.list) {
                        app.store.applyInlineShortcuts(task)
                        if !kept { app.store.discardIfEmpty(task) }
                    }
                }
                // Leaving a line saves it at once, so it syncs to the other devices right away.
                app.store.save()
            }
        }
        .onChange(of: app.pendingEditTaskID) { _, id in
            // Only the list on screen takes it (other tabs' lists stay alive on iPhone).
            guard isVisible, let id, let task = app.store.task(id: id) else { return }
            app.pendingEditTaskID = nil
            beginEdit(task)
        }
        .onChange(of: app.isSelecting) { _, selecting in
            if selecting { focusedID = nil }
        }
        .onAppear {
            isVisible = true
            listedIDs.ids = rows.map(\.id)
            registerInsertHandler()
            #if os(macOS)
            startRightClick()
            takeListFocusIfAsked(appearing: true)
            #else
            takeLineCursorIfAsked()
            #endif
            runInsertDemoIfAsked()
        }
        #if os(macOS)
        .onChange(of: app.wantsListFocus) { _, wants in
            if wants { takeListFocusIfAsked() }
        }
        #else
        .onChange(of: app.lineCursorRequest) { takeLineCursorIfAsked() }
        #endif
        // The bottom bar's ⌘V of a cut follows the day and the group the page shows now.
        .onChange(of: plansFor) { if isVisible { registerInsertHandler() } }
        .onChange(of: defaultGroupID) { if isVisible { registerInsertHandler() } }
        .onChange(of: app.checkRequest) { _, request in
            // The list whose rows Mark as Done saw (`AppModel.rowIDsOnScreen`) takes it.
            guard isVisible, app.insertHandlerOwner == token, let request else { return }
            app.checkRequest = nil
            checkOff(request)
        }
        .onDisappear {
            finishTypingOnLeave()
            #if os(macOS)
            rightClick.stop()
            #endif
            isVisible = false
            if app.insertHandlerOwner == token {
                app.insertHandler = nil
                app.insertHandlerOwner = nil
                app.cutPasteHandler = nil
                app.rowIDsOnScreen = []
            }
            // Typing here ended with the page: the bottom bars come back (iPhone hides them
            // while a line is typed in). Only this list's own line, not another list's.
            if let mine = focusedID.flatMap(lookupTask)?.uuid, app.editingTaskID == mine {
                app.editingTaskID = nil
            }
        }
        // The line glides from gap to gap under the finger instead of blinking.
        .modifier(InsertDragTracker(isVisible: isVisible, target: insertionPoint(at:),
                                    afterID: $insertAfterID, beforeFirst: $insertBeforeFirst))
        // A light tick for every gap the dragged + passes, like a picker's detents.
        .sensoryFeedback(.selection, trigger: insertAfterID) { (_: String?, new: String?) -> Bool in new != nil }
        .onChange(of: app.moveRequest) { _, request in
            guard isVisible, let request, let task = lookupTask("t-" + request.taskID.uuidString) else { return }
            app.moveRequest = nil
            moveVisible(task, request.up ? .up : .down)
        }
        .onChange(of: app.indentRequest) { _, request in
            guard isVisible, let request, let task = lookupTask("t-" + request.taskID.uuidString) else { return }
            app.indentRequest = nil
            if request.delta > 0 {
                makeSubtaskOfLineAbove(task)
            } else {
                Motion.animate(Motion.list) { app.store.indent(task, by: -1) }
            }
        }
        .confirmationDialog(
            "Delete Group",
            isPresented: Binding(get: { groupPendingDelete != nil }, set: { if !$0 { groupPendingDelete = nil } }),
            titleVisibility: .visible,
            presenting: groupPendingDelete
        ) { group in
            Button("Delete Group and Its Open Tasks", role: .destructive) {
                app.leaveDeletedGroup(group.uuid)
                app.store.deleteGroup(group, keepTasks: false)
                let model = self.app
                model.show("Deleted “\(group.displayName)”", symbol: "trash.fill") {
                    model.store.restoreGroup(group)
                }
            }
            Button("Delete Group, Keep Open Tasks") {
                app.leaveDeletedGroup(group.uuid)
                app.store.deleteGroup(group, keepTasks: true)
                let model = self.app
                // Undo brings the group back with its tasks and subgroups.
                model.show("Deleted “\(group.displayName)” · tasks moved to Quick Entry", symbol: "tray.and.arrow.down.fill") {
                    model.store.restoreGroup(group)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text(GroupTree.deleteMessage(for: group))
        }
    }

    // MARK: - Rows

    /// One row with its frame tracking, drop lines, what it carries when dragged out of the list
    /// and (on the Mac) the hover insert zone. `index` is its place in `rows`.
    /// A function of its own, with small typed steps, so the type checker stays fast.
    private func decoratedRow(_ row: ListRow, index: Int) -> some View {
        let leading: CGFloat = lineLeading(row)
        let isFirst: Bool = index == 0
        let linesBelow: Bool = insertAfterID == row.id
        let linesAbove: Bool = insertBeforeFirst && isFirst
        let provider: (() -> NSItemProvider?)? = dragProvider(for: row)
        let insets: EdgeInsets? = rowInsets(row)
        let hiddenSeparators: VerticalEdge.Set = hiddenSeparatorEdges(row, index: index)
        let tracked = rowView(row, index: index)
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                frames.byID[row.id] = frame
            }
            // A row scrolled out of view keeps no stale position for drops.
            .onDisappear { frames.byID[row.id] = nil }
        let lined = tracked
            .overlay(alignment: .bottom) {
                if linesBelow { InsertionLine(leading: leading, edge: .bottom) }
            }
            .overlay(alignment: .top) {
                if linesAbove { InsertionLine(leading: leading, edge: .top) }
            }
        // Near a divider it lights up with a + tab; a click on the tab adds a task (or
        // subtask) right there. A click anywhere else on the row still selects it.
        // Only a task as the first row offers its top edge: above a heading there's
        // no section for a new line to join.
        let offersTop: Bool = row.task != nil && isFirst
        let hoverZone = HoverInsertZone(leading: leading, offersTop: offersTop) { edge in
            if edge == .top {
                insertTask(between: (above: rowBefore(row), below: row), entry: nil)
            } else {
                insertTask(between: (above: row, below: rowAfter(row)), entry: nil)
            }
        }
        #if os(macOS)
        let carried = lined.modifier(hoverZone).itemProvider(provider)
        #else
        // The iPad's pointer (a trackpad, a mouse, Apple Pencil hovering) gets it too; an
        // iPhone has nothing that hovers.
        let carried = Group {
            if Self.isPad {
                lined.modifier(hoverZone)
            } else {
                lined
            }
        }
        .itemProvider(provider)
        #endif
        // The row's place in the list last, on the outside of everything above, where the list
        // reads them: no margins above or below (its edges are its dividers) and which of its
        // dividers show.
        return carried
            .listRowInsets(insets)
            .listRowSeparator(.hidden, edges: hiddenSeparators)
    }

    /// A row's margins in the list: none above or below (a task's own padding sets its height,
    /// so its edges are where the dividers are), the same at the sides for tasks and headings.
    /// Placeholders keep the list's own.
    private func rowInsets(_ row: ListRow) -> EdgeInsets? {
        if case .placeholder = row { return nil }
        return EdgeInsets(top: 0, leading: Self.rowInset, bottom: 0, trailing: Self.rowInset)
    }

    /// The dividers a row hides: headings and placeholders all of theirs, and the first task
    /// under a heading the one above it, so a section reads heading, then its tasks.
    private func hiddenSeparatorEdges(_ row: ListRow, index: Int) -> VerticalEdge.Set {
        switch row {
        case .header, .placeholder:
            return .all
        case .task:
            guard index > 0 else { return .top }
            if case .header = rows[index - 1] { return .top }
            return []
        }
    }

    /// A task line dragged onto the sidebar (Mac and iPad) carries its task, or every selected
    /// line on this list when it's one of them (see `TaskDrag`). Within the list a drag still
    /// reorders (`move`). Headings and placeholders carry nothing, and neither does a line being
    /// edited, so dragging across its text still selects text.
    private func dragProvider(for row: ListRow) -> (() -> NSItemProvider?)? {
        guard TaskDrag.isAvailable, let task = row.task, !isEditing(task) else { return nil }
        return {
            TaskDrag.itemProvider(for: draggedIDs(task), text: draggedText(task))
        }
    }

    /// What another app (Notes, Mail) gets from the drag: the dragged lines as text, a line
    /// dragged on its own with its subtasks, as Copy gives them. On the Mac each of several
    /// selected lines hands over its own line (the system collects one item per line), nested
    /// under the shallowest dragged one; on the iPad one drag carries them all.
    private func draggedText(_ task: TaskItem) -> String {
        let ids = Set(draggedIDs(task))
        let dragged = rows.compactMap { row -> (task: TaskItem, depth: Int)? in
            guard case .task(let listed, let depth, _) = row, ids.contains(listed.uuid) else { return nil }
            return (listed, depth)
        }
        #if os(macOS)
        if ids.count > 1 {
            guard let own = dragged.first(where: { $0.task.uuid == task.uuid }) else { return "" }
            return TaskDrag.text([own], baseDepth: dragged.map(\.depth).min())
        }
        #endif
        return TaskDrag.text(TaskDrag.blocks(dragged, store: app.store).lines)
    }

    /// ⌘C on the list (no line being edited): the selected lines as text, nested as shown, each
    /// with the lines nested under it (as Cut takes them).
    private func selectionText() -> String {
        let selected = app.selectedRowIDs
        guard focusedID == nil, !selected.isEmpty else { return "" }
        return TaskDrag.text(TaskDrag.blocks(rows.compactMap { row -> (task: TaskItem, depth: Int)? in
            guard case .task(let listed, let depth, _) = row, selected.contains(listed.rowID) else { return nil }
            return (listed, depth)
        }, store: app.store).lines)
    }

    /// Where pasted or dropped lines go (see `paste`).
    private enum PasteTarget {
        /// ⌘V: below the last selected line, or at the end of the list when none is.
        case selection
        /// Text dropped on the list: right below this row (a line, or a section's heading), or
        /// at the top of the list (nil).
        case below(ListRow?)
    }

    /// ⌘V on the list (no line being edited).
    private func pasteFromClipboard(_ text: String) {
        paste(text, below: .selection)
    }

    /// ⌘X on the list (no line being edited): the selected lines as text for the clipboard,
    /// each with every line nested under it (folded ones too: they're deleted with it), then
    /// they're deleted. The toast offers Undo, as for ⌫.
    private func cutSelection() -> String {
        let selected = app.selectedRowIDs
        guard focusedID == nil, !selected.isEmpty else { return "" }
        // Depths as listed, the nested lines below at their depth under it.
        let cut = TaskDrag.blocks(rows.compactMap { row -> (task: TaskItem, depth: Int)? in
            guard case .task(let task, let depth, _) = row, selected.contains(task.rowID) else { return nil }
            return (task, depth)
        }, store: app.store)
        let lines = cut.lines
        guard !lines.isEmpty else { return "" }
        let text = TaskDrag.text(lines)
        let tasks = lines.map(\.task)
        // ⌘V with this text brings these lines back (`paste`).
        app.lastCut = CutMark(text: text, rootIDs: cut.heads.map(\.uuid), lineIDs: tasks.map(\.uuid))
        let model = app
        // Once the clipboard has the text.
        Task { @MainActor in
            Motion.animate(Motion.list) { model.delete(tasks) }
        }
        return text
    }

    /// Lines pasted (⌘V) or dropped on the list, read as the bottom bar reads a pasted list: they
    /// go where `target` says. Indented lines become subtasks; marks, tags and deadlines typed in
    /// a line count (a day alone stays text, `parseListLine`); ticked-off lines are left out. The
    /// toast offers Undo. ⌘V of what ⌘X just cut brings those lines themselves back instead.
    private func paste(_ text: String, below target: PasteTarget) {
        var anchor: TaskItem?
        // Dropped under a heading or above the first line: the first line goes to the top of
        // that section (`topGroupID`), the others follow it.
        var startsAtTop = false
        var topGroupID: UUID?
        switch target {
        case .selection:
            let selected = app.selectedRowIDs
            anchor = rows.last(where: { row in
                guard let listed = row.task else { return false }
                return selected.contains(listed.rowID)
            })?.task
        case .below(let row):
            switch row {
            case .task(let task, _, _)?:
                anchor = task
            case .header(let info)?:
                if info.kind.acceptsTasks {
                    startsAtTop = true
                    topGroupID = info.kind.groupID
                }
            case .placeholder?:
                break
            case nil:
                startsAtTop = true
                topGroupID = rows.first(where: { $0.task != nil })?.task?.groupID ?? defaultGroupID
            }
        }
        // ⌘V goes below the selected line, so into its group (none selected: the page's own). Right
        // after ⌘X, while the line the Mac selected then is still the only one selected here, the cut
        // lines go back to their own groups.
        let followed = app.lastCut?.followRowID
        let putsBack = followed != nil && anchor?.rowID == followed && app.selectedRowIDs.count == 1
        // Nothing selected on a page that isn't one group's list (a day, a tag, a search): the cut
        // lines go back to their own groups too (and onto the day's plan on a day's page).
        let keepsOwn = putsBack || (anchor == nil && cutKeepsGroups)
        if case .selection = target, pasteCut(text, toGroup: anchor != nil ? anchor?.groupID : defaultGroupID, keepsGroups: keepsOwn) {
            return
        }
        let lines = QuickEntryBar.openLines(Composer.lines(text))
        guard !lines.isEmpty else { return }
        let refs = GroupTree.ordered(app.store.liveGroups()).map { item in
            QuickParser.GroupRef(id: item.group.uuid, name: item.group.displayName, parentID: item.group.parentUUID)
        }
        var parents: [TaskItem] = []
        var created: [TaskItem] = []
        let store = app.store
        Motion.animate(Motion.list) {
            // One save for the whole list, not several for each line.
            store.holdingSaves {
                for line in lines {
                    var entry = QuickParser.parseListLine(line.title, groups: refs, now: app.dayStart)
                    guard !entry.title.isEmpty else { continue }
                    let new: TaskItem
                    if line.level > 0, line.level <= parents.count {
                        new = store.addSubtask(entry, to: parents[line.level - 1])
                    } else if let above = anchor, entry.groupID == nil || entry.groupID == above.groupID {
                        new = store.insertSibling(after: above, title: entry.title)
                        applyTyped(entry, to: new)
                        anchor = new
                    } else if startsAtTop, entry.groupID == nil || entry.groupID == topGroupID {
                        entry.groupID = topGroupID
                        new = store.addTask(entry, defaultGroupID: topGroupID, placement: .top)
                        anchor = new
                    } else {
                        if entry.groupID == nil { entry.groupID = defaultGroupID }
                        new = store.addTask(entry, defaultGroupID: defaultGroupID, placement: .bottom)
                    }
                    if line.level == 0, let plansFor, entry.plannedDay == nil { store.plan([new], for: plansFor) }
                    parents = Array(parents.prefix(line.level)) + [new]
                    created.append(new)
                }
                store.save()
            }
        }
        guard !created.isEmpty else { return }
        let pasted = Set(created.filter { $0.indent == 0 || created.count == 1 }.map(\.rowID))
        #if os(iOS)
        // iPhone and iPad select only in Select mode: no hidden selection for the menus to act on.
        if app.isSelecting { app.selectedRowIDs = pasted }
        #else
        app.selectedRowIDs = pasted
        #endif
        app.show(created.count == 1 ? "Pasted 1 line" : "Pasted \(created.count) lines", symbol: "doc.on.clipboard") {
            Motion.animate(Motion.list) { store.purge(created) }
        }
    }

    /// ⌘V of the text the last ⌘X put on the clipboard, while every cut line is still in Recently
    /// Deleted: the lines themselves come back (finished steps, Power Hours, deadlines,
    /// descriptions, reminders and numbers as they were), filed at the bottom of `groupID`, or
    /// where they were when that's their group (`keepsGroups`: each where it was). False when the
    /// text is anything else (another app's, edited, a second ⌘V): then it's pasted as new lines.
    private func pasteCut(_ text: String, toGroup groupID: UUID?, keepsGroups: Bool = false) -> Bool {
        guard let mark = app.lastCut, TaskClipboard.sameText(text, mark.text) else { return false }
        let store = app.store
        let lines = mark.lineIDs.compactMap { store.task(id: $0) }
        guard lines.count == mark.lineIDs.count, lines.allSatisfy({ $0.deletedAt != nil }) else { return false }
        app.lastCut = nil
        let roots = mark.rootIDs.compactMap { store.task(id: $0) }
        var moved = false
        Motion.animate(Motion.list) {
            store.restore(lines)
            // Pasted on a day's page: on that day's plan, as pasted lines are.
            if let plansFor {
                let unplanned = roots.filter { !$0.isDone && !$0.isPlanned(for: plansFor) }
                if !unplanned.isEmpty { store.plan(unplanned, for: plansFor) }
            }
            // Its toast offers Undo (back where they were before the cut).
            let moving: [TaskItem] = keepsGroups ? [] : roots.filter { $0.groupID != groupID }
            if !moving.isEmpty {
                app.move(moving, toGroup: groupID)
                moved = true
            }
        }
        if !moved {
            let model = app
            app.show("Put back " + Counted.text(roots.count, "task"), symbol: "arrow.uturn.backward") {
                Motion.animate(Motion.list) { _ = store.delete(lines) }
                // Cut again: ⌘V brings these same lines back once more (the line the Mac
                // selects then is noted afresh, `followSelection`).
                var again = mark
                again.followRowID = nil
                model.lastCut = again
            }
        }
        #if os(iOS)
        if app.isSelecting { app.selectedRowIDs = Set(roots.map(\.rowID)) }
        #else
        app.selectedRowIDs = Set(roots.map(\.rowID))
        #endif
        return true
    }

    /// A page that isn't one group's list (a day, a tag, a search): the cut lines pasted with no
    /// line picked (⌘V with none selected, the bottom bar) go back to their own groups.
    private var cutKeepsGroups: Bool { plansFor != nil || !acceptsInserts }

    /// ⌘V into an empty line of what the last ⌘X cut (`TaskRowView.onPasteCut`, the Mac): the cut
    /// lines themselves come back, into this line's group, instead of new ones made from the
    /// text. The empty line goes once the cursor leaves it, and the keys go back to the list.
    private func pastesCut(title: String, rest: [String], into task: TaskItem) -> Bool {
        // The same paste handed over once more as the field lets go of it: done already.
        if let done = cutPasteLine, done.id == task.rowID, TaskClipboard.isCutText(title: title, rest: rest, cut: done.text) {
            return true
        }
        guard let mark = app.lastCut, TaskClipboard.isCutText(title: title, rest: rest, cut: mark.text),
              pasteCut(mark.text, toGroup: task.groupID) else { return false }
        cutPasteLine = (task.rowID, mark.text)
        focusedID = nil
        #if os(macOS)
        returnKeysToList()
        #endif
        return true
    }

    /// The tasks a drag of `task` takes, read when the drag starts: the selected lines on this
    /// list in their order when it's one of several selected, else just this one.
    private func draggedIDs(_ task: TaskItem) -> [UUID] {
        let selected = app.selectedRowIDs
        guard selected.count > 1, selected.contains(task.rowID) else { return [task.uuid] }
        return rows.compactMap { row -> UUID? in
            guard let listed = row.task, selected.contains(listed.rowID) else { return nil }
            return listed.uuid
        }
    }

    @ViewBuilder
    private func rowView(_ row: ListRow, index: Int) -> some View {
        switch row {
        case .header(let info):
            SectionHeaderRow(
                info: info,
                today: app.dayStart,
                onToggleCollapse: { toggleCollapse(info) },
                onAdd: addAction(for: info)
            )
            .selectionDisabled()
            .moveDisabled(!(allowsReorder && isGroup(info)))
            .contextMenu { headerMenu(info) }

        case .task(let task, let depth, let style):
            TaskRowView(
                task: task,
                depth: depth,
                style: style,
                today: app.dayStart,
                // The field stays while it still has the cursor: when Return moves editing to a
                // new line, the old one lets go only once the new one has it, so the keyboard
                // doesn't drop and come back in between.
                isEditing: isEditing(task) || focusedID == task.rowID,
                focus: $focusedID,
                onToggle: {
                    // Ticking off the line being typed in ends typing there (no cursor left in a
                    // finished line, no keyboard over the list).
                    if isEditing(task) { focusedID = nil }
                    app.toggle(task)
                },
                onBeginEdit: {
                    #if os(iOS)
                    // A finished line can't be typed in: a tap shows its details instead of
                    // doing nothing.
                    if task.isDone && !app.isSelecting {
                        app.showDetails(task)
                        return
                    }
                    #endif
                    beginEdit(task)
                },
                onSplit: { split(task, $0) },
                onInfo: {
                    leaveLine(keeping: task)
                    app.showDetails(task)
                },
                onIndent: { delta in
                    if delta > 0 {
                        makeSubtaskOfLineAbove(task)
                    } else {
                        Motion.animate(Motion.list) { app.store.indent(task, by: -1) }
                    }
                },
                onDeleteEmpty: { deleteEmptyLine(task) },
                onMoveFocus: { moveEditing(from: task, by: $0) },
                onToggleSubtasks: {
                    Motion.animate(Motion.list) { app.toggleSubtasks(task) }
                },
                // VoiceOver, Switch Control and Voice Control: Move Up / Move Down where a drag
                // could move the line (the rule of `moveDisabled` below).
                onMove: allowsReorder && !task.isDone && !(rankOnly && depth > 0)
                    ? { (direction: TaskStore.Direction) in moveByAction(task, direction) } : nil,
                onPasteCut: { title, rest in pastesCut(title: title, rest: rest, into: task) }
            )
            // On a ranked list a subtask snaps back under its parent anyway.
            .moveDisabled(!allowsReorder || task.isDone || isEditing(task) || (rankOnly && depth > 0))
            .popover(isPresented: Binding(get: { actionTaskID == task.uuid }, set: { if !$0 { actionTaskID = nil } }), arrowEdge: .top) {
                TaskActionPanel(tasks: actionTargets(for: task)) { actionTaskID = nil }
                    .presentationCompactAdaptation(.popover)
            }
            // Swipe right: tuck under the line above (or take a subtask back out). On a
            // subtask Outdent comes first, so a full swipe takes it out as the tour says.
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                #if os(iOS)
                if depth > 0 {
                    Button {
                        Motion.animate(Motion.list) { app.store.indent(task, by: -1) }
                    } label: {
                        Label("Outdent", systemImage: "arrow.turn.up.left")
                    }
                    .tint(.gray)
                }
                #endif
                if let parent = lineAbove(task, at: index) {
                    Button {
                        Motion.animate(Motion.list) { app.store.makeSubtask(task, of: parent) }
                    } label: {
                        Label("Subtask", systemImage: "increase.indent")
                    }
                    .tint(.indigo)
                }
                // Where it was left, one swipe away.
                if !task.isDone {
                    Button {
                        app.standTask = task
                    } label: {
                        Label("Stand", systemImage: "flag.checkered")
                    }
                    .tint(.orange)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: Self.fullSwipeLeft(depth: depth)) {
                #if os(macOS)
                // Two fingers on the trackpad: swipe right indents, swipe left outdents.
                if depth > 0 {
                    Button {
                        Motion.animate(Motion.list) { app.store.indent(task, by: -1) }
                    } label: {
                        Label("Outdent", systemImage: "arrow.turn.up.left")
                    }
                    .tint(.indigo)
                }
                #endif
                Button(role: .destructive) {
                    Motion.animate(Motion.list) { app.delete([task]) }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                if !task.isDone {
                    // Onto today's plan from any page; once it's on today, on to tomorrow's.
                    if task.isPlanned(for: app.dayStart) {
                        Button {
                            Motion.animate(Motion.list) { app.deferToTomorrow([task]) }
                        } label: {
                            Label("Tomorrow", systemImage: "moon.zzz.fill")
                        }
                        .tint(.indigo)
                    } else {
                        Button {
                            Motion.animate(Motion.list) { app.plan([task], for: app.dayStart) }
                        } label: {
                            Label("Today", systemImage: "sun.max.fill")
                        }
                        .tint(.orange)
                    }
                    if let due = task.dueLocal, DateText.dayDelta(due, today: app.dayStart) < 0 {
                        Button {
                            Motion.animate(Motion.list) { app.store.postpone([task], days: 1, today: app.dayStart) }
                        } label: {
                            Label("+1 Day", systemImage: "calendar.badge.plus")
                        }
                        .tint(.blue)
                    } else {
                        Button {
                            app.dateBatch = TaskBatch(tasks: [task])
                        } label: {
                            Label("Deadline", systemImage: "calendar")
                        }
                        .tint(.blue)
                    }
                }
            }
            #if os(iOS)
            .contextMenu {
                TaskMenuItems(tasks: [task], onEdit: { beginEdit(task) }, onQuickEdit: { actionTaskID = task.uuid },
                              onMove: { moveVisible(task, $0) }, onIndent: { makeSubtaskOfLineAbove(task) },
                              showsEdgeMoves: allowsReorder && !rankOnly)
            }
            #endif

        case .placeholder(_, let text):
            Text(text)
                .theoFont(.callout)
                .foregroundStyle(.tertiary)
                .padding(.leading, 30)
                .selectionDisabled()
                .moveDisabled(true)
        }
    }

    private func isGroup(_ info: SectionHeaderInfo) -> Bool {
        if case .group = info.kind { return true }
        return false
    }

    private func addAction(for info: SectionHeaderInfo) -> (() -> Void)? {
        guard info.kind.acceptsTasks else { return nil }
        let groupID = info.kind.groupID
        return { addBlank(groupID: groupID) }
    }

    @ViewBuilder
    private func headerMenu(_ info: SectionHeaderInfo) -> some View {
        switch info.kind {
        case .group(let group):
            Button {
                addBlank(groupID: group.uuid)
            } label: {
                Label("Add Task", systemImage: "plus")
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
            Button {
                app.open(.group(group.uuid))
            } label: {
                Label("Open as Page", systemImage: "arrow.up.forward.square")
            }
            completeShownButton(info)
            Divider()
            Button(role: .destructive) {
                groupPendingDelete = group
            } label: {
                Label("Delete Group…", systemImage: "trash")
            }
        case .quickEntry:
            Button {
                addBlank(groupID: nil)
            } label: {
                Label("Add Task", systemImage: "plus")
            }
            completeShownButton(info)
        case .label:
            EmptyView()
        }
    }

    /// A header's Complete finishes only the open lines shown under it (on Today, a group's
    /// tasks for today, not all of them), with Undo. Hidden when none are shown.
    @ViewBuilder
    private func completeShownButton(_ info: SectionHeaderInfo) -> some View {
        let shown = openTasksShown(under: info)
        if !shown.isEmpty {
            Button {
                app.complete(shown)
            } label: {
                Label(shown.count == 1 ? "Complete 1 Task" : "Complete \(shown.count) Shown", systemImage: "checkmark.circle")
            }
        }
    }

    /// The open lines listed under a header, up to the next header (ongoing ones never finish).
    /// A folded section lists none.
    private func openTasksShown(under info: SectionHeaderInfo) -> [TaskItem] {
        let headerID = ListRow.header(info).id
        guard let index = rows.firstIndex(where: { $0.id == headerID }) else { return [] }
        var shown: [TaskItem] = []
        for row in rows[(index + 1)...] {
            switch row {
            case .header:
                return shown
            case .placeholder:
                continue
            case .task(let task, _, _):
                if !task.isDone && !task.isOngoing { shown.append(task) }
            }
        }
        return shown
    }

    @ViewBuilder
    private func selectionMenu(_ ids: Set<String>) -> some View {
        let tasks = ids.compactMap { lookupTask($0) }.inManualOrder()
        if tasks.count == 1, let task = tasks.first {
            // Move Up / Down and Indent by the lines shown, as on iPhone (ranked pages don't
            // show the stored order).
            TaskMenuItems(tasks: tasks, onEdit: { beginEdit(task) },
                          onMove: { moveVisible(task, $0) }, onIndent: { makeSubtaskOfLineAbove(task) },
                          showsEdgeMoves: allowsReorder && !rankOnly)
        } else if !tasks.isEmpty {
            TaskMenuItems(tasks: tasks)
        } else if let id = ids.first, let info = headerInfo(forRowID: id) {
            headerMenu(info)
        }
    }

    #if os(iOS)
    /// The bar above the keyboard while a line is being edited.
    @ViewBuilder
    private func keyboardTools(_ task: TaskItem) -> some View {
        Button {
            focusedID = focusedID == TaskRowView.notesFocusID(task) ? task.rowID : TaskRowView.notesFocusID(task)
        } label: {
            Image(systemName: "text.alignleft")
        }
        .accessibilityLabel("Description")
        Button {
            Motion.animate(Motion.list) { app.store.indent(task, by: -1) }
        } label: {
            Image(systemName: "decrease.indent")
        }
        .accessibilityLabel("Outdent")
        Button {
            makeSubtaskOfLineAbove(task)
        } label: {
            Image(systemName: "increase.indent")
        }
        .accessibilityLabel("Make Subtask")
        Button {
            Motion.animate(Motion.list) { app.addSubtask(to: task) }
        } label: {
            Image(systemName: "arrow.turn.down.right")
        }
        .accessibilityLabel("Add Subtask")
        PriorityButton(priority: task.priority) { level in
            changeEditedLine(task) { app.store.setPriority([task], level) }
        }
        Menu {
            ForEach(PowerHours.presets, id: \.self) { value in
                Button(PowerHours.format(value)) { changeEditedLine(task) { app.store.setEstimate([task], value) } }
            }
            Button {
                leaveLine(keeping: task)
                app.showDetails(task)
            } label: {
                Label("Custom…", systemImage: "slider.horizontal.3")
            }
            if task.estimate > 0 {
                Button(role: .destructive) {
                    changeEditedLine(task) { app.store.setEstimate([task], 0) }
                } label: {
                    Label("No Estimate", systemImage: "xmark.circle")
                }
            }
        } label: {
            if task.estimate > 0 {
                Text(PowerHours.number(task.estimate))
                    .theoFont(.subheadline, weight: .semibold)
            } else {
                Image(systemName: "timer")
            }
        }
        .accessibilityLabel("Estimate")
        Menu {
            ForEach(QuickDate.allCases) { quick in
                Button {
                    changeEditedLine(task) { app.store.setDue([task], quick.date(from: app.dayStart)) }
                } label: {
                    Label(quick.title, systemImage: quick.symbol)
                }
            }
            Button {
                leaveLine(keeping: task)
                app.dateBatch = TaskBatch(tasks: [task])
            } label: {
                Label("Choose Date…", systemImage: "calendar")
            }
            if task.dueLocal != nil {
                Button(role: .destructive) {
                    changeEditedLine(task) { app.removeDeadline([task]) }
                } label: {
                    Label("Remove Deadline", systemImage: "calendar.badge.minus")
                }
            }
        } label: {
            Image(systemName: task.dueLocal == nil ? "calendar" : "calendar.badge.checkmark")
        }
        .accessibilityLabel("Deadline")
        Menu {
            Button {
                leaveLine(keeping: task)
                app.tagBatch = TaskBatch(tasks: [task])
            } label: {
                Label("Tags…", systemImage: "number")
            }
            Button {
                leaveLine(keeping: task)
                app.moveBatch = TaskBatch(tasks: [task])
            } label: {
                Label("Move to…", systemImage: "folder")
            }
            if task.isPlanned(for: app.dayStart) {
                Button {
                    changeEditedLine(task) { app.deferToTomorrow([task]) }
                } label: {
                    Label("Plan for Tomorrow", systemImage: "moon.zzz.fill")
                }
            } else {
                Button {
                    changeEditedLine(task) { app.plan([task], for: app.dayStart) }
                } label: {
                    Label("Plan for Today", systemImage: "sun.max.fill")
                }
            }
            Button {
                leaveLine(keeping: task)
                Motion.animate(Motion.layout) { app.matrixTask = task }
            } label: {
                Label("Place in Matrix…", systemImage: "square.grid.3x3")
            }
            Button {
                focusedID = nil
                app.startFocus(on: task)
            } label: {
                Label("Start Focus", systemImage: "scope")
            }
            Button {
                leaveLine(keeping: task)
                app.showDetails(task)
            } label: {
                Label("Details…", systemImage: "info.circle")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("More")
        Spacer()
        Button {
            focusedID = nil
        } label: {
            Image(systemName: "keyboard.chevron.compact.down")
        }
        .accessibilityLabel("Done Editing")
    }

    /// While selecting: every line on this page, or none again.
    private var selectAllButton: some View {
        let ids = Set(rows.compactMap { $0.task?.rowID })
        let all = !ids.isEmpty && ids.isSubset(of: app.selectedRowIDs)
        return Button(all ? "Select None" : "Select All") {
            app.selectedRowIDs = all ? [] : ids
        }
        .disabled(ids.isEmpty)
    }

    /// While selecting: picks the open lines on this page that need the same thing done.
    private var selectMenu: some View {
        Menu {
            selectPick("Overdue", symbol: "exclamationmark.circle") { task in
                task.dueLocal.map { DateText.dayDelta($0, today: app.dayStart) < 0 } ?? false
            }
            selectPick("Due Today", symbol: "calendar") { task in
                task.dueLocal.map { DateText.dayDelta($0, today: app.dayStart) == 0 } ?? false
            }
            selectPick("Unfinished from Earlier", symbol: "clock.arrow.circlepath") { task in
                task.isLeftOver(before: app.dayStart)
            }
            selectPick("Not Planned", symbol: "calendar.badge.minus") { task in
                // Also what was planned for a day that has passed and stayed open.
                task.plannedDay == nil || task.isLeftOver(before: app.dayStart)
            }
        } label: {
            Label("Select", systemImage: "line.3.horizontal.decrease.circle")
        }
    }

    /// Selects the open lines on this page that match (instead of what was selected).
    private func selectPick(_ title: String, symbol: String, where matches: (TaskItem) -> Bool) -> some View {
        let ids = Set(rows.compactMap { row -> String? in
            guard let task = row.task, !task.isDone, matches(task) else { return nil }
            return task.rowID
        })
        return Button {
            app.selectedRowIDs = ids
        } label: {
            Label(ids.isEmpty ? title : "\(title) (\(ids.count))", systemImage: symbol)
        }
        .disabled(ids.isEmpty)
    }
    #endif

    // MARK: - Editing

    private var focusedTask: TaskItem? {
        guard let focusedID else { return nil }
        return lookupTask(focusedID)
    }

    private func isEditing(_ task: TaskItem) -> Bool {
        editingRowID == task.rowID
    }

    /// A change from the keyboard bar to the line being typed in: the line glides to its new
    /// rank (a priority or deadline moves it) and the list follows it, so the cursor stays in
    /// sight instead of the line jumping away under the keyboard.
    private func changeEditedLine(_ task: TaskItem, _ change: () -> Void) {
        Motion.animate(Motion.list) { change() }
        scrollTarget = task.rowID
    }

    /// Starts editing a line. The line takes its editing shape at once; the cursor (and on
    /// iPhone the keyboard) follows after `delay`.
    private func beginEdit(_ task: TaskItem, after delay: Duration = .milliseconds(30)) {
        guard !app.isSelecting, !task.isDone else { return }
        let id = task.rowID
        pendingEditID = id
        if editingRowID != id {
            Motion.animate(Motion.list) { editingRowID = id }
        }
        // A new line below the fold comes into view, so the cursor lands where it can be seen.
        scrollTarget = id
        Task { @MainActor in
            try? await Task.sleep(for: delay)
            focusedID = id
            try? await Task.sleep(for: .milliseconds(250))
            if pendingEditID == id { focusedID = id }
        }
    }

    /// Return (or a pasted line break) inside a task creates the following line(s).
    private func split(_ task: TaskItem, _ rest: [String]) {
        if let lastSplit, lastSplit.id == task.rowID, Date().timeIntervalSince(lastSplit.time) < 0.3 { return }
        lastSplit = (task.rowID, Date())
        // Several lines pasted into a line: read like a list pasted into the bottom bar.
        if rest.count >= 2 {
            pasteLines(into: task, rest)
            return
        }
        let texts = rest.isEmpty ? [""] : rest
        let restIsEmpty = texts.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        // A page that computes its lines (Upcoming, Priority, a search, a filtered list) has no
        // place for a new one: it would be an invisible empty task. Return ends the line there,
        // and text after the cursor stays in the title.
        guard acceptsInserts else {
            if !restIsEmpty {
                task.title = ([task.title] + texts).joined(separator: " ")
                task.touch()
            }
            #if os(macOS)
            // The keys go back to the list, on this line, as after Esc.
            app.selectedRowIDs = [task.rowID]
            #endif
            focusedID = nil
            #if os(macOS)
            returnKeysToList()
            #endif
            return
        }
        if task.trimmedTitle.isEmpty && restIsEmpty {
            // Return on an empty subtask steps out one level; on an empty top-level line it
            // ends editing. Same as leaving a checklist in Notes.
            if app.store.layout(for: task.groupID).depth(of: task) > 0 {
                Motion.animate(Motion.tap) { app.store.indent(task, by: -1) }
                beginEdit(task)
            } else {
                #if os(macOS)
                // The keys go back to the list, on the line above (the empty one goes as the
                // cursor leaves it), as after Esc.
                if let above = neighbourRow(of: task, by: -1) { app.selectedRowIDs = [above.rowID] }
                #endif
                focusedID = nil
                #if os(macOS)
                returnKeysToList()
                #endif
            }
            return
        }
        // What was typed into this line ("!!", "#tag", "0,5") counts first, so the new line ranks
        // right below the line as it now stands, not where it stood before.
        app.store.applyInlineShortcuts(task)
        // The new line slides in under this one while the lines below make room, already in
        // its editing shape, so nothing moves a second time when the cursor arrives. It goes
        // where inserting between this line and the next one would put it: a parent's first
        // subtask (or after its block, when its subtasks are folded), ranked right below this
        // line on ranked pages, not wherever its default importance would sort it.
        Motion.animate(Motion.tap) {
            guard let index = rowIndex(of: task) else {
                var anchor = task
                for text in texts {
                    anchor = app.store.insertTask(after: anchor, title: text.trimmingCharacters(in: .whitespaces))
                }
                beginEdit(anchor)
                return
            }
            var above: ListRow? = rows[index]
            let below: ListRow? = index + 1 < rows.count ? rows[index + 1] : nil
            var last = task
            for text in texts {
                let anchorDepth = Self.depth(of: above) ?? 0
                let anchorIndent = above?.task?.indent ?? 0
                let new = makeTask(between: (above: above, below: below), entry: ParsedEntry(title: text.trimmingCharacters(in: .whitespaces)))
                above = .task(new, depth: new.indent > anchorIndent ? anchorDepth + 1 : anchorDepth, style: RowStyle())
                last = new
            }
            beginEdit(last)
        }
    }

    /// A list pasted into a line, read as a list pasted on the list (`paste`): list marks go,
    /// indentation nests lines under the one above, ticked-off lines and empty lines are left
    /// out, "(0,5PH)", "!!", "#tag" and deadlines count, and the toast offers Undo. The first
    /// line stays this task's title (what it says counts too); when it's no task (a date, a
    /// heading, tags, a ticked line), the first open line below takes its place.
    private func pasteLines(into task: TaskItem, _ rest: [String]) {
        var rest = rest
        let own = Composer.lines(task.title).first
        if own == nil || own?.done == true,
           let index = rest.firstIndex(where: { line in Composer.lines(line).first.map { !$0.done } ?? false }),
           let head = Composer.lines(rest[index]).first {
            // The first line pasted is a date, a heading, tags or ticked: no task. The line takes the first open one.
            task.title = head.title
            task.touch()
            rest.removeFirst(index + 1)
        } else if let own, own.title != task.trimmedTitle, !own.done {
            task.title = own.title
            task.touch()
        }
        app.store.applyInlineShortcuts(task)
        if let row = rows.first(where: { $0.task?.rowID == task.rowID }) {
            #if os(macOS)
            // The keys go back to the list, on the pasted lines (`paste` selects them), else on
            // this line.
            app.selectedRowIDs = [task.rowID]
            #endif
            paste(rest.joined(separator: "\n"), below: .below(row))
            focusedID = nil
            #if os(macOS)
            returnKeysToList()
            #endif
            return
        }
        // Not on this page's rows: line by line after it, as before.
        let lines = QuickEntryBar.openLines(Composer.lines(rest.joined(separator: "\n")))
        guard !lines.isEmpty else { return }
        Motion.animate(Motion.list) {
            var anchor = task
            var parents: [TaskItem] = []
            for line in lines {
                let new: TaskItem
                if line.level > 0, line.level <= parents.count {
                    new = app.store.addSubtask(ParsedEntry(title: line.title), to: parents[line.level - 1])
                } else {
                    new = app.store.insertSibling(after: anchor, title: line.title)
                    if let plansFor { app.store.plan([new], for: plansFor) }
                    anchor = new
                }
                parents = Array(parents.prefix(line.level)) + [new]
            }
        }
        app.show(lines.count == 1 ? "Added 1 line" : "Added \(lines.count) lines", symbol: "list.bullet.indent")
        focusedID = nil
        #if os(macOS)
        returnKeysToList()
        #endif
    }

    /// A blank line at the top or bottom of a section: the section opens if it was folded, and
    /// the line arrives in one movement, ready to type into.
    private func addBlank(groupID: UUID?) {
        Motion.animate(Motion.list) {
            if groupID == nil {
                quickCollapsed = false
            } else if let group = app.store.group(id: groupID), group.isCollapsed {
                app.store.setCollapsed(group, false)
            }
            let task = app.store.newBlankTask(in: groupID ?? defaultGroupID, placement: placement)
            if let plansFor { app.store.plan([task], for: plansFor) }
            beginEdit(task, after: Self.focusAfterInsert)
        }
    }

    private func toggleCollapse(_ info: SectionHeaderInfo) {
        Motion.animate(Motion.list) {
            switch info.kind {
            case .quickEntry: quickCollapsed.toggle()
            case .group(let group): app.store.setCollapsed(group, !group.isCollapsed)
            case .label: break
            }
        }
    }

    // MARK: - Reordering

    private func move(from source: IndexSet, to destination: Int) {
        guard let from = source.first, rows.indices.contains(from) else { return }
        var newRows = rows
        newRows.move(fromOffsets: source, toOffset: destination)
        let moved = rows[from]
        guard let newIndex = newRows.firstIndex(where: { $0.id == moved.id }) else { return }
        Motion.animate(Motion.list) {
            switch moved {
            case .task(let task, let depth, _):
                // Lists are ranked: the task takes just enough importance to stay where it was put,
                // among the lines at the level it lands at (a ranked-only list keeps its nesting).
                let landing = rankOnly ? depth : landingDepth(of: task, at: newIndex, in: newRows)
                let neighbours = Self.neighbours(of: newIndex, depth: landing, in: newRows)
                if rankOnly {
                    rerank(task, between: neighbours, movedUp: newIndex < from)
                } else {
                    app.store.drop(task: task, at: newIndex, in: newRows, defaultGroupID: defaultGroupID)
                    if !app.store.rank(task, between: neighbours.above, and: neighbours.below, today: app.dayStart) {
                        explainRankLimit(task, movedUp: newIndex < from)
                    }
                }
            case .header(let info):
                if case .group(let group) = info.kind {
                    app.store.drop(group: group, at: newIndex, in: newRows)
                }
            case .placeholder:
                break
            }
        }
    }

    /// A drag on a ranked list across groups (Today): the task only becomes more or less
    /// important, so it ranks where it was dropped. Its group, stored order and nesting stay as
    /// they are. Undo puts its importance (and the marks that follow it) back.
    private func rerank(_ task: TaskItem, between neighbours: (above: TaskItem?, below: TaskItem?), movedUp: Bool) {
        let importance = task.importance
        let priorityRaw = task.priorityRaw
        let fits = app.store.rank(task, between: neighbours.above, and: neighbours.below, today: app.dayStart)
        guard task.importance != importance || task.priorityRaw != priorityRaw || !fits else { return }
        let model = app
        let message = fits
            ? "Moved \(movedUp ? "up" : "down") · importance \(task.importanceLevel)"
            : rankLimitText(task, movedUp: movedUp)
        model.show(message, symbol: fits ? "arrow.up.arrow.down" : "calendar.badge.exclamationmark") {
            Motion.animate(Motion.list) {
                task.importance = importance
                task.priorityRaw = priorityRaw
                task.touch()
                model.store.save()
            }
        }
    }

    /// A drop the ranking can't keep: its deadline (or none) ranks it higher or lower than any
    /// importance makes up for. Said instead of the line just gliding back.
    private func explainRankLimit(_ task: TaskItem, movedUp: Bool) {
        app.show(rankLimitText(task, movedUp: movedUp), symbol: "calendar.badge.exclamationmark")
    }

    private func rankLimitText(_ task: TaskItem, movedUp: Bool) -> String {
        movedUp
            ? "Can't rank higher · others are due sooner"
            : (task.dueDate == nil ? "Can't rank lower" : "Can't rank lower · its deadline keeps it up")
    }

    /// The nearest task rows at the same depth above and below `index`, within its section.
    /// The level a dragged line lands at: the line below's, but at most one deeper than the
    /// line above (the rule `TaskStore.drop` nests it by). Its own subtasks don't count.
    private func landingDepth(of task: TaskItem, at index: Int, in rows: [ListRow]) -> Int {
        let block = Set(app.store.layout(for: task.groupID).block(of: task).map(\.uuid))
        func depth(_ indices: [Int]) -> Int? {
            for i in indices {
                switch rows[i] {
                case .header: return nil
                case .placeholder: continue
                case .task(let other, let d, _):
                    if block.contains(other.uuid) || other.isDone { continue }
                    return d
                }
            }
            return nil
        }
        let above = depth(Array((0..<index).reversed()))
        guard index + 1 < rows.count, let below = depth(Array((index + 1)..<rows.count)) else { return 0 }
        return min(below, (above ?? -1) + 1)
    }

    private static func neighbours(of index: Int, depth: Int, in rows: [ListRow]) -> (above: TaskItem?, below: TaskItem?) {
        func scan(_ indices: [Int]) -> TaskItem? {
            for i in indices {
                switch rows[i] {
                case .header: return nil
                case .placeholder: continue
                case .task(let task, let d, _):
                    if d < depth { return nil }
                    if d == depth && !task.isDone { return task }
                }
            }
            return nil
        }
        let above = scan(Array((0..<index).reversed()))
        let below = index + 1 < rows.count ? scan(Array((index + 1)..<rows.count)) : nil
        return (above, below)
    }

    /// The line a swipe right tucks this task under: the closest line above at the same level,
    /// in the same group.
    /// ⌫ in an empty line: it goes, and the line above it (if any) takes the cursor.
    private func deleteEmptyLine(_ task: TaskItem) {
        // A task whose title was cleared but that still has subtasks stays: ⌫ mustn't take its
        // whole block with it.
        guard app.store.layout(for: task.groupID).block(of: task).count <= 1 else { return }
        let above = neighbourRow(of: task, by: -1)
        // A line that's only an empty title goes for good, as in Notes. One that still has a
        // description, subtasks, a deadline, a repeat or reminders goes to Recently Deleted,
        // with Undo in the toast.
        if app.store.isDisposable(task) {
            Motion.animate(Motion.list) { app.store.purge([task]) }
        } else {
            Motion.animate(Motion.list) { app.delete([task]) }
        }
        if let above {
            beginEdit(above)
        } else {
            focusedID = nil
            #if os(macOS)
            returnKeysToList()
            #endif
        }
    }

    /// ↑ / ↓ while typing: editing moves to the open line above or below. On iPhone and iPad (a
    /// keyboard's ↓; the on-screen one sends no key presses) ↓ on the last line goes on to the
    /// bottom bar, as ↑ there comes back.
    private func moveEditing(from task: TaskItem, by step: Int) {
        guard let next = neighbourRow(of: task, by: step) else {
            #if os(iOS)
            if step > 0 {
                focusedID = nil
                // A page without a bar lets the request go, so a bar shown later doesn't take it.
                let model = app
                model.wantsQuickEntryFocus = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(600))
                    model.wantsQuickEntryFocus = false
                }
            }
            #endif
            return
        }
        // A line its typed "!!" or "#tag" moves glides to its place.
        Motion.animate(Motion.list) { app.store.applyInlineShortcuts(task) }
        beginEdit(next)
    }

    /// The nearest open task row above (-1) or below (1) on the page.
    private func neighbourRow(of task: TaskItem, by step: Int) -> TaskItem? {
        guard let index = rowIndex(of: task) else { return nil }
        var j = index + step
        while j >= 0 && j < rows.count {
            if case .task(let other, _, _) = rows[j], !other.isDone { return other }
            j += step
        }
        return nil
    }

    /// Stops editing a line to open a sheet about it; the line stays even while empty.
    private func leaveLine(keeping task: TaskItem) {
        if focusedID != nil { keptLineID = task.uuid }
        focusedID = nil
    }

    /// The list goes (another page, another tab) while a line is typed in: the line is left as
    /// leaving it would be (what was typed in it takes effect, an empty one goes), and the menus
    /// no longer act on a line out of sight (`AppModel.editingTaskID`). Only a line of this list
    /// is let go: the list now on screen may have set its own already.
    private func finishTypingOnLeave() {
        let mine = focusedID.flatMap(lookupTask)
        if let task = mine {
            app.store.applyInlineShortcuts(task)
            if keptLineID != task.uuid { app.store.discardIfEmpty(task) }
            app.store.save()
        }
        if let editing = app.editingTaskID,
           editing == mine?.uuid || rows.contains(where: { $0.task?.uuid == editing }) {
            app.editingTaskID = nil
        }
    }

    /// Where a task's row is. Compares the objects, not their row IDs: those are made as text on
    /// every read, and rows ask this while the list draws (the swipe actions).
    private func rowIndex(of task: TaskItem) -> Int? {
        Self.rowIndex(of: task, in: rows)
    }

    private static func rowIndex(of task: TaskItem, in rows: [ListRow]) -> Int? {
        rows.firstIndex { row in
            if case .task(let other, _, _) = row { return other === task }
            return false
        }
    }

    private func lineAbove(_ task: TaskItem) -> TaskItem? {
        guard let index = rowIndex(of: task) else { return nil }
        return lineAbove(task, at: index)
    }

    /// The line a swipe right tucks `task` under, for a row that knows its place in `rows`.
    private func lineAbove(_ task: TaskItem, at index: Int) -> TaskItem? {
        guard rows.indices.contains(index), case .task(let listed, let depth, _) = rows[index], listed === task else { return nil }
        var j = index - 1
        while j >= 0 {
            switch rows[j] {
            case .header:
                return nil
            case .placeholder:
                break
            case .task(let other, let d, _):
                if d < depth { return nil }
                if d == depth { return other.groupID == task.groupID && !other.isDone ? other : nil }
            }
            j -= 1
        }
        return nil
    }

    /// Move Up / Down as the list shows it: past the line above (or the block below) at the same
    /// level, as a drag there would (ranked pages rank it, others reorder it).
    private func moveVisible(_ task: TaskItem, _ direction: TaskStore.Direction) {
        _ = movedVisible(task, direction)
    }

    /// `moveVisible`, saying whether the line moved: false when there's no line to pass at that
    /// level.
    private func movedVisible(_ task: TaskItem, _ direction: TaskStore.Direction) -> Bool {
        guard let index = rowIndex(of: task), case .task(_, let depth, _) = rows[index] else { return false }
        func blockEnd(_ start: Int) -> Int {
            var end = start + 1
            while end < rows.count, case .task(_, let d, _) = rows[end], d > depth { end += 1 }
            return end
        }
        switch direction {
        case .up:
            var above = index - 1
            while above >= 0 {
                if case .task(_, let d, _) = rows[above] {
                    if d < depth { return false }
                    if d == depth { break }
                } else {
                    return false
                }
                above -= 1
            }
            guard above >= 0 else { return false }
            move(from: IndexSet(integer: index), to: above)
        case .down:
            let next = blockEnd(index)
            guard next < rows.count, case .task(_, let d, _) = rows[next], d == depth else { return false }
            move(from: IndexSet(integer: index), to: blockEnd(next))
        }
        return true
    }

    /// Move Up / Move Down from VoiceOver, Switch Control or Voice Control: the line moves as
    /// ⌥⌘↑ / ⌥⌘↓ would move it, and it's said whether it could.
    private func moveByAction(_ task: TaskItem, _ direction: TaskStore.Direction) {
        let moved = movedVisible(task, direction)
        let spoken: String
        if moved {
            spoken = direction == .up ? "Moved up" : "Moved down"
        } else {
            spoken = direction == .up ? "Can't move up" : "Can't move down"
        }
        AccessibilityNotification.Announcement(spoken).post()
    }

    private func makeSubtaskOfLineAbove(_ task: TaskItem) {
        if let parent = lineAbove(task) {
            Motion.animate(Motion.list) { app.store.makeSubtask(task, of: parent) }
        } else {
            app.show("Nothing above it to tuck it under", symbol: "arrow.turn.down.right")
        }
    }

    // MARK: - Inserting between rows

    /// Where a drop at `location` (global) lands: between `above` and `below` rows.
    private func insertionPoint(at location: CGPoint) -> (above: ListRow?, below: ListRow?)? {
        let visible = rows.compactMap { row in frames.byID[row.id].map { (row: row, frame: $0) } }
        guard let first = visible.first, let last = visible.last else { return nil }
        let span = first.frame.union(last.frame).insetBy(dx: 0, dy: -30)
        guard location.x >= span.minX, location.x <= span.maxX, location.y >= span.minY, location.y <= span.maxY else { return nil }
        guard let index = visible.firstIndex(where: { location.y < $0.frame.midY }) else {
            return (last.row, nil)
        }
        return (index > 0 ? visible[index - 1].row : nil, visible[index].row)
    }

    /// Pages that compute their lines (Upcoming, Priority, tags, a filtered All Tasks, the
    /// Matrix list) take no new lines between rows: a line added there would fall off the page
    /// at once, having nothing that puts it there. Today and group pages do.
    private var acceptsInserts: Bool { (allowsReorder || plansFor != nil) && newLines != .due }

    /// What can be dropped between the lines from another app (the Mac and iPad): text, on pages
    /// that take new lines; nothing on the others.
    private var droppableTypes: [UTType] {
        acceptsInserts ? [UTType.utf8PlainText, UTType.plainText] : []
    }

    /// Text dropped on the list from another app (Mail, Notes, Safari): its lines go where it
    /// was dropped, read as ⌘V reads them (see `paste`). Theo's own lines dragged within the
    /// list carry their tasks and only move (`move`), never add copies.
    private func receiveDrop(at index: Int, _ providers: [NSItemProvider]) {
        guard !providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.theoTasks.identifier) }),
              let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return }
        // The row just above the drop (the ForEach counts `rows`; the page's header isn't one).
        // An empty section's note stands for its heading.
        var aboveIndex = min(index, rows.count) - 1
        while aboveIndex >= 0, case .placeholder = rows[aboveIndex] { aboveIndex -= 1 }
        let above: ListRow? = aboveIndex >= 0 ? rows[aboveIndex] : nil
        let receive: @MainActor (String) -> Void = { text in
            paste(text, below: .below(above))
        }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let dropped = object as? NSString else { return }
            let text = dropped as String
            Task { @MainActor in receive(text) }
        }
    }

    #if os(macOS)
    /// Takes the keyboard when it was asked for (`AppModel.wantsListFocus`: Esc in a line, a page
    /// picked from the Go menu, a search sent), so ↑ ↓, Space and Return work at once. With no
    /// line of the list selected, the first one is. A request this list can't take (a line here
    /// is being typed in) is dropped, never kept for later: the keyboard is never taken from
    /// a field the cursor went to since. `appearing`: the list has just come on screen, and the
    /// request may be older than it (asked for on a page without a list): it never takes the
    /// keyboard from a field being typed in then (the search field, the bar at the bottom).
    private func takeListFocusIfAsked(appearing: Bool = false) {
        guard app.wantsListFocus, isVisible else { return }
        app.wantsListFocus = false
        let model = app
        // After this update: Esc's cursor has left its line by then, the page that was picked
        // has cleared the old selection, and a list that has just appeared is in its window.
        Task { @MainActor in
            guard isVisible, focusedID == nil, !(appearing && Self.isEditingText) else { return }
            let listed = Set(rows.map(\.id))
            if model.selectedRowIDs.isDisjoint(with: listed), let first = rows.first(where: { $0.task != nil }) {
                model.selectedRowIDs = [first.id]
            }
            listFocused = true
        }
    }

    /// Text is being typed somewhere in the key window (a field's editor has the keyboard).
    private static var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }

    /// Typing ended with Return, a paste or a check-off instead of Esc: the keys go back to the
    /// list as after Esc, on what's selected now (the line above, the pasted lines, the next open
    /// line), so ↓, Space and Return work at once. With nothing selected the list picks its
    /// first line (`takeListFocusIfAsked`).
    private func returnKeysToList() {
        guard !app.selectedRowIDs.isEmpty else {
            app.wantsListFocus = true
            return
        }
        // After this update, once the cursor has left the line; not if a line took it again.
        Task { @MainActor in
            guard isVisible, focusedID == nil else { return }
            listFocused = true
        }
    }
    #else
    /// A keyboard's ↑ in the empty bottom bar or Return in the search field
    /// (`AppModel.lineCursorRequest`): the cursor goes into this list's last or first open line.
    private func takeLineCursorIfAsked() {
        guard isVisible, let request = app.lineCursorRequest else { return }
        app.lineCursorRequest = nil
        let open = rows.compactMap(\.task).filter { !$0.isDone }
        if let task = request.first ? open.first : open.last { beginEdit(task) }
    }

    /// An iPad: its pointer gets the + between the lines, as the Mac's does (`HoverInsertZone`).
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    #endif

    /// Which rows are listed, in order, as one number: the list compares this on every pass
    /// instead of an array of every row's ID (see `followSelection`).
    private var rowsSignature: Int {
        var hasher = Hasher()
        hasher.combine(rows.count)
        for row in rows {
            switch row {
            case .task(let task, _, _):
                hasher.combine(0)
                hasher.combine(task.uuid)
            case .header(let info):
                hasher.combine(1)
                hasher.combine(info.id)
            case .placeholder(let id, _):
                hasher.combine(2)
                hasher.combine(id)
            }
        }
        return hasher.finalize()
    }

    private func registerInsertHandler() {
        let owner = token
        app.insertHandlerOwner = owner
        let accepts = acceptsInserts
        app.insertHandler = { location, entry in
            guard accepts else { return false }
            return insertTask(at: location, entry: entry)
        }
        // ⌘V of the last ⌘X into the bottom bar (the Mac): the cut lines come back to this page,
        // as ⌘V on the list with no line selected brings them (`paste`).
        let home = defaultGroupID
        let keeps = cutKeepsGroups
        app.cutPasteHandler = { text in
            pasteCut(text, toGroup: home, keepsGroups: keeps)
        }
        app.rowIDsOnScreen = Set(rows.map(\.id))
    }

    /// Drops a new task between two rows, ranked right between them (see `Matrix.insertion`)
    /// unless what was typed sets its priority or deadline. Dropped right under a task with
    /// subtasks, it becomes that task's first subtask.
    private func insertTask(at location: CGPoint, entry: ParsedEntry?) -> Bool {
        Motion.animate(Motion.hover) {
            insertAfterID = nil
            insertBeforeFirst = false
        }
        guard isVisible, let point = insertionPoint(at: location) else { return false }
        insertTask(between: point, entry: entry)
        return true
    }

    /// CI's screen recording of an insert (`-TheoInsertDemo`): a few seconds after the page shows,
    /// a blank line is added between the first two top-level task lines, as the + would.
    private func runInsertDemoIfAsked() {
        guard ProcessInfo.processInfo.arguments.contains("-TheoInsertDemo"), !InsertDemo.started else { return }
        InsertDemo.started = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard isVisible else { return }
            let listed = rows
            let pairs = listed.indices.dropLast().filter { Self.isTopLevelTask(listed[$0]) && Self.isTopLevelTask(listed[$0 + 1]) }
            guard let index = pairs.first else { return }
            insertTask(between: (above: listed[index], below: listed[index + 1]), entry: nil)
        }
    }

    private static func isTopLevelTask(_ row: ListRow) -> Bool {
        if case .task(_, let depth, _) = row { return depth == 0 }
        return false
    }

    /// The panel acts on the whole selection when the line is part of it, else on the line.
    private func actionTargets(for task: TaskItem) -> [TaskItem] {
        let selected = app.selectedTasks
        if selected.count > 1, selected.contains(where: { $0 === task }) { return selected }
        return [task]
    }

    #if os(macOS)
    /// A right-click on a task opens the colourful quick actions above it instead of the plain
    /// menu (Control-click still shows the menu). Only clicks in this list's own window count
    /// (see `RightClickMonitor`).
    private func startRightClick() {
        rightClick.handler = { event in
            guard isVisible, let content = event.window?.contentView else { return false }
            // Only a click on the list itself. Rows scroll on beneath the bar at the bottom, the
            // toolbar and the toasts, and those keep their own menus (Paste, Writing Tools,
            // spelling): the view under the pointer has to sit inside the list's table (or, should
            // a list ever not be one, a scroll view that scrolls up and down; the bottom bar's chip
            // rows scroll sideways), and a field being typed in (a text view) keeps its text menu.
            let root = content.superview ?? content
            let location = root.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
            guard let under = root.hitTest(location), !(under is NSTextView) else { return false }
            let ancestors = Array(sequence(first: under, next: { $0.superview }))
            let inTable = ancestors.contains(where: { $0 is NSTableView || $0 is NSCollectionView })
            let nearestScroll = ancestors.first(where: { $0 is NSScrollView }) as? NSScrollView
            guard inTable || nearestScroll?.hasVerticalScroller == true else { return false }
            var point = content.convert(event.locationInWindow, from: nil)
            if !content.isFlipped { point.y = content.bounds.height - point.y }
            guard let hit = frames.byID.first(where: { $0.key.hasPrefix("t-") && $0.value.contains(point) }),
                  let uuid = UUID(uuidString: String(hit.key.dropFirst(2))) else { return false }
            // The line being typed in keeps the text menu (spelling, Look Up, Writing Tools,
            // Cut, Copy, Paste).
            if let editing = focusedID, editing == hit.key || editing == "n-" + uuid.uuidString { return false }
            if !app.selectedRowIDs.contains(hit.key) { app.selectedRowIDs = [hit.key] }
            actionTaskID = uuid
            return true
        }
        rightClick.start()
    }

    /// → unfolds the selected parent's subtasks and ← folds them; ← on a subtask goes up to its
    /// parent. Anything else (editing, several selected) passes the key on.
    private func foldKey(unfold: Bool) -> KeyPress.Result {
        guard focusedID == nil, app.selectedRowIDs.count == 1, let id = app.selectedRowIDs.first,
              let index = rows.firstIndex(where: { $0.id == id }),
              case .task(let task, let depth, let style) = rows[index] else { return .ignored }
        if style.subtaskCount > 0 && style.subtasksFolded == unfold {
            Motion.animate(Motion.list) { app.toggleSubtasks(task) }
            return .handled
        }
        guard !unfold, depth > 0, let parent = parentRowID(of: index, depth: depth) else { return .ignored }
        app.selectedRowIDs = [parent]
        return .handled
    }

    /// The row of the line a subtask sits under, within its section.
    private func parentRowID(of index: Int, depth: Int) -> String? {
        var j = index - 1
        while j >= 0 {
            switch rows[j] {
            case .header:
                return nil
            case .placeholder:
                break
            case .task(_, let d, _):
                if d < depth { return rows[j].id }
            }
            j -= 1
        }
        return nil
    }
    #endif

    /// The line to select once `tasks` are checked off: the next open one below the last of
    /// them (their subtasks close with them, so they're skipped), else the closest open one above.
    private func nextOpenRow(afterChecking tasks: [TaskItem]) -> String? {
        let ids = Set(tasks.map(\.rowID))
        var closing = Set<String>()
        var blockDepth: Int?
        for row in rows {
            guard case .task(_, let depth, _) = row else {
                blockDepth = nil
                continue
            }
            if let parentDepth = blockDepth, depth > parentDepth {
                closing.insert(row.id)
                continue
            }
            blockDepth = nil
            if ids.contains(row.id) {
                closing.insert(row.id)
                blockDepth = depth
            }
        }
        let closed = closing
        guard let first = rows.firstIndex(where: { closed.contains($0.id) }),
              let last = rows.lastIndex(where: { closed.contains($0.id) }) else { return nil }
        func isOpenLine(_ row: ListRow) -> Bool {
            guard case .task(let task, _, _) = row else { return false }
            return !task.isDone && !closed.contains(row.id)
        }
        if let below = rows[(last + 1)...].first(where: isOpenLine) { return below.id }
        return rows[..<first].last(where: isOpenLine)?.id
    }

    /// Mark as Done (⌘Return) on lines of this list (`AppModel.checkRequest`): checked off as Space
    /// checks them (ongoing ones are logged), and on to the next open line. On the Mac that line is
    /// selected; on iPhone and iPad, when the line was being typed in, typing goes on there.
    private func checkOff(_ request: CheckRequest) {
        let tasks = request.taskIDs.compactMap { lookupTask("t-" + $0.uuidString) }
        guard !tasks.isEmpty else { return }
        let done = !tasks.allSatisfy(\.isDone)
        let next = done ? nextOpenRow(afterChecking: tasks) : nil
        Motion.animate(Motion.list) { app.markDone(tasks, done) }
        #if os(macOS)
        if let next { app.selectedRowIDs = [next] }
        if request.typedLine {
            focusedID = nil
            returnKeysToList()
        }
        #else
        guard request.typedLine else { return }
        if let next, let task = lookupTask(next) {
            beginEdit(task)
        } else {
            focusedID = nil
        }
        #endif
    }

    #if os(macOS)
    /// The first open line after the last of `gone` (in the old order) that's still listed,
    /// else the closest one before the first of them.
    private func openRow(near gone: Set<String>, in oldIDs: [String]) -> String? {
        let open = Set(rows.compactMap { row -> String? in
            guard case .task(let task, _, _) = row, !task.isDone else { return nil }
            return row.id
        })
        guard let first = oldIDs.firstIndex(where: { gone.contains($0) }),
              let last = oldIDs.lastIndex(where: { gone.contains($0) }) else { return nil }
        if let after = oldIDs[(last + 1)...].first(where: { open.contains($0) }) { return after }
        return oldIDs[..<first].last(where: { open.contains($0) })
    }
    #endif

    /// Rows that went away (checked off while finished ones are hidden, deleted, moved, planned
    /// for another day) leave the selection, so the next key press or bulk action never acts on
    /// a task that isn't on the page any more. On the Mac the next open line is selected instead.
    /// IDs that weren't on this list before (a task revealed from elsewhere) are left alone.
    private func followSelection(from oldIDs: [String], to newIDs: [String]) {
        // A list kept alive off screen (another tab) leaves the visible page's selection alone.
        guard isVisible else { return }
        let selected = app.selectedRowIDs
        guard !selected.isEmpty else { return }
        let before = Set(oldIDs)
        let after = Set(newIDs)
        let gone = selected.filter { before.contains($0) && !after.contains($0) }
        guard !gone.isEmpty else { return }
        let kept = selected.subtracting(gone)
        #if os(macOS)
        if kept.isEmpty, let next = openRow(near: gone, in: oldIDs) {
            app.selectedRowIDs = [next]
            // Right after ⌘X: ⌘V with this line still selected puts the cut lines back (`paste`).
            if app.lastCut != nil, app.lastCut?.followRowID == nil { app.lastCut?.followRowID = next }
            return
        }
        #endif
        app.selectedRowIDs = kept
    }

    private func rowBefore(_ row: ListRow) -> ListRow? {
        guard let index = rows.firstIndex(where: { $0.id == row.id }), index > 0 else { return nil }
        return rows[index - 1]
    }

    /// Where a row's divider (and so the insert line) starts, as the row places its text.
    private func lineLeading(_ row: ListRow) -> CGFloat {
        if case .task(_, let depth, _) = row {
            return TaskRowView.textLeading(depth: depth, checkSide: TaskRowView.cappedCheckSide(scaledCheck))
        }
        return 30
    }

    private func rowAfter(_ row: ListRow) -> ListRow? {
        guard let index = rows.firstIndex(where: { $0.id == row.id }), index + 1 < rows.count else { return nil }
        return rows[index + 1]
    }

    /// Adds a task between two rows (see `insertTask(at:entry:)`). The new line makes room for
    /// itself in one movement: the lines above stay where they are, the ones below glide down to
    /// the end of the list, and a blank line arrives already in its editing shape (so it doesn't
    /// grow a second time when the cursor lands in it).
    private func insertTask(between point: (above: ListRow?, below: ListRow?), entry: ParsedEntry?) {
        Motion.animate(Motion.list) {
            let new = makeTask(between: point, entry: entry)
            if entry == nil { beginEdit(new, after: Self.focusAfterInsert) }
        }
    }

    /// How long a new line waits for the cursor. On iPhone and iPad the keyboard comes up once
    /// the line has made room, so the two movements follow each other instead of tangling; the
    /// Mac has no keyboard to bring up.
    private static var focusAfterInsert: Duration {
        #if os(iOS)
        .milliseconds(340)
        #else
        .milliseconds(30)
        #endif
    }

    /// The task `insertTask(between:entry:)` adds: filed, nested and ranked between its neighbours.
    private func makeTask(between point: (above: ListRow?, below: ListRow?), entry: ParsedEntry?) -> TaskItem {
        let aboveTask = point.above?.task
        let belowTask = point.below?.task
        let title = entry?.title ?? ""
        let new: TaskItem
        // Ranked against the lines that end up as its siblings: as a first subtask, just above
        // the old first one; after a line, between it and the next one at the same level.
        var neighbours = (above: rankOf(aboveTask), below: rankOf(belowTask))
        if let aboveTask, let belowTask, belowTask.groupID == aboveTask.groupID, Self.isChild(belowTask, of: aboveTask, in: rows) {
            new = app.store.addSubtask(ParsedEntry(title: title), to: aboveTask, first: true)
            neighbours.above = nil
        } else if let aboveTask {
            new = app.store.insertSibling(after: aboveTask, title: title)
            if Self.depth(of: point.above) != Self.depth(of: point.below) { neighbours.below = nil }
        } else if case .header(let info)? = point.above, info.kind.acceptsTasks {
            // A blank line has to show to be typed into (and to be dropped again when left
            // empty): a folded section opens first.
            if entry == nil && info.isCollapsed { toggleCollapse(info) }
            new = app.store.addTask(ParsedEntry(title: title), defaultGroupID: info.kind.groupID, placement: .top)
        } else if let belowTask {
            new = app.store.addTask(ParsedEntry(title: title), defaultGroupID: belowTask.groupID, placement: .top)
        } else {
            new = app.store.addTask(ParsedEntry(title: title), defaultGroupID: defaultGroupID, placement: .bottom)
        }
        let typedRank = entry.map { $0.priority != .normal || $0.due != nil } ?? false
        if !typedRank, let rank = Matrix.insertion(above: neighbours.above, below: neighbours.below) {
            if let days = rank.days { app.store.setDueDay(new, days: days, today: app.dayStart) }
            app.store.setImportance([new], rank.importance)
        }
        if let entry { applyTyped(entry, to: new) }
        switch newLines {
        case .tag(let tag) where !new.tags.contains(tag):
            new.tags = new.tags + [tag]
        case .priority where new.priority == .normal:
            app.store.setPriority([new], .medium)
        default:
            break
        }
        if let plansFor { app.store.plan([new], for: plansFor) }
        return new
    }

    /// What a typed or pasted line says beyond its title, on a line made from the title alone.
    private func applyTyped(_ entry: ParsedEntry, to new: TaskItem) {
        if entry.priority != .normal { app.store.setPriority([new], entry.priority) }
        if let due = entry.due { app.store.setDue([new], due, hasTime: entry.dueHasTime) }
        // Added to the tags the group's traits gave it, so a group's own tag stays.
        if !entry.tags.isEmpty { new.tags = new.tags + entry.tags.filter { !new.tags.contains($0) } }
        if let estimate = entry.estimate {
            new.estimate = estimate
            if entry.witl { new.isWITL = true }
        }
        // A repeat needs a first date: without a deadline it starts today.
        if entry.recurrence != nil {
            app.store.setRecurrence([new], entry.recurrence)
            new.repeatAnchorDay = entry.repeatDay
        }
        if entry.ongoing { new.isOngoing = true }
        if !entry.notes.isEmpty { new.notes = entry.notes }
        app.store.save()
        if let day = entry.plannedDay { app.store.plan([new], for: day) }
    }

    /// A neighbour's place in the ranking; finished tasks don't count.
    private func rankOf(_ task: TaskItem?) -> Matrix.Rank? {
        guard let task, !task.isDone else { return nil }
        return Matrix.Rank(importance: task.importance, days: Matrix.daysUntil(task.dueLocal, today: app.dayStart))
    }

    /// Side insets of a task row. Its top and bottom have none, so the row's edge is the divider.
    private static var rowInset: CGFloat {
        #if os(macOS)
        10
        #else
        16
        #endif
    }

    /// A full swipe left: Delete on iPhone; on the Mac only Outdent (for subtasks), so a
    /// trackpad swipe never deletes.
    private static func fullSwipeLeft(depth: Int) -> Bool {
        #if os(macOS)
        return depth > 0
        #else
        return true
        #endif
    }

    private static func depth(of row: ListRow?) -> Int? {
        guard case .task(_, let depth, _)? = row else { return nil }
        return depth
    }

    private static func isChild(_ task: TaskItem, of parent: TaskItem, in rows: [ListRow]) -> Bool {
        guard let parentIndex = rowIndex(of: parent, in: rows),
              case .task(_, let parentDepth, _) = rows[parentIndex],
              parentIndex + 1 < rows.count,
              case .task(let next, let nextDepth, _) = rows[parentIndex + 1] else { return false }
        return next === task && nextDepth > parentDepth
    }

    // MARK: - Lookup

    private func lookupTask(_ id: String) -> TaskItem? {
        for row in rows {
            if case .task(let task, _, _) = row, task.rowID == id { return task }
        }
        // A description field ("n-" + the task's ID).
        if id.hasPrefix("n-"), let uuid = UUID(uuidString: String(id.dropFirst(2))) {
            return app.store.task(id: uuid)
        }
        if id.hasPrefix("t-"), let uuid = UUID(uuidString: String(id.dropFirst(2))) {
            return app.store.task(id: uuid)
        }
        return nil
    }

    private func headerInfo(forRowID id: String) -> SectionHeaderInfo? {
        for row in rows {
            if case .header(let info) = row, row.id == id { return info }
        }
        return nil
    }
}

extension TaskListView where Header == EmptyView {
    init(rows: [ListRow], allowsReorder: Bool = true, defaultGroupID: UUID? = nil, plansFor: Date? = nil, rankOnly: Bool = false) {
        self.rows = rows
        self.allowsReorder = allowsReorder
        self.defaultGroupID = defaultGroupID
        self.plansFor = plansFor
        self.rankOnly = rankOnly
        self.header = { EmptyView() }
    }
}

/// Whether CI's insert recording (`-TheoInsertDemo`) has run; once per launch.
@MainActor private enum InsertDemo {
    static var started = false
}

/// Row frames, kept outside SwiftUI state so scrolling doesn't re-render the list.
final class RowFrames {
    var byID: [String: CGRect] = [:]
}

/// The IDs of a list's rows as of the last time they changed, kept outside SwiftUI state (a
/// change here redraws nothing). The list compares a cheap fingerprint on every pass and builds
/// this array only when the rows really changed.
final class ListedRowIDs {
    var ids: [String] = []
}

/// How wide a page's lines get on a big screen, so the eye doesn't travel across the whole
/// window from a title to its date. The Mac caps the list and the entry bar at `mac`; an iPad
/// at regular width at `pad`.
enum ReadableWidth {
    static let mac: CGFloat = 920
    static let pad: CGFloat = 760
}

#if os(iOS)
/// iPad at regular width: the list's lines keep a readable width (`ReadableWidth.pad`), centred
/// on the page, instead of running across it; the scroll bar stays at the page's edge. iPhone
/// lists are left as they are.
private struct ReadableListMargins: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0

    @ViewBuilder
    func body(content: Content) -> some View {
        if sizeClass == .regular {
            content
                .contentMargins(.horizontal, max(0, (width - ReadableWidth.pad) / 2), for: .scrollContent)
                .onGeometryChange(for: ListSpan.self) { proxy in
                    ListSpan(width: proxy.size.width, leading: proxy.safeAreaInsets.leading,
                             trailing: proxy.safeAreaInsets.trailing)
                } action: { span in
                    // The width the lines can use. On iPad the leading inset doesn't count:
                    // iPadOS 26 reports the sidebar there although the page already starts
                    // beside it, so taking it off measured the sidebar twice and left the lines
                    // running about 1030 points wide in landscape. (The trailing one was for
                    // the details column 1.18 had beside the list.) A big iPhone turned
                    // sideways keeps both off, as before: there they're the camera's side and
                    // the other, and the lines stay clear of both.
                    let leading = UIDevice.current.userInterfaceIdiom == .phone ? span.leading : 0
                    let newWidth = span.width - leading - span.trailing
                    width = newWidth
                    ShotLog.note("list width \(Int(newWidth)) (frame \(Int(span.width)), insets \(Int(span.leading)) | \(Int(span.trailing)))")
                }
        } else {
            content
        }
    }
}

/// What `ReadableListMargins` measures: the list's width and the safe-area insets at its sides.
private struct ListSpan: Equatable {
    var width: CGFloat
    var leading: CGFloat
    var trailing: CGFloat
}
#endif

/// Follows the composer's + while it's dragged over the list (`AppModel.insertDragLocation`)
/// and lights the gap under it. A modifier of its own: each move of the finger re-runs only
/// this, not the list with all its rows, and the list redraws only when the lit gap changes.
private struct InsertDragTracker: ViewModifier {
    let isVisible: Bool
    /// The rows a drop at a point (global) would go between (`TaskListView.insertionPoint`).
    let target: (CGPoint) -> (above: ListRow?, below: ListRow?)?
    @Binding var afterID: String?
    @Binding var beforeFirst: Bool

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .onChange(of: app.insertDragLocation) { _, location in
                var newAfterID: String?
                var newBeforeFirst = false
                if isVisible, let location, let point = target(location) {
                    newAfterID = point.above?.id
                    newBeforeFirst = point.above == nil
                }
                guard newAfterID != afterID || newBeforeFirst != beforeFirst else { return }
                // The line glides from gap to gap under the finger instead of blinking.
                Motion.animate(Motion.hover) {
                    afterID = newAfterID
                    beforeFirst = newBeforeFirst
                }
            }
    }
}

#if os(macOS)
/// Watches right-clicks in the list's window; the handler returns true when it took one.
/// Clicks in other windows (Settings, the menu bar panel, a popover) and clicks while a sheet
/// covers the window (the tour) are left alone.
@MainActor
final class RightClickMonitor {
    var handler: ((NSEvent) -> Bool)?
    /// The window the list is in (set by `ListWindowReader`).
    weak var hostWindow: NSWindow?
    private var token: Any?

    func start() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let monitor = self, let handler = monitor.handler, monitor.accepts(event) else { return event }
                return handler(event) ? nil : event
            }
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
    }

    private func accepts(_ event: NSEvent) -> Bool {
        guard let host = hostWindow, event.window === host else { return false }
        return host.attachedSheet == nil
    }
}

/// Tells the list's right-click watcher which window the list is in.
struct ListWindowReader: NSViewRepresentable {
    let monitor: RightClickMonitor

    func makeNSView(context: Context) -> ListWindowView {
        let view = ListWindowView()
        view.monitor = monitor
        return view
    }

    func updateNSView(_ view: ListWindowView, context: Context) {
        view.monitor = monitor
        if let window = view.window { monitor.hostWindow = window }
    }
}

/// An empty view that reports the window it moves into. It never takes clicks.
final class ListWindowView: NSView {
    weak var monitor: RightClickMonitor?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor?.hostWindow = window
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
#endif

/// The hover insert of the Mac and the iPad's pointer: with the pointer near a row's bottom edge
/// (or the first row's top edge) the divider there lights up with a + tab, and a click on the tab
/// adds a task right there. The tab sits inside this row and is the only part that takes clicks,
/// so a click anywhere else still selects (on iPad edits) the row and a double-click still edits
/// it. Touch never hovers, so a finger never sees it.
struct HoverInsertZone: ViewModifier {
    let leading: CGFloat
    /// The first row also offers its top edge (a task above it).
    let offersTop: Bool
    let onInsert: (VerticalEdge) -> Void

    @State private var edge: VerticalEdge?
    @State private var height: CGFloat = 0

    /// How close to an edge the pointer has to come to light it up.
    private static let zone: CGFloat = 5
    /// The clickable + tab, a little larger than the drawn one.
    private static let tabWidth: CGFloat = 18
    private static let tabHeight: CGFloat = 16

    func body(content: Content) -> some View {
        content
            .overlay(alignment: edge == .top ? .top : .bottom) {
                if let edge {
                    ZStack(alignment: edge == .top ? .topLeading : .bottomLeading) {
                        InsertionLine(leading: leading, edge: edge)
                        Button {
                            onInsert(edge)
                        } label: {
                            Color.clear
                                .frame(width: Self.tabWidth, height: Self.tabHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, max(0, leading - Self.tabWidth))
                        .help("Add a task here")
                        .accessibilityLabel("Add a task here")
                    }
                    .transition(.opacity)
                }
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                height = newHeight
            }
            .onContinuousHover { phase in
                let next: VerticalEdge?
                switch phase {
                case .active(let point):
                    next = Self.litEdge(at: point.y, height: height, current: edge, offersTop: offersTop)
                case .ended:
                    next = nil
                }
                if next != edge { edge = next }
            }
            .animation(Motion.resolved(Motion.hover), value: edge)
    }

    /// The edge the pointer is at. Once lit, an edge stays lit over its whole tab, so the tab
    /// doesn't vanish while the pointer moves onto it.
    private static func litEdge(at y: CGFloat, height: CGFloat, current: VerticalEdge?, offersTop: Bool) -> VerticalEdge? {
        guard height > 0 else { return nil }
        let bottomReach = current == .bottom ? tabHeight : zone
        let topReach = current == .top ? tabHeight : zone
        if y >= height - bottomReach { return .bottom }
        if offersTop && y <= topReach { return .top }
        return nil
    }
}

/// Where a new task will land: the divider itself in the accent colour, from where the text
/// starts to the end, with a small + tab sitting on it just before the text.
struct InsertionLine: View {
    var leading: CGFloat = 34
    var edge: VerticalEdge = .bottom

    var body: some View {
        ZStack(alignment: edge == .bottom ? .bottomLeading : .topLeading) {
            Capsule()
                .fill(.tint)
                .frame(height: 2)
                .padding(.leading, leading)
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 16, height: 16)
                .background(Circle().fill(.tint))
                .padding(.leading, max(0, leading - 18))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
        // It grows out from where the text starts, and fades away.
        .transition(.asymmetric(insertion: .scale(scale: 0.85, anchor: .leading).combined(with: .opacity), removal: .opacity))
    }
}

#if os(iOS)
/// Bulk actions while selecting tasks on iPhone and iPad: how many are selected, then one
/// labelled button per action, in the quick-action panel's colours. Today, Tomorrow, Plan…,
/// Deadline, PH and Priority keep the selection so several changes can follow each other; Done,
/// Move and Delete end it.
struct SelectionBar: View {
    /// The page's rows: the bar acts only on selected lines that are on the page.
    let rows: [ListRow]

    @Environment(AppModel.self) private var app
    /// This bar's entry in `AppModel.composerHeights`, as the bottom bar's.
    @State private var liftID = UUID()

    var body: some View {
        let selected = app.selectedRowIDs
        let tasks = rows.compactMap(\.task).filter { selected.contains($0.rowID) }
        VStack(spacing: 8) {
            Text(tasks.isEmpty ? "Tap tasks to select them" : "\(tasks.count) selected")
                .theoFont(.footnote, weight: .semibold)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 4) {
                    actions(tasks)
                }
                .padding(.horizontal, 12)
            }
        }
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
        // iPhone and iPad: the Undo toast of Today, Tomorrow, Plan… and the rest rises above
        // this bar, as above the bottom bar it stands in for, instead of covering the next
        // button.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            app.composerHeights[liftID] = height
        }
        .onDisappear { app.composerHeights[liftID] = nil }
    }

    @ViewBuilder
    private func actions(_ tasks: [TaskItem]) -> some View {
        let open = tasks.filter { !$0.isDone }
        let allDone = !tasks.isEmpty && open.isEmpty
        actionButton(allDone ? "Reopen" : "Done", allDone ? "arrow.uturn.backward" : "checkmark", .green, enabled: !tasks.isEmpty) {
            if allDone {
                Motion.animate(Motion.list) { app.store.setDone(tasks, false) }
            } else if open.contains(where: { !$0.isOngoing }) {
                app.complete(open)
            } else {
                // Only ongoing tasks: each one is logged for today, as its checkbox does.
                Motion.animate(Motion.list) { app.store.setDone(open, true) }
            }
            app.endSelection()
        }
        if !open.isEmpty && open.allSatisfy({ $0.isPlanned(for: app.dayStart) }) {
            actionButton("Off Plan", "calendar.badge.minus", .gray) {
                Motion.animate(Motion.list) { app.plan(open, for: nil) }
            }
        } else {
            actionButton("Today", "sun.max.fill", .orange, enabled: !open.isEmpty) {
                Motion.animate(Motion.list) { app.plan(open, for: app.dayStart) }
            }
        }
        actionButton("Tomorrow", "moon.zzz.fill", .indigo, enabled: !open.isEmpty) {
            Motion.animate(Motion.list) { app.deferToTomorrow(open) }
        }
        // Next Week or any other day, in the same sheet as a line's Plan….
        actionButton("Plan…", "calendar.badge.plus", Tint.planned, enabled: !open.isEmpty) {
            app.planBatch = TaskBatch(tasks: open)
        }
        actionButton("Deadline", "calendar", .blue, enabled: !tasks.isEmpty) {
            app.dateBatch = TaskBatch(tasks: tasks)
        }
        Menu {
            ForEach(PowerHours.presets, id: \.self) { value in
                Button(PowerHours.format(value)) {
                    Motion.animate(Motion.list) { app.store.setEstimate(tasks, value) }
                }
            }
            Divider()
            Button(role: .destructive) {
                Motion.animate(Motion.list) { app.store.setEstimate(tasks, 0) }
            } label: {
                Label("No Estimate", systemImage: "xmark.circle")
            }
        } label: {
            actionLabel("PH", "timer", .teal)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .disabled(tasks.isEmpty)
        .opacity(tasks.isEmpty ? 0.4 : 1)
        .accessibilityLabel("Power Hours")
        actionButton("Move", "folder.fill", .brown, enabled: !tasks.isEmpty) {
            app.moveBatch = TaskBatch(tasks: tasks)
        }
        // As text lines for Notes or Mail, nested as shown, each with its subtasks (the Mac's ⌘C).
        actionButton("Copy", "doc.on.doc", .gray, enabled: !tasks.isEmpty) {
            let selected = app.selectedRowIDs
            let picked = rows.compactMap { row -> (task: TaskItem, depth: Int)? in
                guard case .task(let task, let depth, _) = row, selected.contains(task.rowID) else { return nil }
                return (task, depth)
            }
            TaskClipboardBridge.copy(TaskDrag.blocks(picked, store: app.store).lines, app: app)
        }
        Menu {
            ForEach(Priority.allCases.reversed()) { priority in
                Button {
                    Motion.animate(Motion.list) { app.store.setPriority(tasks, priority) }
                } label: {
                    Label(priority == .normal ? "No Priority" : "\(priority.title) \(priority.marks)", systemImage: priority.symbol)
                }
            }
        } label: {
            actionLabel("Priority", "exclamationmark", .purple)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .disabled(tasks.isEmpty)
        .opacity(tasks.isEmpty ? 0.4 : 1)
        .accessibilityLabel("Priority")
        actionButton("Delete", "trash.fill", .red, enabled: !tasks.isEmpty) {
            Motion.animate(Motion.list) { app.delete(tasks) }
            app.endSelection()
        }
    }

    private func actionButton(_ title: String, _ symbol: String, _ color: Color, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            actionLabel(title, symbol, color)
        }
        .buttonStyle(.pressable)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel(title)
    }

    /// A round, coloured icon with its name underneath, like the quick-action panel's.
    private func actionLabel(_ title: String, _ symbol: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(color.gradient))
            Text(title)
                .theoFont(.caption2, weight: .medium)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .fixedSize()
        }
        .frame(minWidth: 54)
        .contentShape(Rectangle())
    }
}
#endif

/// ⌘C / ⌘X / ⌘V on a Mac list while no line is being edited (inside a line the text field takes
/// them): Copy puts the selected lines on the clipboard as text, Cut does that and deletes
/// them (with Undo in the toast), Paste adds the clipboard's lines to the list. On iPhone and
/// iPad, Copy is in a line's menu and the Select bar, and a list pasted into a line or the bottom
/// bar becomes lines.
private struct ListClipboard: ViewModifier {
    let copyText: () -> String
    /// The text for the clipboard; the lines go once it's handed over ("" = nothing to cut).
    let cut: () -> String
    let paste: (String) -> Void

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .onCopyCommand {
                let text = copyText()
                return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
            }
            .onCutCommand {
                let text = cut()
                return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
            }
            .onPasteCommand(of: [.plainText, .utf8PlainText]) { _ in
                if let text = NSPasteboard.general.string(forType: .string) { paste(text) }
            }
        #else
        content
        #endif
    }
}

