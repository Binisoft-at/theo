import Foundation
import Testing
@testable import TheoCore

/// A line typed into the composer with a plan day, a deadline or both. Days are "2026-11-16";
/// nil means none. Today is Wednesday 11 November 2026 (`CaptureFixture`).
struct PlanPhraseCase: Sendable, CustomStringConvertible {
    let text: String
    let title: String
    let plan: String?
    let due: String?
    var unclear = false

    var description: String { text }
}

@Suite("Plan and deadline words")
struct PlanPhraseTests {
    static let cases: [PlanPhraseCase] = [
        // Plan words next to a day: the day to do it.
        PlanPhraseCase(text: "Call mom plan monday", title: "Call mom", plan: "2026-11-16", due: nil),
        PlanPhraseCase(text: "plan for friday: write report", title: "write report", plan: "2026-11-13", due: nil),
        PlanPhraseCase(text: "Arzt anrufen plan auf morgen", title: "Arzt anrufen", plan: "2026-11-12", due: nil),
        PlanPhraseCase(text: "Steuer Montag einplanen", title: "Steuer", plan: "2026-11-16", due: nil),
        PlanPhraseCase(text: "Bericht für Freitag planen", title: "Bericht", plan: "2026-11-13", due: nil),
        PlanPhraseCase(text: "Slides plan Montag, bis Freitag", title: "Slides", plan: "2026-11-16", due: "2026-11-13"),
        // Deadline words: the deadline, nothing to ask.
        PlanPhraseCase(text: "Report bis Montag", title: "Report", plan: nil, due: "2026-11-16"),
        PlanPhraseCase(text: "Report until monday", title: "Report", plan: nil, due: "2026-11-16"),
        PlanPhraseCase(text: "Deadline Freitag Steuer", title: "Steuer", plan: nil, due: "2026-11-13"),
        PlanPhraseCase(text: "Steuer fällig am Montag", title: "Steuer", plan: nil, due: "2026-11-16"),
        PlanPhraseCase(text: "Urlaub planen bis Freitag", title: "Urlaub planen", plan: nil, due: "2026-11-13"),
        // A day alone: read as the deadline, and the composer asks.
        PlanPhraseCase(text: "Report monday", title: "Report", plan: nil, due: "2026-11-16", unclear: true),
        PlanPhraseCase(text: "Report am Montag", title: "Report", plan: nil, due: "2026-11-16", unclear: true),
        PlanPhraseCase(text: "Plan party this weekend", title: "Plan party", plan: nil, due: "2026-11-14", unclear: true),
        // Plan words away from a day stay text.
        PlanPhraseCase(text: "Morgenroutine planen", title: "Morgenroutine planen", plan: nil, due: nil),
    ]

    @Test(arguments: cases)
    func readsPlanAndDeadline(_ item: PlanPhraseCase) {
        let entry = CaptureFixture.parse(item.text)
        #expect(entry.title == item.title)
        #expect(CaptureFixture.stamp(entry.plannedDay, hasTime: false) == item.plan)
        #expect(CaptureFixture.stamp(entry.due, hasTime: false) == item.due)
        #expect(entry.dueIsUnclear == item.unclear)
    }

    @Test func aTimeIsNeverUnclear() {
        let entry = CaptureFixture.parse("Call mom tomorrow 5pm")
        #expect(entry.dueHasTime)
        #expect(!entry.dueIsUnclear)
    }

    @Test func planWithATimeIsItsDeadlineToo() {
        let entry = CaptureFixture.parse("Call bank plan monday 9am")
        #expect(entry.title == "Call bank")
        #expect(CaptureFixture.stamp(entry.plannedDay, hasTime: false) == "2026-11-16")
        #expect(CaptureFixture.stamp(entry.due, hasTime: true) == "2026-11-16 09:00")
    }

    @Test func anUnclearDayCanBeThePlanDay() {
        let entry = CaptureFixture.parse("Report monday").planningDue(calendar: CaptureFixture.calendar)
        #expect(entry.due == nil)
        #expect(CaptureFixture.stamp(entry.plannedDay, hasTime: false) == "2026-11-16")
        let back = entry.dueInsteadOfPlan()
        #expect(CaptureFixture.stamp(back.due, hasTime: false) == "2026-11-16")
        #expect(back.plannedDay == nil)
    }

    /// Lines typed in a list show no chips: only days that say what they are count there.
    @Test func listLinesTakeOnlyMarkedDays() {
        let marked: QuickParser.Options = [.markedDates, .plans]
        #expect(CaptureFixture.stamp(CaptureFixture.parse("Kapitel lesen bis Montag", options: marked).due, hasTime: false) == "2026-11-16")
        #expect(CaptureFixture.parse("Call mom monday", options: marked).due == nil)
        #expect(CaptureFixture.parse("Call mom monday", options: marked).title == "Call mom monday")
        #expect(CaptureFixture.parse("Seiten 1 bis 5 lesen", options: marked).due == nil)
        #expect(CaptureFixture.parse("Seiten 1 bis 5 lesen", options: marked).title == "Seiten 1 bis 5 lesen")
        let planned = CaptureFixture.parse("Call mom plan monday", options: marked)
        #expect(planned.title == "Call mom")
        #expect(CaptureFixture.stamp(planned.plannedDay, hasTime: false) == "2026-11-16")
    }

    @Test func summarySaysThePlanDay() {
        let text = CaptureSummary.describe(
            groupName: "Work", due: nil, dueHasTime: false, today: CaptureFixture.today, priority: .normal,
            estimate: nil, defaultEstimate: 0.25, recurrence: nil, ongoing: false,
            plannedDay: CaptureFixture.date(2026, 11, 16),
            calendar: CaptureFixture.calendar, locale: CaptureFixture.english
        )
        #expect(text == "Work · planned Monday")
    }
}
