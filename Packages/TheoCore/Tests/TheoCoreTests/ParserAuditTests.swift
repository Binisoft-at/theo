import Foundation
import Testing
@testable import TheoCore

// All dates as in `CaptureFixture`: Wednesday 11 November 2026 in Vienna, 08:00.

@Suite("Dates with month names")
struct MonthNameDateTests {
    @Test(arguments: [
        CaptureDateCase(text: "Zahnarzt am 15. Dezember um 10 Uhr", title: "Zahnarzt", due: "2026-12-15 10:00"),
        CaptureDateCase(text: "Zahnarzt 15 Dezember 10:30", title: "Zahnarzt", due: "2026-12-15 10:30"),
        CaptureDateCase(text: "Konzert am 15. Dez. um 20 Uhr", title: "Konzert", due: "2026-12-15 20:00"),
        CaptureDateCase(text: "Termin 15.Dez um 9", title: "Termin", due: "2026-12-15 09:00"),
        CaptureDateCase(text: "Steuer bis 15. Jänner", title: "Steuer", due: "2027-01-15"),
        CaptureDateCase(text: "Abgabe 2. Feber 10:30", title: "Abgabe", due: "2027-02-02 10:30"),
        CaptureDateCase(text: "Party am 3. März", title: "Party", due: "2027-03-03"),
        CaptureDateCase(text: "Party am 3. Mrz", title: "Party", due: "2027-03-03"),
        CaptureDateCase(text: "Feier 1. Mai", title: "Feier", due: "2027-05-01"),
        CaptureDateCase(text: "Messe 20. Okt. 2027", title: "Messe", due: "2027-10-20"),
        CaptureDateCase(text: "Dentist Dec 15 at 3pm", title: "Dentist", due: "2026-12-15 15:00"),
        CaptureDateCase(text: "Dentist December 15th 3 pm", title: "Dentist", due: "2026-12-15 15:00"),
        CaptureDateCase(text: "Review 15 Dec 2027", title: "Review", due: "2027-12-15"),
        CaptureDateCase(text: "Report due Oct 30, 2027", title: "Report", due: "2027-10-30"),
        CaptureDateCase(text: "Launch on Jan 20", title: "Launch", due: "2027-01-20"),
        CaptureDateCase(text: "Pay the rent the 1st of December", title: "Pay the rent", due: "2026-12-01"),
        // "Jan" is a name too, "march" a verb; a month alone is no day.
        CaptureDateCase(text: "Gib Jan 3 Bücher zurück", title: "Gib Jan 3 Bücher zurück", due: nil),
        CaptureDateCase(text: "We march 5 miles", title: "We march 5 miles", due: nil),
        CaptureDateCase(text: "Urlaub im Dezember planen", title: "Urlaub im Dezember planen", due: nil),
    ])
    func readsMonthNames(_ testCase: CaptureDateCase) {
        let entry = CaptureFixture.parse(testCase.text)
        #expect(entry.title == testCase.title)
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == testCase.due)
    }

    @Test func theDateLeavesTheTitleWithItsTime() throws {
        let text = "Zahnarzt am 15. Dezember um 10 Uhr"
        let match = try #require(RelativeDate.find(in: text, today: CaptureFixture.today, calendar: CaptureFixture.calendar))
        #expect(String(text[match.range]) == "am 15. Dezember um 10 Uhr")
        #expect(match.hasDay)
        #expect(match.hasTime)
    }
}

