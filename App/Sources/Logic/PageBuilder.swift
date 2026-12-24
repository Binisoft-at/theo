import SwiftUI
import SwiftData
import TheoCore

/// What a section header represents.
enum SectionKind {
    case quickEntry
    case group(TaskGroup)
    case label(key: String, title: String, symbol: String, color: Color)

    /// Group the section files new tasks into (nil = Quick Entry).
    var groupID: UUID? {
        if case .group(let group) = self { return group.uuid }
        return nil
    }

    var acceptsTasks: Bool {
        switch self {
        case .quickEntry, .group: true
        case .label: false
        }
    }
}

struct SectionHeaderInfo: Identifiable {
    let id: String
    let kind: SectionKind
    let openCount: Int
    let doneCount: Int
    let isCollapsed: Bool
    let collapsible: Bool
    /// Power Hours still open in the section.
    var openEstimate: Double = 0
    /// Subgroup depth (0 = top-level group).
    var level: Int = 0
    /// A project's progress over the whole group (`GroupTree.progress`), whatever the page shows.
    var progress: (done: Int, total: Int)?
}

/// Per-row presentation flags.
struct RowStyle {
    var showGroup = false
    var showDeferred = false
    /// Subtasks below this line (all levels), and how many of them are done.
    var subtaskCount = 0
    var subtasksDone = 0
    /// The subtasks are folded away.
    var subtasksFolded = false
    /// Open Power Hours of the line with all its subtasks (shown as the parent's total).
    var blockEstimate: Double = 0
    /// A subtask shown without its parent (the parent isn't on the page): the parent's title,
    /// so the line keeps its context.
    var parentTitle: String?
    /// On a tag's page: that tag, which its lines don't repeat.
    var hiddenTag: String?
    /// On a page of day sections (Upcoming) the day is the heading: the line shows only a due time.
    var hidesDueDay = false
    /// A finished line says the day it was finished (search results, views of finished tasks).
    var showsDoneDay = false
    /// Its own Power Hours don't count: a subtask in its group has some (PowerHours.ownEstimateSetAside).
    var ownEstimateSetAside = false
}

/// The flat row model behind every task list. Headers are rows too, exactly like headings
/// inside a note, which makes drag-and-drop across groups natural.
enum ListRow: Identifiable {
    case header(SectionHeaderInfo)
    case task(TaskItem, depth: Int, style: RowStyle)
    case placeholder(id: String, text: String)

    var id: String {
        switch self {
        case .header(let info): "h-" + info.id
        case .task(let task, _, _): task.rowID
        case .placeholder(let id, _): "p-" + id
        }
    }

    var task: TaskItem? {
        if case .task(let task, _, _) = self { return task }
        return nil
    }
}

enum PageBuilder {
    struct Options {
        var completed: CompletedMode = .bottom
        var style = RowStyle()
        var showEmptyPlaceholders = true
        /// Parents whose subtasks are folded away.
        var collapsedTasks: Set<UUID> = []
        /// Ranks open lines by importance and urgency as of this day (nil = manual order).
        var rankDay: Date?
        /// Every live task of each group (open and done, keyed by `groupID`), when the page shows
        /// only some of them (Today, a group page). Lines are then nested by their real parents:
        /// a subtask whose parent isn't on the page stands at the top level, instead of under
        /// whatever line comes before it. nil = nest by the lines on the page alone.
        var fullSections: [UUID?: [TaskItem]]?
    }

    /// A task with the indent it has on the page (its stored one, or one less for every
    /// ancestor that isn't on the page).
    private struct DisplayLine: ChecklistItem, Estimated {
        let task: TaskItem
        let indent: Int
        /// Its parent, when that isn't on the page.
        var hiddenParent: TaskItem?
        /// A subtask in the whole group (open or finished, on any day) has Power Hours of its
        /// own, so this line's own don't count (`PowerHours.ownEstimateSetAside`).
        var setAside = false

