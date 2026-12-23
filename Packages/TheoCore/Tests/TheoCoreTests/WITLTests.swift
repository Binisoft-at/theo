import Foundation
import Testing
@testable import TheoCore

private struct TutoringLine: ChecklistItem, Estimated {
    var sortOrder: Double
    var indent: Int
    var isDone = false
    var completedAt: Date?
    var estimate: Double
    var witl = false
}

@Suite("WITL: Power Hours done during tutoring")
struct WITLTests {
    @Test(arguments: [("Rechnung schreiben 0,5 witl", 0.5), ("sort the worksheets (1WITL)", 1.0), ("Vokabeln prüfen 0.25 WITL", 0.25)])
    func findsTutoringHours(text: String, expected: Double) {
        let found = PowerHours.find(in: text)
        #expect(found?.value == expected)
        #expect(found?.isWITL == true)
    }

    @Test func plainPowerHoursAreFocusHours() {
        #expect(PowerHours.find(in: "write the report 2 PH")?.isWITL == false)
        #expect(PowerHours.find(in: "witless idea") == nil)
    }

    @Test func parserMarksTheEstimateAndCleansTheTitle() {
        let entry = QuickParser.parse("Arbeitsblätter sortieren 0,5 witl", groups: [])
        #expect(entry.estimate == 0.5)
        #expect(entry.witl)
        #expect(entry.title == "Arbeitsblätter sortieren")

        let focus = QuickParser.parse("Angebot schreiben (1PH)", groups: [])
        #expect(focus.estimate == 1)
        #expect(!focus.witl)
    }

    /// "Arbeitsblatt 3, 0,5 witl" typed into a line: the comma before the estimate goes too.
    @Test func theCommaBeforeAnEstimateAtTheEndGoes() {
        let line = QuickParser.parse("Arbeitsblatt 3, 0,5 witl", groups: [], options: [.priority, .tags, .estimate, .ongoing])
        #expect(line.title == "Arbeitsblatt 3")
        #expect(line.estimate == 0.5)
        #expect(line.witl)

        let focus = QuickParser.parse("Folien kürzen,  1 PH  ", groups: [], options: [.estimate])
        #expect(focus.title == "Folien kürzen")
        #expect(focus.estimate == 1)

        // Text after the estimate: the comma is part of the sentence and stays.
        let middle = QuickParser.parse("Folien, 1 PH heute", groups: [], options: [.estimate])
        #expect(middle.title == "Folien, heute")
    }

    @Test func customInputMayNameTheUnit() {
        #expect(PowerHours.parse("0,5 WITL") == 0.5)
        #expect(PowerHours.mentionsEstimate("plan the lesson 1 witl"))
        #expect(PowerHours.mentionsEstimate("deploy 2ph"))
        #expect(!PowerHours.mentionsEstimate("witl"))
    }

    @Test func formatsTutoringHours() {
        let german = Locale(identifier: "de_AT")
        #expect(PowerHours.formatWITL(0.5, locale: german) == "0,5 WITL")
        #expect(PowerHours.format(1, witl: false, locale: german) == "1 PH")
        #expect(PowerHours.format(1.5, witl: true, locale: german) == "1,5 WITL")
    }

    /// VoiceOver says the units and symbols of the figures as words.
    @Test func figuresAreSpokenAsWords() {
        #expect(PowerHours.spoken("5 PH left · 1.25 done (0.5 WITL)") == "5 Power Hours left, 1.25 done (0.5 Power Hours during tutoring)")
        #expect(PowerHours.spoken("above usual ~1 PH") == "above usual about 1 Power Hours")
        #expect(PowerHours.spoken("Σ 1,5 PH") == "In all 1,5 Power Hours")
        #expect(PowerHours.spoken("2 to do") == "2 to do")
    }