@Suite("Bare hours and parts of the day")
struct BareHourTests {
    @Test(arguments: [
        CaptureDateCase(text: "Anruf um 3", title: "Anruf", due: "2026-11-11 15:00"),
        CaptureDateCase(text: "Call Anna at 3", title: "Call Anna", due: "2026-11-11 15:00"),
        CaptureDateCase(text: "Anruf um 3 Uhr", title: "Anruf", due: "2026-11-12 03:00"),
        CaptureDateCase(text: "Arzt um 9", title: "Arzt", due: "2026-11-11 09:00"),
        CaptureDateCase(text: "Abendessen heute um 7", title: "Abendessen", due: "2026-11-11 19:00"),
        CaptureDateCase(text: "Joggen morgen früh um 7", title: "Joggen", due: "2026-11-12 07:00"),
        CaptureDateCase(text: "Joggen um 6 früh", title: "Joggen", due: "2026-11-12 06:00"),
        CaptureDateCase(text: "Joggen in der Früh um 6", title: "Joggen", due: "2026-11-12 06:00"),
        CaptureDateCase(text: "Gym morgens um 7", title: "Gym", due: "2026-11-12 07:00"),
        CaptureDateCase(text: "Joggen um 7 am Morgen", title: "Joggen", due: "2026-11-12 07:00"),
        CaptureDateCase(text: "Run at 6 in the morning", title: "Run", due: "2026-11-12 06:00"),
        CaptureDateCase(text: "Treffen um halb 3", title: "Treffen", due: "2026-11-11 14:30"),
        CaptureDateCase(text: "Kaffee halb 10", title: "Kaffee", due: "2026-11-11 09:30"),
        CaptureDateCase(text: "Bus viertel nach 3", title: "Bus", due: "2026-11-11 15:15"),
        CaptureDateCase(text: "Zug um viertel vor 4", title: "Zug", due: "2026-11-11 15:45"),
        CaptureDateCase(text: "Tee dreiviertel 5", title: "Tee", due: "2026-11-11 16:45"),
        CaptureDateCase(text: "Call at quarter past 3", title: "Call", due: "2026-11-11 15:15"),
        CaptureDateCase(text: "Call mom tonight at 8", title: "Call mom", due: "2026-11-11 20:00"),
        CaptureDateCase(text: "Call mom tonight", title: "Call mom", due: "2026-11-11 19:00"),
        CaptureDateCase(text: "Movie this evening at 7", title: "Movie", due: "2026-11-11 19:00"),
        CaptureDateCase(text: "Essen morgen Abend", title: "Essen", due: "2026-11-12 19:00"),
        CaptureDateCase(text: "Lesen heute Nacht", title: "Lesen", due: "2026-11-11 22:00"),
        CaptureDateCase(text: "Film heute Nacht um 11", title: "Film", due: "2026-11-11 23:00"),
        CaptureDateCase(text: "Backup heute Nacht um 2", title: "Backup", due: "2026-11-12 02:00"),
        CaptureDateCase(text: "Treffen um 3 am Montag", title: "Treffen", due: "2026-11-16 15:00"),
        CaptureDateCase(text: "Call at 9 am Monday", title: "Call", due: "2026-11-16 09:00"),
    ])
    func readsTheNextSensibleTime(_ testCase: CaptureDateCase) {
        let entry = CaptureFixture.parse(testCase.text)
        #expect(entry.title == testCase.title)
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == testCase.due)
    }

    /// At 01:30 (still Tuesday's logical day) "um 3" is in an hour and a half, not 15:00.
    @Test func afterMidnightABareHourIsTheComingOne() {
        let logicalDay = CaptureFixture.date(2026, 11, 10, 4)
        let lateNight = CaptureFixture.date(2026, 11, 11, 1, 30)
        let entry = CaptureFixture.parse("Server prüfen um 3", now: logicalDay, clock: lateNight)
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-11 03:00")
    }

    /// "heute Abend" typed at 21:10: the next full hour, not 19:00 already gone.
    @Test func anEveningAlreadyUnderwayTakesTheNextFullHour() {
        let entry = CaptureFixture.parse("Mama anrufen heute Abend", clock: CaptureFixture.date(2026, 11, 11, 21, 10))
        #expect(entry.title == "Mama anrufen")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-11 22:00")
    }

    /// At 01:30 (still Tuesday's logical day) the evening is over, so "heute Abend" is the
    /// coming one; the night is still on, so "heute Nacht" is the next full hour. Never overdue.
    @Test func tonightAfterMidnightIsNeverAlreadyOver() {
        let logicalDay = CaptureFixture.date(2026, 11, 10, 4)
        let lateNight = CaptureFixture.date(2026, 11, 11, 1, 30)
        let evening = CaptureFixture.parse("Mama anrufen heute Abend", now: logicalDay, clock: lateNight)
        #expect(evening.title == "Mama anrufen")
        #expect(CaptureFixture.stamp(evening.due, hasTime: evening.dueHasTime) == "2026-11-11 19:00")
        let night = CaptureFixture.parse("Backup heute Nacht", now: logicalDay, clock: lateNight)
        #expect(night.title == "Backup")
        #expect(CaptureFixture.stamp(night.due, hasTime: night.dueHasTime) == "2026-11-11 02:00")
    }

    /// The same with a time: at 01:30 "heute Abend um 8" and "tonight at 8" are the coming
    /// evening, not the one just over; "heute Nacht um 3" is still ahead and stays.
    @Test func tonightWithATimeAfterMidnightIsTheComingEvening() {
        let logicalDay = CaptureFixture.date(2026, 11, 10, 4)
        let lateNight = CaptureFixture.date(2026, 11, 11, 1, 30)
        let german = CaptureFixture.parse("Mama anrufen heute Abend um 8", now: logicalDay, clock: lateNight)
        #expect(german.title == "Mama anrufen")
        #expect(CaptureFixture.stamp(german.due, hasTime: german.dueHasTime) == "2026-11-11 20:00")
        let english = CaptureFixture.parse("Call the garage tonight at 8", now: logicalDay, clock: lateNight)
        #expect(english.title == "Call the garage")
        #expect(CaptureFixture.stamp(english.due, hasTime: english.dueHasTime) == "2026-11-11 20:00")
        let night = CaptureFixture.parse("Backup heute Nacht um 3", now: logicalDay, clock: lateNight)
        #expect(CaptureFixture.stamp(night.due, hasTime: night.dueHasTime) == "2026-11-11 03:00")
    }

    /// The repeat takes "every morning", the time still belongs to the morning.
    @Test func everyMorningAtSixIsSixInTheMorning() {
        let entry = CaptureFixture.parse("Run every morning at 6")
        #expect(entry.recurrence == .daily)
        #expect(entry.title == "Run")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-12 06:00")
    }
}