        var sortOrder: Double { task.sortOrder }
        var isDone: Bool { task.isDone }
        var completedAt: Date? { task.completedAt }
        var estimate: Double { setAside ? 0 : task.estimate }
        var isWITL: Bool { task.isWITL }
        var tieKey: String { task.uuid.uuidString }
    }

    /// One section's lines (all of one group) as the page nests them; see `Options.fullSections`.
    private static func displayLines(_ tasks: [TaskItem], fullSections: [UUID?: [TaskItem]]?) -> [DisplayLine] {
        let stored = tasks.map { DisplayLine(task: $0, indent: $0.indent) }
        guard let first = tasks.first, let full = fullSections?[first.groupID] else { return stored }
        let sectionID = first.groupID
        guard tasks.allSatisfy({ $0.groupID == sectionID }) else { return stored }
        let ordered = full.inManualOrder()
        // Totals over some of the group's lines (the open ones, a day's finished ones) leave out
        // the own Power Hours of a task whose subtasks have some, also once those are done.
        let aside = PowerHours.ownEstimateSetAside(ordered)
        let asideIDs = Set(ordered.indices.filter { aside[$0] }.map { ordered[$0].uuid })
        let shown = Set(tasks.map(\.uuid))
        let depths = Checklist.visibleDepths(ordered: ordered) { shown.contains(ordered[$0].uuid) }
        let parents = Checklist.parents(depths: Checklist.depths(of: ordered))
        var placed: [UUID: (depth: Int, hiddenParent: TaskItem?)] = [:]
        for index in ordered.indices {
            guard let depth = depths[index] else { continue }
            var hiddenParent: TaskItem?
            if let parent = parents[index], !shown.contains(ordered[parent].uuid) {
                hiddenParent = ordered[parent]
            }
            placed[ordered[index].uuid] = (depth: depth, hiddenParent: hiddenParent)
        }
        // A line missing from the full section: keep the stored nesting rather than guess.
        guard tasks.allSatisfy({ placed[$0.uuid] != nil }) else { return stored }
        return tasks.map { task in
            let place = placed[task.uuid]
            return DisplayLine(task: task, indent: place?.depth ?? task.indent, hiddenParent: place?.hiddenParent,
                               setAside: asideIDs.contains(task.uuid))
        }
    }

    /// For every line of a whole section: its subtasks at all levels (without the finished copies
    /// of ongoing tasks) and how many of them are done.
    static func subtaskCounts(_ section: [TaskItem]) -> [UUID: (total: Int, done: Int)] {
        let ordered = section.inManualOrder()
        let depths = Checklist.depths(of: ordered)
        var result: [UUID: (total: Int, done: Int)] = [:]
        var ancestors: [(id: UUID, depth: Int)] = []
        for index in ordered.indices {
            while let last = ancestors.last, last.depth >= depths[index] { ancestors.removeLast() }
            let task = ordered[index]
            if task.loggedFor == nil {
                for ancestor in ancestors {
                    var counts = result[ancestor.id] ?? (0, 0)
                    counts.total += 1
                    if task.isDone { counts.done += 1 }
                    result[ancestor.id] = counts
                }
            }
            ancestors.append((task.uuid, depths[index]))
        }
        return result
    }

    /// One section's task rows: nested, completed lines at the bottom of their level, parents
    /// carrying their subtask counts, and the subtasks of folded parents left out.
    static func taskRows(_ tasks: [TaskItem], options: Options) -> [ListRow] {
        taskRows(tasks, options: options, nesting: nil)
    }

    /// The whole sections a page nests its lines by: `fullSections` when the page has them,
    /// else read from the store. A page reads them once and hands them to each section, rather
    /// than every header and every section reading them again.
    private static func nestingSections(_ tasks: [TaskItem], options: Options) -> [UUID?: [TaskItem]] {
        options.fullSections ?? sections(containing: tasks)
    }

