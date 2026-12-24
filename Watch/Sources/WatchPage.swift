import SwiftUI
import TheoCore

struct WatchRow: Identifiable {
    let task: TaskItem
    let depth: Int
    var id: UUID { task.uuid }
}

/// A subgroup's part of a group's page: its rows under a small header with its path below the
/// page's group ("Clients › Acme").
struct WatchSubgroupSection: Identifiable {
    let group: TaskGroup
    let title: String
    let rows: [WatchRow]
    var id: UUID { group.uuid }
}

/// Builds the wrist version of the pages from the same rules as iPhone, Mac and the complication.
enum WatchPage {
    /// A task with the depth it has on the page.
    private struct PageLine: ChecklistItem, Estimated {
        let task: TaskItem
        let indent: Int
        /// Its own Power Hours don't count: a subtask has some (`PowerHours.ownEstimateSetAside`).
        var setAside = false
        var sortOrder: Double { task.sortOrder }
        var isDone: Bool { task.isDone }
        var completedAt: Date? { task.completedAt }
        var estimate: Double { setAside ? 0 : task.estimate }
        var tieKey: String { task.uuid.uuidString }
    }

    /// A top-level line of Today with the lines nested under it.
    private struct RankedBlock {
        let score: Double
        let done: Bool
        let groupOrder: Double
        let order: Double
        var lines: [(task: TaskItem, depth: Int)]
    }

    /// The page's tasks of one group nested as the whole group has them (as on iPhone and Mac):
    /// a subtask whose task isn't on the page stands on its own, not under another task.
    private static func nested(_ shown: [TaskItem], full: [TaskItem]) -> [PageLine] {
        let ordered = full.inManualOrder()
        let ids = Set(shown.map(\.uuid))
        let depths = Checklist.visibleDepths(ordered: ordered) { ids.contains(ordered[$0].uuid) }
        // A task whose subtasks have Power Hours (open or finished) doesn't count its own, as on iPhone.
        let aside = PowerHours.ownEstimateSetAside(ordered)
        let lines = ordered.indices.compactMap { index in
            depths[index].map { PageLine(task: ordered[index], indent: $0, setAside: aside[index]) }
        }
        // A line missing from the group's list: keep the stored nesting rather than guess.
        guard lines.count == shown.count else { return shown.map { PageLine(task: $0, indent: $0.indent) } }
        return lines
    }

    // MARK: Today

    /// Today's open tasks in the order of the iPhone's Today (its default "Ranked" layout) and of
    /// the complication, so the top line is the complication's "Up Next": each group nested and
    /// ranked on its own (subtasks stay under their task), then the top-level blocks merged by
    /// score, open ones first; equal scores keep group order, then manual order. The same rule
    /// as the snapshot's ranking (`WidgetSnapshot.rankedOpen`, which is private to it). `sections`:
    /// every live task by group, for the nesting.
    static func ranked(_ page: [TaskItem], sections: [UUID?: [TaskItem]], dayStart: Date) -> [WatchRow] {
        today(page, sections: sections, dayStart: dayStart).rows
    }

    /// Today's rows and its Power Hours in one go: each group is nested once (both need it), and
    /// each task's score is worked out once, not on every comparison of the sort.
    static func today(_ page: [TaskItem], sections: [UUID?: [TaskItem]], dayStart: Date)
        -> (rows: [WatchRow], hours: (open: Double, done: Double)) {
        let groups = Dictionary(grouping: page, by: \.groupID).values.map { section in
            nested(section, full: sections[section.first?.groupID] ?? section)
        }
        var open = 0.0
        var done = 0.0
        for lines in groups {
            open += PowerHours.total(lines, where: { !$0.isDone })
            done += PowerHours.total(lines, where: { $0.isDone })
        }
        return (ranked(groups, dayStart: dayStart), (open, done))
    }