@Suite("A day with its deadline time")
struct DayDeadlineTimeTests {
    @Test(arguments: [
        CaptureDateCase(text: "Bericht morgen bis 17 Uhr", title: "Bericht", due: "2026-11-12 17:00"),
        CaptureDateCase(text: "Bericht bis morgen 17 Uhr", title: "Bericht", due: "2026-11-12 17:00"),
        CaptureDateCase(text: "Report tomorrow by 5pm", title: "Report", due: "2026-11-12 17:00"),
        CaptureDateCase(text: "Report tomorrow by 5", title: "Report", due: "2026-11-12 17:00"),
        CaptureDateCase(text: "Abgabe Freitag spätestens 12 Uhr", title: "Abgabe", due: "2026-11-13 12:00"),
        CaptureDateCase(text: "Send it Friday before noon", title: "Send it", due: "2026-11-13 12:00"),
        CaptureDateCase(text: "Pizza Freitag zu Mittag", title: "Pizza", due: "2026-11-13 12:00"),
        CaptureDateCase(text: "Pizza Freitag Mittag", title: "Pizza", due: "2026-11-13 12:00"),
        CaptureDateCase(text: "Lunch with Sam Friday at noon", title: "Lunch with Sam", due: "2026-11-13 12:00"),
        CaptureDateCase(text: "Essen bestellen heute Mittag", title: "Essen bestellen", due: "2026-11-11 12:00"),
        CaptureDateCase(text: "Bericht bis Mittag", title: "Bericht", due: "2026-11-11 12:00"),
        CaptureDateCase(text: "Lunch at noon", title: "Lunch", due: "2026-11-11 12:00"),
        CaptureDateCase(text: "Steuer bis Mitternacht", title: "Steuer", due: "2026-11-11 23:59"),
        CaptureDateCase(text: "Deploy Friday at midnight", title: "Deploy", due: "2026-11-13 23:59"),
    ])
    func readsTheTimeAfterTheDay(_ testCase: CaptureDateCase) {
        let entry = CaptureFixture.parse(testCase.text)
        #expect(entry.title == testCase.title)
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == testCase.due)
    }

    /// Having lunch, an amount after "um", "Mittag" alone: Theo's own reading takes none of them.
    @Test(arguments: ["Mit Anna zu Mittag essen", "Mittag kochen", "Midnight snack", "Termin um 3 Tage verschieben", "Kosten um 5 Prozent senken"])
    func notATime(text: String) {
        #expect(RelativeDate.find(in: text, today: CaptureFixture.today, now: CaptureFixture.clock, calendar: CaptureFixture.calendar) == nil)
    }

    @Test func theChipShowsDayAndTime() {
        #expect(CaptureFixture.parse("Bericht morgen bis 17 Uhr").dueText == "morgen bis 17 Uhr")
    }
}

