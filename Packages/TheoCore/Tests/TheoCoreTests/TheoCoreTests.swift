import Foundation
import Testing
@testable import TheoCore

// MARK: - Quick entry parsing

@Suite("QuickParser")
struct QuickParserTests {
    let groups = [
        QuickParser.GroupRef(id: UUID(), name: "Home"),
        QuickParser.GroupRef(id: UUID(), name: "Theo Launch"),
    ]

    @Test func plainTextStaysUntouched() {
        let entry = QuickParser.parse("Look into standing desk", groups: groups)
        #expect(entry.title == "Look into standing desk")
        #expect(!entry.hasExtras)
    }

    @Test(arguments: [("!", Priority.low), ("!!", .medium), ("!!!", .high), ("p1", .high), ("P2", .medium)])
    func priorityMarks(mark: String, expected: Priority) {
        let entry = QuickParser.parse("Pay rent \(mark)", groups: groups)
        #expect(entry.priority == expected)
        #expect(entry.title == "Pay rent")
    }

    @Test func tagsAreCleanedAndDeduplicated() {
        let entry = QuickParser.parse("Buy gift #Family #family #gifts", groups: groups)
        #expect(entry.tags == ["family", "gifts"])
        #expect(entry.title == "Buy gift")
    }

    @Test func numericHashtagIsNotATag() {
        let entry = QuickParser.parse("Fix issue #42", groups: groups)
        #expect(entry.tags.isEmpty)
        #expect(entry.title == "Fix issue #42")
    }

    @Test func groupMatchesByPrefixIgnoringSpaces() {
        let entry = QuickParser.parse("Record demo @theolaun", groups: groups)
        #expect(entry.groupID == groups[1].id)
        #expect(entry.groupName == "Theo Launch")
        #expect(entry.title == "Record demo")
    }

    @Test func unknownGroupStaysInTitle() {
        let entry = QuickParser.parse("Email @bob", groups: groups)
        #expect(entry.groupID == nil)
        #expect(entry.title == "Email @bob")
    }

    @Test func dateWithTimeBecomesDeadline() {
        let entry = QuickParser.parse("Call mom tomorrow at 5pm", groups: groups)
        #expect(entry.due != nil)
        #expect(entry.dueHasTime)
        #expect(entry.title == "Call mom")
    }

    @Test func dateWithoutTimeIsStartOfDay() throws {
        let entry = QuickParser.parse("Submit report tomorrow", groups: groups)
        let due = try #require(entry.due)
        #expect(!entry.dueHasTime)
        #expect(Calendar.current.startOfDay(for: due) == due)
        #expect(entry.title == "Submit report")
    }

    @Test func dateOnlyTextIsKeptAsTitle() {
        let entry = QuickParser.parse("tomorrow", groups: groups)
        #expect(entry.title == "tomorrow")
        #expect(entry.due == nil)
    }

    @Test func disabledOptionsKeepRawText() {
        let entry = QuickParser.parse("Plan trip friday !! #travel", groups: groups, options: [])
        #expect(entry.title == "Plan trip friday !! #travel")
        #expect(!entry.hasExtras)
    }
}

// MARK: - Days and dates

