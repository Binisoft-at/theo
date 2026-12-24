import SwiftUI
import SwiftData
import TheoCore
#if os(macOS)
import AppKit
#endif

/// Pick what each day is for: choose a day, then plan tasks for it. Unfinished tasks from
/// earlier days, tasks due by then and the most important ones come first; everything else
/// follows by group. A planned parent shows once, with its subtasks counted. Planning ahead
/// keeps the plans of the days in between apart (folded, without "Add All").
/// A wide page (Mac, iPad) splits in two: what to plan on the left, the chosen day's plan on
/// the right, with tasks dragged across to plan them and back to take them off.
struct PlanView: View {
    @Environment(AppModel.self) private var app
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    /// The largest text sizes: a shorter day card and entry prompt, so the first tasks show.
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Every live line, finished ones too, so subtasks nest under their parents exactly as the
    /// group page shows them. (Not windowed like Today: an open subtask whose parent was
    /// finished long ago would nest under the wrong line.)
    @Query private var allLive: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var selected: Date?
    /// How "Browse All Tasks" is sorted into sections, which are open, and what's searched.
    @AppStorage("plan.browse") private var browseRaw = PlanBrowse.group.rawValue
    /// The Mac's selected lines are drawn in the accent's deeper shade in light mode (see
    /// `planList`). The app's own defaults, also inside the tour.
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @State private var expanded: Set<String> = []
    @State private var browseSearch = ""
    /// What's typed in the search; it's applied once typing pauses, so every keystroke doesn't
    /// rebuild the page.
    @State private var searchDraft = ""
    /// The task whose colourful quick-action panel is open (Quick Edit in a line's menu).
    @State private var actionTaskID: UUID?
    /// Two panes: the pane a task is dragged over, for its highlight.
    @State private var dropTarget: PlanPane?
    /// Two panes: where the current drag started.
    @State private var dragOrigin = DragOrigin()
    /// A light tick for every task planned or taken off with a tap, a click or "Add All".
    @State private var planTicks = 0
    /// A soft knock for every drop that planned tasks or took them off.
    @State private var dropTicks = 0
    #if os(macOS)
    /// Right-clicks on a line open its quick actions, as in every other list (`RightClickMonitor`).
    @State private var rightClick = RightClickMonitor()
    /// Where each line is in the window, for the right-click (kept outside SwiftUI state).
    @State private var frames = RowFrames()
    /// The page's main list (the one list, or the left pane) has the keyboard: ↑ ↓ and Space work
    /// in it at once after a page picked from the Go menu (`AppModel.wantsListFocus`).
    @FocusState private var listFocused: Bool
    #endif

    /// The pane a drag started in. A plain box: setting it as a drag starts redraws nothing.
    final class DragOrigin {
        var pane: PlanPane?
    }

    /// The nesting of every group with open tasks, made with the page's lists (a plain box, so
    /// filling it redraws nothing), for the task trees the lines open.
    final class TreeIndex {
        var layouts: [UUID?: SectionLayout] = [:]
    }
    @State private var trees = TreeIndex()

    private var accentChoice: AccentChoice { AccentChoice(rawValue: accentRaw) ?? .standard }

    /// The id the query asks for while the page is hidden: no line has it. A fixed one, so
    /// redraws hand the query the same filter.
    private static let nothing = UUID()

