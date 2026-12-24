import Foundation
import Testing
@testable import TheoCore

@Suite("Text dropped on the sidebar")
struct DroppedTextTests {
    @Test func eachLineIsATaskWithoutItsListMark() {
        let dropped = Composer.openLines("- Water the plants\n• Call the bakery\nSend the invoice", limit: 50)
        #expect(dropped.lines.map(\.title) == ["Water the plants", "Call the bakery", "Send the invoice"])
        #expect(dropped.lines.map(\.level) == [0, 0, 0])
        #expect(!dropped.cut)
    }

    /// As Import reads a note: a ticked line stays out, the open lines under it come in a level higher.
    @Test func tickedLinesStayOutTheirOpenStepsComeIn() {
        let text = "- Plan a hike\n    - Check the weather\n- [x] Buy flowers\n    - Pick a vase\n- Pack snacks"
        let dropped = Composer.openLines(text, limit: 50)
        #expect(dropped.lines.map(\.title) == ["Plan a hike", "Check the weather", "Pick a vase", "Pack snacks"])
        #expect(dropped.lines.map(\.level) == [0, 1, 0, 0])
    }

    @Test func emptyLinesAndBlankTextGiveNothing() {
        #expect(Composer.openLines("\n   \n", limit: 50).lines.isEmpty)
        #expect(Composer.openLines("One\n\n\nTwo", limit: 50).lines.map(\.title) == ["One", "Two"])
    }

    @Test func aLongTextIsCutAtTheLimit() {
        let text = (1...8).map { "Line \($0)" }.joined(separator: "\n")
        let dropped = Composer.openLines(text, limit: 5)
        #expect(dropped.lines.count == 5)
        #expect(dropped.lines.last?.title == "Line 5")
        #expect(dropped.cut)
        #expect(!Composer.openLines(text, limit: 8).cut)
    }
}