@Suite("DayBoundary")
struct DayBoundaryTests {
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Vienna")!
        return calendar
    }()

    func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func lateNightBelongsToPreviousDay() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        #expect(boundary.start(of: date(2026, 10, 30, 1, 30)) == date(2026, 10, 29, 4))
        #expect(boundary.start(of: date(2026, 10, 30, 4, 0)) == date(2026, 10, 30, 4))
        #expect(boundary.start(of: date(2026, 10, 30, 23, 59)) == date(2026, 10, 30, 4))
    }

    /// The days the clocks change in Vienna (29 March 2026: 2 → 3, 25 October 2026: 3 → 2): the day
    /// still starts at 4:00, and the days before and after stay one day apart.
    @Test func theDayStartsAtFourAlsoWhenTheClocksChange() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        #expect(boundary.start(of: date(2026, 3, 29, 12)) == date(2026, 3, 29, 4))
        #expect(boundary.start(of: date(2026, 3, 29, 3, 30)) == date(2026, 3, 28, 4))
        #expect(boundary.start(of: date(2026, 10, 25, 12)) == date(2026, 10, 25, 4))
        #expect(boundary.start(of: date(2026, 10, 25, 3, 30)) == date(2026, 10, 24, 4))
        #expect(boundary.start(of: date(2026, 10, 25, 4, 30)) == date(2026, 10, 25, 4))
        #expect(boundary.days(from: date(2026, 10, 24, 12), to: date(2026, 10, 26, 12)) == 2)
        #expect(boundary.dayStart(byAdding: 1, to: boundary.start(of: date(2026, 3, 28, 12))) == date(2026, 3, 29, 4))
        #expect(boundary.dayStart(byAdding: 1, to: boundary.start(of: date(2026, 10, 24, 12))) == date(2026, 10, 25, 4))
    }

    @Test func midnightBoundary() {
        let boundary = DayBoundary(startHour: 0, calendar: calendar)
        #expect(boundary.start(of: date(2026, 10, 30, 0, 10)) == date(2026, 10, 30, 0))
    }

    @Test func startHourIsClamped() {
        #expect(DayBoundary(startHour: 30, calendar: calendar).startHour == 12)
        #expect(DayBoundary(startHour: -3, calendar: calendar).startHour == 0)
    }

    @Test func daysBetweenLogicalDays() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        #expect(boundary.days(from: date(2026, 10, 27, 10), to: date(2026, 10, 30, 2)) == 2)
        #expect(boundary.days(from: date(2026, 10, 30, 5), to: date(2026, 10, 30, 23)) == 0)
    }

    /// An ongoing task checked off at 1:40 counts for the day before, as History counts it.
    @Test func ongoingLabelFollowsTheosDay() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        let today = date(2026, 12, 23, 4)
        #expect(OngoingText.lastDone(nil, today: today, boundary: boundary) == "Ongoing")
        #expect(OngoingText.lastDone(date(2026, 12, 23, 1, 40), today: today, boundary: boundary) == "Ongoing · yesterday")
        #expect(OngoingText.lastDone(date(2026, 12, 23, 9), today: today, boundary: boundary) == "Ongoing · done today")
        #expect(OngoingText.lastDone(date(2026, 12, 20, 12), today: today, boundary: boundary) == "Ongoing · 3d ago")
    }

    @Test func dayStartArithmetic() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        let start = date(2026, 10, 30, 4)
        #expect(boundary.end(ofDayStarting: start) == date(2026, 10, 31, 4))
        #expect(boundary.dayStart(byAdding: -1, to: start) == date(2026, 10, 29, 4))
    }

    /// With the day starting at 2:00, the spring-forward day (29 March 2026: 2:00 → 3:00) starts
    /// at 3:00 and ends when the next one starts, at 2:00 (not 3:00): a line finished at 2:30 on
    /// the 30th is on one day's page, not on both.
    @Test func theDayStartsAtTwoAlsoWhenTheClocksSkipIt() {
        let boundary = DayBoundary(startHour: 2, calendar: calendar)
        let start = boundary.start(of: date(2026, 3, 29, 12))
        #expect(start == date(2026, 3, 29, 3))
        #expect(boundary.end(ofDayStarting: start) == date(2026, 3, 30, 2))
        #expect(boundary.end(ofDayStarting: start) == boundary.start(of: date(2026, 3, 30, 12)))
    }

    /// Across the year's end: "Next Week" on a Sunday is the next day (the week starts on
    /// Monday), on a Thursday the first Monday of the new year; a deadline's days and urgency
    /// count across New Year.
    @Test func nextWeekAndDeadlinesAcrossTheYearEnd() {
        #expect(QuickDate.nextWeek.date(from: date(2026, 12, 27, 12), calendar: calendar) == date(2026, 12, 28, 0))
        #expect(QuickDate.nextWeek.date(from: date(2026, 12, 31, 12), calendar: calendar) == date(2027, 1, 4, 0))
        #expect(Matrix.daysUntil(date(2027, 1, 3, 0), today: date(2026, 12, 28, 4), calendar: calendar) == 6)
        #expect(Matrix.urgency(daysUntilDue: 6) == 1 - 6.0 / 15.0)
    }

    @Test func quickDates() {
        // Friday, 30 October 2026.
        let friday = date(2026, 10, 30, 12)
        #expect(QuickDate.today.date(from: friday, calendar: calendar) == date(2026, 10, 30, 0))
        #expect(QuickDate.tomorrow.date(from: friday, calendar: calendar) == date(2026, 10, 31, 0))
        #expect(QuickDate.weekend.date(from: friday, calendar: calendar) == date(2026, 10, 31, 0))
        #expect(QuickDate.nextWeek.date(from: friday, calendar: calendar) == date(2026, 11, 2, 0))
        // On a Monday, "next week" is the following Monday.
        #expect(QuickDate.nextWeek.date(from: date(2026, 11, 2, 9), calendar: calendar) == date(2026, 11, 9, 0))
    }

    /// On a Saturday or a Sunday, "This Weekend" is that day, not next week's Saturday.
    @Test func weekendOnASundayIsThatDay() {
        #expect(QuickDate.weekend.date(from: date(2026, 10, 31, 12), calendar: calendar) == date(2026, 10, 31, 0))
        #expect(QuickDate.weekend.date(from: date(2026, 11, 1, 12), calendar: calendar) == date(2026, 11, 1, 0))
    }

    @Test func dayDelta() {
        #expect(DateText.dayDelta(date(2026, 10, 31, 9), today: date(2026, 10, 30, 23), calendar: calendar) == 1)
        #expect(DateText.dayDelta(date(2026, 10, 29, 9), today: date(2026, 10, 30, 1), calendar: calendar) == -1)
    }
}