    /// `today` is kept for the callers; every live line is read (see `allLive`). Hidden behind
    /// another iPhone tab (`isActive` false), where the page stays alive, nothing is fetched
    /// until it is in front again, so a change elsewhere doesn't refetch the whole history and
    /// rebuild the lists nobody sees.
    init(today: Date = DayBoundary.current.start(of: Date()), isActive: Bool = true) {
        if isActive {
            _allLive = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
        } else {
            let hiddenID = Self.nothing
            _allLive = Query(filter: #Predicate<TaskItem> { $0.uuid == hiddenID }, sort: \TaskItem.sortOrder)
        }
    }

    /// Everything the page lists for the selected day.
    private struct PageLists {
        let day: Date
        let delta: Int
        let openTasks: [TaskItem]
        let planned: [TaskItem]
        let plannedBlocks: [PlanBlock]
        let missedBlocks: [PlanBlock]
        let aheadBlocks: [PlanBlock]
        let dueBlocks: [PlanBlock]
        let ongoingBlocks: [PlanBlock]
        let importantBlocks: [PlanBlock]
        /// Every other open task, for Browse All Tasks.
        let others: [TaskItem]
        /// Every live line by group, made once per render: the totals, the day strip and Browse
        /// read the nesting from it instead of each fetching the groups again.
        let full: [UUID?: [TaskItem]]
        /// Power Hours planned for the day (open), and with what's already done on it.
        let plannedHours: Double
        let dayHours: Double
        /// Power Hours already finished today (the day strip's Today counts them with its plan).
        let doneToday: Double
        /// A usual day's Power Hours (0 until there's enough history).
        let usual: Double
    }

    /// Logical start of the selected day (defaults to today). A day picked earlier that's no
    /// longer ahead (Plan left open overnight, the Today chip tapped yesterday) is today again,
    /// so nothing is planned for a day that's over.
    private var day: Date {
        if let selected, DateText.dayDelta(selected, today: app.dayStart) > 0 { return selected }
        return app.dayStart
    }

    /// The folded "Already planned earlier" section's key in `expanded`.
    private static let earlierKey = "plan.earlier"

    /// From this width on, the page shows two panes (Mac, and iPad at regular width).
    private static let twoPaneWidth: CGFloat = 880

    /// Something small that comes and goes in place (the Today button).
    private static let popIn: AnyTransition = .scale(scale: 0.92).combined(with: .opacity)
    /// A note that slides in from the edge it's pinned to ("More than a usual day").
    private static let fromTrailing: AnyTransition = .scale(scale: 0.92, anchor: .trailing).combined(with: .opacity)

    #if os(macOS)
    private static let emptyHint = "Nothing planned yet. Click a task's circle below, or select it and press Space, to add it."
    private static let browseHint = "Click a section to open it, then a task's circle to plan it, or select tasks (⇧ or ⌘ for several) and press Space; their subtasks come along. Click a task to see its details."
    private static let browseHintWide = "Click a section to open it, then drag tasks onto the plan on the right, double-click one, or select them (⇧ or ⌘ for several) and press Space; their subtasks come along. Click a task to see its details."
    private static let dropHintDetail = "Or double-click one on the left, or select some and press Space. Drag a planned task back to the left (or press Space) to take it off."
    #else
    private static let emptyHint = "Nothing planned yet. Tap a task below to add it."
    private static let browseHint = "Tap a section to open it, then tap a task to plan it (its subtasks come along)."
    private static let browseHintWide = "Tap a section to open it, then drag a task onto the plan on the right, or tap it (its subtasks come along)."
    private static let dropHintDetail = "Or tap one on the left. Drag a planned task back to the left to take it off."
    #endif
    private static let dragBackHint = "Drag a task back to the left to take it off this day."
    #if os(macOS)
    private static let addHint = "Click ⊕ to put a task on the day (its subtasks come along). The list button on the right shows its subtasks, each with its own ⊕."
    #else
    private static let addHint = "Tap a task to put it on the day (its subtasks come along). The list button on the right shows its subtasks, each to plan on its own."
    #endif

    var body: some View {
        let lists = pageLists(for: day)
        let home = focusHome
        page(lists)
            .navigationTitle("Plan")
            // During a system Focus, the same note as on Today says why other groups are away.
            .safeAreaInset(edge: .top, spacing: 0) {
                if let label = focusLabel {
                    FocusFilterNote(groups: label, lifted: app.focusFilterLifted) {
                        app.liftFocusFilter(!app.focusFilterLifted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // In line with the day strip and the cards under it.
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                }
            }
            .composerBar {
                QuickEntryBar(defaultGroupID: home, placeholder: entryPlaceholder(lists.day), plansFor: lists.day)
                    .stepsAsideWhileEditing()
            }
            .sensoryFeedback(.selection, trigger: planTicks)
            .sensoryFeedback(.impact(weight: .light), trigger: dropTicks)
            .onAppear(perform: openTreesForScreenshot)
            // "Open Plan" from a day's page (or a line about a day) opens on that day.
            .onChange(of: app.planDayRequest, initial: true) { _, request in
                guard let request else { return }
                selected = request
                app.planDayRequest = nil
            }
            // ⌘← / ⌘→ (Go → Previous / Next Day): the day before or after, within the day
            // strip's days, as a tap on one of them. A day further out (opened from Today's
            // page for it) steps back towards them.
            .onChange(of: app.planStepRequest) { _, step in
                guard let step else { return }
                app.planStepRequest = nil
                let next = DayBoundary.current.dayStart(byAdding: step.delta, to: day)
                let ahead = DateText.dayDelta(next, today: app.dayStart)
                guard ahead < DayStrip.length || step.delta < 0 else { return }
                Motion.animate(Motion.list) { selected = ahead > 0 ? next : nil }
            }
            #if os(macOS)
            // The window the lists are in: the right-click watcher only takes clicks there.
            .background(ListWindowReader(monitor: rightClick))
            .onAppear(perform: startRightClick)
            .onDisappear { rightClick.stop() }
            .onAppear(perform: takeListFocusIfAsked)
            .onChange(of: app.wantsListFocus) { _, wants in
                if wants { takeListFocusIfAsked() }
            }
            #endif
    }

    /// "Work": the groups a system Focus shows (nil: no Focus filters Theo). Also while "Show All"
    /// has set it aside, so the note can take it back.
    private var focusLabel: String? {
        guard FocusFilterState.shown(app.focusFilterIDs, in: groups) != nil else { return nil }
        return FocusFilterState.label(app.focusFilterIDs, in: groups)
    }

    /// Where a line typed into the bar goes during a system Focus that shows only some groups:
    /// its first group (as on Today), since Quick Entry's lines are out of sight then and the new
    /// line would leave the page at once. nil (Quick Entry) otherwise.
    private var focusHome: UUID? {
        guard FocusFilterState.shown(app.focusFilterShown, in: groups) != nil else { return nil }
        return FocusFilterState.chosenGroups(app.focusFilterIDs, in: groups.activeOnly).first?.uuid
    }

    /// Two panes are offered on the Mac and on an iPad at regular width, never on an iPhone.
    private var allowsTwoPanes: Bool {
        #if os(iOS)
        return sizeClass == .regular
        #else
        return true
        #endif
    }

    /// Two panes once the page is wide enough, otherwise the one list.
    @ViewBuilder
    private func page(_ lists: PageLists) -> some View {
        if allowsTwoPanes {
            GeometryReader { proxy in
                if proxy.size.width >= Self.twoPaneWidth {
                    twoPanes(lists, width: proxy.size.width)
                } else {
                    singleList(lists)
                }
            }
        } else {
            singleList(lists)
        }
    }

    private func pageLists(for day: Date) -> PageLists {
        let live = allLive
        let full = Dictionary(grouping: live, by: \.groupID)
        // Groups that are switched off stay out of planning, and so do those a system Focus
        // doesn't show (Work, say) until Today's "Show All".
        let openTasks = live.filter { !$0.isDone }.activeOnly(groups).focusFiltered(groups, ids: app.focusFilterShown)
        let delta = DateText.dayDelta(day, today: app.dayStart)
        let todayKey = app.todayKey
        let dayKey = Calendar.current.startOfDay(for: day)
        let planned = rankedTop(openTasks.filter { $0.isPlanned(for: day) }, day: day)
        let rest = openTasks.filter { !$0.isPlanned(for: day) }
        // Plans of past days that weren't finished.
        let missed = rankedTop(rest.filter { $0.isLeftOver(before: app.dayStart) }, day: day)
        // Planning ahead: what's already on today's plan or a later day's before the selected one.
        let ahead = aheadOrder(rest.filter { task in
            guard let plannedDay = task.plannedDayLocal, plannedDay >= todayKey, plannedDay < dayKey else { return false }
            return !isDoneForToday(task)
        }, day: day)
        let earlierIDs = Set(missed.map(\.uuid)).union(ahead.map(\.uuid))
        let due = rankedTop(rest.filter { task in
            guard !earlierIDs.contains(task.uuid), let date = task.dueLocal else { return false }
            return DateText.dayDelta(date, today: day) <= 0
        }, day: day)
        let suggested = earlierIDs.union(due.map(\.uuid))
        // Ongoing work, to pick for the day (it never finishes, so it's always on offer).
        let ongoing = rankedTop(rest.filter { $0.isOngoing && !suggested.contains($0.uuid) }, day: day)
        let important = Array(rankedTop(rest.filter { !suggested.contains($0.uuid) && $0.plannedDay == nil && !$0.isOngoing }, day: day).prefix(5))
        let shownAbove = suggested.union(important.map(\.uuid)).union(ongoing.map(\.uuid))
        // Every group with open tasks (Browse lists them all), for the lines' task trees too.
        let layouts = PlanBlocks.layouts(for: openTasks, live: live)
        trees.layouts = layouts
        // A planned parent counts its subtasks planned for the day, finished ones too.
        let plannedBlocks = PlanBlocks.make(planned, layouts: layouts) { $0.isPlanned(for: day) }
        let missedBlocks = PlanBlocks.make(missed, layouts: layouts)
        let aheadBlocks = PlanBlocks.make(ahead, layouts: layouts)
        let dueBlocks = PlanBlocks.make(due, layouts: layouts)
        let ongoingBlocks = PlanBlocks.make(ongoing, layouts: layouts)
        let importantBlocks = PlanBlocks.make(important, layouts: layouts)
        let others = rest.filter { !shownAbove.contains($0.uuid) }
        let plannedHours = PageBuilder.estimateTotals(planned, fullSections: full).open
        let doneToday = doneHours(on: app.dayStart, full: full)
        return PageLists(
            day: day,
            delta: delta,
            openTasks: openTasks,
            planned: planned,
            plannedBlocks: plannedBlocks,
            missedBlocks: missedBlocks,
            aheadBlocks: aheadBlocks,
            dueBlocks: dueBlocks,
            ongoingBlocks: ongoingBlocks,
            importantBlocks: importantBlocks,
            others: others,
            full: full,
            plannedHours: plannedHours,
            dayHours: plannedHours + (delta == 0 ? doneToday : 0),
            doneToday: doneToday,
            usual: Self.usualDay(live, today: app.dayStart, fullSections: full)
        )
    }

    // MARK: - One list

    /// The day strip, the day's plan, then everything to plan (iPhone, and any narrow page).
    private func singleList(_ lists: PageLists) -> some View {
        let usual = lists.usual
        // Power Hours on the day: what's planned, and (today) what's already done.
        let hours = lists.dayHours
        return VStack(spacing: 0) {
            DayStrip(selected: lists.day, tasks: lists.openTasks, onSelect: { selected = $0 }, fullSections: lists.full,
                     usual: lists.usual, doneToday: lists.doneToday)
                #if os(iOS)
                // The list's canvas, up behind the title too: strip and list read as one page.
                .background(Palette.canvas)
                #endif
            planList(day: lists.day) {
                Section {
                    summary(planned: lists.planned, estimate: lists.plannedHours, lines: lists.plannedBlocks.count, day: lists.day)
                    // How full the day is next to a usual one, as on the iPad and the Mac.
                    if usual > 0 {
                        usualMeter(hours: hours, usual: usual)
                    }
                }
                Section {
                    if lists.plannedBlocks.isEmpty {
                        Text(Self.emptyHint)
                            .theoFont(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(lists.plannedBlocks) { block in
                        row(block, isPlanned: true, day: lists.day, pane: nil)
                    }
                } header: {
                    SectionHeading(dayTitle(lists.day), symbol: daySymbol(lists.day), color: dayTint(lists.day))
                }
                suggestions(lists, pane: nil)
            }
            #if os(iOS)
            .listStyle(.insetGrouped)
            #else
            .frame(maxWidth: 920)
            .frame(maxWidth: .infinity)
            #endif
        }
    }

    /// Everything but the day's plan: what's suggested for it, then Browse All Tasks.
    /// `pane`: with two panes, the lines can be dragged across (nil = one list, no dragging).
    @ViewBuilder
    private func suggestions(_ lists: PageLists, pane: PlanPane?) -> some View {
        addHeading(day: lists.day)
        if !lists.missedBlocks.isEmpty {
            section("Unfinished from earlier", symbol: "arrow.uturn.forward", color: Tint.overdue,
                    blocks: lists.missedBlocks, day: lists.day, pane: pane)
        }
        if lists.delta == 1 && !lists.aheadBlocks.isEmpty {
            // The evening carry-over: what's left of today, one tap onto tomorrow.
            section("Still open today", symbol: "sun.max", color: Tint.today,
                    blocks: lists.aheadBlocks, day: lists.day, pane: pane)
        }
        if lists.delta > 1 && !lists.aheadBlocks.isEmpty {
            earlierSection(lists.aheadBlocks, day: lists.day, pane: pane)
        }
        if !lists.dueBlocks.isEmpty {
            section("Due by then", symbol: "flag.fill", color: Tint.deadline,
                    blocks: lists.dueBlocks, day: lists.day, pane: pane)
        }
        if !lists.ongoingBlocks.isEmpty {
            section("Ongoing", symbol: "infinity", color: Tint.ongoing,
                    blocks: lists.ongoingBlocks, day: lists.day, pane: pane)
        }
        if !lists.importantBlocks.isEmpty {
            section("Most important", symbol: "exclamationmark.2", color: Tint.priority,
                    blocks: lists.importantBlocks, day: lists.day, pane: pane)
        }
        browseSections(lists.others, open: lists.openTasks, full: lists.full, day: lists.day, pane: pane)
    }

    /// Where the day's plan ends and picking begins: "Add to today", and how.
    private func addHeading(day: Date) -> some View {
        Section {
        } header: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Add to " + shortDay(day))
                    .theoFont(.title3, weight: .bold, design: .rounded)
                    .foregroundStyle(.primary)
                Text(Self.addHint)
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            .textCase(nil)
            .padding(.top, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    // MARK: - Lists, selection and keys

    /// One of the page's lists. On the Mac its lines are selected like every other list's: a
    /// click selects one, ⇧ or ⌘ add more, ↑ ↓ move; Space plans them for `day` (or takes them
    /// off), Return shows them in the details column, ⌫ deletes them (with Undo), a double-click
    /// plans them, and Control-click opens the same menu as everywhere else.
    /// `main`: the list that takes the keyboard when it's asked for (the plan's own pane doesn't).
    /// The selection's highlight takes the accent's deeper shade in light mode, so the selected
    /// line's white words read; the lines themselves keep the accent.
    @ViewBuilder
    private func planList<Content: View>(day: Date, main: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        let rows = content()
        #if os(macOS)
        if main {
            macListKeys(List(selection: selectionBinding) { rows.tint(accentChoice.color) }.tint(accentChoice.ink), day: day)
                .focused($listFocused)
        } else {
            macListKeys(List(selection: selectionBinding) { rows.tint(accentChoice.color) }.tint(accentChoice.ink), day: day)
        }
        #else
        // On Theo's canvas (warm paper, deep navy in dark mode), around the grouped cards.
        List {
            rows
        }
        .theoPageBackground()
        #endif
    }

    /// Plans `tasks` for `day`, or takes them off when every one is on it already (with Undo).
    private func togglePlan(_ tasks: [TaskItem], day: Date) {
        let open = tasks.filter { !$0.isDone }
        guard !open.isEmpty else { return }
        let takeOff = open.allSatisfy { $0.isPlanned(for: day) }
        let changing = takeOff ? open : open.filter { !$0.isPlanned(for: day) }
        Motion.animate(Motion.list) { app.plan(changing, for: takeOff ? nil : day) }
        planTicks += 1
    }

    #if os(macOS)
    /// The selection the menus, the Task menu and the details column act on (one for the app).
    private var selectionBinding: Binding<Set<String>> {
        let model = app
        return Binding(get: { model.selectedRowIDs }, set: { model.selectedRowIDs = $0 })
    }

    /// Text is being typed (the search field, the bar at the bottom): the keys are the field's.
    private static var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }

    /// The tasks of the lines `ids` names, in the page's order.
    private func tasks(in ids: Set<String>) -> [TaskItem] {
        let uuids = Set(ids.compactMap { id -> UUID? in
            guard id.hasPrefix("t-") else { return nil }
            return UUID(uuidString: String(id.dropFirst(2)))
        })
        guard !uuids.isEmpty else { return [] }
        return allLive.filter { uuids.contains($0.uuid) }
    }

    /// The keys and menus every Mac list has (see `TaskListView`), with Plan's own main action:
    /// Space and a double-click plan the selected lines for the day or take them off.
    private func macListKeys<L: View>(_ list: L, day: Date) -> some View {
        list
            .contextMenu(forSelectionType: String.self) { ids in
                selectionMenu(ids)
            } primaryAction: { ids in
                togglePlan(tasks(in: ids), day: day)
            }
            .onDeleteCommand {
                app.delete(app.selectedTasks)
            }
            // ⌘C copies the selected lines as text, as in every other list (in their manual
            // order). Cut and paste mean nothing here: Plan only shows the lines.
            .onCopyCommand {
                guard !Self.isEditingText else { return [] }
                let text = TaskDrag.text(app.selectedTasks.map { (task: $0, depth: 0) })
                return text.isEmpty ? [] : [NSItemProvider(object: text as NSString)]
            }
            .onKeyPress(.space) {
                guard !Self.isEditingText else { return .ignored }
                let tasks = app.selectedTasks.filter { !$0.isDone }
                guard !tasks.isEmpty else { return .ignored }
                togglePlan(tasks, day: day)
                return .handled
            }
            .onKeyPress(.return) {
                guard !Self.isEditingText else { return .ignored }
                let tasks = app.selectedTasks
                guard let first = tasks.first else { return .ignored }
                if tasks.count == 1 {
                    app.showDetails(first)
                } else {
                    // Several: the details column shows what can be changed on all of them.
                    Motion.animate(Motion.layout) { app.showInspector = true }
                }
                return .handled
            }
    }

    /// Takes the keyboard for the main list when it was asked for (a page picked from the Go menu,
    /// see `AppModel.wantsListFocus`), after this update, once the list is in its window.
    private func takeListFocusIfAsked() {
        guard app.wantsListFocus else { return }
        app.wantsListFocus = false
        Task { @MainActor in
            guard !Self.isEditingText else { return }
            listFocused = true
        }
    }

    /// Control-click (or a right-click outside the lines' quick actions): the menu every list has.
    @ViewBuilder
    private func selectionMenu(_ ids: Set<String>) -> some View {
        let picked = tasks(in: ids)
        if !picked.isEmpty {
            TaskMenuItems(tasks: picked)
        }
    }

    /// A right-click on a line opens its colourful quick actions above it, for the whole
    /// selection when the line is part of it, as in every other list (Control-click still shows
    /// the menu). Only clicks in the page's own window count (see `RightClickMonitor`).
    private func startRightClick() {
        let boxes = frames
        let model = app
        rightClick.handler = { event in
            guard let content = event.window?.contentView else { return false }
            var point = content.convert(event.locationInWindow, from: nil)
            if !content.isFlipped { point.y = content.bounds.height - point.y }
            guard let hit = boxes.byID.first(where: { $0.value.contains(point) }),
                  let uuid = UUID(uuidString: String(hit.key.dropFirst(2))) else { return false }
            if !model.selectedRowIDs.contains(hit.key) { model.selectedRowIDs = [hit.key] }
            actionTaskID = uuid
            return true
        }
        rightClick.start()
    }

    /// A line as the Mac's lists know it: tagged for the selection, its place noted for the
    /// right-click, and with two panes dragged to the other pane (the selected lines with it
    /// when it's one of them), the way any list's lines are dragged.
    private func macRow(_ line: PlanRow, task: TaskItem, pane: PlanPane?) -> some View {
        let id = task.rowID
        let boxes = frames
        return line
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                boxes.byID[id] = frame
            }
            // A line scrolled out of view keeps no stale place.
            .onDisappear { boxes.byID[id] = nil }
            .itemProvider(dragProvider(for: task, pane: pane))
            .tag(id)
    }

    /// What a line hands the system as it's dragged: its task, or every selected line's when
    /// it's one of several selected. Lines in one list (no panes) aren't dragged.
    private func dragProvider(for task: TaskItem, pane: PlanPane?) -> (() -> NSItemProvider?)? {
        guard let pane else { return nil }
        let origin = dragOrigin
        let model = app
        return {
            origin.pane = pane
            let selected = model.selectedTasks
            let ids: [UUID] = selected.count > 1 && selected.contains(where: { $0 === task }) ? selected.map(\.uuid) : [task.uuid]
            // Other apps get this line's title (each dragged line hands over its own).
            return TaskDrag.itemProvider(for: ids, text: TaskDrag.text([(task, 0)]))
        }
    }
    #endif

    // MARK: - Two panes

    /// What to plan on the left, the day's plan on the right. A task dragged across is planned
    /// for the day; a planned one dragged back is taken off.
    private func twoPanes(_ lists: PageLists, width: CGFloat) -> some View {
        let planWidth: CGFloat = min(520, max(360, (width * 0.42).rounded()))
        return HStack(spacing: 0) {
            suggestionsPane(lists)
                #if os(macOS)
                .frame(maxWidth: 920)
                #endif
                .frame(maxWidth: .infinity)
            Divider()
            plannedPane(lists)
                .frame(width: planWidth)
        }
    }

    /// The left pane: suggestions and Browse. A planned task dropped here comes off the day.
    private func suggestionsPane(_ lists: PageLists) -> some View {
        let origin = dragOrigin
        let shown = dropTarget == .suggestions && origin.pane == .planned
        return planList(day: lists.day) {
            suggestions(lists, pane: .suggestions)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .overlay {
            dropHighlight(shown, text: "Off Plan", symbol: "calendar.badge.minus", tint: Tint.offPlan)
        }
        .dropDestination(for: TaskDragItem.self) { items, _ in
            dropOffPlan(TaskDrag.payloads(items), day: lists.day)
        } isTargeted: { over in
            setTarget(.suggestions, over)
        }
    }

    /// The right pane: the day strip (a task dropped on a day is planned for it) over the
    /// chosen day's plan.
    private func plannedPane(_ lists: PageLists) -> some View {
        VStack(spacing: 0) {
            DayStrip(selected: lists.day, tasks: lists.openTasks, onSelect: { selected = $0 }, onDrop: { day, items in
                dropOnPlan(items, day: day)
            }, fullSections: lists.full, usual: lists.usual, doneToday: lists.doneToday)
            #if os(iOS)
            .background(Palette.canvas)
            #endif
            plannedList(lists)
        }
    }

    private func plannedList(_ lists: PageLists) -> some View {
        let origin = dragOrigin
        let shown = dropTarget == .planned && origin.pane != .planned
        let usual = lists.usual
        // Power Hours on the day: what's planned, and (today) what's already done.
        let hours = lists.dayHours
        return planList(day: lists.day, main: false) {
            Section {
                summary(planned: lists.planned, estimate: lists.plannedHours, lines: lists.plannedBlocks.count, day: lists.day)
                if usual > 0 {
                    usualMeter(hours: hours, usual: usual)
                }
            }
            plannedSectionWide(lists)
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .overlay {
            dropHighlight(shown, text: "Plan for " + shortDay(lists.day), symbol: planSymbol(lists.day), tint: dayTint(lists.day))
        }
        .dropDestination(for: TaskDragItem.self) { items, _ in
            dropOnPlan(TaskDrag.payloads(items), day: lists.day)
        } isTargeted: { over in
            setTarget(.planned, over)
        }
    }

    /// The day's plan, as a column that takes dropped tasks.
    private func plannedSectionWide(_ lists: PageLists) -> some View {
        Section {
            if lists.plannedBlocks.isEmpty {
                dropHint(day: lists.day)
            }
            ForEach(lists.plannedBlocks) { block in
                row(block, isPlanned: true, day: lists.day, pane: .planned)
            }
        } header: {
            SectionHeading(dayTitle(lists.day), symbol: daySymbol(lists.day), color: dayTint(lists.day))
        } footer: {
            if !lists.plannedBlocks.isEmpty {
                Text(Self.dragBackHint)
            }
        }
    }

    /// Nothing planned yet: where to drop, in the colour of planning for that day.
    private func dropHint(day: Date) -> some View {
        let tint = dayTint(day)
        return VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down")
                .theoFont(.title2)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
            Text("Drag tasks here to plan them for \(shortDay(day)).")
                .theoFont(.headline)
            Text(Self.dropHintDetail)
                .theoFont(.subheadline)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 12)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        }
        .padding(.vertical, 4)
    }

    /// The day's Power Hours (planned, plus what's already done today) against a usual day, the
    /// way Today's header compares them: orange when it's clearly more. The bar grows and the
    /// note slides in as tasks come and go.
    private func usualMeter(hours: Double, usual: Double) -> some View {
        let quarter = (usual * 4).rounded() / 4
        let typical: Double = quarter > 0 ? quarter : usual
        let over: Bool = DayReview.isOverplanned(planned: hours, average: usual)
        let fraction: Double = typical > 0 ? hours / typical : 0
        let barTint: Color = over ? Color.orange : Tint.powerHours
        // At the largest text sizes only the warning stays on the line; VoiceOver still hears
        // what a usual day is (the value below).
        let dropsUsual: Bool = over && typeSize.isAccessibilitySize
        let usualSpoken: String = dropsUsual ? ", a usual day " + PowerHours.usualDay(usual) : ""
        let spokenValue: String = PowerHours.format(hours) + " on the day" + usualSpoken
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if !dropsUsual {
                    Text("A usual day: " + PowerHours.usualDay(usual))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: typical))
                        .accessibilityLabel(PowerHours.spoken("A usual day: " + PowerHours.usualDay(usual)))
                }
                Spacer(minLength: 0)
                if over {
                    Text("More than a usual day")
                        .foregroundStyle(Tint.todayInk)
                        .transition(Self.fromTrailing)
                }
            }
            .theoFont(.caption, weight: .medium)
            .foregroundStyle(.secondary)
            UsualDayBar(fraction: fraction, tint: barTint)
        }
        .animation(Motion.resolved(Motion.layout), value: hours)
        .accessibilityElement(children: .combine)
        .accessibilityValue(PowerHours.spoken(spokenValue))
    }

    /// A pane a task is dragged over: washed in the colour of what letting go does (the day's
    /// orange or indigo to plan, grey to take off), with a floating label that says it.
    @ViewBuilder
    private func dropHighlight(_ shown: Bool, text: String, symbol: String, tint: Color) -> some View {
        if shown {
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(tint.opacity(0.08))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tint.opacity(0.6), lineWidth: 2)
                dropLabel(text, symbol: symbol, tint: tint)
                    .padding(.top, 12)
            }
            .padding(6)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    private func dropLabel(_ text: String, symbol: String, tint: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(tint)
        }
        .theoFont(.subheadline, weight: .semibold)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    /// The drop highlight follows the pointer from pane to pane with a quick fade.
    private func setTarget(_ pane: PlanPane, _ over: Bool) {
        Motion.animate(Motion.hover) {
            updateTarget(pane, over)
        }
    }

    private func updateTarget(_ pane: PlanPane, _ over: Bool) {
        if over {
            dropTarget = pane
        } else if dropTarget == pane {
            dropTarget = nil
        }
    }

    /// The open tasks a drop names (text from anywhere else names none).
    private func droppedTasks(_ items: [String]) -> [TaskItem] {
        var seen = Set<UUID>()
        var result: [TaskItem] = []
        for item in items {
            for id in PlanDragPayload.taskIDs(from: item) where !seen.contains(id) {
                seen.insert(id)
                if let task = allLive.first(where: { $0.uuid == id }), !task.isDone {
                    result.append(task)
                }
            }
        }
        return result
    }

    /// Dropped on the plan or on a day in the strip: planned for that day (with Undo).
    private func dropOnPlan(_ items: [String], day: Date) -> Bool {
        dragOrigin.pane = nil
        let tasks = droppedTasks(items).filter { !$0.isPlanned(for: day) }
        guard !tasks.isEmpty else { return false }
        Motion.animate(Motion.list) { app.plan(tasks, for: day) }
        dropTicks += 1
        return true
    }

    /// A planned task dropped on the left: off the day's plan (with Undo).
    private func dropOffPlan(_ items: [String], day: Date) -> Bool {
        dragOrigin.pane = nil
        let tasks = droppedTasks(items).filter { $0.isPlanned(for: day) }
        guard !tasks.isEmpty else { return false }
        Motion.animate(Motion.list) { app.plan(tasks, for: nil) }
        dropTicks += 1
        return true
    }

    /// Power Hours a usual day gets done: the last seven days before today, counted the way
    /// Today and the Day Review count them (0 until two of those days had something done).
    /// `fullSections`: every live line by group when the page has them at hand.
    static func usualDay(_ allLive: [TaskItem], today: Date, fullSections: [UUID?: [TaskItem]]? = nil) -> Double {
        let boundary = DayBoundary.current
        let weekStart = boundary.dayStart(byAdding: -7, to: today)
        var byDay: [Date: [TaskItem]] = [:]
        for task in allLive where task.isDone {
            guard let finishedAt = task.completedAt, finishedAt >= weekStart, finishedAt < today else { continue }
            byDay[boundary.start(of: finishedAt), default: []].append(task)
        }
        let full = fullSections ?? PageBuilder.sections(containing: Array(byDay.values.joined()))
        let days: [DayReview.Day] = byDay.map { entry in
            DayReview.Day(start: entry.key, powerHours: PageBuilder.estimateTotals(entry.value, fullSections: full).done,
                          done: entry.value.count)
        }
        return DayReview.activeAverage(days)
    }

    /// Power Hours already finished on `day` (only today has any).
    private func doneHours(on day: Date, full: [UUID?: [TaskItem]]) -> Double {
        let finished = allLive.filter { $0.isDone && $0.isOnPage(of: day) }.activeOnly(groups)
            .focusFiltered(groups, ids: app.focusFilterShown)
        return PageBuilder.estimateTotals(finished, fullSections: full).done
    }

    /// Today's sun, tomorrow's moon, a calendar for later days: what dropping a task does.
    private func planSymbol(_ day: Date) -> String {
        switch DateText.dayDelta(day, today: app.dayStart) {
        case 0: "sun.max.fill"
        case 1: "moon.zzz.fill"
        default: "calendar.badge.plus"
        }
    }

    /// The day itself: Today's sun, Tomorrow's moon, a calendar with a check for a later day.
    private func daySymbol(_ day: Date) -> String {
        switch DateText.dayDelta(day, today: app.dayStart) {
        case 0: "sun.max.fill"
        case 1: "moon.zzz.fill"
        default: "calendar.badge.checkmark"
        }
    }

    /// The colour of planning for a day: Today's orange, the planned indigo for any later day.
    private func dayTint(_ day: Date) -> Color {
        DateText.dayDelta(day, today: app.dayStart) == 0 ? Tint.today : Tint.planned
    }

    // MARK: - Pieces

    /// The chosen day at the top of its plan: its symbol on a tile in the day's colour, the
    /// date, and "3 planned (8 with subtasks) · 5 PH". The date and the numbers roll when the
    /// day or its plan changes.
    private func summary(planned: [TaskItem], estimate: Double, lines: Int, day: Date) -> some View {
        let count: String = lines < planned.count ? "\(lines) planned (\(planned.count) with subtasks)" : "\(planned.count) planned"
        // The figure and its unit on one line (`formatUnbroken`): "· 5" with "PH" alone under it.
        let detail: String = planned.isEmpty ? "Nothing planned" : count + (estimate > 0 ? " · " + PowerHours.formatUnbroken(estimate) : "")
        let isToday: Bool = Calendar.current.isDate(day, inSameDayAs: app.dayStart)
        // At the largest text sizes the decorative tile stays away and the date is the short
        // one ("Wed, 23 Dec"), so the card leaves room for the first tasks.
        return HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                dayBadge(day)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(typeSize.isAccessibilitySize ? DateText.shortDay(day) : DateText.pageTitle(day))
                    .theoFont(.title3, weight: .bold, design: .rounded)
                    .contentTransition(.numericText(value: day.timeIntervalSinceReferenceDate))
                Text(detail)
                    .monospacedDigit()
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: estimate))
                    .accessibilityLabel(PowerHours.spoken(detail))
            }
            .animation(Motion.resolved(Motion.tap), value: detail)
            Spacer(minLength: 8)
            if !isToday {
                todayButton
                    .transition(Self.popIn)
            }
        }
    }

    /// The day's symbol on a small tile in its colour: Today's sun in orange, Tomorrow's moon
    /// and a later day's calendar in the planned indigo. The symbol morphs as the day changes.
    private func dayBadge(_ day: Date) -> some View {
        Image(systemName: daySymbol(day))
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 40, height: 40)
            .background {
                RoundedRectangle(cornerRadius: Radius.control - 1, style: .continuous)
                    .fill(dayTint(day).gradient)
                    .shadow(color: dayTint(day).opacity(0.3), radius: 6, y: 3)
            }
            .accessibilityHidden(true)
    }

    /// Back to today's plan from a later day.
    private var todayButton: some View {
        Button("Today") {
            Motion.animate(Motion.tap) { selected = nil }
        }
        .theoFont(.subheadline, weight: .semibold)
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.small)
        .tint(Tint.today)
        .help("Show today's plan")
    }

    /// `pane`: with two panes, the pane the line sits in (it can be dragged to the other).
    /// A line with subtasks opens its whole task tree below it, each line with its own circle.
    @ViewBuilder
    private func row(_ block: PlanBlock, isPlanned: Bool, day: Date, pane: PlanPane?) -> some View {
        let tree = PlanTree.lines(below: block.task, layouts: trees.layouts)
        let key = Self.treeKey(block.task)
        let isOpen = !tree.isEmpty && expanded.contains(key)
        blockLine(block, isPlanned: isPlanned, day: day, pane: pane, treeCount: tree.count, isOpen: isOpen) {
            Motion.animate(Motion.list) { toggleExpanded(key) }
        }
        if isOpen {
            ForEach(tree, id: \.task.uuid) { line in
                PlanTreeRow(task: line.task, depth: line.depth, day: day) {
                    planTicks += 1
                }
            }
        }
    }

    /// `-TheoPlanTree` (screenshots): the task trees of the day's plan and of the most
    /// important lines open.
    private func openTreesForScreenshot() {
        guard ProcessInfo.processInfo.arguments.contains("-TheoPlanTree") else { return }
        let lists = pageLists(for: day)
        let lines = Array(lists.plannedBlocks.prefix(4)) + Array(lists.importantBlocks.prefix(4))
        for block in lines where !PlanTree.lines(below: block.task, layouts: trees.layouts).isEmpty {
            expanded.insert(Self.treeKey(block.task))
        }
    }

    /// A line's task tree in `expanded`.
    private static func treeKey(_ task: TaskItem) -> String {
        "plan.tree." + task.uuid.uuidString
    }

    private func blockLine(_ block: PlanBlock, isPlanned: Bool, day: Date, pane: PlanPane?, treeCount: Int, isOpen: Bool,
                           onTree: @escaping () -> Void) -> some View {
        let origin = dragOrigin
        let line = PlanRow(
            task: block.task, isPlanned: isPlanned, day: day, style: block.style, parentTitle: block.parentTitle,
            actionTaskID: $actionTaskID, pane: pane, onDragStart: { origin.pane = $0 }, onToggle: { planTicks += 1 },
            treeCount: treeCount, isTreeOpen: isOpen, onTree: onTree
        )
        #if os(macOS)
        return macRow(line, task: block.task, pane: pane)
        #else
        return line.modifier(PlanSwipes(task: block.task, isPlanned: isPlanned, day: day,
                                        dayLabel: shortDay(day), dayTint: dayTint(day), daySymbol: planSymbol(day)) {
            planTicks += 1
        })
        #endif
    }

    private func section(_ title: String, symbol: String, color: Color, blocks: [PlanBlock], day: Date, pane: PlanPane?) -> some View {
        Section {
            ForEach(blocks) { block in
                row(block, isPlanned: false, day: day, pane: pane)
            }
        } header: {
            SectionHeading(title, symbol: symbol, color: color) {
                Text("\(blocks.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                Button {
                    Motion.animate(Motion.list) { app.plan(blocks.map(\.task), for: day) }
                    planTicks += 1
                } label: {
                    Label("Add All", systemImage: "plus")
                        .labelStyle(CompactLabelStyle())
                }
                .theoFont(.caption, weight: .semibold)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.small)
                .tint(dayTint(day))
                .accessibilityLabel("Add all \(blocks.count) to \(shortDay(day))")
            }
        }
    }

    /// Planning a later day: what's already on the plan of today or a day in between, folded
    /// away and without "Add All", so those plans aren't moved by accident. Each line shows its
    /// day; tapping one still moves it to the selected day.
    private func earlierSection(_ blocks: [PlanBlock], day: Date, pane: PlanPane?) -> some View {
        let isOpen = expanded.contains(Self.earlierKey)
        return Section {
            if isOpen {
                ForEach(blocks) { block in
                    row(block, isPlanned: false, day: day, pane: pane)
                }
            }
        } header: {
            Button {
                Motion.animate(Motion.list) { toggleExpanded(Self.earlierKey) }
            } label: {
                SectionHeading("Already planned earlier", symbol: "calendar", color: Tint.planned) {
                    Text("\(blocks.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .contentTransition(.numericText())
                    Spacer()
                    chevron(isOpen)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(isOpen ? "Folds them away" : "Shows them")
        }
    }

    /// A section's fold chevron: right while folded, down while open, turning as it opens.
    private func chevron(_ isOpen: Bool) -> some View {
        Image(systemName: "chevron.right")
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isOpen ? 90 : 0))
    }

    /// Opens a folded section, or folds an open one.
    private func toggleExpanded(_ key: String) {
        if expanded.contains(key) {
            expanded.remove(key)
        } else {
            expanded.insert(key)
        }
    }

    /// Ongoing work already checked off today counts as done for today (it stays open forever).
    private func isDoneForToday(_ task: TaskItem) -> Bool {
        guard task.isOngoing, let last = task.lastDoneAt else { return false }
        return last >= app.dayStart
    }

    /// Earliest planned day first, then highest score.
    private func aheadOrder(_ tasks: [TaskItem], day: Date) -> [TaskItem] {
        // Each line's day and score once, not twice per comparison.
        let keyed = tasks.map { (task: $0, day: $0.plannedDayLocal ?? .distantPast, score: $0.matrixScore(today: day)) }
        return keyed.sorted { a, b in
            if a.day != b.day { return a.day < b.day }
            return a.score > b.score
        }.map(\.task)
    }

    // MARK: - Browse All Tasks

    /// Top-level lines among `tasks` (matching the search), with their block's numbers. The
    /// search follows the rule of every other search (`TaskSearch`: every word, in any order,
    /// accents don't matter; title, description, tags, group, ID), and a line is found when one
    /// of its subtasks is.
    private func browseData(_ tasks: [TaskItem], open: [TaskItem], full: [UUID?: [TaskItem]], needle: String) -> (shown: [TaskItem], styles: [UUID: RowStyle]) {
        var styles: [UUID: RowStyle] = [:]
        var roots: [TaskItem] = []
        var found = Set<UUID>()
        var options = PageBuilder.Options()
        options.fullSections = full
        // The names of the groups a group sits in count too, as in every other search.
        let paths: [UUID: [String]]? = needle.isEmpty ? nil : PageBuilder.groupNamePaths(groups)
        for section in Dictionary(grouping: open, by: \.groupID).values {
            var root: TaskItem?
            for row in PageBuilder.taskRows(section, options: options) {
                guard case .task(let task, let depth, let style) = row else { continue }
                if depth == 0 {
                    styles[task.uuid] = style
                    roots.append(task)
                    root = task
                }
                if !needle.isEmpty, let root, !found.contains(root.uuid), PageBuilder.matches(task, search: needle, groupPaths: paths) {
                    found.insert(root.uuid)
                }
            }
        }
        let wanted = Set(tasks.map(\.uuid))
        let shown = roots.filter { wanted.contains($0.uuid) && (needle.isEmpty || found.contains($0.uuid)) }
        return (shown, styles)
    }

    /// A line's Power Hours: its subtasks' total when it has them, else its own (none while
    /// they're set aside because a subtask in its group has some).
    private static func hours(_ task: TaskItem, _ styles: [UUID: RowStyle]) -> Double {
        if let style = styles[task.uuid], style.subtaskCount > 0, style.blockEstimate > 0 { return style.blockEstimate }
        return styles[task.uuid]?.ownEstimateSetAside == true ? 0 : task.estimate
    }

    private func browseRow(_ task: TaskItem, style: RowStyle?, day: Date, pane: PlanPane?) -> some View {
        row(PlanBlock(task: task, style: style), isPlanned: false, day: day, pane: pane)
    }

    /// Every other open task, a section per group (or priority, deadline, size). Only top-level
    /// lines are listed, with their subtasks counted and their Power Hours added up; planning
    /// one plans its subtasks too. Sections open on tap; a search opens them all.
    @ViewBuilder
    private func browseSections(_ tasks: [TaskItem], open: [TaskItem], full: [UUID?: [TaskItem]], day: Date, pane: PlanPane?) -> some View {
        let browse = PlanBrowse(rawValue: browseRaw) ?? .group
        let needle = browseSearch.trimmingCharacters(in: .whitespaces).lowercased()
        let data = browseData(tasks, open: open, full: full, needle: needle)
        let sections = browse.sections(data.shown, groups: groups.activeOnly, today: day).filter { !$0.tasks.isEmpty }
        let hint = pane == nil ? Self.browseHint : Self.browseHintWide

        Section {
            Picker("Browse by", selection: $browseRaw) {
                ForEach(PlanBrowse.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            .pickerStyle(.segmented)
            TextField("Search all tasks", text: $searchDraft)
                .task(id: searchDraft) {
                    // Applied once typing pauses (at once when it's cleared).
                    if !searchDraft.isEmpty {
                        do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                    }
                    browseSearch = searchDraft
                }
        } header: {
            SectionHeading("Browse All Tasks", symbol: "square.stack.3d.up", color: .secondary) {
                Text("\(data.shown.count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        } footer: {
            Text(hint)
        }
        ForEach(sections, id: \.key) { section in
            browseSection(section, needle: needle, styles: data.styles, day: day, pane: pane)
        }
    }

    /// One section of Browse All Tasks: a header that opens it, then its lines.
    private func browseSection(_ section: LabeledSection, needle: String, styles: [UUID: RowStyle], day: Date, pane: PlanPane?) -> some View {
        let isOpen: Bool = !needle.isEmpty || expanded.contains(section.key)
        let hours: Double = section.tasks.reduce(0) { $0 + Self.hours($1, styles) }
        return Section {
            if isOpen {
                ForEach(rankedTop(section.tasks, day: day), id: \.uuid) { task in
                    browseRow(task, style: styles[task.uuid], day: day, pane: pane)
                }
            }
        } header: {
            browseHeader(section, isOpen: isOpen, hours: hours)
        }
    }

    /// The group's (or priority's, deadline's, size's) icon in its colour in a column of its
    /// own, its name, and "3 · 1,5 PH", rolling as tasks are planned from it.
    private func browseHeader(_ section: LabeledSection, isOpen: Bool, hours: Double) -> some View {
        let count: Int = section.tasks.count
        let figure: String = hours > 0 ? "\(count) · \(PowerHours.format(hours))" : "\(count)"
        return Button {
            Motion.animate(Motion.list) { toggleExpanded(section.key) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .foregroundStyle(section.color)
                    .frame(width: 22)
                Text(section.title)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer()
                Text(figure)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText(value: Double(count)))
                    .accessibilityLabel(PowerHours.spoken(figure))
                chevron(isOpen)
            }
            .theoFont(.subheadline, weight: .semibold)
            .textCase(nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(isOpen ? "Folds them away" : "Shows them")
    }

    /// Highest score first; equal scores in Today's fixed order (group, place, ID), the same on
    /// every device whatever order the store hands the tasks out in.
    private func rankedTop(_ tasks: [TaskItem], day: Date) -> [TaskItem] {
        // Each key once, not twice per comparison.
        let keyed = tasks.map { (task: $0, key: $0.rankKey(today: day)) }
        return keyed.sorted { Matrix.ranksBefore($0.key, $1.key) }.map(\.task)
    }

    private func dayTitle(_ day: Date) -> String {
        switch DateText.dayDelta(day, today: app.dayStart) {
        case 0: "Planned for today"
        case 1: "Planned for tomorrow"
        default: "Planned for " + laterDay(day)
        }
    }

    /// "Add a task for tomorrow"; at the largest text sizes the short prompt, whole on the
    /// field's line instead of "Add a task for to…", as on Today.
    private func entryPlaceholder(_ day: Date) -> String {
        typeSize.isAccessibilitySize ? "Add a task" : "Add a task for " + shortDay(day)
    }

    private func shortDay(_ day: Date) -> String {
        switch DateText.dayDelta(day, today: app.dayStart) {
        case 0: "today"
        case 1: "tomorrow"
        default: laterDay(day)
        }
    }

    /// "Wednesday" within the week, "Wednesday, 23 Dec" from a week on (the strip reaches two
    /// weeks out, so the weekday alone could mean either).
    private func laterDay(_ day: Date) -> String {
        if DateText.dayDelta(day, today: app.dayStart) < 7 {
            return day.formatted(.dateTime.weekday(.wide))
        }
        return day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }
}

/// The usual-day meter's bar: a soft track, and the day's Power Hours in teal (orange once it's
/// clearly more than a usual day) that grows smoothly as tasks come and go.
private struct UsualDayBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let filled: CGFloat = proxy.size.width * CGFloat(min(max(fraction, 0), 1))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Palette.track)
                Capsule()
                    .fill(tint.gradient)
                    .frame(width: fraction > 0 ? max(filled, proxy.size.height) : 0)
            }
        }
        .frame(height: 7)
        .animation(Motion.resolved(Motion.layout), value: fraction)
        .accessibilityHidden(true)
    }
}

