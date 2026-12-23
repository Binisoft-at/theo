import Foundation
import Testing
@testable import TheoCore

@Suite("Power Hours as VoiceOver says them")
struct PowerHoursSpokenTests {
    /// Only the units themselves are read as words: a title or group such as "PHP" stays.
    @Test func onlyWholeWords() {
        #expect(PowerHours.spoken("PHP setup · 2 PH") == "PHP setup, 2 Power Hours")
        #expect(PowerHours.spoken("PHYSIK 0,5 PH") == "PHYSIK 0,5 Power Hours")
        #expect(PowerHours.spoken("WITLESS 0,5 WITL") == "WITLESS 0,5 Power Hours during tutoring")
    }

    /// One Power Hour is said in the singular, 11 or 0,1 are not.
    @Test func oneIsSingular() {
        #expect(PowerHours.spoken("~1 PH") == "about 1 Power Hour")
        #expect(PowerHours.spoken("1 PH left") == "1 Power Hour left")
        #expect(PowerHours.spoken("11 PH") == "11 Power Hours")
        #expect(PowerHours.spoken("0,1 PH") == "0,1 Power Hours")
        #expect(PowerHours.spoken("2.1 PH") == "2.1 Power Hours")
        #expect(PowerHours.spoken("1 WITL") == "1 Power Hour during tutoring")
        #expect(PowerHours.spoken("0,5 focus · 1 WITL") == "0,5 focus, 1 Power Hour during tutoring")
    }

    /// A page's figures, as VoiceOver reads them on a group page, All Tasks and History.
    @Test func pageFiguresReadInWords() {
        #expect(PowerHours.spoken("done today · 0,75 PH") == "done today, 0,75 Power Hours")
    }

    /// Siri's answers say the unit in words, one in the singular, in the region's numbers.
    @Test func siriSaysPowerHoursInWords() {
        #expect(PowerHours.spokenAmount(1, locale: Locale(identifier: "en_US")) == "1 Power Hour")
        #expect(PowerHours.spokenAmount(0.999, locale: Locale(identifier: "en_US")) == "1 Power Hour")
        #expect(PowerHours.spokenAmount(0.75, locale: Locale(identifier: "de_DE")) == "0,75 Power Hours")
        #expect(PowerHours.spokenAmount(2, locale: Locale(identifier: "en_US")) == "2 Power Hours")
        #expect(PowerHours.spokenAmount(1.5, locale: Locale(identifier: "de_DE")) == "1,5 Power Hours")
    }
}
