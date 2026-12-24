import Foundation
import Testing
@testable import TheoCore

/// A daily note's title and a running note's day lines ("Mo 23.12.") are no tasks or groups.
@Suite("Date lines in a note")
struct DateLineImportTests {
    @Test(arguments: [false, true])
    func dayLinesAreNoTasks(plainLinesAreHeadings: Bool) {
        let text = "Mo 23.12.\n- [ ] Call the bank\nDi 24.12.\n- [ ] Buy a tree"
        let lines = NotesImport.parse(text, plainLinesAreHeadings: plainLinesAreHeadings)
        #expect(lines.map(\.title) == ["Call the bank", "Buy a tree"])
        #expect(lines.allSatisfy { !$0.isHeading })
    }

    /// Theo's own Share as Text: the date heading makes no group, its "##" sections are groups.
    @Test func aDateHeadingMakesNoGroup() {
        let text = "# Mittwoch, 23. Dezember\n\n## Quick Entry\n- [ ] Water the plants\n\n## Work\n- [ ] Send the invoice\n  - [ ] Attach the receipt"
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        let headings = lines.filter(\.isHeading)
        #expect(headings.map(\.title) == ["Quick Entry", "Work"])
        #expect(headings.map(\.level) == [1, 1])
        #expect(lines.filter { !$0.isHeading }.map(\.indent) == [0, 0, 1])
    }

    @Test func otherHeadingsKeepTheirLevels() {
        let lines = NotesImport.parse("# Work\n## Clients\n- [ ] Send invoice", plainLinesAreHeadings: false)
        #expect(lines.filter(\.isHeading).map(\.level) == [1, 2])
    }

    @Test(arguments: ["Wednesday, December 23", "Mi., 23. Dez.", "23.12.2026", "2026-12-23", "Mo 23.12.", "Mittwoch, 23. Dezember:"])
    func onlyADate(text: String) {
        #expect(NotesImport.isDateOnly(text))
    }

    @Test(arguments: ["3. Mai Zahnarzt", "2026 budget review", "Montag", "Call the bank", ""])
    func moreThanADate(text: String) {
        #expect(!NotesImport.isDateOnly(text))
    }

    @Test func aPastedDayLineIsNoTask() {
        #expect(Composer.lines("Mo 23.12.\n- Call the bank").map(\.title) == ["Call the bank"])
    }
}

/// A list from Notes pasted, dropped or typed into Quick Add reads as Import reads it.
@Suite("A Notes list pasted")
struct PastedNotesListTests {
    @Test func numbersAndEveryListMarkGo() {
        let text = "1.\tOrder seeds\n2)\tDig the soil\n•\tBuy gloves\n▪ Rake leaves\n+ Post office\n3. Mai Zahnarzt"
        let lines = Composer.lines(text)
        #expect(lines.map(\.title) == ["Order seeds", "Dig the soil", "Buy gloves", "Rake leaves", "Post office", "3. Mai Zahnarzt"])
        #expect(lines.allSatisfy { $0.level == 0 && !$0.done })
    }

    @Test func headingsTagLinesAndNotes() {
        let text = "# Garden\n#wichtig #zuhause\n- [ ] Water plants\n    > twice a week"
        #expect(Composer.lines(text).map(\.title) == ["Water plants // twice a week"])
        let entry = QuickParser.parse(Composer.lines(text).first?.title ?? "", groups: [])
        #expect(entry.title == "Water plants")
        #expect(entry.notes == "twice a week")
    }

    @Test func openStepsUnderATickedLineComeIn() {
        let dropped = Composer.openLines("- [x] Paint the fence\n    - [ ] Buy brushes\n- [ ] Water plants", limit: 50)
        #expect(dropped.lines.map(\.title) == ["Buy brushes", "Water plants"])
        #expect(dropped.lines.map(\.level) == [0, 0])
    }

    /// The same note pasted and imported gives the same tasks.
    @Test func aNotesListPastesAsItImports() {
        let text = "# Garden\n1.\tOrder seeds\n2)\tDig the soil\n•\tBuy gloves\n- [x] Paint the fence\n    - [ ] Buy brushes\n#wichtig #zuhause\n- [ ] Water plants\n    > twice a week"
        let pasted = Composer.openLines(Composer.lines(text)).map(\.title)
        #expect(pasted == ["Order seeds", "Dig the soil", "Buy gloves", "Buy brushes", "Water plants // twice a week"])
        let imported = NotesImport.kept(NotesImport.parse(text, plainLinesAreHeadings: false), skipDone: true)
            .filter { !$0.isHeading && !$0.isNote }
            .map(\.title)
        #expect(imported == ["Order seeds", "Dig the soil", "Buy gloves", "Buy brushes", "Water plants"])
    }
}

/// A line of a pasted or dropped list takes only a day that says it's the deadline.
@Suite("Days in a pasted list")
struct ListLineDateTests {
    static func read(_ text: String) -> ParsedEntry {
        QuickParser.parseListLine(text, groups: [], now: CaptureFixture.today, clock: CaptureFixture.clock,
                                  calendar: CaptureFixture.calendar)
    }

    @Test(arguments: ["Präsentation Montag besprechen", "Anna morgen anrufen"])
    func aBareDayStaysText(text: String) {
        let entry = Self.read(text)
        #expect(entry.due == nil)
        #expect(entry.title == text)
    }