    @Test func splitCountsLikeTheTotalAndTellsThemApart() {
        let lines = [
            TutoringLine(sortOrder: 0, indent: 0, isDone: true, estimate: 1),
            TutoringLine(sortOrder: 1, indent: 0, isDone: true, estimate: 0.5, witl: true),
            // A tutoring parent whose subtasks carry the estimates: the subtasks count.
            TutoringLine(sortOrder: 2, indent: 0, isDone: true, estimate: 2, witl: true),
            TutoringLine(sortOrder: 3, indent: 1, isDone: true, estimate: 0.25, witl: true),
            TutoringLine(sortOrder: 4, indent: 1, isDone: true, estimate: 0.25),
            TutoringLine(sortOrder: 5, indent: 0, estimate: 3, witl: true),
        ]
        let done = PowerHours.split(lines, isWITL: \.witl, where: \.isDone)
        #expect(done.focus == 1.25)
        #expect(done.witl == 0.75)
        #expect(done.total == PowerHours.total(lines, where: \.isDone))

        let open = PowerHours.split(lines, isWITL: \.witl, where: { !$0.isDone })
        #expect(open == PowerHours.Split(focus: 0, witl: 3))
    }

    @Test func detailOnlyWhenThereAreTutoringHours() {
        let english = Locale(identifier: "en_US")
        #expect(PowerHours.Split(focus: 3, witl: 0).detail(locale: english) == nil)
        #expect(PowerHours.Split(focus: 3, witl: 1).detail(locale: english) == "3 focus · 1 WITL")
        #expect((PowerHours.Split(focus: 1, witl: 0.5) + PowerHours.Split(focus: 2, witl: 0.5)) == PowerHours.Split(focus: 3, witl: 1))
    }

    @Test func captureSummaryNamesTutoringHoursEvenAtTheDefault() {
        let summary = CaptureSummary.describe(
            groupName: nil, due: nil, dueHasTime: false, today: Date(timeIntervalSince1970: 0),
            priority: .normal, estimate: 0.25, defaultEstimate: 0.25, recurrence: nil, ongoing: false,
            witl: true, locale: Locale(identifier: "en_US")
        )
        #expect(summary == "0.25 WITL")
    }
}

@Suite("Custom reminders: minutes, hours, days, weeks")
struct CustomReminderTests {
    @Test func weeksAreSaidAsWeeks() {
        #expect(Reminders.describe(10080) == "1 week before")
        #expect(Reminders.describe(3 * 10080) == "3 weeks before")
        #expect(Reminders.describe(2 * 1440) == "2 days before")
        #expect(Reminders.describe(8 * 1440) == "8 days before")
    }

    @Test func amountsBecomeMinutes() {
        #expect(Reminders.offset(2, .hours) == 120)
        #expect(Reminders.offset(3, .days) == 4320)
        #expect(Reminders.offset(2, .weeks) == 20160)
        #expect(Reminders.offset(45, .minutes) == 45)
    }

    @Test func amountsStayInTheirRange() {
        #expect(Reminders.offset(0, .hours) == 60)
        #expect(Reminders.offset(40, .weeks) == 12 * 10080)
    }

    @Test func offsetsReadBackInTheLargestWholeUnit() {
        let twoHours = Reminders.amountAndUnit(120)
        #expect(twoHours.amount == 2)
        #expect(twoHours.unit == .hours)
        let week = Reminders.amountAndUnit(10080)
        #expect(week.amount == 1)
        #expect(week.unit == .weeks)
        let twoDays = Reminders.amountAndUnit(2880)
        #expect(twoDays.amount == 2)
        #expect(twoDays.unit == .days)
        let odd = Reminders.amountAndUnit(90)
        #expect(odd.amount == 90)
        #expect(odd.unit == .minutes)
    }

    @Test func aWeekBeforeKeepsTheTimeOfDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Vienna") ?? TimeZone(secondsFromGMT: 0)!
        // Sunday 29 March 2026 is the clock change in Vienna: a week before still says 10:00.
        let due = calendar.date(from: DateComponents(year: 2026, month: 4, day: 2, hour: 10)) ?? Date()
        let fire = Reminders.fireDate(due: due, offset: 10080, calendar: calendar)
        #expect(calendar.component(.hour, from: fire) == 10)
        #expect(calendar.component(.day, from: fire) == 26)
    }
}
