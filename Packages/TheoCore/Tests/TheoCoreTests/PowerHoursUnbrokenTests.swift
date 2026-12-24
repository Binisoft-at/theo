import Foundation
import Testing
@testable import TheoCore

@Suite("Power Hours that stay beside their number")
struct PowerHoursUnbrokenTests {
    private let english = Locale(identifier: "en_US")
    private let german = Locale(identifier: "de_DE")

    /// The number and its unit are joined by a no-break space, so a line can't break between
    /// them; the plain `format` keeps its ordinary space (Copy text uses it).
    @Test func joinsWithNoBreakSpace() {
        #expect(PowerHours.formatUnbroken(0.25, locale: german) == "0,25\u{00A0}PH")
        #expect(PowerHours.formatUnbroken(5, locale: english) == "5\u{00A0}PH")
        #expect(PowerHours.formatUnbroken(0.5, witl: true, locale: german) == "0,5\u{00A0}WITL")
        #expect(PowerHours.format(0.25, locale: german) == "0,25 PH")
    }

    /// VoiceOver reads the joined figures as it reads the plain ones, one in the singular.
    @Test func readsTheSameAsPlain() {
        #expect(PowerHours.spoken(PowerHours.formatUnbroken(1, locale: english)) == "1 Power Hour")
        #expect(PowerHours.spoken(PowerHours.formatUnbroken(1, witl: true, locale: english)) == "1 Power Hour during tutoring")
        #expect(PowerHours.spoken("10 planned · " + PowerHours.formatUnbroken(5, locale: english)) == "10 planned, 5\u{00A0}Power Hours")
        #expect(PowerHours.spoken(PowerHours.formatUnbroken(11, locale: english)) == "11\u{00A0}Power Hours")
        #expect(PowerHours.spoken("0,5 PH") == "0,5 Power Hours")
        #expect(PowerHours.spoken("1 PH left") == "1 Power Hour left")
    }
}
