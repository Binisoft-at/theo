import Foundation
import Testing
@testable import TheoCore

@Suite("Mail sections")
struct MailSectionsTests {
    typealias F = MailCoreFixture

    func build(_ messages: [MailMessage], analyses: [MailAnalysis] = [], decisions: [MailDecision] = [], rules: [MailRule] = [],
               accounts: [MailAccount] = [MailCoreFixture.gmail, MailCoreFixture.gmx], group: MailGroup? = nil) -> MailSectionsResult {
        MailSections.build(messages: messages, analyses: Dictionary(uniqueKeysWithValues: analyses.map { ($0.key, $0) }),
                           decisions: Dictionary(uniqueKeysWithValues: decisions.map { ($0.key, $0) }), rules: rules,
                           accounts: accounts, group: group)
    }

    @Test func mailsGoWhereClaudePutThemNewestFirst() {
        let a = F.mail("a", minutesAgo: 30), b = F.mail("b", minutesAgo: 10), c = F.mail("c", minutesAgo: 20)
        let d = F.mail("d", minutesAgo: 5), e = F.mail("e", minutesAgo: 1)
        let result = build([a, b, c, d, e], analyses: [F.analysis(a, .important), F.analysis(b, .important), F.analysis(c, .normal),
                                                       F.analysis(d, .other)])
        #expect(result.important.map(\.id) == [b.key, a.key])
        #expect(result.normal.map(\.id) == [c.key])
        #expect(result.other.map(\.id) == [d.key])
        #expect(result.unsorted.map(\.id) == [e.key])
        #expect(result.unsorted[0].category == .normal)
        #expect(result.ignored.isEmpty)
        #expect(result.important[0].account == F.gmail)
        #expect(result.importantCount == 2)
        #expect(result.all.count == 5)
    }

    @Test func theOwnerBeatsRulesWhichBeatClaude() {
        let a = F.mail("a", from: "news@example.com"), b = F.mail("b", from: "news@example.com"), c = F.mail("c", from: "x@example.org")
        let rules = [MailRule(action: .other, matcher: .sender("news@example.com"), now: F.now)]
        let result = build([a, b, c], analyses: [F.analysis(a, .important), F.analysis(b, .important), F.analysis(c, .normal)],
                           decisions: [MailDecision(key: b.key, category: .important, updatedAt: F.now),
                                       MailDecision(key: c.key, category: .ignored, updatedAt: F.now)], rules: rules)
        #expect(result.other.map(\.id) == [a.key])
        #expect(result.important.map(\.id) == [b.key])
        #expect(result.ignored.map(\.id) == [c.key])
        #expect(result.importantCount == 0)
    }

    @Test func theSidebarCountsOnlyImportantMailNotSeenOrStillToDecide() {
        let task = TaskSuggestion(title: "Pay bill", powerHours: 0.25)
        let a = F.mail("a"), b = F.mail("b"), c = F.mail("c"), d = F.mail("d")
        var late = F.analysis(d, .important)
        late.analyzedAt = F.now.addingTimeInterval(120)
        let result = build([a, b, c, d], analyses: [F.analysis(a, .important), F.analysis(b, .important, task: task),
                                                    F.analysis(c, .important), late],
                           decisions: [MailDecision(key: c.key, category: .important, updatedAt: F.now)])
        #expect(result.unseenImportantCount(seenUntil: .distantPast) == 3)
        // Seen: only the open suggestion and the mail sorted after the look still count.
        #expect(result.unseenImportantCount(seenUntil: F.now.addingTimeInterval(60)) == 2)
        #expect(result.unseenImportantCount(seenUntil: F.now.addingTimeInterval(600)) == 1)
    }

    @Test func ignoredComesOnlyFromRulesOrTheOwner() {
        let a = F.mail("a", from: "deals@shop.example.com"), b = F.mail("b")
        let rules = [MailRule(action: .ignore, matcher: .domain("shop.example.com"), now: F.now)]
        let result = build([a, b], analyses: [F.analysis(b, .ignored)], rules: rules)
        #expect(result.ignored.map(\.id) == [a.key])
        #expect(result.ignored[0].analysis == nil)
        #expect(result.other.map(\.id) == [b.key])
    }

    @Test func suggestionsDisappearOnceDecidedOrBlocked() {
        let task = TaskSuggestion(title: "Pay bill", deadline: "2026-12-27", powerHours: 0.25)
        let a = F.mail("a"), b = F.mail("b"), c = F.mail("c", from: "shop@example.net"), d = F.mail("d")
        let analyses = [a, b, c, d].map { F.analysis($0, .important, task: task) }
        let result = build([a, b, c, d], analyses: analyses,
                           decisions: [MailDecision(key: b.key, task: .added, taskID: "t1", updatedAt: F.now),
                                       MailDecision(key: d.key, category: .ignored, updatedAt: F.now)],
                           rules: [MailRule(action: .noTasks, matcher: .sender("shop@example.net"), now: F.now)])
        let byKey = Dictionary(uniqueKeysWithValues: result.all.map { ($0.id, $0) })
        #expect(byKey[a.key]?.suggestion == task)
        #expect(byKey[b.key]?.suggestion == nil)
        #expect(byKey[b.key]?.decision?.taskID == "t1")
        #expect(byKey[c.key]?.suggestion == nil)
        #expect(byKey[d.key]?.suggestion == nil)
        #expect(result.suggestions.map(\.id) == [a.key])
    }

    @Test func deletedDecisionsAndAnalysesDontCount() {
        let a = F.mail("a")
        var analysis = F.analysis(a, .important)
        analysis.deleted = true
        let decision = MailDecision(key: a.key, category: .other, updatedAt: F.now, deleted: true)
        let result = build([a], analyses: [analysis], decisions: [decision])
        #expect(result.unsorted.map(\.id) == [a.key])
        #expect(result.unsorted[0].decision == nil && result.unsorted[0].analysis == nil)
    }

    @Test func aGroupShowsOnlyItsSenders() {
        let parent = F.mail("a", minutesAgo: 3, from: "parent@example.org")
        let school = F.mail("b", minutesAgo: 2, from: "office@school.example.org")
        let stranger = F.mail("c", minutesAgo: 1, from: "someone@example.net")
        let group = MailGroup(id: "g", name: "Nachhilfe", members: ["parent@example.org", "@school.example.org"], updatedAt: F.now)
        let result = build([parent, school, stranger], analyses: [F.analysis(parent, .normal), F.analysis(stranger, .important)], group: group)
        #expect(result.normal.map(\.id) == [parent.key])
        #expect(result.unsorted.map(\.id) == [school.key])
        #expect(result.important.isEmpty)
    }

    @Test func mailsOfADeletedAccountAreLeftOut() {
        var gone = F.gmx
        gone.deleted = true
        let kept = F.mail("a"), dropped = F.mail("b", account: F.gmx), unknown = F.mail("c", account: F.own)
        let result = build([kept, dropped, unknown], accounts: [F.gmail, gone])
        #expect(result.unsorted.map(\.id) == [kept.key, unknown.key])
        #expect(result.unsorted[1].account == nil)
    }
}
