import Foundation
import Testing
@testable import TheoCore

@Suite("Stand")
struct TaskStandTests {
    func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60) }

    @Test func entriesRoundTripOldestFirst() {
        let later = StandEntry(id: "b", at: at(90), worked: "Kartons gepackt", open: "Transporter buchen",
                               powerHoursDone: 0.5, powerHoursOpen: 1)
        let earlier = StandEntry(id: "a", at: at(10), worked: "Liste geschrieben", open: "Kartons")
        let raw = TaskStand.encode([later, earlier])
        #expect(TaskStand.decode(raw) == [earlier, later])
        #expect(TaskStand.encode([]) == nil)
        #expect(TaskStand.decode(nil).isEmpty)
        #expect(TaskStand.decode("not json").isEmpty)
    }

    @Test func theSummaryAddsUpAndShowsTheLatest() {
        let entries = [
            StandEntry(id: "a", at: at(10), worked: "Eins", open: "Zwei", powerHoursDone: 0.25),
            StandEntry(id: "b", at: at(50), worked: "Zwei", open: "Drei", powerHoursDone: 0.5),
        ]
        let summary = TaskStand.summary(entries)
        #expect(summary.count == 2)
        #expect(summary.powerHoursDone == 0.75)
        #expect(summary.latest?.id == "b")
        #expect(summary.firstAt == at(10))
    }

    @Test func theFinishedPartIsNamedAfterWhatWasDone() {
        #expect(TaskStand.partTitle(task: "Umzug planen", worked: "Kartons gepackt") == "Umzug planen – Kartons gepackt")
        #expect(TaskStand.partTitle(task: "Umzug planen", worked: "  ") == "Umzug planen (part)")
        #expect(TaskStand.remaining(estimate: 2, done: 0.75) == 1.25)
        #expect(TaskStand.remaining(estimate: 0.5, done: 1) == 0)
    }

    @Test func focusSinceTheLastStandStartsTheHoursDone() {
        // 50 minutes are one Power Hour.
        #expect(TaskStand.focusSinceLastStand(focusSeconds: 50 * 60, entries: []) == 1)
        #expect(TaskStand.focusSinceLastStand(focusSeconds: 0, entries: []) == 0)
        var kept = StandEntry(at: at(0), worked: "Draft", open: "")
        kept.focusSeconds = 25 * 60
        #expect(TaskStand.focusSinceLastStand(focusSeconds: 65 * 60, entries: [kept]) == 0.8)
        #expect(TaskStand.focusSinceLastStand(focusSeconds: 10 * 60, entries: [kept]) == 0)
        let older = StandEntry(at: at(10), worked: "Outline", open: "")
        #expect(TaskStand.focusSinceLastStand(focusSeconds: 65 * 60, entries: [kept, older]) == 0)
        let decoded = TaskStand.decode(TaskStand.encode([kept]))
        #expect(decoded.first?.focusSeconds == Double(25 * 60))
    }

    @Test func onlyTheNewestAreKept() {
        let many = (0..<(TaskStand.limit + 5)).map { StandEntry(id: "\($0)", at: at(Double($0)), worked: "x", open: "") }
        let kept = TaskStand.decode(TaskStand.encode(many))
        #expect(kept.count == TaskStand.limit)
        #expect(kept.first?.id == "5")
        #expect(TaskStand.recorded(many, from: at(2), to: at(4)).map(\.id) == ["2", "3"])
        #expect(StandEntry(at: at(0), worked: " ", open: "").isEmpty)
    }
}

@Suite("Search")
struct TaskSearchTests {
    @Test func everyWordInAnyOrderAccentsDontMatter() {
        #expect(TaskSearch.matches("muller anruf", title: "Anruf bei Frau Müller"))
        #expect(TaskSearch.matches("Müller", title: "Mail an muller"))
        #expect(!TaskSearch.matches("muller rechnung", title: "Anruf bei Frau Müller"))
        #expect(TaskSearch.matches("kunden rechnung", title: "Rechnung", groupNames: ["Kunden", "Arbeit"]))
        #expect(TaskSearch.matches("#haus putzen", title: "Fenster putzen", tags: ["haushalt"]))
        #expect(!TaskSearch.matches("#arbeit", title: "Fenster putzen", tags: ["haushalt"]))
        #expect(TaskSearch.matches("sl-3", title: "Etwas", idLabels: ["SL-3", "T-9"]))
        #expect(TaskSearch.matches("  ", title: "Alles"))
        #expect(TaskSearch.matches("notiz", title: "Titel", notes: "Eine Notiz dazu"))
    }

    @Test func umlautsSpelledOutFindTheUmlauts() {
        #expect(TaskSearch.matches("mueller", title: "Anruf bei Frau Müller"))
        #expect(TaskSearch.matches("Müller", title: "Mail an Mueller"))
        #expect(TaskSearch.matches("strasse", title: "Hauptstraße 5"))
        #expect(!TaskSearch.matches("mueller", title: "Muller Kaffee"))
        #expect(TaskSearch.matches("buero", title: "Aufräumen", tags: ["büro"]))
        #expect(TaskSearch.transliterated("Grüße") == "gruesse")
    }

    @Test func repeatedSearchesAnswerAlike() {
        #expect(TaskSearch.matches("mueller", title: "Anruf Müller"))
        #expect(TaskSearch.matches("mueller", title: "Anruf Müller"))
        #expect(!TaskSearch.matches("mueller", title: "Anruf Muller"))
        #expect(TaskSearch.matches("steuer", title: "Steuererklärung", notes: "Belege sammeln"))
        #expect(!TaskSearch.matches("kasse", title: "Steuererklärung", notes: "Belege sammeln"))
        #expect(!TaskSearch.matches("kasse", title: "Steuererklärung", notes: "Belege sammeln"))
        // A changed text is read anew, never from what its old text gave.
        #expect(TaskSearch.matches("kasse", title: "Steuererklärung", notes: "Belege für die Kasse"))
        #expect(TaskSearch.matches("strasse", title: "Hauptstraße 5"))
        #expect(!TaskSearch.matches("strasse", title: "Hauptweg 5"))
    }
}