    /// `nesting`: the page's `nestingSections`, when it read them already (they only decide
    /// the nesting here; the subtask counts still follow `options.fullSections`).
    private static func taskRows(_ tasks: [TaskItem], options: Options, nesting: [UUID?: [TaskItem]]?) -> [ListRow] {
        // With the whole group at hand, a parent's badge counts all its subtasks, also the ones
        // finished on earlier days that this page doesn't show (as Details does).
        var wholeCounts: [UUID?: [UUID: (total: Int, done: Int)]] = [:]
        func counts(of task: TaskItem) -> (total: Int, done: Int)? {
            guard let full = options.fullSections?[task.groupID] else { return nil }
            if wholeCounts[task.groupID] == nil { wholeCounts[task.groupID] = subtaskCounts(full) }
            return wholeCounts[task.groupID]?[task.uuid]
        }
        let rank: ((DisplayLine) -> Double)? = options.rankDay.map { day in { $0.task.matrixScore(today: day) } }
        // Without the whole groups at hand, they're read from the store: a subtask whose task
        // isn't on the page then stands on its own and says which task it belongs to, on every
        // page (Upcoming, Priority, tags, search, History, Today's groupings).
        let full = nesting ?? nestingSections(tasks, options: options)
        let all = Checklist.displayOrder(displayLines(tasks, fullSections: full), showCompleted: true, rank: rank)
        let depths = all.map(\.depth)
        var rows: [ListRow] = []
        var index = 0
        while index < all.count {
            let line = all[index].item
            let task = line.task
            let depth = all[index].depth
            let end = Checklist.blockEnd(after: index, depths: depths)
            if task.isDone && options.completed == .hide {
                index = end
                continue
            }
            // An ongoing task's old logs aren't subtasks, even when they sit inside a block.
            // Indents relative to this line, so the total reads the nesting the page shows.
            let children = all[(index + 1)..<end]
                .filter { $0.item.task.loggedFor == nil }
                .map { DisplayLine(task: $0.item.task, indent: $0.depth - depth, setAside: $0.item.setAside) }
            var style = options.style
            style.ownEstimateSetAside = line.setAside
            // A subtask under its parent doesn't repeat the parent's group.
            if depth > 0 { style.showGroup = false }
            if !children.isEmpty, let whole = counts(of: task), whole.total >= children.count {
                style.subtaskCount = whole.total
                style.subtasksDone = whole.done
            } else {
                style.subtaskCount = children.count
                style.subtasksDone = children.filter(\.isDone).count
            }
            style.subtasksFolded = !children.isEmpty && options.collapsedTasks.contains(task.uuid)
            style.blockEstimate = children.isEmpty ? 0 : PowerHours.total([DisplayLine(task: task, indent: 0, setAside: line.setAside)] + children, where: { !$0.isDone })
            if let parent = line.hiddenParent {
                let title = parent.trimmedTitle.isEmpty ? "New Task" : parent.trimmedTitle
                style.parentTitle = parent.idLabel.map { $0 + " " + title } ?? title
                // On its own (its task isn't on the page), it says which group it's from too.
                style.showGroup = true
            }
            rows.append(.task(task, depth: depth, style: style))
            index = style.subtasksFolded ? end : index + 1
        }
        return rows
    }

    /// One ranked list across groups (Today's default): each group is ordered on its own so
    /// subtasks stay with their parents, then the top-level blocks are merged by score, open
    /// ones first.
    static func rankedRows(_ tasks: [TaskItem], options: Options) -> [ListRow] {
        rankedRows(tasks, options: options, nesting: nestingSections(tasks, options: options))
    }

