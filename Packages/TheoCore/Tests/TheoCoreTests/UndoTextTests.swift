import Foundation
import Testing
@testable import TheoCore

@Suite("The watch's Undo row")
struct UndoTextTests {
    /// An ongoing task is logged, a task with open subtasks says how many it closed (one in
    /// the singular), any other just "Done".
    @Test func checkOffUndoHeading() {
        #expect(UndoText.checkedOff(openSteps: 0, ongoing: true) == "Logged · Undo")
        #expect(UndoText.checkedOff(openSteps: 1, ongoing: false) == "Done with 1 subtask · Undo")
        #expect(UndoText.checkedOff(openSteps: 3, ongoing: false) == "Done with 3 subtasks · Undo")
        #expect(UndoText.checkedOff(openSteps: 0, ongoing: false) == "Done · Undo")
    }

    /// Today and tomorrow in the iPhone's words, several tasks counted, off the plan and any
    /// other day said plainly.
    @Test func planUndoHeading() {
        #expect(UndoText.planned(count: 1, dayDelta: 0) == "Planned for today · Undo")
        #expect(UndoText.planned(count: 1, dayDelta: 1) == "Planned for tomorrow · Undo")
        #expect(UndoText.planned(count: 4, dayDelta: 0) == "4 planned for today · Undo")
        #expect(UndoText.planned(count: 1, dayDelta: 5) == "Planned · Undo")
        #expect(UndoText.planned(count: 1, dayDelta: nil) == "Taken off the plan · Undo")
    }
}