    private static func ranked(_ groups: [[PageLine]], dayStart: Date) -> [WatchRow] {
        var blocks: [RankedBlock] = []
        for lines in groups {
            var scores: [ObjectIdentifier: Double] = [:]
            for line in lines { scores[ObjectIdentifier(line.task)] = line.task.matrixScore(today: dayStart) }
            let ordered = Checklist.displayOrder(lines, showCompleted: true, rank: { scores[ObjectIdentifier($0.task)] ?? 0 })
            var current: RankedBlock?
            for entry in ordered {
                let task = entry.item.task
                if entry.depth == 0 {
                    if let current { blocks.append(current) }
                    current = RankedBlock(
                        score: scores[ObjectIdentifier(task)] ?? task.matrixScore(today: dayStart),
                        done: task.isDone,
                        groupOrder: groupOrder(of: task),
                        order: task.sortOrder,
                        lines: []
                    )
                }
                current?.lines.append((task: task, depth: entry.depth))
            }
            if let current { blocks.append(current) }
        }
        blocks.sort { a, b in
            if a.done != b.done { return !a.done }
            if abs(a.score - b.score) > 1e-9 { return a.score > b.score }
            if a.groupOrder != b.groupOrder { return a.groupOrder < b.groupOrder }
            return a.order < b.order
        }
        var rows: [WatchRow] = []
        for block in blocks {
            // Finished lines go to "Done Today"; an open line that sat under one moves up a
            // level instead of looking like a step of the task above it.
            var ancestors: [(depth: Int, open: Bool)] = []
            for line in block.lines {
                while let last = ancestors.last, last.depth >= line.depth { ancestors.removeLast() }
                let open = !line.task.isDone
                if open {
                    rows.append(WatchRow(task: line.task, depth: ancestors.filter { $0.open }.count))
                }
                ancestors.append((depth: line.depth, open: open))
            }
        }
        return rows
    }

    private static func groupOrder(of task: TaskItem) -> Double {
        guard let group = task.group, group.deletedAt == nil else { return -.infinity }
        return group.sortOrder
    }

    /// Power Hours still open and finished on the page, totalled per group with the nesting the
    /// page shows (as Today's header and the complication count them): a task's own estimate
    /// counts only when none of its subtasks has one.
    static func powerHours(_ page: [TaskItem], sections: [UUID?: [TaskItem]]) -> (open: Double, done: Double) {
        var open = 0.0
        var done = 0.0
        for section in Dictionary(grouping: page, by: \.groupID).values {
            let groupID = section.first?.groupID
            let lines = nested(section, full: sections[groupID] ?? section)
            open += PowerHours.total(lines, where: { !$0.isDone })
            done += PowerHours.total(lines, where: { $0.isDone })
        }
        return (open, done)
    }

    /// Everything finished on this page, most recent first.
    static func completed(_ page: [TaskItem]) -> [TaskItem] {
        page.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    // MARK: Group pages

    /// One group's own rows, by the rule of the iPhone's group page: open tasks (also ones planned
    /// for a later day) ranked by importance and urgency, the ones finished today at the bottom of
    /// their level, nested as the whole group has them.
    static func groupRows(_ tasks: [TaskItem], groupID: UUID?, sections: [UUID?: [TaskItem]], dayStart: Date) -> [WatchRow] {
        let items = tasks.filter { $0.groupID == groupID && (!$0.isDone || $0.isOnPage(of: dayStart)) }
        let lines = nested(items, full: sections[groupID] ?? items)
        return Checklist.displayOrder(lines, showCompleted: true, rank: { $0.task.matrixScore(today: dayStart) })
            .map { WatchRow(task: $0.item.task, depth: $0.depth) }
    }

    /// The subgroups on a group's page, each right after its parent (as on iPhone): the ones
    /// switched on (the page's own group shows either way) that have something to show.
    static func subgroupSections(of groupID: UUID?, tasks: [TaskItem], groups: [TaskGroup], sections: [UUID?: [TaskItem]], dayStart: Date) -> [WatchSubgroupSection] {
        guard let groupID else { return [] }
        let inside = Set(GroupTree.descendants(of: groupID, in: groups).map(\.uuid))
        // Off by itself or inside a subgroup that is.
        let off = GroupTree.inactiveIDs(groups.filter { $0.uuid != groupID })
        return GroupTree.ordered(groups).compactMap { item -> WatchSubgroupSection? in
            let group = item.group
            guard inside.contains(group.uuid), !off.contains(group.uuid) else { return nil }
            let rows = groupRows(tasks, groupID: group.uuid, sections: sections, dayStart: dayStart)
            guard !rows.isEmpty else { return nil }
            return WatchSubgroupSection(group: group, title: path(of: group, below: groupID, in: groups), rows: rows)
        }
    }

    /// "Clients › Acme": a subgroup's names below the page's group.
    private static func path(of group: TaskGroup, below ancestor: UUID, in groups: [TaskGroup]) -> String {
        var names = [group.displayName]
        var current = group
        var seen: Set<UUID> = [group.uuid]
        while let parentID = current.parentUUID, parentID != ancestor, !seen.contains(parentID),
              let parent = groups.first(where: { $0.uuid == parentID }) {
            names.insert(parent.displayName, at: 0)
            seen.insert(parentID)
            current = parent
        }
        return names.joined(separator: " › ")
    }
}

struct WatchSectionHeader: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(color)
        }
    }
}
