import Foundation
import Testing
@testable import TheoCore

/// A line with an ID, like a task.
private struct TiedLine: ChecklistItem, Estimated {
    let id: String
    let sortOrder: Double
    let indent: Int
    var isDone = false
    var completedAt: Date? = nil
    var estimate = 0.0
    var tieKey: String { id }
}

@Suite("Equal places")
struct TieOrderTests {
    /// Two devices added a line at the same place: every device shows them in the same order
    /// and with the same nesting, whatever order they arrived in.
    @Test func sameOrderWhateverTheyArriveIn() {
        let parent = TiedLine(id: "A", sortOrder: 1, indent: 0)
        let step = TiedLine(id: "B", sortOrder: 1, indent: 1)
        let other = TiedLine(id: "C", sortOrder: 2, indent: 0)
        let one = Checklist.displayOrder([parent, step, other], showCompleted: true).map { "\($0.item.id)\($0.depth)" }
        let two = Checklist.displayOrder([other, step, parent], showCompleted: true).map { "\($0.item.id)\($0.depth)" }
        #expect(one == ["A0", "B1", "C0"])
        #expect(two == one)
    }

    @Test func powerHoursDontDependOnArrivalOrder() {
        let parent = TiedLine(id: "A", sortOrder: 1, indent: 0, estimate: 2)
        let step = TiedLine(id: "B", sortOrder: 1, indent: 1, estimate: 0.5)
        #expect(PowerHours.total([parent, step]) == 0.5)
        #expect(PowerHours.total([step, parent]) == 0.5)
    }

    /// Equal scores (every task at the default importance without a deadline has one) come out
    /// in one fixed order on every page and device: the group's place, then the line's own,
    /// then the ids; finished ones last.
    @Test func equalScoresGoByGroupThenPlaceThenID() {
        let keys: [(id: String, key: Matrix.RankKey)] = [
            ("B", Matrix.RankKey(score: 0.18, groupOrder: 2, order: 1, tieBreak: "B")),
            ("C", Matrix.RankKey(score: 0.18, groupOrder: 0, order: 5, tieBreak: "C")),
            ("A", Matrix.RankKey(score: 0.18, groupOrder: 0, order: 5, tieBreak: "A")),
            ("D", Matrix.RankKey(score: 0.9, done: true, tieBreak: "D")),
        ]
        let order = keys.sorted { Matrix.ranksBefore($0.key, $1.key) }.map(\.id)
        #expect(order == ["A", "C", "B", "D"])
        let reversed = keys.reversed().sorted { Matrix.ranksBefore($0.key, $1.key) }.map(\.id)
        #expect(reversed == order)
    }
}