    private static func rankedRows(_ tasks: [TaskItem], options: Options, nesting: [UUID?: [TaskItem]]) -> [ListRow] {
        let day = options.rankDay ?? Date()
        // Equal scores keep a fixed order (group order, then manual order), so the list never
        // reshuffles when something is added.
        // Last of all the group's and task's ids: two groups with the same place still come out
        // the same way every time (and as in the widgets, `WidgetSnapshotWriter.rankedOpen`).
        var blocks: [(score: Double, done: Bool, groupOrder: Double, order: Double, tieBreak: String, rows: [ListRow])] = []
        func append(_ head: TaskItem, _ rows: [ListRow]) {
            let groupOrder = head.group.map { $0.deletedAt == nil ? $0.sortOrder : -.infinity } ?? -.infinity
            let tieBreak = (head.groupID?.uuidString ?? "") + head.uuid.uuidString
            blocks.append((head.matrixScore(today: day), head.isDone, groupOrder, head.sortOrder, tieBreak, rows))
        }
        for section in Dictionary(grouping: tasks, by: \.groupID).values {
            var current: [ListRow] = []
            var head: TaskItem?
            for row in taskRows(section, options: options, nesting: nesting) {
                guard case .task(let task, let depth, _) = row else { continue }
                if depth == 0 {
                    if let head { append(head, current) }
                    head = task
                    current = []
                }
                current.append(row)
            }
            if let head { append(head, current) }
        }
        blocks.sort { a, b in
            if a.done != b.done { return !a.done }
            if abs(a.score - b.score) > 1e-9 { return a.score > b.score }
            if a.groupOrder != b.groupOrder { return a.groupOrder < b.groupOrder }
            if a.order != b.order { return a.order < b.order }
            return a.tieBreak < b.tieBreak
        }
        return blocks.flatMap(\.rows)
    }

    /// A Notes-style page: Quick Entry on top, then every group heading with its tasks.
    static func page(
        tasks: [TaskItem],
        groups: [TaskGroup],
        includeQuickEntry: Bool = true,
        quickEntryCollapsed: Bool,
        options: Options
    ) -> [ListRow] {
        var byGroup: [UUID: [TaskItem]] = [:]
        var quick: [TaskItem] = []
        let liveGroupIDs = Set(groups.map(\.uuid))
        for task in tasks {
            if let id = task.groupID, liveGroupIDs.contains(id) {
                byGroup[id, default: []].append(task)
            } else {
                quick.append(task)
            }
        }

        var rows: [ListRow] = []
        let shown = includeQuickEntry ? tasks : byGroup.values.flatMap { $0 }
        let shared = PageContext(nesting: nestingSections(shown, options: options), allGroups: allGroups(forProgressOf: groups))
        if includeQuickEntry {
            appendSection(
                into: &rows,
                id: "quick",
                kind: .quickEntry,
                tasks: quick,
                collapsed: quickEntryCollapsed,
                options: options,
                page: shared,
                placeholder: "Dump anything here. Sort it later."
            )
        }
        // Subgroups follow their parent and fold away with it.
        var foldedBelow: Int?
        for (group, level) in GroupTree.ordered(groups) {
            if let foldedBelow, level > foldedBelow { continue }
            foldedBelow = group.isCollapsed ? level : nil
            appendSection(
                into: &rows,
                id: group.uuid.uuidString,
                kind: .group(group),
                tasks: byGroup[group.uuid] ?? [],
                collapsed: group.isCollapsed,
                options: options,
                page: shared,
                placeholder: nil,
                level: level
            )
        }
        return rows
    }