/// One line in Plan's lists: a task together with the subtasks that come along with it.
struct PlanBlock: Identifiable {
    let task: TaskItem
    /// Subtask count and Power Hours of the subtasks in the same list (nil = none).
    var style: RowStyle?
    /// The parent line, for a subtask listed without it.
    var parentTitle: String?

    var id: UUID { task.uuid }
}

/// Plan's lists show each block once: a line whose parent (or grandparent …) is in the same
/// list is left out and counted by it instead ("2 of 3 subtasks open", Σ PH). A subtask listed
/// without its parent names it. Planning or unplanning the line takes its subtasks along
/// (`TaskStore.plan` plans whole blocks).
enum PlanBlocks {
    /// Stored order and nesting of each group that `tasks` belong to, from every live line
    /// (finished ones included), the way the group page nests them.
    static func layouts(for tasks: [TaskItem], live: [TaskItem]) -> [UUID?: SectionLayout] {
        let needed = Set(tasks.map(\.groupID))
        var result: [UUID?: SectionLayout] = [:]
        guard !needed.isEmpty else { return result }
        for (groupID, section) in Dictionary(grouping: live.filter({ needed.contains($0.groupID) }), by: \.groupID) {
            result[groupID] = SectionLayout(section)
        }
        return result
    }

    /// `members`, in their order, one line per block.
    /// - Parameter counts: whether a line inside a shown block counts as one of its subtasks
    ///   even though it isn't a member (Planned: finished subtasks planned for the day).
    static func make(_ members: [TaskItem], layouts: [UUID?: SectionLayout], counts: (TaskItem) -> Bool = { _ in false }) -> [PlanBlock] {
        let memberIDs = Set(members.map(\.uuid))
        var blocks: [PlanBlock] = []
        // Per group: whose own Power Hours are set aside (a subtask has some), as on Today.
        var asideByGroup: [UUID?: [Bool]] = [:]
        for task in members {
            guard let layout = layouts[task.groupID], let index = layout.index(of: task) else {
                blocks.append(PlanBlock(task: task))
                continue
            }
            let aside = asideByGroup[task.groupID] ?? PowerHours.ownEstimateSetAside(layout.items)
            asideByGroup[task.groupID] = aside
            // Up through the parent lines: the nearest is named, a member carries the line.
            var parent: TaskItem?
            var carried = false
            var level = layout.depths[index]
            var cursor = index - 1
            while level > 0 && cursor >= 0 {
                if layout.depths[cursor] < level {
                    let ancestor = layout.items[cursor]
                    if parent == nil { parent = ancestor }
                    if memberIDs.contains(ancestor.uuid) {
                        carried = true
                        break
                    }
                    level = layout.depths[cursor]
                }
                cursor -= 1
            }
            if carried { continue }
            let below = layout.items[(index + 1)..<layout.blockEnd(after: index)].filter { line in
                line.loggedFor == nil && (memberIDs.contains(line.uuid) || counts(line))
            }
            var style: RowStyle?
            if !below.isEmpty || aside[index] {
                var value = RowStyle()
                value.subtaskCount = below.count
                value.subtasksDone = below.filter(\.isDone).count
                value.ownEstimateSetAside = aside[index]
                // The group's rule: an open line counts its own Power Hours unless they're set aside.
                var openHours = 0.0
                for line in [task] + below where !line.isDone {
                    if let at = layout.index(of: line), !aside[at] { openHours += line.estimate }
                }
                value.blockEstimate = below.isEmpty ? 0 : openHours
                style = value
            }
            let parentTitle = parent.map { parent in
                let title = parent.trimmedTitle.isEmpty ? "New Task" : parent.trimmedTitle
                return parent.idLabel.map { $0 + " " + title } ?? title
            }
            blocks.append(PlanBlock(task: task, style: style, parentTitle: parentTitle))
        }
        return blocks
    }
}

