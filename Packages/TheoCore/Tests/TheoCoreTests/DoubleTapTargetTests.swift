import Foundation
import Testing
@testable import TheoCore

@Suite("Double Tap on the watch's Today")
struct DoubleTapTargetTests {
    @Test func doubleTapPicksFirstStep() {
        // A task with two steps, then another task: the first step.
        #expect(DoubleTapTarget.index(depths: [0, 1, 1, 0]) == 1)
        // A step with a step of its own: the deepest first one.
        #expect(DoubleTapTarget.index(depths: [0, 1, 2, 0]) == 2)
        // Tasks without steps: the top one.
        #expect(DoubleTapTarget.index(depths: [0, 0]) == 0)
        // The step is the last line.
        #expect(DoubleTapTarget.index(depths: [0, 1]) == 1)
        // A single task.
        #expect(DoubleTapTarget.index(depths: [0]) == 0)
    }

    @Test func anEmptyPageHasNoTarget() {
        #expect(DoubleTapTarget.index(depths: []) == nil)
    }
}