@Suite("Only the date's own connectors leave the title")
struct DateConnectorTests {
    @Test(arguments: [
        CaptureDateCase(text: "Log in tomorrow", title: "Log in", due: "2026-11-12"),
        CaptureDateCase(text: "Check in Friday", title: "Check in", due: "2026-11-13"),
        CaptureDateCase(text: "Sign in at 9", title: "Sign in", due: "2026-11-11 09:00"),
        CaptureDateCase(text: "Log on by Friday", title: "Log on", due: "2026-11-13"),
        CaptureDateCase(text: "Move from Friday", title: "Move from", due: "2026-11-13"),
        CaptureDateCase(text: "Meeting from 3pm", title: "Meeting", due: "2026-11-11 15:00"),
        CaptureDateCase(text: "Report due by tomorrow", title: "Report", due: "2026-11-12"),
        CaptureDateCase(text: "Pay the invoice until Monday", title: "Pay the invoice", due: "2026-11-16"),
        CaptureDateCase(text: "Antrag bis spätestens am Freitag", title: "Antrag", due: "2026-11-13"),
        CaptureDateCase(text: "Einkaufen am Montag", title: "Einkaufen", due: "2026-11-16"),
    ])
    func keepsWordsThatAreTheTitle(_ testCase: CaptureDateCase) {
        let entry = CaptureFixture.parse(testCase.text)
        #expect(entry.title == testCase.title)
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == testCase.due)
    }
}

@Suite("Group ranking: suggestions and filing agree")
struct GroupRankingParityTests {
    typealias Fixture = CompletionGroupsFixture

    /// "Garage" is suggested first (shorter), so "@gar" files there too, not into "Gardening".
    @Test func prefixFilesWhereTheFirstSuggestionSays() {
        let gardening = UUID()
        let garage = UUID()
        let groups = [
            QuickParser.GroupRef(id: gardening, name: "Gardening"),
            QuickParser.GroupRef(id: garage, name: "Garage"),
        ]
        #expect(TokenCompletion.groups(matching: "gar", in: groups).first?.id == garage)
        let entry = QuickParser.parse("Fix the door @gar", groups: groups)
        #expect(entry.groupID == garage)
        #expect(entry.groupName == "Garage")
        #expect(entry.title == "Fix the door")
    }

    @Test(arguments: ["a", "ad", "admin", "o", "wo", "work", "work/ad", "wo/adm", "home/admin", "cl", "the", "la", "bu", "zzz"])
    func firstSuggestionIsWhereItFiles(query: String) {
        let suggested = TokenCompletion.groups(matching: query, in: Fixture.groups, limit: 20).first?.id
        #expect(QuickParser.matchGroup(query, in: Fixture.groups)?.id == suggested)
    }

    /// Of two groups with the same name the less deep one wins, even when its path is longer.
    @Test func equalNamesLessDeepFirst() {
        let top = UUID()
        let shallow = UUID()
        let a = UUID()
        let b = UUID()
        let deep = UUID()
        let groups = [
            QuickParser.GroupRef(id: a, name: "A"),
            QuickParser.GroupRef(id: b, name: "B", parentID: a),
            QuickParser.GroupRef(id: deep, name: "Admin", parentID: b),
            QuickParser.GroupRef(id: top, name: "Long Parent Name"),
            QuickParser.GroupRef(id: shallow, name: "Admin", parentID: top),
        ]
        #expect(QuickParser.matchGroup("admin", in: groups)?.id == shallow)
        #expect(TokenCompletion.groups(matching: "admin", in: groups).first?.id == shallow)
    }
}

@Suite("Indentation: pasting and importing nest alike")
struct IndentationLevelTests {
    /// Markdown, mail and chatbots indent 4 spaces per level.
    static let fourSpaces = "- Plan trip\n    - Book flights\n        - Compare prices\n    - Find hotel\n- Pack"

    @Test func fourSpacesPerLevel() {
        let pasted = Composer.lines(Self.fourSpaces)
        #expect(pasted.map(\.title) == ["Plan trip", "Book flights", "Compare prices", "Find hotel", "Pack"])
        #expect(pasted.map(\.level) == [0, 1, 2, 1, 0])
        let imported = NotesImport.parse(Self.fourSpaces, plainLinesAreHeadings: false)
        #expect(imported.map(\.indent) == [0, 1, 2, 1, 0])
    }

