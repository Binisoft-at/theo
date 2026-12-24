import Foundation
import Testing
@testable import TheoCore

@Suite("Day review")
struct DayReviewTests {
    private func day(_ offset: Int, _ powerHours: Double) -> DayReview.Day {
        DayReview.Day(start: Date(timeIntervalSince1970: Double(offset) * 86_400), powerHours: powerHours, done: Int(powerHours * 4))
    }

    @Test func averageCountsDaysOff() {
        let days = [day(1, 2), day(2, 0), day(3, 4)]
        #expect(DayReview.average(days) == 2)
        #expect(DayReview.average([]) == 0)
    }

    @Test func comparesWithTheAverage() {
        #expect(DayReview.ratio(3, average: 2) == 1.5)
        #expect(DayReview.ratio(3, average: 0) == nil)
        #expect(DayReview.rank(of: 3, among: [day(1, 2), day(2, 5), day(3, 3)]) == 2)
    }

    private func day(_ offset: Int, _ powerHours: Double, done: Int) -> DayReview.Day {
        DayReview.Day(start: Date(timeIntervalSince1970: Double(offset) * 86_400), powerHours: powerHours, done: done)
    }

    @Test func usualDayLeavesOutDaysWithoutAnythingDone() {
        let days = [day(1, 2, done: 3), day(2, 0, done: 0), day(3, 4, done: 5), day(4, 0, done: 0)]
        #expect(DayReview.activeAverage(days) == 3)
        // Something finished without an estimate still makes it a working day.
        #expect(DayReview.activeAverage([day(1, 0, done: 2), day(2, 3, done: 4)]) == 1.5)
    }

    @Test func usualDayNeedsEnoughDays() {
        let one = [day(1, 2, done: 3), day(2, 0, done: 0)]
        #expect(DayReview.activeAverage(one) == 0)
        #expect(DayReview.activeAverage(one, minimumDays: 1) == 2)
        #expect(DayReview.activeAverage([]) == 0)
        #expect(DayReview.activeAverage([], minimumDays: 0) == 0)
    }

    @Test func overplannedComparesWithAUsualDay() {
        #expect(DayReview.isOverplanned(planned: 5, average: 3))
        #expect(DayReview.isOverplanned(planned: 4, average: 3))
        // Exactly 1.3 times a usual day is still fine.
        #expect(!DayReview.isOverplanned(planned: 3.9, average: 3))
        #expect(!DayReview.isOverplanned(planned: 2, average: 3))
        #expect(DayReview.isOverplanned(planned: 3.5, average: 3, factor: 1.1))
        // Nothing to compare with: no hint.
        #expect(!DayReview.isOverplanned(planned: 5, average: 0))
    }

    @Test func shareOfTasksDone() {
        #expect(DayReview.share(done: 3, open: 1) == 0.75)
        #expect(DayReview.share(done: 0, open: 0) == 0)
    }

    @Test func planProgressLeavesUnplannedWorkOutOfTheShare() {
        var progress = PlanProgress()
        for _ in 0..<12 { progress.add(isDone: false, wasPlanned: true) }
        progress.add(isDone: true, wasPlanned: true)
        for _ in 0..<3 { progress.add(isDone: true, wasPlanned: false) }
        #expect(progress.open == 12)
        #expect(progress.plannedDone == 1)
        #expect(progress.extraDone == 3)
        #expect(abs(progress.share - 1.0 / 13.0) < 1e-9)
        #expect(PlanProgress().share == 0)
    }

    @Test func reviewAndTodayShowTheSameUsualDay() {
        let week = [day(1, 1, done: 2), day(2, 0.75, done: 1), day(3, 1, done: 3)]
        #expect(PowerHours.usualDay(DayReview.activeAverage(week), locale: Locale(identifier: "de_AT")) == "~1 PH")
        // One day with work is no usual day yet, on any page.
        #expect(DayReview.activeAverage([day(1, 2, done: 3)]) == 0)
        #expect(DayReview.usualMinimumDays == 2)
    }

