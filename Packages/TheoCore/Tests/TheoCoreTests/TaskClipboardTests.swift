import Foundation
import Testing
@testable import TheoCore

@Suite("Copy and paste")
struct TaskClipboardTests {
    @Test func copiedLinesKeepNestingMarksAndTags() {
        let text = TaskClipboard.text([
            .init(title: "Plan the trip", depth: 1, priority: .high, tags: ["travel"]),
            .init(title: "Book the train", depth: 2),
            .init(title: "Pack", depth: 2, isDone: true),
            .init(title: "Water the plants", depth: 1),
        ])
        #expect(text == "Plan the trip !!! #travel\n\tBook the train\n\t✓ Pack\nWater the plants")
    }

    @Test func pastingCopiedLinesBringsBackTheOpenOnes() {
        let text = TaskClipboard.text([
            .init(title: "Plan the trip"),
            .init(title: "Book the train", depth: 1),
            .init(title: "Pack", depth: 1, isDone: true),
            .init(title: "Water the plants"),
        ])
        let lines = Composer.lines(text)
        #expect(lines.map(\.title) == ["Plan the trip", "Book the train", "Pack", "Water the plants"])
        #expect(lines.map(\.level) == [0, 1, 1, 0])
        #expect(lines.map(\.done) == [false, false, true, false])
    }

    @Test func emptyTitlesLineBreaksAndRepeatedTagsAreTidied() {
        let text = TaskClipboard.text([
            .init(title: "  "),
            .init(title: "Call the bank\nabout the card", tags: ["#phone", "phone"]),
            .init(title: "Fix the bike #home", tags: ["home"]),
        ])
        #expect(text == "Call the bank about the card #phone\nFix the bike #home")
        #expect(TaskClipboard.text([]) == "")
    }
}
