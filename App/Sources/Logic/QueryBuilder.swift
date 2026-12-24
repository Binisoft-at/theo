import SwiftUI
import TheoCore

/// Turns a `TaskQuery` into list rows (All Tasks and saved views): the matching tasks, in
/// sections by the query's grouping, sorted by its order. A matching task keeps its matching
/// subtasks under it, so parents still read as small groups.
enum QueryBuilder {
    struct Result {
        var rows: [ListRow]
        var matched: [TaskItem]
    }

    /// How many tasks the query matches (`build(…).matched.count`), without building its rows,
    /// sections and totals: the sidebar counts every saved view on each change.
    static func matchCount(tasks: [TaskItem], groups: [TaskGroup], query: TaskQuery, today: Date) -> Int {
        let named = Set(query.groupIDs)
        let off: Set<UUID> = query.quickEntryOnly ? [] : GroupTree.inactiveIDs(groups.filter { !named.contains($0.uuid) })
        let byID = Dictionary(groups.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        var paths: [UUID: [UUID]] = [:]
        func path(_ id: UUID?) -> [UUID] {
            guard let id else { return [] }
            if let known = paths[id] { return known }
            var result: [UUID] = []
            var current: UUID? = id
            while let value = current, !result.contains(value), let group = byID[value] {
                result.append(value)
                current = group.parentUUID
            }
            paths[id] = result
            return result
        }
        // Only what the query's checks read: a view without a search doesn't read titles or
        // notes (so the sidebar showing its count isn't redrawn on every keystroke in a line),
        // and the days to a deadline or a plan are worked out only when the query asks for them.
        // `matches` gives the same answer, since the fields left empty are the ones it skips.
        let searching = query.search.contains(where: { !$0.isWhitespace })
        let needsDue = query.deadline != .any
        let needsPlan = query.planned != .any
        var count = 0
        for task in tasks {
            if let id = task.groupID, off.contains(id) { continue }
            let groupPath = path(task.groupID)
            let fact = TaskQuery.Facts(
                title: searching ? task.trimmedTitle : "",
                notes: searching ? task.notes : "",
                isDone: task.isDone,
                groupPath: groupPath,
                tags: task.tags,
                level: task.importanceLevel,
                daysUntilDue: (task.isDone || !needsDue) ? nil : Matrix.daysUntil(task.dueLocal, today: today),
                plannedIn: needsPlan ? task.plannedDayLocal.map { DateText.dayDelta($0, today: today) } : nil,
                isOngoing: task.isOngoing,
                estimate: task.estimate,
                created: task.createdAt,
                groupNames: searching ? groupPath.compactMap { byID[$0]?.name } : [],
                idLabels: searching ? task.idLabels : []
            )
            if query.matches(fact) { count += 1 }
        }
        return count
    }

    /// `editing`: the line being typed in and its title when typing began. The search and the
    /// order read that title, so the line stays where it is (and among the results) until it's
    /// left, instead of moving or dropping out with every letter.
    static func build(tasks: [TaskItem], groups: [TaskGroup], query: TaskQuery, today: Date, collapsed: Set<UUID>,
                      editing: (id: UUID, title: String)? = nil) -> Result {
        // Groups switched off stay out, the same rule as a group's page: a group the query names
        // shows (even inside a group that's off), and so do its subgroups, except the ones that
        // are off themselves; ticking one of those by name brings it back too.
        let named = Set(query.groupIDs)
        let off: Set<UUID> = query.quickEntryOnly ? [] : GroupTree.inactiveIDs(groups.filter { !named.contains($0.uuid) })
        let byID = Dictionary(groups.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        var paths: [UUID: [UUID]] = [:]
        func path(_ id: UUID?) -> [UUID] {
            guard let id else { return [] }
            if let known = paths[id] { return known }
            var result: [UUID] = []
            var current: UUID? = id
            while let value = current, !result.contains(value), let group = byID[value] {
                result.append(value)
                current = group.parentUUID
            }
            paths[id] = result
            return result
        }
        var facts: [ObjectIdentifier: TaskQuery.Facts] = [:]
        var scores: [ObjectIdentifier: Double] = [:]
        var matched: [TaskItem] = []
        for task in tasks {
            // The status first: a list of open tasks doesn't work through the whole history.
            switch query.status {
            case .open: if task.isDone { continue }
            case .done: if !task.isDone { continue }
            case .all: break
            }
            if let id = task.groupID, off.contains(id) { continue }
            let groupPath = path(task.groupID)
            let title: String
            if let editing, editing.id == task.uuid {
                title = editing.title
            } else {
                title = task.trimmedTitle
            }
            let fact = TaskQuery.Facts(
                title: title,
                notes: task.notes,
                isDone: task.isDone,
                groupPath: groupPath,
                tags: task.tags,
                level: task.importanceLevel,
                daysUntilDue: task.isDone ? nil : Matrix.daysUntil(task.dueLocal, today: today),
                plannedIn: task.plannedDayLocal.map { DateText.dayDelta($0, today: today) },
                isOngoing: task.isOngoing,
                estimate: task.estimate,
                created: task.createdAt,
                groupNames: groupPath.compactMap { byID[$0]?.name },
                idLabels: query.search.isEmpty ? [] : task.idLabels,
                tieKey: task.uuid.uuidString
            )
            guard query.matches(fact) else { continue }
            // Only the matches are sorted, so only theirs are kept.
            let key = ObjectIdentifier(task)
            facts[key] = fact
            scores[key] = task.matrixScore(today: today)
            matched.append(task)
        }

        // Nesting per group, the way every page derives it: only in the groups with a match.
        let wanted = Set(matched.map(\.groupID))
        var parent: [ObjectIdentifier: TaskItem] = [:]
        var children: [ObjectIdentifier: [TaskItem]] = [:]
        for (key, section) in Dictionary(grouping: tasks, by: \.groupID) where wanted.contains(key) {
            let ordered = section.inManualOrder()
            let depths = Checklist.depths(of: ordered)
            var stack: [TaskItem] = []
            for (index, task) in ordered.enumerated() {
                let depth = depths[index]
                stack = Array(stack.prefix(depth))
                if let up = stack.last {
                    parent[ObjectIdentifier(task)] = up
                    children[ObjectIdentifier(up), default: []].append(task)
                }
                stack.append(task)
            }
        }
        let matchedIDs = Set(matched.map(ObjectIdentifier.init))
        let roots = matched.filter { task in
            guard let up = parent[ObjectIdentifier(task)] else { return true }
            return !matchedIDs.contains(ObjectIdentifier(up))
        }

        func precedes(_ a: TaskItem, _ b: TaskItem) -> Bool {
            let ka = ObjectIdentifier(a), kb = ObjectIdentifier(b)
            guard let fa = facts[ka], let fb = facts[kb] else { return false }
            return query.precedes(fa, fb, scoreA: scores[ka] ?? 0, scoreB: scores[kb] ?? 0)
        }

        func block(_ task: TaskItem, depth: Int, into rows: inout [ListRow]) {
            // An ongoing task's old logs aren't subtasks, even when they sit inside a block.
            let all = descendants(task, children: children).filter { $0.loggedFor == nil }
            var style = RowStyle(showGroup: query.grouping != .group && query.grouping != .topGroup)
            // A subtask under its parent doesn't repeat the parent's group.
            if depth > 0 { style.showGroup = false }
            // A view of finished tasks says when each was finished.
            if query.status != .open { style.showsDoneDay = true }
            style.subtaskCount = all.count
            style.subtasksDone = all.filter(\.isDone).count
            style.subtasksFolded = !all.isEmpty && collapsed.contains(task.uuid)
            style.blockEstimate = all.isEmpty ? 0 : PowerHours.total([task] + all, where: { !$0.isDone })
            style.ownEstimateSetAside = task.estimate > 0 && all.contains { $0.estimate > 0 }
            // A subtask listed without its task says which one it belongs to ("↳ SL-3 Trip").
            if depth == 0, let up = parent[ObjectIdentifier(task)] {
                let title = up.trimmedTitle.isEmpty ? "New Task" : up.trimmedTitle
                style.parentTitle = up.idLabel.map { $0 + " " + title } ?? title
            }
            rows.append(.task(task, depth: depth, style: style))
            guard !style.subtasksFolded else { return }
            for child in children[ObjectIdentifier(task)] ?? [] where matchedIDs.contains(ObjectIdentifier(child)) {
                block(child, depth: depth + 1, into: &rows)
            }
        }

        var rows: [ListRow] = []
        // The groups the headers' Power Hours are nested by, read once for all the headers.
        let nesting: [UUID?: [TaskItem]] = query.grouping == .none ? [:] : PageBuilder.sections(containing: matched.filter { !$0.isDone })
        for section in sections(roots, groups: groups, query: query, today: today) where !section.tasks.isEmpty {
            let inSection = section.tasks.flatMap { [$0] + descendants($0, children: children) }.filter { matchedIDs.contains(ObjectIdentifier($0)) }
            let open = inSection.filter { !$0.isDone }
            if query.grouping != .none {
                rows.append(.header(SectionHeaderInfo(
                    id: "q-" + section.key,
                    kind: .label(key: section.key, title: section.title, symbol: section.symbol, color: section.color),
                    openCount: open.count,
                    doneCount: inSection.count - open.count,
                    isCollapsed: false,
                    collapsible: false,
                    openEstimate: PageBuilder.estimateTotals(open, fullSections: nesting).open
                )))
            }
            for root in section.tasks.sorted(by: precedes) {
                block(root, depth: 0, into: &rows)
            }
        }
        return Result(rows: rows, matched: matched)
    }

    private static func descendants(_ task: TaskItem, children: [ObjectIdentifier: [TaskItem]]) -> [TaskItem] {
        var result: [TaskItem] = []
        var stack = children[ObjectIdentifier(task)] ?? []
        while !stack.isEmpty {
            let next = stack.removeFirst()
            result.append(next)
            stack.insert(contentsOf: children[ObjectIdentifier(next)] ?? [], at: 0)
        }
        return result
    }

    /// The query's sections, in their natural order.
    private static func sections(_ roots: [TaskItem], groups: [TaskGroup], query: TaskQuery, today: Date) -> [LabeledSection] {
        switch query.grouping {
        case .none:
            return [(key: "all", title: "All", symbol: "tray.full", color: .secondary, tasks: roots)]
        case .group:
            return Sections.byGroup(roots, groups: groups)
        case .topGroup:
            return Sections.byTopGroup(roots, groups: groups)
        case .priority:
            return Sections.byPriority(roots, groups: groups, includeNone: true)
        case .deadline:
            return Sections.byDeadline(roots, groups: groups, today: today, includeNone: true)
        case .tag:
            return Sections.byTag(roots)
        case .size:
            return Sections.bySize(roots)
        case .planned:
            let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: today)
            func delta(_ task: TaskItem) -> Int? { task.plannedDayLocal.map { DateText.dayDelta($0, today: today) } }
            return [
                (key: "plan-today", title: "Today", symbol: "sun.max", color: .orange, tasks: roots.filter { delta($0) == 0 }),
                (key: "plan-tomorrow", title: DateText.pageTitle(tomorrow), symbol: "sunrise", color: .indigo, tasks: roots.filter { delta($0) == 1 }),
                (key: "plan-later", title: "Later", symbol: "calendar", color: .blue, tasks: roots.filter { (delta($0) ?? 0) > 1 }),
                (key: "plan-past", title: "Planned Earlier", symbol: "arrow.uturn.backward", color: .orange, tasks: roots.filter { (delta($0) ?? 0) < 0 }),
                (key: "plan-none", title: "Not Planned", symbol: "circle.dashed", color: .secondary, tasks: roots.filter { $0.plannedDay == nil }),
            ]
        }
    }
}

/// Numbers on top of a list: what's left, how big it is, and what's pressing.
struct TaskStats {
    var open = 0
    var openHours = 0.0
    var overdue = 0
    var dueSoon = 0
    var doneToday = 0
    var doneTodayHours = 0.0
    var total = 0

