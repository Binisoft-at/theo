import Foundation
import Testing
@testable import TheoCore

@Suite("The focus timer's time left, as VoiceOver says it")
struct FocusSpokenTimeTests {
    /// Minutes and seconds as a duration, never the "48:05" of a clock.
    @Test func minutesAndSeconds() {
        #expect(FocusSpoken.timeLeft(2885) == "48 minutes, 5 seconds left")
        #expect(FocusSpoken.timeLeft(61) == "1 minute, 1 second left")
    }

    /// A whole minute leaves the seconds out; under a minute only the seconds are said.
    @Test func wholeMinutesAndTheLastMinute() {
        #expect(FocusSpoken.timeLeft(60) == "1 minute left")
        #expect(FocusSpoken.timeLeft(3000) == "50 minutes left")
        #expect(FocusSpoken.timeLeft(59) == "59 seconds left")
        #expect(FocusSpoken.timeLeft(1) == "1 second left")
    }

    /// Run out (or a clock that went past the end): nothing left.
    @Test func nothingLeft() {
        #expect(FocusSpoken.timeLeft(0) == "0 seconds left")
        #expect(FocusSpoken.timeLeft(-3) == "0 seconds left")
    }
}