    /// Stepping back out to 4 spaces is a sibling of the line at 4, not of the one at 8.
    @Test func steppingBackOutFindsItsParent() {
        let text = "- Taxes\n    - Receipts\n        - Scan them\n    - Form"
        #expect(Composer.lines(text).map(\.level) == [0, 1, 2, 1])
        #expect(NotesImport.parse(text, plainLinesAreHeadings: false).map(\.indent) == [0, 1, 2, 1])
    }

    /// Back to a width between two levels: the level of the nearest line above that is
    /// indented no further.
    @Test func unevenStepsBackOut() {
        let text = "A\n    B\n        C\n      D\n    E"
        #expect(Composer.lines(text).map(\.level) == [0, 1, 2, 1, 1])
    }

    @Test func aTabIsFourColumns() {
        #expect(Indentation.measure("\tx").width == 4)
        #expect(Indentation.measure("  \tx").width == 4)
        #expect(Indentation.measure("\t  x").width == 6)
        #expect(Indentation.measure("    x").body == "x")
        let mixed = "Plan\n\tBook\n    Find\n\t\tCompare"
        #expect(Composer.lines(mixed).map(\.level) == [0, 1, 1, 2])
    }

    /// A single stray space (as pasted from a web page) nests nothing.
    @Test func aStraySpaceIsNoLevel() {
        #expect(Composer.lines("Milk\n Eggs\n   Butter").map(\.level) == [0, 0, 1])
    }

    /// The form isn't under the ticked line, so importing without finished tasks keeps it.
    @Test func aTickedLineKeepsOnlyItsOwnSubtasks() {
        let text = "- [ ] Taxes\n    - [x] Collect receipts\n        - [ ] Scan them\n    - [ ] Fill in the form"
        let pasted = Composer.lines(text)
        #expect(pasted.map(\.level) == [0, 1, 2, 1])
        #expect(pasted.map(\.done) == [false, true, false, false])
        let imported = NotesImport.parse(text, plainLinesAreHeadings: false)
        #expect(imported.map(\.indent) == [0, 1, 2, 1])
        #expect(imported.map(\.done) == [false, true, false, false])
    }

    /// A heading starts afresh, and a note under a task isn't the line above the next task.
    @Test func headingsResetAndNotesDontCount() {
        let text = "# Home\n    - [ ] Water plants\n- [ ] Groceries\n      > oat milk\n  - [ ] Bread"
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        #expect(lines.map(\.title) == ["Home", "Water plants", "Groceries", "oat milk", "Bread"])
        #expect(lines.map(\.indent) == [0, 0, 0, 1, 1])
        #expect(lines.map(\.isNote) == [false, false, false, true, false])
    }
}

@Suite("Reminders typed with the task")
struct TypedReminderTests {
    @Test func germanWithAnAmount() {
        let entry = CaptureFixture.parse("Zahnarzt morgen 10 Uhr, erinnere mich 30 min vorher")
        #expect(entry.title == "Zahnarzt")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-12 10:00")
        #expect(entry.reminderOffsets == [30])
        #expect(entry.reminderText == "erinnere mich 30 min vorher")
        #expect(entry.hasExtras)
    }

    @Test func englishRemindMeTo() {
        let entry = CaptureFixture.parse("Remind me to call mom tomorrow at 5pm")
        #expect(entry.title == "call mom")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-12 17:00")
        #expect(entry.reminderOffsets == [0])
        #expect(entry.reminderText == "Remind me")
    }

    @Test func englishAnHourBefore() {
        let entry = CaptureFixture.parse("Call the bank Friday 3pm, remind me 1 hour before")
        #expect(entry.title == "Call the bank")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-13 15:00")
        #expect(entry.reminderOffsets == [60])
        #expect(entry.reminderText == "remind me 1 hour before")
    }

    /// The examples the tour gives.
    @Test func theToursExamples() {
        let german = CaptureFixture.parse("Zahnarzt morgen 10 Uhr erinnere mich 1 Stunde vorher")
        #expect(german.title == "Zahnarzt")
        #expect(CaptureFixture.stamp(german.due, hasTime: german.dueHasTime) == "2026-11-12 10:00")
        #expect(german.reminderOffsets == [60])
        let english = CaptureFixture.parse("Call the bank Friday 3pm remind me")
        #expect(english.title == "Call the bank")
        #expect(english.reminderOffsets == [0])
    }

    /// Without a time the deadline stays a day; the app picks the time.
    @Test func nounWithAColonAndADay() {
        let entry = CaptureFixture.parse("Erinnerung: Steuer abgeben bis Freitag")
        #expect(entry.title == "Steuer abgeben")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-13")
        #expect(!entry.dueHasTime)
        #expect(entry.reminderOffsets == [0])
        #expect(entry.reminderText == "Erinnerung")
    }

