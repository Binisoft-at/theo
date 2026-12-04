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
}
