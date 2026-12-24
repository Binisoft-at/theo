import Foundation
import Testing
@testable import TheoCore

@Suite("Mail sync")
struct MailSyncTests {
    typealias F = MailCoreFixture

    func rule(_ id: String, _ action: MailRule.Action, at seconds: Double, deleted: Bool = false) -> MailRule {
        MailRule(id: id, matcher: .sender(id + "@example.com"), action: action, createdAt: F.now,
                 updatedAt: F.now.addingTimeInterval(seconds), deleted: deleted)
    }

    @Test func mergeJoinsByIDAndTheNewerWins() {
        let mine = [rule("a", .ignore, at: 10), rule("b", .other, at: 0)]
        let theirs = [rule("a", .important, at: 20), rule("c", .normal, at: 5)]
        let merged = MailSync.merge(mine, theirs)
        #expect(merged.map(\.id) == ["a", "b", "c"])
        #expect(merged[0].action == .important)
        #expect(MailSync.merge(theirs, mine) == merged)
    }

    @Test func atTheSameTimeADeletionWinsThenAFixedChoice() {
        let live = rule("a", .ignore, at: 10)
        let gone = rule("a", .ignore, at: 10, deleted: true)
        #expect(MailSync.merge([live], [gone]).first?.deleted == true)
        #expect(MailSync.merge([gone], [live]).first?.deleted == true)
        let x = rule("a", .ignore, at: 10), y = rule("a", .other, at: 10)
        #expect(MailSync.merge([x], [y]) == MailSync.merge([y], [x]))
        #expect(MailSync.merge([x], [y]).count == 1)
    }

    @Test func aListWithTheSameIDTwiceKeepsOne() {
        let merged = MailSync.merge([rule("a", .ignore, at: 1), rule("a", .other, at: 2)], [])
        #expect(merged.count == 1 && merged[0].action == .other)
    }

    @Test func settingsMergeListsAndTakeScalarsFromTheNewerSide() {
        var a = MailSettings(accounts: [F.gmail], groups: [MailGroup(id: "g1", name: "Nachhilfe", updatedAt: F.now)],
                             instructions: "Bills matter.", language: .german, interval: .hour, modelID: "model-a",
                             scalarsUpdatedAt: F.now)
        var b = MailSettings(accounts: [F.gmx], groups: [MailGroup(id: "g1", name: "Tutoring", updatedAt: F.now.addingTimeInterval(5))],
                             instructions: "School matters.", language: .english, interval: .tenMinutes, modelID: "model-b",
                             scalarsUpdatedAt: F.now.addingTimeInterval(-60))
        var merged = MailSync.merge(a, b)
        #expect(merged.accounts.map(\.id) == ["acc-g", "acc-x"])
        #expect(merged.groups.map(\.name) == ["Tutoring"])
        #expect(merged.instructions == "Bills matter." && merged.language == .german && merged.interval == .hour && merged.modelID == "model-a")
        #expect(merged.scalarsUpdatedAt == F.now)
        #expect(MailSync.merge(b, a) == merged)

        b.scalarsUpdatedAt = F.now.addingTimeInterval(60)
        merged = MailSync.merge(a, b)
        #expect(merged.instructions == "School matters." && merged.modelID == "model-b" && merged.language == .english)
        #expect(merged.accounts.count == 2)

        a.scalarsUpdatedAt = b.scalarsUpdatedAt
        #expect(MailSync.merge(a, b) == MailSync.merge(b, a))
        #expect(MailSettings.empty.liveAccounts.isEmpty)
    }

    @Test func liveListsLeaveTombstonesOut() {
        var gone = F.gmx
        gone.deleted = true
        let settings = MailSettings(accounts: [F.gmail, gone], groups: [MailGroup(id: "g", name: "x", updatedAt: F.now, deleted: true)])
        #expect(settings.liveAccounts.map(\.id) == ["acc-g"])
        #expect(settings.liveGroups.isEmpty)
    }

    @Test func pruneDropsOldTombstonesOldItemsAndTheOverflow() {
        let day = 86400.0
        func item(_ id: String, daysAgo: Double, deleted: Bool = false) -> MailMemoryItem {
            MailMemoryItem(id: id, kind: .note, date: F.now.addingTimeInterval(-daysAgo * day), text: id, deleted: deleted)
        }
        let items = [item("old", daysAgo: 50), item("a", daysAgo: 1), item("b", daysAgo: 2), item("c", daysAgo: 3),
                     item("t-new", daysAgo: 10, deleted: true), item("t-old", daysAgo: 31, deleted: true)]
        let pruned = MailSync.prune(items, keep: 2, now: F.now, maxAge: 45 * day, tombstoneAge: 30 * day, date: \.date)
        #expect(pruned.map(\.id) == ["a", "b", "t-new"])
        #expect(MailSync.prune(items, keep: 0, now: F.now, maxAge: 45 * day, tombstoneAge: 30 * day, date: \.date).map(\.id) == ["t-new"])
    }

    @Test func encodingIsStableJSONWithISODates() {
        let r = MailRule(id: "r1", matcher: .domain("example.org"), action: .other, createdAt: F.now)
        let text = MailSync.encode([r])
        #expect(text == #"[{"action":"other","createdAt":"2026-12-23T04:26:40Z","deleted":false,"id":"r1","matcher":{"kind":"domain","value":"example.org"},"updatedAt":"2026-12-23T04:26:40Z"}]"#)
        #expect(MailSync.decode([MailRule].self, from: text) == [r])
        #expect(MailSync.decode([MailRule].self, from: nil) == nil)
        #expect(MailSync.decode([MailRule].self, from: "") == nil)
        #expect(MailSync.decode([MailRule].self, from: "not json") == nil)
    }

    @Test func listsSkipItemsThisVersionCantRead() {
        let text = #"[{"action":"other","createdAt":"2026-12-23T04:26:40Z","deleted":false,"id":"r1","matcher":{"kind":"domain","value":"example.org"},"updatedAt":"2026-12-23T04:26:40Z"},{"action":"teleport","id":"r2"}]"#
        #expect(MailSync.decode([MailRule].self, from: text) == nil)
        #expect(MailSync.decodeList(MailRule.self, from: text)?.map(\.id) == ["r1"])
        #expect(MailSync.decodeList(MailRule.self, from: "{}") == nil)
    }

    @Test func settingsReadOldAndPartialBlobs() {
        let full = MailSettings(accounts: [F.gmail], groups: [MailGroup(id: "g", name: "Arbeit", members: ["@team.example.com"], updatedAt: F.now)],
                                instructions: "Fristen!", language: .english, interval: .onOpen, modelID: "model-a", scalarsUpdatedAt: F.now)
        #expect(MailSync.decode(MailSettings.self, from: MailSync.encode(full)) == full)

        let partial = #"{"accounts":[{"id":"a1","address":"alex@example.com","provider":"gmail"},{"id":"a2","provider":"pigeon"},{"label":"no id"}],"language":"klingon"}"#
        let read = MailSync.decode(MailSettings.self, from: partial)
        #expect(read?.accounts.map(\.id) == ["a1", "a2"])
        #expect(read?.accounts.first?.host == "imap.gmail.com")
        #expect(read?.accounts.first?.username == "alex@example.com")
        #expect(read?.accounts.last?.provider == .custom)
        #expect(read?.language == .german && read?.interval == .thirtyMinutes && read?.modelID == nil)
        #expect(read?.groups.isEmpty == true)
    }
}
