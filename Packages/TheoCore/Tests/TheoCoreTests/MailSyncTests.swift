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

    @Test func anOlderVersionsCopyWithoutTheNewFieldsNeverWins() {
        // 1.25 writes back what it read, without topic and sender, at the same time.
        let a = F.mail("a", minutesAgo: 5)
        var rich = F.analysis(a, .normal, topic: .finance)
        rich.sender = "Zahlfix"
        let stripped = MailAnalysis(key: rich.key, category: rich.category, confidence: rich.confidence, summary: rich.summary,
                                    reason: rich.reason, task: rich.task, analyzedAt: rich.analyzedAt, updatedAt: rich.updatedAt)
        #expect(MailSync.merge([rich], [stripped]) == [rich])
        #expect(MailSync.merge([stripped], [rich]) == [rich])
        // This device writes it back, so a restart doesn't read the stripped copy.
        #expect(MailSync.isAhead([rich], of: [stripped]))
        #expect(!MailSync.isAhead([rich], of: [rich]) && !MailSync.isAhead([stripped], of: [rich]))
        // A newer copy still wins, with or without them.
        var newer = stripped
        newer.updatedAt = rich.updatedAt.addingTimeInterval(1)
        #expect(MailSync.merge([rich], [newer]) == [newer])
        // Times differing below a millisecond count as the same, as the text keeps them.
        var close = stripped
        close.updatedAt = rich.updatedAt.addingTimeInterval(0.0002)
        #expect(MailSync.merge([close], [rich]) == [rich])

        let moved = MailDecision(key: "k", topic: .orders, updatedAt: F.now)
        let plain = MailDecision(key: "k", updatedAt: F.now)
        #expect(MailSync.merge([plain], [moved]) == [moved] && MailSync.isAhead([moved], of: [plain]))
        let item = MailMemoryItem(id: "m", kind: .correction, date: F.now, aiTopic: .info, ownerTopic: .finance)
        let bare = MailMemoryItem(id: "m", kind: .correction, date: F.now)
        #expect(MailSync.merge([item], [bare]) == [item])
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

    @Test func aListTooLargeForICloudLosesItsOldestItems() {
        let items = (0..<40).map { i in
            MailMemoryItem(id: String(format: "n%02d", i), kind: .note, date: F.now.addingTimeInterval(Double(-i) * 60),
                           text: String(repeating: "Made-up text ", count: 20))
        } + [MailMemoryItem(id: "gone", kind: .note, date: F.now.addingTimeInterval(-9000), text: "x", deleted: true)]
        let budget = MailSync.encode(items).utf8.count / 2
        let capped = MailSync.capped(items, maxBytes: budget, date: \.date)
        #expect(MailSync.encode(capped).utf8.count <= budget)
        #expect(capped.contains { $0.id == "n00" })
        #expect(!capped.contains { $0.id == "n39" })
        #expect(capped.contains { $0.id == "gone" })
        let kept = capped.filter { !$0.deleted }.map(\.id)
        #expect(kept == (0..<kept.count).map { String(format: "n%02d", $0) })
        // Under the budget nothing changes, and the same list always loses the same items.
        #expect(MailSync.capped(items, maxBytes: 1_000_000, date: \.date) == items)
        #expect(MailSync.capped(Array(items.reversed()), maxBytes: budget, date: \.date).map(\.id).sorted() == capped.map(\.id).sorted())
    }

    @Test func onlyAListWithSomethingNewIsWrittenBack() throws {
        let theirs = [rule("a", .ignore, at: 0), rule("b", .other, at: 0)]
        #expect(!MailSync.isAhead(theirs, of: theirs))
        // Fewer items (trimmed away here) aren't news for iCloud.
        #expect(!MailSync.isAhead([theirs[0]], of: theirs))
        #expect(MailSync.isAhead(theirs + [rule("c", .normal, at: 0)], of: theirs))
        #expect(MailSync.isAhead([rule("a", .important, at: 5), theirs[1]], of: theirs))
        #expect(MailSync.isAhead([rule("a", .ignore, at: 0, deleted: true), theirs[1]], of: theirs))
        // The same date within the millisecond the text keeps: the same version.
        let mine = [rule("a", .ignore, at: 0.0004), theirs[1]]
        let read = try #require(MailSync.decodeList(MailRule.self, from: MailSync.encode(mine)))
        #expect(!MailSync.isAhead(MailSync.merge(mine, read), of: read))
    }

    @Test func encodingIsStableJSONWithISODates() {
        let r = MailRule(id: "r1", matcher: .domain("example.org"), action: .other, createdAt: F.now)
        let text = MailSync.encode([r])
        #expect(text == #"[{"action":"other","createdAt":"2026-12-23T04:26:40.000Z","deleted":false,"id":"r1","matcher":{"kind":"domain","value":"example.org"},"updatedAt":"2026-12-23T04:26:40.000Z"}]"#)
        #expect(MailSync.decode([MailRule].self, from: text) == [r])
        #expect(MailSync.decode([MailRule].self, from: nil) == nil)
        #expect(MailSync.decode([MailRule].self, from: "") == nil)
        #expect(MailSync.decode([MailRule].self, from: "not json") == nil)
    }

    @Test func aChangeWithinTheSameSecondSurvivesTheTextForm() throws {
        // Deleted at :40.3 and added back at :40.8 on one device: the other device must see it back.
        let gone = rule("a", .ignore, at: 0.3, deleted: true)
        let back = rule("a", .ignore, at: 0.8)
        let theirs = try #require(MailSync.decodeList(MailRule.self, from: MailSync.encode([gone])))
        let mine = try #require(MailSync.decodeList(MailRule.self, from: MailSync.encode([back])))
        #expect(MailSync.merge(theirs, mine).first?.deleted == false)
        #expect(MailSync.merge(mine, theirs).first?.deleted == false)
        #expect(MailSync.encode([back]).contains(#""updatedAt":"2026-12-23T04:26:40.800Z""#))
    }

    @Test func datesAreWrittenToTheMillisecondAndReadInEveryForm() throws {
        #expect(MailSync.isoText(F.now) == "2026-12-23T04:26:40.000Z")
        #expect(MailSync.isoText(Date(timeIntervalSince1970: 0)) == "1970-01-01T00:00:00.000Z")
        #expect(MailSync.isoText(Date(timeIntervalSince1970: -0.25)) == "1969-12-31T23:59:59.750Z")
        #expect(MailSync.isoText(Date(timeIntervalSince1970: 951_782_399.9996)) == "2000-02-29T00:00:00.000Z")
        #expect(MailSync.isoText(Date(timeIntervalSince1970: 4_107_542_400)) == "2100-03-01T00:00:00.000Z")
        #expect(MailSync.isoDate("2026-12-23T04:26:40Z") == F.now)
        #expect(MailSync.isoDate("2026-12-23T04:26:40.000Z") == F.now)
        #expect(MailSync.isoDate("2026-12-23T05:26:40+01:00") == F.now)
        #expect(MailSync.isoDate("2026-12-22T23:26:40-0500") == F.now)
        let read = try #require(MailSync.isoDate("2026-12-23T04:26:40.8Z"))
        #expect(abs(read.timeIntervalSince(F.now) - 0.8) < 0.000_01)
        for bad in ["", "2026-12-23", "2026-12-23T04:26:40", "2026-13-01T00:00:00Z", "2026-12-23T04:26:40.Z",
                    "2026-12-23T04:26:40Zx", "2026-12-23 04:26:40Z", "２026-12-23T04:26:40Z", "2026-12-23T04:26:40+1"] {
            #expect(MailSync.isoDate(bad) == nil, "\(bad)")
        }
        // Every day of a few years survives the trip.
        var day = Date(timeIntervalSince1970: 946_684_800)
        for _ in 0..<1500 {
            #expect(MailSync.isoDate(MailSync.isoText(day)) == day)
            day = day.addingTimeInterval(86400 * 7 + 3723.5)
        }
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