/// The next two weeks: each day shows its planned Power Hours, and a dot in the deadline blue
/// when something open is due that day. The selected day's fill glides from day to day instead
/// of jumping. With two panes, a task dropped on a day is planned for it; the day rises a
/// little to meet the task dragged over it.
struct DayStrip: View {
    let selected: Date
    let tasks: [TaskItem]
    let onSelect: (Date) -> Void
    /// Two panes: plans the dropped tasks for that day (nil = the days take no drops).
    var onDrop: ((Date, [String]) -> Bool)?
    /// Every live line by group, when the page has them at hand (else they're read here).
    var fullSections: [UUID?: [TaskItem]]?
    /// A usual day's Power Hours (0: not known yet). A day clearly above it shows its figure in
    /// Today's orange, as the This Week widget does.
    var usual: Double = 0
    /// Power Hours already finished today: Today's figure is its plan, they count with it.
    var doneToday: Double = 0
    /// Power Hours about to be planned (Plan for…): every day but the selected one (where they
    /// are already) counts them.
    var adding: Double = 0

    @Environment(AppModel.self) private var app
    @Environment(\.self) private var environment
    // The app's own defaults, also inside the tour (its practice page has a store of its own).
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    /// Theo's text size on the Mac (1 elsewhere): the day chips grow with their text.
    @Environment(\.textScale) private var textScale
    /// The chip's size, grown with the system's text size on iPhone and iPad (a large text
    /// size no longer cuts off the date and the Power Hours).
    @ScaledMetric(relativeTo: .title3) private var chipWidth: CGFloat = 54
    @ScaledMetric(relativeTo: .title3) private var chipHeight: CGFloat = 64
    /// The day a task is dragged over.
    @State private var dropDay: Date?
    /// The day under the pointer (Mac, iPad with a pointer), for its deeper fill.
    @State private var hoveredDay: Date?
    /// Where the selected day's fill glides between the days.
    @Namespace private var selection
    #if os(macOS)
    /// The days fully in view (their offsets, in order), for the ‹ › buttons.
    @State private var shownDays: [Int] = []
    #endif