// MARK: - Notes import

@Suite("NotesImport")
struct NotesImportTests {
    @Test func parsesHeadingsTasksAndNesting() {
        let text = """
        # Work
        - [ ] Finish roadmap
          - [ ] Collect numbers
        - [x] Standup notes
        Home:
        ◦ Groceries
        """
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        #expect(lines.map(\.title) == ["Work", "Finish roadmap", "Collect numbers", "Standup notes", "Home", "Groceries"])
        #expect(lines.map(\.isHeading) == [true, false, false, false, true, false])
        #expect(lines.map(\.indent) == [0, 0, 1, 0, 0, 0])
        #expect(lines.map(\.done) == [false, false, false, true, false, false])
    }

    @Test func plainLinesCanBeHeadings() {
        let lines = NotesImport.parse("Errands\n- Post office", plainLinesAreHeadings: true)
        #expect(lines.map(\.isHeading) == [true, false])
    }

    @Test func emptyLinesAreSkipped() {
        #expect(NotesImport.parse("\n   \n- [ ] Only task\n\n", plainLinesAreHeadings: false).count == 1)
    }

    /// "#wichtig #zuhause" is a line of tags, not a group; "Label:" indented in a list is a line
    /// of the list, not a new group.
    @Test func tagLinesAndIndentedLabelsAreNoGroups() {
        let text = "# Projekt\n#wichtig #zuhause\n- [ ] Angebot schreiben\n    Rückfragen:\n- [ ] Termin"
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        #expect(lines.map(\.title) == ["Projekt", "Angebot schreiben", "Rückfragen:", "Termin"])
        #expect(lines.map(\.isHeading) == [true, false, false, false])
        #expect(lines.map(\.indent) == [0, 0, 1, 0])
    }

    /// Notes doesn't tick the lines under a ticked one: skipping finished items keeps them,
    /// one level higher.
    @Test func openLinesUnderAFinishedOneStay() {
        let lines = NotesImport.parse("- [x] Paint the fence\n  - [ ] Buy brushes\n- [ ] Water plants", plainLinesAreHeadings: false)
        let kept = NotesImport.kept(lines, skipDone: true)
        #expect(kept.map(\.title) == ["Buy brushes", "Water plants"])
        #expect(kept.map(\.indent) == [0, 0])
    }

    /// Two finished lines above an open one lift it two levels; a note under a finished line
    /// goes with it; without skipping, every line comes in as it is.
    @Test func finishedLinesTakeOnlyTheirNotes() {
        let text = """
        # Garden
        - [ ] Plan the beds
          - [x] Order seeds
            > two packets
            - [x] Pick a shop
              - [ ] Ask about delivery
          - [ ] Dig the soil
        """
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        let kept = NotesImport.kept(lines, skipDone: true)
        #expect(kept.map(\.title) == ["Garden", "Plan the beds", "Ask about delivery", "Dig the soil"])
        #expect(kept.map(\.indent) == [0, 0, 1, 1])
        #expect(kept.map(\.id) == [lines[0].id, lines[1].id, lines[5].id, lines[6].id])
        #expect(NotesImport.kept(lines, skipDone: false).map(\.title) == lines.map(\.title))
    }