    @Test func monthNameMorningAndADayBefore() {
        let entry = CaptureFixture.parse("Flug am 15. Dezember um 6 Uhr früh, Erinnerung 1 Tag vorher")
        #expect(entry.title == "Flug")
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-12-15 06:00")
        #expect(entry.reminderOffsets == [1440])
    }

    @Test func severalAmounts() {
        let entry = CaptureFixture.parse("Präsentation morgen 9 Uhr erinnere mich 1 Tag und eine halbe Stunde vorher")
        #expect(entry.title == "Präsentation")
        #expect(entry.reminderOffsets == [1440, 30])
        let short = CaptureFixture.parse("Präsentation morgen 9 Uhr, Erinnerung 2h vorher")
        #expect(short.reminderOffsets == [120])
        #expect(short.title == "Präsentation")
    }

    @Test func amountFirstAndTheDayBefore() {
        let early = CaptureFixture.parse("Abgabe Freitag 1 Tag vorher erinnern")
        #expect(early.title == "Abgabe")
        #expect(early.reminderOffsets == [1440])
        let vortag = CaptureFixture.parse("Abgabe Freitag, Erinnerung am Vortag")
        #expect(vortag.title == "Abgabe")
        #expect(vortag.reminderOffsets == [1440])
        let english = CaptureFixture.parse("Submit the form Friday, reminder the day before")
        #expect(english.title == "Submit the form")
        #expect(english.reminderOffsets == [1440])
    }

    @Test func withAReminder() {
        let entry = CaptureFixture.parse("Rechnung zahlen bis Freitag mit Erinnerung")
        #expect(entry.title == "Rechnung zahlen")
        #expect(entry.reminderOffsets == [0])
        #expect(entry.reminderText == "mit Erinnerung")
        let english = CaptureFixture.parse("Water the plants tomorrow, set a reminder")
        #expect(english.title == "Water the plants")
        #expect(english.reminderOffsets == [0])
    }

    /// "Erinnerung" in a title, or a reminder for someone else, isn't one; neither is a reminder
    /// word without a date.
    @Test func nounsAndOthersStayText() {
        let plain = CaptureFixture.parse("Erinnerung an Oma schreiben")
        #expect(plain.reminderOffsets == nil)
        #expect(plain.title == "Erinnerung an Oma schreiben")
        #expect(plain.due == nil)
        let dated = CaptureFixture.parse("Erinnerung an Oma schreiben morgen")
        #expect(dated.reminderOffsets == nil)
        #expect(dated.title == "Erinnerung an Oma schreiben")
        #expect(CaptureFixture.stamp(dated.due, hasTime: dated.dueHasTime) == "2026-11-12")
        let someoneElse = CaptureFixture.parse("Remind Anna about the party tomorrow")
        #expect(someoneElse.reminderOffsets == nil)
        #expect(someoneElse.title == "Remind Anna about the party")
        let sending = CaptureFixture.parse("Send Anna a reminder tomorrow")
        #expect(sending.reminderOffsets == nil)
        #expect(sending.title == "Send Anna a reminder")
        let undated = CaptureFixture.parse("Remind me about the dentist")
        #expect(undated.reminderOffsets == nil)
        #expect(undated.title == "Remind me about the dentist")
    }

    @Test func reminderWordsAloneStayTheTitle() {
        let entry = CaptureFixture.parse("Erinnerung morgen 9 Uhr")
        #expect(entry.title == "Erinnerung")
        #expect(entry.reminderOffsets == [0])
        #expect(CaptureFixture.stamp(entry.due, hasTime: entry.dueHasTime) == "2026-11-12 09:00")
    }

    @Test func turnedOffKeepsTheWords() {
        let entry = CaptureFixture.parse("Zahnarzt morgen 10 Uhr erinnere mich", options: QuickParser.Options.all.subtracting(.reminders))
        #expect(entry.title == "Zahnarzt erinnere mich")
        #expect(entry.reminderOffsets == nil)
        #expect(entry.reminderText == nil)
    }

    @Test func offsetsInTheAppsWords() {
        #expect(Reminders.describe(offsets: [60, 1440]) == "1 day before, 1 h before")
        #expect(Reminders.describe(offsets: [0]) == "At time")
    }
}