    /// Today and the fourteen days after it.
    static let length = 15

    /// Open tasks by the calendar day they're planned for, and how many fall due on each day.
    private typealias DayIndex = (planned: [Date: [TaskItem]], due: [Date: Int])

    var body: some View {
        let byDay = Self.index(tasks)
        // The groups' lines once for all fifteen days (each chip's Power Hours read them).
        let full = fullSections ?? PageBuilder.sections(containing: tasks)
        // The chosen accent fills the selected day, with text that stays readable on it
        // (dark on Notes Yellow).
        let accentFill = (AccentChoice(rawValue: accentRaw) ?? .standard).color
        let onFill = accentFill.onFillForeground(in: environment)
        let chosen = offsetOfSelection()
        let strip = ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<Self.length, id: \.self) { offset in
                    let day = date(at: offset)
                    droppable(chip(offset: offset, day: day, byDay: byDay, full: full, onFill: onFill), day: day)
                        .matchedGeometryEffect(id: offset, in: selection)
                }
            }
            .scrollTargetLayout()
            .background {
                selectionFill(chosen, fill: accentFill)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .sensoryFeedback(.selection, trigger: selected)
        #if os(macOS)
        // A mouse wheel only scrolls up and down: ‹ and › page through the fifteen days.
        ScrollViewReader { proxy in
            HStack(spacing: 0) {
                pageButton(back: true, proxy: proxy)
                strip
                    .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.9) { days in
                        let sorted = days.sorted()
                        if sorted != shownDays { shownDays = sorted }
                    }
                pageButton(back: false, proxy: proxy)
            }
        }
        #else
        strip
        #endif
    }

    #if os(macOS)
    /// ‹ (earlier days) or › (later days), dimmed at either end and invisible while every day is
    /// in view. It keeps its room then: taking the room away widened the strip, which changed
    /// which days it reported in view, which brought the button back, all within one frame
    /// (SwiftUI logged it, and the arrows could flicker while the window was resized).
    @ViewBuilder
    private func pageButton(back: Bool, proxy: ScrollViewProxy) -> some View {
        let first: Int? = shownDays.first
        let last: Int? = shownDays.last
        let allShown: Bool = first == 0 && last == Self.length - 1
        let atEnd: Bool = back ? (first ?? 0) <= 0 : (last ?? 0) >= Self.length - 1
        let label: String = back ? "Earlier days" : "Later days"
        let edge: Edge.Set = back ? .leading : .trailing
        Button {
            page(back: back, proxy: proxy)
        } label: {
            Image(systemName: back ? "chevron.left" : "chevron.right")
                .theoFont(.body, weight: .semibold)
                .frame(width: 24, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .disabled(allShown || atEnd)
        .opacity(allShown ? 0 : (atEnd ? 0.3 : 1))
        .padding(edge, 6)
        .help(allShown ? "" : label)
        .accessibilityLabel(label)
        .accessibilityHidden(allShown)
    }

    /// Scrolls by what's in view (one day stays in sight for context).
    private func page(back: Bool, proxy: ScrollViewProxy) {
        let first = shownDays.first ?? 0
        let last = shownDays.last ?? 0
        let step = max(1, shownDays.count - 1)
        let target: Int = back ? max(0, first - step) : min(Self.length - 1, last + step)
        let anchor: UnitPoint = back ? .leading : .trailing
        Motion.animate(Motion.layout) { proxy.scrollTo(target, anchor: anchor) }
    }
    #endif

    /// The selected day's fill, drawn once behind all the days so it can glide from one to the
    /// next (over the days in between, never across their text).
    @ViewBuilder
    private func selectionFill(_ offset: Int?, fill: Color) -> some View {
        if let offset {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(fill)
                .matchedGeometryEffect(id: offset, in: selection, isSource: false)
        }
    }

    private func date(at offset: Int) -> Date {
        DayBoundary.current.dayStart(byAdding: offset, to: app.dayStart)
    }

    /// Which of the days is selected (nil when it's none of them).
    private func offsetOfSelection() -> Int? {
        (0..<Self.length).first { Calendar.current.isDate(date(at: $0), inSameDayAs: selected) }
    }

    private func chip(offset: Int, day: Date, byDay: DayIndex, full: [UUID?: [TaskItem]], onFill: Color) -> some View {
        let key = Calendar.current.startOfDay(for: day)
        let planned: [TaskItem] = byDay.planned[key] ?? []
        let estimate: Double = PageBuilder.estimateTotals(planned, fullSections: full).open
        let dueCount: Int = byDay.due[key] ?? 0
        let isSelected: Bool = Calendar.current.isDate(day, inSameDayAs: selected)
        // Clearly more than a usual day, with what's done today and what's being planned.
        let load: Double = estimate + (offset == 0 ? doneToday : 0) + (isSelected ? 0 : adding)
        let over: Bool = !planned.isEmpty && DayReview.isOverplanned(planned: load, average: usual)
        let spokenDay: String = (offset == 0 ? "Today, " : "") + day.formatted(date: .complete, time: .omitted)
        // Unselected days sit on a soft fill, a little deeper under the pointer; the selected
        // one shows the accent fill behind it.
        let wash: Double = isSelected ? 0 : (hoveredDay == day ? 0.16 : 0.1)
        let grow: CGFloat = max(1, textScale)
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            Motion.animate(Motion.tap) { onSelect(day) }
        } label: {
            chipLabel(offset: offset, day: day, planned: planned.count, estimate: estimate, due: dueCount > 0,
                      over: over, isSelected: isSelected, onFill: onFill)
                .frame(width: chipWidth * grow, height: chipHeight * grow)
                .background {
                    shape.fill(Color.secondary.opacity(wash))
                }
                .contentShape(shape)
        }
        .buttonStyle(.pressable)
        .onHover { inside in
            hover(day, inside)
        }
        .accessibilityLabel(spokenDay)
        .accessibilityValue(PowerHours.spoken(Self.spokenSummary(planned: planned.count, estimate: estimate, due: dueCount, over: over)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// "Today" (in Today's orange until it's selected), the date in rounded figures, and the
    /// day's planned Power Hours, which roll as tasks are planned. `due`: something open is due
    /// that day, a small dot at the date's top corner (clear of "Today" and the chip's corner).
    /// `over`: clearly more than a usual day, the Power Hours in Today's orange.
    private func chipLabel(offset: Int, day: Date, planned: Int, estimate: Double, due: Bool, over: Bool,
                           isSelected: Bool, onFill: Color) -> some View {
        let weekday: String = offset == 0 ? "Today" : day.formatted(.dateTime.weekday(.abbreviated))
        let figure: String = planned == 0 ? " " : (estimate > 0 ? PowerHours.format(estimate) : "\(planned)")
        let weekdayColor: Color = isSelected ? onFill : (offset == 0 ? Tint.today : Color.primary)
        let dateColor: Color = isSelected ? onFill : Color.primary
        let figureColor: Color = isSelected ? onFill.opacity(0.9) : (over ? Tint.todayInk : Color.secondary)
        return VStack(spacing: 2) {
            Text(weekday)
                .theoFont(.caption, weight: .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(weekdayColor)
            Text(day.formatted(.dateTime.day()))
                .monospacedDigit()
                .theoFont(.title3, weight: .bold, design: .rounded)
                .foregroundStyle(dateColor)
                .overlay(alignment: .topTrailing) {
                    Circle()
                        .fill(isSelected ? onFill : Tint.deadline)
                        .frame(width: 5, height: 5)
                        .offset(x: 6, y: 3)
                        .opacity(due ? 1 : 0)
                        .accessibilityHidden(true)
                }
            Text(figure)
                .monospacedDigit()
                .theoFont(.caption2, weight: .medium)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(figureColor)
                .contentTransition(.numericText(value: estimate))
                .animation(Motion.resolved(Motion.tap), value: figure)
        }
    }

    /// Two panes: the day takes a dragged task and plans it for that day. While a task is over
    /// it, it rises a little and outlines itself in the colour of planning for it.
    @ViewBuilder
    private func droppable<Content: View>(_ chip: Content, day: Date) -> some View {
        if let onDrop {
            let isTarget: Bool = dropDay == day
            chip
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(dropTint(day), lineWidth: 2)
                        .opacity(isTarget ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .scaleEffect(isTarget ? 1.06 : 1)
                .dropDestination(for: TaskDragItem.self) { items, _ in
                    onDrop(day, TaskDrag.payloads(items))
                } isTargeted: { over in
                    target(day, over)
                }
        } else {
            chip
        }
    }

    /// Today's orange, the planned indigo for any later day.
    private func dropTint(_ day: Date) -> Color {
        DateText.dayDelta(day, today: app.dayStart) == 0 ? Tint.today : Tint.planned
    }

    private func hover(_ day: Date, _ inside: Bool) {
        Motion.animate(Motion.hover) {
            if inside {
                hoveredDay = day
            } else if hoveredDay == day {
                hoveredDay = nil
            }
        }
    }

    private func target(_ day: Date, _ over: Bool) {
        Motion.animate(Motion.hover) {
            if over {
                dropDay = day
            } else if dropDay == day {
                dropDay = nil
            }
        }
    }

    /// Open tasks by the calendar day they're planned for, and how many fall due on each day.
    private static func index(_ tasks: [TaskItem]) -> DayIndex {
        let calendar = Calendar.current
        var planned: [Date: [TaskItem]] = [:]
        var due: [Date: Int] = [:]
        for task in tasks {
            if let day = task.plannedDayLocal {
                planned[calendar.startOfDay(for: day), default: []].append(task)
            }
            if let date = task.dueLocal {
                due[calendar.startOfDay(for: date), default: 0] += 1
            }
        }
        return (planned, due)
    }

    /// "12 planned, 5 PH, 1 due, more than a usual day".
    private static func spokenSummary(planned: Int, estimate: Double, due: Int, over: Bool = false) -> String {
        var parts = [planned == 0 ? "Nothing planned" : "\(planned) planned"]
        if estimate > 0 { parts.append(PowerHours.format(estimate)) }
        if due > 0 { parts.append("\(due) due") }
        if over { parts.append("more than a usual day") }
        return parts.joined(separator: ", ")
    }
}

/// A task in the planner. Its circle puts it on the selected day or takes it off (with Undo);
/// on iPhone and iPad the whole line does, and a long-press shows everything else (Quick Edit
/// there for the colourful panel). On the Mac the lines are selected like any list's (a click,
/// ⇧ and ⌘ for more, ↑ ↓), the selected one shows in the details column, Space or a
/// double-click plans them, a right-click opens the colourful panel and Control-click the menu
/// (all set up by `PlanView`). With two panes the line can be dragged to the other pane.
struct PlanRow: View {
    let task: TaskItem
    let isPlanned: Bool
    let day: Date
    /// Subtask count and Power Hours total for a line with subtasks.
    var style: RowStyle?
    /// The parent line, for a subtask listed without it.
    var parentTitle: String?
    /// The task whose quick-action panel is open (one at a time on the page).
    @Binding var actionTaskID: UUID?
    /// Two panes: the pane the line sits in (nil = it can't be dragged).
    var pane: PlanPane?
    /// Called as a drag of the line starts, with the pane it starts in.
    var onDragStart: (PlanPane) -> Void = { _ in }
    /// Called once a tap, a click on the circle or a double-click planned the line or took it
    /// off (the page gives a light tick for it).
    var onToggle: () -> Void = {}
    /// Lines in its task tree (subtasks at every level), 0 for none.
    var treeCount = 0
    var isTreeOpen = false
    /// Opens or folds the task tree.
    var onTree: () -> Void = {}

    @Environment(AppModel.self) private var app
    /// The open tree button's words in the accent's deeper shade in light mode (on its pale fill).
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @State private var hovering = false

    private var rowStyle: RowStyle {
        var value = style ?? RowStyle()
        value.showGroup = true
        return value
    }

    private var title: String {
        task.trimmedTitle.isEmpty ? "New Task" : task.trimmedTitle
    }

    private var isToday: Bool {
        DateText.dayDelta(day, today: app.dayStart) == 0
    }

    /// The colour of planning for this day: Today's orange, the planned indigo for a later day.
    private var dayTint: Color {
        isToday ? Tint.today : Tint.planned
    }

    /// Planned: Today's sun in orange, or the calendar check in the planned indigo for a later
    /// day (a filled check would look finished). Pointing at the circle shows what a click does:
    /// a grey minus takes the line off the day, a plus in the day's colour plans it.
    private var symbol: String {
        if isPlanned {
            if hovering { return "minus.circle.fill" }
            return isToday ? "sun.max.fill" : "calendar.badge.checkmark"
        }
        return hovering ? "plus.circle.fill" : "plus.circle"
    }

    /// Planned: the day's colour. Not yet: the day's colour too, lighter, so the circle reads
    /// as "add to this day".
    private var iconColor: Color {
        if isPlanned { return hovering ? Tint.offPlan : dayTint }
        return hovering ? dayTint : dayTint.opacity(0.75)
    }

    var body: some View {
        line
            #if !os(macOS)
            // The Mac's list has the menu for its selected lines (Control-click) and opens the
            // panel on a right-click (`PlanView`).
            .contextMenu {
                TaskMenuItems(tasks: [task], onQuickEdit: { actionTaskID = task.uuid })
            }
            #endif
            .popover(isPresented: Binding(get: { actionTaskID == task.uuid }, set: { if !$0 { actionTaskID = nil } }), arrowEdge: .top) {
                TaskActionPanel(tasks: panelTasks) { actionTaskID = nil }
                    .presentationCompactAdaptation(.popover)
            }
    }

    /// The panel acts on the whole selection when the line is part of it, else on the line.
    private var panelTasks: [TaskItem] {
        let selected = app.selectedTasks
        if selected.count > 1, selected.contains(where: { $0 === task }) { return selected }
        return [task]
    }

    @ViewBuilder
    private var line: some View {
        #if os(macOS)
        // The list selects the line on a click and shows the selection itself.
        HStack(alignment: .top, spacing: 10) {
            Button(action: togglePlan) {
                icon
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hover(inside)
            }
            .help(isPlanned ? "Take it off this day" : "Plan it for this day")
            .accessibilityLabel(isPlanned ? "Take off this day" : "Plan for this day")
            content
                .accessibilityHint("Select it to see it in the details; Space or a double-click plans it")
            treeButton
        }
        #else
        HStack(alignment: .top, spacing: 6) {
            dragSource(tappableLine)
            treeButton
        }
        #endif
    }

    /// The task tree's button: "≡ 3 ›", turning down while the subtasks show below.
    @ViewBuilder
    private var treeButton: some View {
        if treeCount > 0 {
            Button(action: onTree) {
                HStack(spacing: 4) {
                    Image(systemName: "list.bullet.indent")
                    Text("\(treeCount)")
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .imageScale(.small)
                        .rotationEffect(.degrees(isTreeOpen ? 90 : 0))
                }
                .theoFont(.caption, weight: .semibold)
                .foregroundStyle(isTreeOpen ? (AccentChoice(rawValue: accentRaw) ?? .standard).ink : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.secondary.opacity(isTreeOpen ? 0.16 : 0.1)))
                // A finger-sized target around the small capsule, so a near miss doesn't plan
                // the line beside it instead.
                .padding(.vertical, 8)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
                .padding(.vertical, -8)
                .padding(.horizontal, -4)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
            .help(isTreeOpen ? "Hide the subtasks" : "Show the subtasks")
            .accessibilityLabel(isTreeOpen ? "Hide subtasks" : "Show \(Counted.text(treeCount, "subtask"))")
        }
    }

    #if !os(macOS)
    /// A tap plans the task or takes it off.
    private var tappableLine: some View {
        Button(action: togglePlan) {
            HStack(alignment: .top, spacing: 10) {
                icon
                content
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hover(inside)
        }
        // VoiceOver reads a sentence, not the symbols: the title (with its priority), then
        // whether it's on the day, its parent, the line's facts in words and its other day.
        .accessibilityLabel(spokenTitle)
        .accessibilityValue(spokenValue)
        .accessibilityHint(isPlanned ? "Takes it off this day" : "Plans it for this day")
    }

    /// "Finish Q4 roadmap draft, high priority".
    private var spokenTitle: String {
        guard task.priority != .normal else { return title }
        return title + ", " + task.priority.title.lowercased() + " priority"
    }

    /// "Planned for today, Subtask of Write report, Work, 2 Power Hours, 2 of 3 subtasks open".
    private var spokenValue: String {
        let today = app.dayStart
        let dayText = DateText.dueInline(day, hasTime: false, today: today)
        var parts: [String] = [(isPlanned ? "Planned for " : "Not planned for ") + dayText]
        if let parentTitle { parts.append("Subtask of " + parentTitle) }
        parts += TaskMetaLine(task: task, style: rowStyle, today: today, showAge: false).spokenParts
        if let plannedDay = task.plannedDayLocal, !isPlanned {
            parts.append("Planned for " + DateText.dueInline(plannedDay, hasTime: false, today: today))
        }
        if let style, style.subtaskCount > 0, treeCount == 0 {
            parts.append("\(style.subtaskCount - style.subtasksDone) of \(style.subtaskCount) subtasks open")
        }
        return parts.joined(separator: ", ")
    }

    /// Two panes: the line can be dragged to the other pane, carrying its task's ID; the system
    /// lifts the line itself, on rounded corners. (On the Mac the list drags its lines, with the
    /// selected ones, see `PlanView.macRow`.)
    @ViewBuilder
    private func dragSource<Content: View>(_ view: Content) -> some View {
        if let pane {
            let item = TaskDragItem(ids: [task.uuid], text: TaskDrag.text([(task, 0)]))
            let notify = onDragStart
            view
                .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
                .draggable(Self.payload(item, from: pane, notify: notify))
        } else {
            view
        }
    }

    /// Read as a drag starts: tells the page where it started.
    private nonisolated static func payload(_ item: TaskDragItem, from pane: PlanPane, notify: (PlanPane) -> Void) -> TaskDragItem {
        notify(pane)
        return item
    }
    #endif

    /// A line under a day's plan starts with that day's mark; a column of them reads calmer at
    /// text size with soft rays (hierarchical) than as large, solid suns.
    private var icon: some View {
        Image(systemName: symbol)
            .theoFont(.body, weight: .semibold)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(iconColor)
            .frame(width: 26, height: 24)
            .contentShape(Rectangle())
            .contentTransition(.symbolEffect(.replace))
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if task.priority != .normal {
                        Text(task.priority.marks)
                            .theoFont(.body, weight: .heavy)
                            .foregroundStyle(task.priority.color)
                            .accessibilityLabel("\(task.priority.title) priority")
                    }
                    Text(title)
                        .theoBodyFont()
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                }
                if let parentTitle {
                    parentLine(parentTitle)
                }
                TaskMetaLine(task: task, style: rowStyle, today: app.dayStart, showAge: false)
                // The tree button counts the subtasks and shows them; without it, the line does.
                if let style, style.subtaskCount > 0, treeCount == 0 {
                    subtaskLine(style)
                }
            }
            Spacer(minLength: 0)
            if let plannedDay = task.plannedDayLocal, !isPlanned {
                plannedDayTag(plannedDay)
            }
        }
    }

    /// A subtask listed without its parent: which line it belongs to. A tap shows where it sits.
    private func parentLine(_ parentTitle: String) -> some View {
        ParentPeekLabel(task: task, title: parentTitle)
            .labelStyle(CompactLabelStyle())
            .theoFont(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    /// "2 of 3 subtasks open", beside the small ring that fills as they get done.
    private func subtaskLine(_ style: RowStyle) -> some View {
        let total: Int = style.subtaskCount
        let done: Int = style.subtasksDone
        let fraction: Double = total > 0 ? Double(done) / Double(total) : 0
        return HStack(spacing: 4) {
            MiniRing(fraction: fraction, lineWidth: 1.5)
                .frame(width: 10, height: 10)
            Text("\(total - done) of \(total) subtasks open")
                .monospacedDigit()
        }
        .theoFont(.caption2)
        .foregroundStyle(.secondary)
    }

    /// The day it's planned for now: Today's orange or the planned indigo while that's still
    /// ahead, grey once it has passed.
    private func plannedDayTag(_ plannedDay: Date) -> some View {
        let delta = DateText.dayDelta(plannedDay, today: app.dayStart)
        let color: Color = delta == 0 ? Tint.today : (delta > 0 ? Tint.planned : Color.secondary)
        return Text(DateText.due(plannedDay, hasTime: false, today: app.dayStart))
            .theoFont(.caption2, weight: .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }

    private func hover(_ inside: Bool) {
        Motion.animate(Motion.hover) { hovering = inside }
    }

    private func togglePlan() {
        Motion.animate(Motion.list) { app.plan([task], for: isPlanned ? nil : day) }
        onToggle()
    }
}

/// How Plan's "Browse All Tasks" is split into sections.
enum PlanBrowse: String, CaseIterable, Identifiable {
    case group, priority, deadline, size

    var id: String { rawValue }

    var title: String {
        switch self {
        case .group: "Group"
        case .priority: "Priority"
        case .deadline: "Deadline"
        case .size: "Size"
        }
    }

    func sections(_ tasks: [TaskItem], groups: [TaskGroup], today: Date) -> [LabeledSection] {
        switch self {
        case .group:
            // Every group and subgroup on its own, in sidebar order, named with its path.
            var result: [LabeledSection] = [
                (key: "quick", title: "Quick Entry", symbol: "tray.and.arrow.down.fill", color: .teal, tasks: tasks.filter { $0.groupID == nil })
            ]
            for item in GroupTree.ordered(groups) {
                result.append((key: item.group.uuid.uuidString, title: GroupTree.path(of: item.group, in: groups), symbol: item.group.symbol,
                               color: item.group.color.color, tasks: tasks.filter { $0.groupID == item.group.uuid }))
            }
            return result
        case .priority:
            return Sections.byPriority(tasks, groups: groups, includeNone: true)
        case .deadline:
            return Sections.byDeadline(tasks, groups: groups, today: today, includeNone: true)
        case .size:
            return Sections.bySize(tasks)
        }
    }
}

/// Which of Plan's two panes a line sits in.
enum PlanPane {
    /// The left pane: suggestions and Browse All Tasks.
    case suggestions
    /// The right pane: the selected day's plan.
    case planned
}

/// What a Plan line carries when it's dragged: "theo-task:" and its task's ID, the same text
/// a list's lines carry when dragged onto the sidebar, so text dropped from anywhere else is
/// ignored.
enum PlanDragPayload {
    static let prefix = "theo-task:"

    /// The task IDs a dropped text names (a list's drag can name several, comma-separated);
    /// none for text that isn't a Theo task drag.
    static func taskIDs(from text: String) -> [UUID] {
        guard text.hasPrefix(prefix) else { return [] }
        return text.dropFirst(prefix.count).split(separator: ",").compactMap { part in
            UUID(uuidString: part.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

#if !os(macOS)
/// Plan's lines on iPhone and iPad, like every other list: swipe right to plan a suggestion
/// for the day (a planned line moves on to the next day), swipe left to take a planned line
/// off or to plan a suggestion for the day after. Every one has Undo.
private struct PlanSwipes: ViewModifier {
    let task: TaskItem
    let isPlanned: Bool
    let day: Date
    let dayLabel: String
    let dayTint: Color
    let daySymbol: String
    let onPlan: () -> Void

    @Environment(AppModel.self) private var app

    private var nextDay: Date {
        DayBoundary.current.dayStart(byAdding: 1, to: day)
    }

    private func plan(_ target: Date?) {
        Motion.animate(Motion.list) { app.plan([task], for: target) }
        onPlan()
    }

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                if isPlanned {
                    Button {
                        plan(nextDay)
                    } label: {
                        Label("Next Day", systemImage: "arrow.right.circle")
                    }
                    .tint(Tint.planned)
                } else if !task.isDone {
                    Button {
                        plan(day)
                    } label: {
                        Label(dayLabel.prefix(1).uppercased() + dayLabel.dropFirst(), systemImage: daySymbol)
                    }
                    .tint(dayTint)
                }
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if isPlanned {
                    Button {
                        plan(nil)
                    } label: {
                        Label("Off Plan", systemImage: "minus.circle")
                    }
                    .tint(Tint.offPlan)
                } else if !task.isDone {
                    Button {
                        plan(nextDay)
                    } label: {
                        Label("Day After", systemImage: "arrow.right.circle")
                    }
                    .tint(Tint.planned)
                }
            }
    }
}
#endif
