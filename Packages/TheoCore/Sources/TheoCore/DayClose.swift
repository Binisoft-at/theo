import Foundation

/// The day's finished work in one group, as the day review lists it: each main task with the
/// finished lines under it. A finished subtask whose task isn't finished brings that task along
/// as context (not checked), so it's clear what the work belonged to.
public enum DayClose {
    public struct Line: Equatable, Sendable {
        /// Index into the group's whole list (manual order).
        public let index: Int
        /// Depth in the group (0 = main task).
        public let depth: Int
        /// Finished that day; false for a task shown only as the context of its finished subtasks.
        public let finished: Bool
        /// Its Power Hours count in the day's total (`PowerHours.total` over the finished lines).
        public let counts: Bool

        public init(index: Int, depth: Int, finished: Bool, counts: Bool) {
            self.index = index
            self.depth = depth
            self.finished = finished
            self.counts = counts
        }
    }

    /// `ordered`: one group's whole list in manual order; `finished`: the indices finished that
    /// day. One block per main task, in manual order, each starting with the main task.
    public static func blocks<Item: ChecklistItem & Estimated>(ordered items: [Item], finished: Set<Int>) -> [[Line]] {
        guard !finished.isEmpty else { return [] }
        let depths = Checklist.depths(of: items)
        let parents = Checklist.parents(depths: depths)
        var shown = Set<Int>()
        for index in finished {
            var current: Int? = index
            while let line = current, !shown.contains(line) {
                shown.insert(line)
                current = parents[line]
            }
        }
        // Power Hours as the day review counts them: among the finished lines only.
        let visible = Checklist.visibleDepths(ordered: items) { finished.contains($0) }
        let finishedLines = items.indices.compactMap { index in visible[index].map { (index: index, depth: $0) } }
        let counted = PowerHours.countsOwnEstimate(finishedLines.map { Nested(item: items[$0.index], indent: $0.depth) })
        // A line whose subtask has Power Hours (finished another day, or still open) never counts
        // its own: the subtasks are the plan.
        let aside = PowerHours.ownEstimateSetAside(items)
        let counting = Set(zip(finishedLines, counted).compactMap { $1 && !aside[$0.index] ? $0.index : nil })
        var blocks: [[Line]] = []
        for index in items.indices where shown.contains(index) {
            let line = Line(index: index, depth: depths[index], finished: finished.contains(index), counts: counting.contains(index))
            if depths[index] == 0 || blocks.isEmpty {
                blocks.append([line])
            } else {
                blocks[blocks.count - 1].append(line)
            }
        }
        return blocks
    }

    private struct Nested<Item: ChecklistItem & Estimated>: ChecklistItem, Estimated {
        let item: Item
        let indent: Int
        var sortOrder: Double { item.sortOrder }
        var isDone: Bool { item.isDone }
        var completedAt: Date? { item.completedAt }
        var estimate: Double { item.estimate }
    }
}
