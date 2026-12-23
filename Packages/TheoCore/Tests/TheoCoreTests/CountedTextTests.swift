import Foundation
import Testing
@testable import TheoCore

@Suite("Counts with their noun")
struct CountedTextTests {
    /// One is singular; none and more are plural ("Delete it with its 1 subtask?").
    @Test func singularOnlyForOne() {
        #expect(Counted.text(1, "subtask") == "1 subtask")
        #expect(Counted.text(2, "subtask") == "2 subtasks")
        #expect(Counted.text(0, "task") == "0 tasks")
        #expect(Counted.text(11, "round") == "11 rounds")
    }

    /// A plural of its own is used as given.
    @Test func ownPlural() {
        #expect(Counted.text(2, "day", "days") == "2 days")
        #expect(Counted.text(1, "entry", "entries") == "1 entry")
        #expect(Counted.text(3, "entry", "entries") == "3 entries")
    }
}