    @Test func aMarkedDayIsTheDeadline() {
        let entry = Self.read("Bericht bis Freitag")
        #expect(entry.due == CaptureFixture.date(2026, 11, 13))
        #expect(entry.title == "Bericht")
    }

    @Test func aDayWithATimeIsTheDeadline() {
        let entry = Self.read("Zahnarzt morgen 9 Uhr")
        #expect(entry.due == CaptureFixture.date(2026, 11, 12, 9))
        #expect(entry.dueHasTime)
        #expect(entry.title == "Zahnarzt")
    }

    @Test func aPlanDayStillPlans() {
        let entry = Self.read("Steuer plan Montag")
        #expect(entry.due == nil)
        #expect(entry.plannedDay == CaptureFixture.date(2026, 11, 16))
        #expect(entry.title == "Steuer")
    }
}

/// Import reads deadlines that say they're one, as a line typed in a list does.
@Suite("What Import reads")
struct ImportOptionsTests {
    static func read(_ text: String) -> ParsedEntry {
        QuickParser.parse(text, groups: [], options: NotesImport.parseOptions, now: CaptureFixture.today,
                          clock: CaptureFixture.clock, calendar: CaptureFixture.calendar)
    }

    @Test func aWrittenDeadlineComesIn() {
        let entry = Self.read("Steuer abgeben bis 13.11. (1,5PH) !!")
        #expect(entry.title == "Steuer abgeben")
        #expect(entry.estimate == 1.5)
        #expect(entry.priority == .medium)
        #expect(entry.due == CaptureFixture.date(2026, 11, 13))
    }

    @Test func aBareDayStaysInTheTitle() {
        let entry = Self.read("Präsentation Montag besprechen")
        #expect(entry.due == nil)
        #expect(entry.title == "Präsentation Montag besprechen")
    }

    // A note carried over from day to day: a deadline that has passed stays overdue.
    static func imported(_ text: String) -> ParsedEntry {
        NotesImport.read(text, now: CaptureFixture.today, clock: CaptureFixture.clock, calendar: CaptureFixture.calendar)
    }

    @Test func aPassedDeadlineStaysOverdue() {
        let entry = Self.imported("Steuer abgeben bis 5.11.")
        #expect(entry.title == "Steuer abgeben")
        #expect(entry.due == CaptureFixture.date(2026, 11, 5))
    }

    @Test func aPassedDeadlineWithAMonthNameStaysOverdue() {
        let entry = Self.imported("Geschenke kaufen bis 3. November")
        #expect(entry.title == "Geschenke kaufen")
        #expect(entry.due == CaptureFixture.date(2026, 11, 3))
    }

    @Test func aDeadlineEarlyNextYearStaysNextYear() {
        let entry = Self.imported("Urlaub buchen bis 5.1.")
        #expect(entry.due == CaptureFixture.date(2027, 1, 5))
    }

    @Test func aDeadlineLaterThisYearStays() {
        let entry = Self.imported("Steuer abgeben bis 13.11.")
        #expect(entry.due == CaptureFixture.date(2026, 11, 13))
    }

    @Test func aWrittenYearStays() {
        let entry = Self.imported("Steuer abgeben bis 5.11.2027")
        #expect(entry.due == CaptureFixture.date(2027, 11, 5))
    }

    // Over New Year (3 January 2027): last December's deadline is overdue, not next December's.
    @Test func lastDecembersDeadlineStaysOverdue() {
        let entry = NotesImport.read("Steuer abgeben bis 20.12.", now: CaptureFixture.date(2027, 1, 3, 4),
                                     clock: CaptureFixture.date(2027, 1, 3, 8), calendar: CaptureFixture.calendar)
        #expect(entry.title == "Steuer abgeben")
        #expect(entry.due == CaptureFixture.date(2026, 12, 20))
    }

    @Test func aDeadlineThisSpringStaysAfterNewYear() {
        let entry = NotesImport.read("Urlaub buchen bis 20.5.", now: CaptureFixture.date(2027, 1, 3, 4),
                                     clock: CaptureFixture.date(2027, 1, 3, 8), calendar: CaptureFixture.calendar)
        #expect(entry.due == CaptureFixture.date(2027, 5, 20))
    }

    // Last July is nearer than next, but half a year back: the deadline is still ahead.
    @Test func aDeadlineThisSummerStaysAfterNewYear() {
        let entry = NotesImport.read("Steuer abgeben bis 31.7.", now: CaptureFixture.date(2027, 1, 3, 4),
                                     clock: CaptureFixture.date(2027, 1, 3, 8), calendar: CaptureFixture.calendar)
        #expect(entry.due == CaptureFixture.date(2027, 7, 31))
    }

    @Test(arguments: ["bis 20.12.", "bis 20.12", "bis 20. Dezember", "bis 15.Dez", "by 15th of December", "by Dec 20"])
    func dayWithoutAYear(_ text: String) {
        #expect(NotesImport.namesDayWithoutYear(text))
    }

    @Test(arguments: ["bis 20.12.2026", "bis 20.12.26", "📅 2026-12-20", "bis Dec 20, 2027", "bis Freitag"])
    func dayWithAYearOrNone(_ text: String) {
        #expect(!NotesImport.namesDayWithoutYear(text))
    }
}