    /// Sections that are computed (priority, deadline, tag ...). Not collapsible, not reorderable.
    /// Every line stands on its own, so a subtask says which task it belongs to ("↳ SL-3 Trip").
    static func labeled(_ sections: [(key: String, title: String, symbol: String, color: Color, tasks: [TaskItem])], options: Options) -> [ListRow] {
        var rows: [ListRow] = []
        let nesting = nestingSections(sections.flatMap { $0.tasks }, options: options)
        let parentOf = parentTitles(sections.flatMap { $0.tasks }, nesting: nesting)
        func row(_ task: TaskItem) -> ListRow {
            var style = options.style
            style.parentTitle = parentOf[task.uuid]
            return .task(task, depth: 0, style: style)
        }
        for section in sections where !section.tasks.isEmpty {
            let open = section.tasks.filter { !$0.isDone }.count
            rows.append(.header(SectionHeaderInfo(
                id: section.key,
                kind: .label(key: section.key, title: section.title, symbol: section.symbol, color: section.color),
                openCount: open,
                doneCount: section.tasks.count - open,
                isCollapsed: false,
                collapsible: false,
                openEstimate: estimateTotals(section.tasks, fullSections: nesting).open
            )))
            var open1 = section.tasks.filter { !$0.isDone }
            if let day = options.rankDay {
                // Each score once, then sorted (ties keep their order).
                open1 = open1.enumerated()
                    .map { (task: $0.element, score: $0.element.matrixScore(today: day), offset: $0.offset) }
                    .sorted { ($0.score, -$0.offset) > ($1.score, -$1.offset) }
                    .map(\.task)
            }
            let done1 = section.tasks.filter(\.isDone)
                .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
            for task in open1 { rows.append(row(task)) }
            if options.completed == .bottom {
                for task in done1 { rows.append(row(task)) }
            }
        }
        return rows
    }

    /// "SL-3 Trip" for each subtask among `tasks`: the task it sits under, read from its whole
    /// group in `nesting` (which the page has read already).
    private static func parentTitles(_ tasks: [TaskItem], nesting: [UUID?: [TaskItem]]) -> [UUID: String] {
        var wanted: [UUID?: Set<UUID>] = [:]
        for task in tasks where task.indent > 0 { wanted[task.groupID, default: []].insert(task.uuid) }
        var result: [UUID: String] = [:]
        for (groupID, ids) in wanted {
            guard let section = nesting[groupID] else { continue }
            let ordered = section.inManualOrder()
            let parents = Checklist.parents(depths: Checklist.depths(of: ordered))
            for index in ordered.indices where ids.contains(ordered[index].uuid) {
                guard let up = parents[index] else { continue }
                let parent = ordered[up]
                let title = parent.trimmedTitle.isEmpty ? "New Task" : parent.trimmedTitle
                result[ordered[index].uuid] = parent.idLabel.map { $0 + " " + title } ?? title
            }
        }
        return result
    }

    /// Sections whose tasks keep their subtasks, each ranked on its own (Today by top group).
    static func rankedSections(_ sections: [(key: String, title: String, symbol: String, color: Color, tasks: [TaskItem])], options: Options) -> [ListRow] {
        var rows: [ListRow] = []
        let nesting = nestingSections(sections.flatMap { $0.tasks }, options: options)
        for section in sections where !section.tasks.isEmpty {
            let open = section.tasks.filter { !$0.isDone }.count
            rows.append(.header(SectionHeaderInfo(
                id: section.key,
                kind: .label(key: section.key, title: section.title, symbol: section.symbol, color: section.color),
                openCount: open,
                doneCount: section.tasks.count - open,
                isCollapsed: false,
                collapsible: false,
                openEstimate: estimateTotals(section.tasks, fullSections: nesting).open
            )))
            rows += rankedRows(section.tasks, options: options, nesting: nesting)
        }
        return rows
    }

    /// What every section of one page shares, read once per page.
    private struct PageContext {
        /// See `nestingSections`.
        let nesting: [UUID?: [TaskItem]]
        /// Every live group, when a project among the page's groups shows its progress.
        let allGroups: [TaskGroup]?
    }

