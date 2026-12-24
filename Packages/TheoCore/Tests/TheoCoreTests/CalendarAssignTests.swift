import Foundation
import Testing
@testable import TheoCore

@Suite("Calendar appointments")
struct CalendarAssignTests {
    func calendarTime(_ hours: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + hours * 3600) }

    func appointment(_ key: String, _ title: String, from: Double, to: Double, allDay: Bool = false) -> CalendarAssign.Event {
        CalendarAssign.Event(key: key, title: title, start: calendarTime(from), end: calendarTime(to), isAllDay: allDay)
    }

    @Test func rulesMatchWholeWordsWithoutCaseOrAccents() {
        #expect(CalendarAssign.matches("Nachhilfe Max", keyword: "nachhilfe"))
        #expect(CalendarAssign.matches("Mathe-Nachhilfe (Anna)", keyword: "Nachhilfe"))
        #expect(CalendarAssign.matches("Café Planung", keyword: "cafe"))
        #expect(CalendarAssign.matches("Nachhilfe Max Muster", keyword: "Nachhilfe Max"))
        #expect(!CalendarAssign.matches("Nachhilfestunde", keyword: "Nachhilfe"))
        #expect(!CalendarAssign.matches("Max Nachhilfe", keyword: "Nachhilfe Max"))
        #expect(!CalendarAssign.matches("Anything", keyword: "  "))
    }

    @Test func theRuleWithMoreWordsWins() {
        let general = CalendarAssign.Rule(id: "a", keyword: "Nachhilfe", target: .group(UUID()))
        let specific = CalendarAssign.Rule(id: "b", keyword: "Nachhilfe Max", target: .ignore)
        let rules = [general, specific]
        #expect(CalendarAssign.rule(for: "Nachhilfe Max", in: rules)?.id == "b")
        #expect(CalendarAssign.rule(for: "Nachhilfe Anna", in: rules)?.id == "a")
        #expect(CalendarAssign.rule(for: "Zahnarzt", in: rules) == nil)
    }

    @Test func severalTitlesShareTheirFirstWords() {
        #expect(CalendarAssign.keyword(for: ["Nachhilfe Max", "Nachhilfe Anna", "nachhilfe Paul"]) == "Nachhilfe")
        #expect(CalendarAssign.keyword(for: ["Team Sync Mo", "Team Sync Fr"]) == "Team Sync")
        #expect(CalendarAssign.keyword(for: ["Mathe-Nachhilfe A", "Mathe-Nachhilfe B"]) == "Mathe-Nachhilfe")
        #expect(CalendarAssign.keyword(for: ["Zahnarzt", "Nachhilfe Max"]) == "Zahnarzt")
        #expect(CalendarAssign.keyword(for: ["  Nachhilfe Max "]) == "Nachhilfe Max")
        #expect(CalendarAssign.keyword(for: []) == "")
    }

    func lessonPowerHours(minutes: Double) -> Double {
        CalendarAssign.powerHours(start: calendarTime(0), end: calendarTime(minutes / 60))
    }

    @Test func lessonsCountAsWholePowerHours() {
        #expect(lessonPowerHours(minutes: 50) == 1)
        #expect(lessonPowerHours(minutes: 100) == 2)
        #expect(lessonPowerHours(minutes: 150) == 3)
        #expect(lessonPowerHours(minutes: 45) == 1)
        #expect(lessonPowerHours(minutes: 60) == 1)
        #expect(lessonPowerHours(minutes: 90) == 2)
        #expect(lessonPowerHours(minutes: 75) == 1.5)
        #expect(lessonPowerHours(minutes: 10) == 0.25)
        #expect(lessonPowerHours(minutes: 0) == 0)
    }

    @Test func tasksFromBeforeAreRecountedUnlessChanged() {
        let start = calendarTime(0)
        let key = "server-id@" + String(Int(start.timeIntervalSince1970))
        let end = calendarTime(100.0 / 60)
        // 100 minutes were 1,67 PH by the clock; now a double lesson.
        #expect(CalendarAssign.recounted(key: key, end: end, estimate: 1.67) == 2)
        #expect(CalendarAssign.recounted(key: key, end: end, estimate: 2) == nil)
        #expect(CalendarAssign.recounted(key: key, end: end, estimate: 1.25) == nil)
        #expect(CalendarAssign.recounted(key: "no-start", end: end, estimate: 1.67) == nil)
        // A single lesson of 50 minutes was 0,83 PH.
        #expect(CalendarAssign.recounted(key: key, end: calendarTime(50.0 / 60), estimate: 0.83) == 1)
    }

    @Test func onlyFinishedUnansweredTimedAppointmentsAreAsked() {
        var ledger = CalendarAssign.Ledger()
        let done = appointment("a", "Nachhilfe Max", from: 1, to: 2)
        let answered = appointment("b", "Nachhilfe Anna", from: 0, to: 1)
        let running = appointment("c", "Workshop", from: 2, to: 5)
        let allDay = appointment("d", "Urlaub", from: -10, to: 14, allDay: true)
        ledger.set(.ignore, for: answered)
        let pending = CalendarAssign.pending([running, done, answered, allDay], ledger: ledger, now: calendarTime(3))
        #expect(pending.map(\.key) == ["a"])
    }

    @Test func rulesAnswerOnTheirOwn() {
        let group = UUID()
        let rules = [CalendarAssign.Rule(keyword: "Nachhilfe", target: .group(group))]
        let events = [appointment("a", "Nachhilfe Max", from: 0, to: 1), appointment("b", "Zahnarzt", from: 2, to: 3)]
        let automatic = CalendarAssign.automatic(events, rules: rules)
        #expect(automatic.count == 1)
        #expect(automatic.first?.event.key == "a")
        #expect(automatic.first?.target == .group(group))
    }

    @Test func appointmentsLongerThanADaysWorkArentAsked() {
        let workshop = appointment("w", "Workshop", from: 0, to: 56)
        let lesson = appointment("l", "Nachhilfe", from: 0, to: 1)
        let longDay = appointment("d", "Messe", from: 2, to: 14)
        #expect(CalendarAssign.pending([workshop, lesson], ledger: CalendarAssign.Ledger(), now: calendarTime(60)).map(\.key) == ["l"])
        // A working day of 12 hours is still asked about.
        #expect(CalendarAssign.pending([longDay], ledger: CalendarAssign.Ledger(), now: calendarTime(60)).map(\.key) == ["d"])
    }

    @Test func aRuleForADeletedGroupAsksInstead() {
        let gone = UUID()
        let here = UUID()
        let rules = [CalendarAssign.Rule(keyword: "Nachhilfe", target: .group(gone)),
                     CalendarAssign.Rule(keyword: "Team", target: .group(here)),
                     CalendarAssign.Rule(keyword: "Zahnarzt", target: .ignore),
                     CalendarAssign.Rule(keyword: "Einkauf", target: .group(nil))]
        let events = [appointment("1", "Nachhilfe Max", from: 0, to: 1), appointment("2", "Team sync", from: 2, to: 3),
                      appointment("3", "Zahnarzt", from: 4, to: 5), appointment("4", "Einkauf Markt", from: 6, to: 7)]
        let checked = CalendarAssign.automatic(events, rules: rules, liveGroups: [here]).map { $0.event.key }
        #expect(checked == ["2", "3", "4"])
        // Not checked: every rule answers, as before.
        let unchecked = CalendarAssign.automatic(events, rules: rules).map { $0.event.key }
        #expect(unchecked == ["1", "2", "3", "4"])
    }

    @Test func similarAppointmentsShareTheFirstWord() {
        let max = appointment("a", "Nachhilfe Max", from: 0, to: 1)
        let anna = appointment("b", "nachhilfe Anna", from: 2, to: 3)
        let other = appointment("c", "Zahnarzt", from: 4, to: 5)
        #expect(CalendarAssign.similar(to: max, in: [max, anna, other]).map(\.key) == ["b"])
        #expect(CalendarAssign.similar(to: other, in: [max, anna, other]).isEmpty)
    }

    @Test func theLedgerRoundTripsMergesAndForgets() {
        let group = UUID()
        let old = appointment("old@1", "Alt", from: -500, to: -499)
        let new = appointment("new@2", "Neu", from: 0, to: 1)
        var mine = CalendarAssign.Ledger()
        mine.set(.ignore, for: new)
        mine.set(.group(nil), for: old)
        var theirs = CalendarAssign.Ledger()
        theirs.set(.group(group), for: new)
        let decoded = CalendarAssign.Ledger(encoded: mine.encoded)
        #expect(decoded == mine)
        var merged = decoded.merged(with: theirs)
        #expect(merged.target(for: "new@2") == .group(group))
        #expect(merged.target(for: "old@1") == .group(nil))
        merged.prune(before: calendarTime(-100))
        #expect(merged.target(for: "old@1") == nil)
        #expect(CalendarAssign.Ledger(encoded: "nonsense").entries.isEmpty)
    }

    @Test func rulesRoundTripAndAreReplacedBySameWords() {
        let group = UUID()
        var rules = CalendarAssign.remembering("Nachhilfe", as: .ignore, in: [])
        rules = CalendarAssign.remembering(" nachhilfe ", as: .group(group), in: rules)
        #expect(rules.count == 1)
        #expect(rules.first?.target == .group(group))
        #expect(rules.first?.keyword == "nachhilfe")
        let decoded = CalendarAssign.decodeRules(CalendarAssign.encode(rules))
        #expect(decoded == rules)
        #expect(CalendarAssign.decodeRules("[{\"id\":\"x\",\"keyword\":\"  \",\"target\":\"x\"}]").isEmpty)
        #expect(CalendarAssign.Target(raw: "g:") == .group(nil))
        #expect(CalendarAssign.Target(raw: "g:nope") == nil)
    }

    @Test func notesKeepDescriptionAndPlace() {
        let event = CalendarAssign.Event(key: "k", title: "  ", start: calendarTime(0), end: calendarTime(1),
                                         notes: " Kapitel 3 wiederholt \n", location: "Bibliothek")
        #expect(event.shownTitle == "Appointment")
        #expect(event.taskNotes == "Kapitel 3 wiederholt\n📍 Bibliothek")
        #expect(CalendarAssign.key(serverID: "uid-1", localID: "local", start: calendarTime(0)) == "uid-1@1800000000")
        #expect(CalendarAssign.key(serverID: "", localID: "local", start: calendarTime(0)) == "local@1800000000")
    }
}