    @Test func signedDeltas() {
        let locale = Locale(identifier: "de_AT")
        #expect(DayReview.signed(0.5, locale: locale) == "+0,5 PH")
        #expect(DayReview.signed(-1, locale: locale) == "−1 PH")
        #expect(DayReview.signed(0.001, locale: locale) == "±0 PH")
    }
}

@Suite("CSV")
struct CSVTests {
    @Test func quotesOnlyWhenNeeded() {
        #expect(CSV.field("plain") == "plain")
        #expect(CSV.field("a, b") == "\"a, b\"")
        #expect(CSV.field("say \"hi\"") == "\"say \"\"hi\"\"\"")
        #expect(CSV.field("two\nlines") == "\"two\nlines\"")
        #expect(CSV.field("a, b", format: .semicolon) == "a, b")
        #expect(CSV.field("a; b", format: .semicolon) == "\"a; b\"")
    }

    @Test func numbersFollowTheFormat() {
        #expect(CSV.number(0.25) == "0.25")
        #expect(CSV.number(1) == "1")
        #expect(CSV.number(0.5, format: .semicolon) == "0,5")
    }

    @Test func documentHasHeaderAndCRLF() {
        let text = CSV.document(header: ["Task", "PH"], rows: [["Mail, quick", "0.25"]])
        #expect(text == "Task,PH\r\n\"Mail, quick\",0.25\r\n")
        #expect(CSV.Format.for(Locale(identifier: "de_AT")) == .semicolon)
        #expect(CSV.Format.for(Locale(identifier: "en_US")) == .standard)
    }
}

private struct DayCloseItem: ChecklistItem, Estimated {
    var sortOrder: Double
    var indent: Int
    var isDone: Bool = false
    var completedAt: Date? = nil
    var estimate: Double = 0
}

@Suite("Day close")
struct DayCloseTests {
    /// Umzug (open) › Kartons (done, 0,5) › Transporter (open); Steuer (done, 1); Garten (open).
    @Test func finishedSubtasksComeWithTheirMainTask() {
        let items = [
            DayCloseItem(sortOrder: 1, indent: 0, estimate: 2),
            DayCloseItem(sortOrder: 2, indent: 1, isDone: true, estimate: 0.5),
            DayCloseItem(sortOrder: 3, indent: 1, estimate: 0.25),
            DayCloseItem(sortOrder: 4, indent: 0, isDone: true, estimate: 1),
            DayCloseItem(sortOrder: 5, indent: 0),
        ]
        let blocks = DayClose.blocks(ordered: items, finished: [1, 3])
        #expect(blocks.count == 2)
        #expect(blocks[0] == [DayClose.Line(index: 0, depth: 0, finished: false, counts: false),
                              DayClose.Line(index: 1, depth: 1, finished: true, counts: true)])
        #expect(blocks[1] == [DayClose.Line(index: 3, depth: 0, finished: true, counts: true)])
    }

    /// A finished main task with a finished subtask that has its own Power Hours: only the
    /// subtask's count (as in the day's total).
    @Test func powerHoursCountOnceLikeTheTotal() {
        let items = [
            DayCloseItem(sortOrder: 1, indent: 0, isDone: true, estimate: 1),
            DayCloseItem(sortOrder: 2, indent: 1, isDone: true, estimate: 0.5),
        ]
        let blocks = DayClose.blocks(ordered: items, finished: [0, 1])
        #expect(blocks == [[DayClose.Line(index: 0, depth: 0, finished: true, counts: false),
                            DayClose.Line(index: 1, depth: 1, finished: true, counts: true)]])
        #expect(DayClose.blocks(ordered: items, finished: []).isEmpty)
    }

    /// A main task finished the day after its subtask, which has Power Hours of its own: on its
    /// day the main task's own 2 PH don't count either (the subtasks are the plan).
    @Test func aMainTaskFinishedAfterItsStepCountsNothingOfItsOwn() {
        let items = [
            DayCloseItem(sortOrder: 1, indent: 0, isDone: true, estimate: 2),
            DayCloseItem(sortOrder: 2, indent: 1, isDone: true, estimate: 0.5),
        ]
        #expect(DayClose.blocks(ordered: items, finished: [0]) == [[DayClose.Line(index: 0, depth: 0, finished: true, counts: false)]])
    }
}
