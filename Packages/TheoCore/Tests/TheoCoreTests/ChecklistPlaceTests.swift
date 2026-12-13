import Foundation
import Testing
@testable import TheoCore

@Suite("Where a subtask sits (the quick look from Today and Plan)")
struct ChecklistPlaceTests {
    /// A section: depths and finished lines, in manual order.
    ///
    ///     0 Trip              (0)
    ///     1   Book flights    (1)
    ///     2     Compare fares (2)
    ///     3     Pick seats    (2) done
    ///     4     Pay           (2)
    ///     5       Card ready  (3)
    ///     6   Pack            (1)
    ///     7 Taxes             (0)
    private let depths = [0, 1, 2, 2, 2, 3, 1, 0]
    private let done = [false, false, false, true, false, false, false, false]

    @Test func aSubtaskSeesItsTasksAndTheLinesBesideIt() {
        let place = Checklist.place(of: 4, depths: depths, isDone: done)
        #expect(place.ancestors == [0, 1])
        // Open ones first, the finished one after them.
        #expect(place.siblings == [2, 4, 3])
        #expect(place.children == [5])
        #expect(place.siblingsBefore == 0)
        #expect(place.siblingsAfter == 0)
        #expect(place.moreChildren == 0)
    }

    @Test func aMiddleLineListsItsOwnSubtasks() {
        let place = Checklist.place(of: 1, depths: depths, isDone: done)
        #expect(place.ancestors == [0])
        #expect(place.siblings == [1, 6])
        #expect(place.children == [2, 4, 3])
    }

    @Test func aTopLevelLineStandsAlone() {
        let place = Checklist.place(of: 7, depths: depths, isDone: done)
        #expect(place.ancestors.isEmpty)
        #expect(place.siblings == [7])
        #expect(place.children.isEmpty)
    }

    @Test func aLongListIsCutAroundTheLine() {
        // One task with ten subtasks; the eighth is the one looked at.
        let depths = [0] + Array(repeating: 1, count: 10)
        let done = Array(repeating: false, count: 11)
        let place = Checklist.place(of: 8, depths: depths, isDone: done, limit: 5)
        #expect(place.siblings == [6, 7, 8, 9, 10])
        #expect(place.siblingsBefore == 5)
        #expect(place.siblingsAfter == 0)
        let first = Checklist.place(of: 1, depths: depths, isDone: done, limit: 5)
        #expect(first.siblings == [1, 2, 3, 4, 5])
        #expect(first.siblingsAfter == 5)
        let top = Checklist.place(of: 0, depths: depths, isDone: done, limit: 4)
        #expect(top.children == [1, 2, 3, 4])
        #expect(top.moreChildren == 6)
    }

    @Test func anUnknownLineGetsNothingAround() {
        let place = Checklist.place(of: 3, depths: [0, 1], isDone: [false, false])
        #expect(place.ancestors.isEmpty)
        #expect(place.siblings == [3])
    }
}