    /// Every live group (a project's progress counts its subgroups, also those switched off),
    /// read once for a page whose groups include a project; nil when none is one.
    private static func allGroups(forProgressOf groups: [TaskGroup]) -> [TaskGroup]? {
        guard let context = groups.first(where: { $0.isProject && $0.modelContext != nil })?.modelContext else { return nil }
        return (try? context.fetch(FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.deletedAt == nil }))) ?? []
    }

    private static func appendSection(
        into rows: inout [ListRow],
        id: String,
        kind: SectionKind,
        tasks: [TaskItem],
        collapsed: Bool,
        options: Options,
        page: PageContext,
        placeholder: String?,
        level: Int = 0
    ) {
        let open = tasks.filter { !$0.isDone }.count
        var progress: (done: Int, total: Int)?
        if case .group(let group) = kind, group.isProject, group.modelContext != nil, let groups = page.allGroups {
            progress = GroupTree.progress(of: group, in: groups)
        }
        rows.append(.header(SectionHeaderInfo(
            id: id,
            kind: kind,
            openCount: open,
            doneCount: tasks.count - open,
            isCollapsed: collapsed,
            collapsible: true,
            openEstimate: estimateTotals(tasks, fullSections: page.nesting).open,
            level: level,
            progress: progress
        )))
        guard !collapsed else { return }
        let lines = taskRows(tasks, options: options, nesting: page.nesting)
        if lines.isEmpty, options.showEmptyPlaceholders, let placeholder {
            rows.append(.placeholder(id: id, text: placeholder))
        }
        rows += lines
    }

    /// A group's own page: its tasks, then each subgroup under its own heading.
    static func groupPage(groupID: UUID?, tasks: [TaskItem], groups: [TaskGroup], options: Options) -> [ListRow] {
        let own = tasks.filter { $0.groupID == groupID }
        guard let groupID else { return taskRows(own, options: options) }
        let inside = Set(GroupTree.descendants(of: groupID, in: groups).map(\.uuid))
        let shown = tasks.filter { task in task.groupID.map { $0 == groupID || inside.contains($0) } ?? false }
        let shared = PageContext(nesting: nestingSections(shown, options: options),
                               allGroups: allGroups(forProgressOf: groups.filter { inside.contains($0.uuid) }))
        var rows = taskRows(own, options: options, nesting: shared.nesting)
        let ordered = GroupTree.ordered(groups).filter { inside.contains($0.group.uuid) }
        let base = ordered.map(\.level).min() ?? 0
        var foldedBelow: Int?
        for (group, level) in ordered {
            if let foldedBelow, level > foldedBelow { continue }
            foldedBelow = group.isCollapsed ? level : nil
            appendSection(
                into: &rows,
                id: group.uuid.uuidString,
                kind: .group(group),
                tasks: tasks.filter { $0.groupID == group.uuid },
                collapsed: group.isCollapsed,
                options: options,
                page: shared,
                placeholder: nil,
                level: level - base
            )
        }
        return rows
    }

    /// Planned and finished Power Hours of a set of tasks, totalled per group so nesting is
    /// read correctly. With `fullSections` (see `Options`) a subtask whose parent isn't in the
    /// set counts on its own, not as part of the line before it.
    /// Without `fullSections` the groups are read from the store, so every page (Plan, Overview,
    /// History, the review, the menu bar, Siri) counts the same Power Hours as Today.
    static func estimateTotals(_ tasks: [TaskItem], fullSections: [UUID?: [TaskItem]]? = nil) -> (open: Double, done: Double) {
        guard !tasks.isEmpty else { return (0, 0) }
        let fullSections = fullSections ?? sections(containing: tasks)
        var open = 0.0
        var done = 0.0
        for section in Dictionary(grouping: tasks, by: \.groupID).values {
            let lines = displayLines(section, fullSections: fullSections)
            open += PowerHours.total(lines, where: { !$0.isDone })
            done += PowerHours.total(lines, where: { $0.isDone })
        }
        return (open, done)
    }

    /// `estimateTotals` told apart into focus hours and Power Hours done during tutoring (WITL),
    /// by the same rule.
    static func estimateSplits(_ tasks: [TaskItem], fullSections: [UUID?: [TaskItem]]? = nil)
        -> (open: PowerHours.Split, done: PowerHours.Split) {
        guard !tasks.isEmpty else { return (PowerHours.Split(), PowerHours.Split()) }
        let fullSections = fullSections ?? sections(containing: tasks)
        var open = PowerHours.Split()
        var done = PowerHours.Split()
        for section in Dictionary(grouping: tasks, by: \.groupID).values {
            let lines = displayLines(section, fullSections: fullSections)
            open = open + PowerHours.split(lines, isWITL: \.isWITL, where: { !$0.isDone })
            done = done + PowerHours.split(lines, isWITL: \.isWITL, where: { $0.isDone })
        }
        return (open, done)
    }

    /// Every live task of the groups `tasks` are in (a group's own list; Quick Entry fetched).
    static func sections(containing tasks: [TaskItem]) -> [UUID?: [TaskItem]] {
        var result: [UUID?: [TaskItem]] = [:]
        var needsQuickEntry = false
        for task in tasks {
            let id = task.groupID
            guard result[id] == nil else { continue }
            if let id, let group = task.group {
                result[id] = (group.tasks ?? []).filter { $0.deletedAt == nil }
            } else if id == nil {
                needsQuickEntry = true
            }
        }
        if needsQuickEntry, let context = tasks.first(where: { $0.groupID == nil })?.modelContext {
            result[nil] = quickEntrySection(in: context)
        }
        return result
    }

    /// Quick Entry's live lines: those without a group and those a deleted group left behind
    /// (as `TaskStore.sectionTasks(nil)`, which this nonisolated code can't call), without
    /// reading every other line.
    private static func quickEntrySection(in context: ModelContext) -> [TaskItem] {
        let ungrouped = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group == nil })
        let goneGroups = FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.deletedAt != nil })
        guard var found = try? context.fetch(ungrouped), let gone = try? context.fetch(goneGroups) else {
            let live = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil })
            return ((try? context.fetch(live)) ?? []).filter { $0.groupID == nil }
        }
        for group in gone { found += (group.tasks ?? []).filter { $0.deletedAt == nil } }
        return found.filter { $0.groupID == nil }
    }

    // MARK: - Filters

    /// A task belongs on the logical day page starting at `dayStart` if it is still open
    /// (and not deferred past that day) or if it was completed during that day.
    static func isOnToday(_ task: TaskItem, dayStart: Date) -> Bool {
        task.isOnPage(of: dayStart)
    }

    /// `TaskSearch`'s rule (every word, any order, accents don't matter; tags, groups, IDs).
    /// `groupPaths` (`groupNamePaths`): the names of the groups a task's group sits in count
    /// too, as in All Tasks ("work expense" finds an expense in Work › Admin). `title`: what to
    /// read instead of the task's own title (the line being typed in, as it was called when
    /// typing began, so it stays among the results).
    static func matches(_ task: TaskItem, search: String, groupPaths: [UUID: [String]]? = nil, title: String? = nil) -> Bool {
        let groupNames: [String]
        if let groupPaths, let id = task.groupID {
            groupNames = groupPaths[id] ?? []
        } else {
            groupNames = [task.group].compactMap { $0?.deletedAt == nil ? $0?.name : nil }
        }
        // Every ID reads "SL-12": only a search with a dash in it can be one.
        let idLabels = search.contains("-") ? task.idLabels : []
        return TaskSearch.matches(search, title: title ?? task.title, notes: task.notes, tags: task.tags,
                                  groupNames: groupNames, idLabels: idLabels)
    }

    /// Each group's name with the names of the groups it sits in (its own first), for search.
    static func groupNamePaths(_ groups: [TaskGroup]) -> [UUID: [String]] {
        let byID = Dictionary(groups.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        var result: [UUID: [String]] = [:]
        for group in groups {
            var names: [String] = []
            var seen = Set<UUID>()
            var current: TaskGroup? = group
            while let value = current, !seen.contains(value.uuid) {
                seen.insert(value.uuid)
                names.append(value.name)
                current = value.parentUUID.flatMap { byID[$0] }
            }
            result[group.uuid] = names
        }
        return result
    }
}

/// Text to share that's only made when it's shared (the page's Share as Text): building it on
/// every redraw cost Today and the group pages a full pass over their tasks per keystroke.
struct LazyShareText: Transferable {
    let make: @MainActor @Sendable () -> String

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (item: LazyShareText) -> String in
            await MainActor.run { item.make() }
        })
    }
}