    /// `fullSections`: every live line by group, when the page has them (else they're fetched).
    init(_ tasks: [TaskItem], today: Date, fullSections: [UUID?: [TaskItem]]? = nil) {
        let end = DayBoundary.current.end(ofDayStarting: today)
        let openTasks = tasks.filter { !$0.isDone }
        open = openTasks.count
        total = tasks.count
        let doneNow = tasks.filter { task in
            guard task.isDone, let completed = task.completedAt else { return false }
            return completed >= today && completed < end
        }
        // Read once for both totals when the page doesn't have them.
        let sections = fullSections ?? PageBuilder.sections(containing: openTasks + doneNow)
        openHours = PageBuilder.estimateTotals(openTasks, fullSections: sections).open
        for task in openTasks {
            guard let due = task.dueLocal else { continue }
            let days = DateText.dayDelta(due, today: today)
            // "Due in 7 days": today and the six days after it (overdue ones count apart).
            if days < 0 { overdue += 1 } else if days < TaskQuery.weekDays { dueSoon += 1 }
        }
        doneToday = doneNow.count
        doneTodayHours = PageBuilder.estimateTotals(doneNow, fullSections: sections).done
    }
}

/// The figures on top of a group or a list, set like a line of type rather than a row of
/// buttons: open, Power Hours, overdue, due soon, done today. No capsules, the colour only on
/// the icons; a line too long for the screen goes on below instead of scrolling out of sight.
struct TaskStatsBar: View {
    let stats: TaskStats