    /// The emoji ticks the iPhone keyboard types ("✔️", "☑️"), "* [X]", "+" bullets and a bullet
    /// followed by a tab lose their marker; a line starting with a number keeps it ("3. Mai" is
    /// a date in German, not a list number).
    @Test func notesImportReadsEveryCommonListMarker() {
        let text = "✔\u{FE0F} Call the bank\n☑\u{FE0F} Pay the rent\n* [X] Book flights\n+ Post office\n•\tFix the bike\n3. Mai Zahnarzt\n2026 budget review"
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        #expect(lines.map(\.title) == ["Call the bank", "Pay the rent", "Book flights", "Post office", "Fix the bike",
                                       "3. Mai Zahnarzt", "2026 budget review"])
        #expect(lines.map(\.done) == [true, true, true, false, false, false, false])
        #expect(lines.allSatisfy { !$0.isHeading && $0.indent == 0 })
    }

    /// A numbered list ("1.<tab>", "2)<tab>", "3) ") loses its numbers and stays tasks, also
    /// when plain lines are headings; "3. Mai" (a German date) keeps its number.
    @Test func notesImportDropsListNumbers() {
        let text = "1.\tCall the bank\n2)\tPay the rent\n3) Book flights\n3. Mai Zahnarzt"
        let lines = NotesImport.parse(text, plainLinesAreHeadings: false)
        #expect(lines.map(\.title) == ["Call the bank", "Pay the rent", "Book flights", "3. Mai Zahnarzt"])
        #expect(lines.allSatisfy { !$0.isHeading && !$0.done })
        let asHeadings = NotesImport.parse(text, plainLinesAreHeadings: true)
        #expect(asHeadings.map(\.title) == ["Call the bank", "Pay the rent", "Book flights", "3. Mai Zahnarzt"])
        #expect(asHeadings.prefix(3).allSatisfy { !$0.isHeading })
        #expect(asHeadings.last?.isHeading == true)
    }
}

// MARK: - Tags

@Suite("Tags")
struct TagsTests {
    @Test func clean() {
        #expect(Tags.clean("  ##Deep Work ") == "deep-work")
        #expect(Tags.clean("a,b") == "ab")
    }

    @Test func normalizeKeepsOrder() {
        #expect(Tags.normalize(["B", "a", "#b", ""]) == ["b", "a"])
    }
}

// MARK: - Checklist ordering

struct Line: ChecklistItem, Equatable {
    var name: String
    var sortOrder: Double
    var indent: Int = 0
    var isDone = false
    var completedAt: Date?
}

@Suite("Checklist")
struct ChecklistTests {
    @Test func depthsAreClampedToOneLevelBelowThePreviousLine() {
        let lines = [
            Line(name: "a", sortOrder: 0, indent: 2),
            Line(name: "b", sortOrder: 1, indent: 3),
            Line(name: "c", sortOrder: 2, indent: 1),
        ]
        #expect(Checklist.depths(of: lines) == [0, 1, 1])
    }

    @Test func blockEndCoversSubtasks() {
        let depths = [0, 1, 2, 1, 0]
        #expect(Checklist.blockEnd(after: 0, depths: depths) == 4)
        #expect(Checklist.blockEnd(after: 1, depths: depths) == 3)
        #expect(Checklist.blockEnd(after: 4, depths: depths) == 5)
    }

    @Test func completedLinesSinkWithTheirSubtasks() {
        let now = Date()
        let lines = [
            Line(name: "done parent", sortOrder: 0, isDone: true, completedAt: now),
            Line(name: "child", sortOrder: 1, indent: 1),
            Line(name: "open", sortOrder: 2),
            Line(name: "done earlier", sortOrder: 3, isDone: true, completedAt: now.addingTimeInterval(-60)),
        ]
        let order = Checklist.displayOrder(lines, showCompleted: true)
        #expect(order.map(\.item.name) == ["open", "done parent", "child", "done earlier"])
        #expect(order.map(\.depth) == [0, 0, 1, 0])
    }

    @Test func hidingCompletedDropsTheirSubtasks() {
        let lines = [
            Line(name: "open", sortOrder: 0),
            Line(name: "open child", sortOrder: 1, indent: 1),
            Line(name: "done", sortOrder: 2, isDone: true, completedAt: Date()),
            Line(name: "done child", sortOrder: 3, indent: 1),
        ]
        let order = Checklist.displayOrder(lines, showCompleted: false)
        #expect(order.map(\.item.name) == ["open", "open child"])
    }

    @Test func manualOrderWinsOverInputOrder() {
        let lines = [Line(name: "b", sortOrder: 2), Line(name: "a", sortOrder: 1)]
        #expect(Checklist.displayOrder(lines, showCompleted: true).map(\.item.name) == ["a", "b"])
    }
}