    var body: some View {
        FlowLayout(spacing: 16, lineSpacing: 6) {
            figure("\(stats.open)", "open", symbol: "circle", color: nil)
            figure(PowerHours.number(stats.openHours), "PH left", symbol: "timer", color: Tint.powerHours)
            if stats.overdue > 0 {
                figure("\(stats.overdue)", "overdue", symbol: "exclamationmark.circle", color: Tint.overdue)
            }
            if stats.dueSoon > 0 {
                figure("\(stats.dueSoon)", "due in 7 days", symbol: "calendar", color: Tint.deadline)
            }
            // Nothing done yet isn't news.
            if stats.doneToday > 0 {
                figure("\(stats.doneToday)", stats.doneTodayHours > 0 ? "done today · \(PowerHours.format(stats.doneTodayHours))" : "done today",
                       symbol: "checkmark.circle", color: Tint.done)
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One figure: its meaning's colour on the icon only, a rounded number that rolls when it
    /// changes, and a quiet label. `color` nil = the accent chosen in Settings.
    private func figure(_ value: String, _ label: String, symbol: String, color: Color?) -> some View {
        let iconStyle: AnyShapeStyle = color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(TintShapeStyle.tint)
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol)
                .theoFont(.caption, weight: .semibold)
                .foregroundStyle(iconStyle)
            Text(value)
                .theoFont(.subheadline, weight: .bold, design: .rounded)
                .modifier(RollingFigures(text: value))
            Text(label)
                .theoFont(.caption)
                .foregroundStyle(.secondary)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
        // "4.5 Power Hours left", not "P H".
        .accessibilityLabel(PowerHours.spoken("\(value) \(label)"))
    }
}

/// Parts side by side, in order, going on in the next line when a line is full (like words).
/// A part wider than a whole line gets the line's width (a long name shortens or wraps) instead
/// of running off the edge.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 6

    /// Where each part goes, and the size of the whole.
    private func arrange(width available: CGFloat?, subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        let limit = available ?? .infinity
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let width = min(ideal.width, limit)
            // Held to the line's width, a part may get taller (a name that wraps).
            let height = width < ideal.width
                ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
                : ideal.height
            if x > 0 && x + width > limit {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += width + spacing
            lineHeight = max(lineHeight, height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + lineHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let points = arrange(width: bounds.width, subviews: subviews).points
        for (index, subview) in subviews.enumerated() {
            let width = min(subview.sizeThatFits(.unspecified).width, bounds.width)
            subview.place(at: CGPoint(x: bounds.minX + points[index].x, y: bounds.minY + points[index].y),
                          proposal: ProposedViewSize(width: width, height: nil))
        }
    }
}
