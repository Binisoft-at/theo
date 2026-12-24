import Foundation
import Testing
@testable import TheoCore

@Suite("Mail rules")
struct MailRulesTests {
    typealias F = MailCoreFixture

    @Test func ignoreBeatsImportantBeatsOtherBeatsNormal() {
        let m = F.mail("a", from: "news@letters.example.com", subject: "Weekly news", listID: "weekly.example.com")
        let normal = MailRule(action: .normal, matcher: .subject("weekly"), now: F.now)
        let other = MailRule(action: .other, matcher: .listID("weekly.example.com"), now: F.now)
        let important = MailRule(action: .important, matcher: .domain("example.com"), now: F.now)
        let ignore = MailRule(action: .ignore, matcher: .sender("news@letters.example.com"), now: F.now)
        #expect(MailRules.verdict(for: m, rules: []) == MailRules.Verdict())
        #expect(MailRules.verdict(for: m, rules: [normal]).forced == .normal)
        #expect(MailRules.verdict(for: m, rules: [normal, other]).forced == .other)
        #expect(MailRules.verdict(for: m, rules: [other, important, normal]).forced == .important)
        #expect(MailRules.verdict(for: m, rules: [important, ignore, other]).forced == .ignored)
        var deleted = ignore
        deleted.deleted = true
        #expect(MailRules.verdict(for: m, rules: [important, deleted]).forced == .important)
    }

    @Test func noTasksStandsOnItsOwn() {
        let m = F.mail("a", from: "shop@example.net")
        let noTasks = MailRule(action: .noTasks, matcher: .sender("shop@example.net"), now: F.now)
        #expect(MailRules.verdict(for: m, rules: [noTasks]) == MailRules.Verdict(forced: nil, noTasks: true))
        let other = MailRule(action: .other, matcher: .domain("example.net"), now: F.now)
        #expect(MailRules.verdict(for: m, rules: [noTasks, other]) == MailRules.Verdict(forced: .other, noTasks: true))
        #expect(MailRules.verdict(for: F.mail("b", from: "x@example.org"), rules: [noTasks]) == MailRules.Verdict())
    }

    @Test func addingACategoryRuleReplacesTheOppositeOne() {
        let later = F.now.addingTimeInterval(60)
        let important = MailRule(action: .important, matcher: .sender("news@example.com"), now: F.now)
        let noTasks = MailRule(action: .noTasks, matcher: .sender("news@example.com"), now: F.now)
        let ignore = MailRule(action: .ignore, matcher: .sender("News@example.com"), now: later)
        let rules = MailRules.adding(ignore, to: [important, noTasks], now: later)
        #expect(rules.count == 3)
        #expect(rules.first { $0.id == important.id }?.deleted == true)
        #expect(rules.first { $0.id == important.id }?.updatedAt == later)
        #expect(rules.first { $0.id == noTasks.id }?.deleted == false)
        #expect(rules.first { $0.id == ignore.id }?.deleted == false)
        #expect(MailRules.verdict(for: F.mail("a", from: "news@example.com"), rules: rules) == MailRules.Verdict(forced: .ignored, noTasks: true))

        #expect(MailRules.adding(ignore, to: rules, now: later.addingTimeInterval(60)) == rules)

        let back = MailRules.adding(MailRule(action: .important, matcher: .sender("news@example.com"), now: later.addingTimeInterval(60)),
                                    to: rules, now: later.addingTimeInterval(60))
        #expect(back.count == 3)
        #expect(back.first { $0.id == important.id }?.deleted == false)
        #expect(back.first { $0.id == ignore.id }?.deleted == true)
    }

    @Test func aChangeIsNewerThanTheVersionItReplaces() throws {
        // The owner flips a sender to Ignore and back within the same moment, or on a device whose
        // clock is behind the one that made the earlier change: every new version must still be
        // newer than the one this device knows, or the next merge brings the old one back.
        let ahead = F.now.addingTimeInterval(90)
        let important = MailRule(action: .important, matcher: .sender("news@example.com"), now: ahead)
        let ignore = MailRule(action: .ignore, matcher: .sender("news@example.com"), now: F.now)
        let flipped = MailRules.adding(ignore, to: [important], now: F.now)
        let gone = try #require(flipped.first { $0.id == important.id })
        #expect(gone.deleted && gone.updatedAt > important.updatedAt)
        #expect(MailSync.merge(flipped, [important]).first { $0.id == important.id }?.deleted == true)

        let back = MailRules.adding(MailRule(action: .important, matcher: .sender("news@example.com"), now: F.now), to: flipped, now: F.now)
        let revived = try #require(back.first { $0.id == important.id })
        #expect(!revived.deleted && revived.updatedAt > gone.updatedAt)
        #expect(MailSync.merge(back, flipped).first { $0.id == important.id }?.deleted == false)
        #expect(MailSync.merge(flipped, back).first { $0.id == important.id }?.deleted == false)
    }
}

@Suite("Theo noticed")
struct MailPatternsTests {
    typealias F = MailCoreFixture

    @Test func threeCorrectionsForOneSenderSuggestARule() {
        let memory = (1...3).map { F.correction("c\($0)", from: "news@example.com", to: .other) }
        let notices = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now)
        #expect(notices.count == 1)
        #expect(notices[0].id == "notice-other-sender-news@example.com")
        #expect(notices[0].text == "You moved 3 mails from news@example.com to Other. Always put mail from this sender there?")
        #expect(notices[0].acceptTitle == "Always Other")
        #expect(notices[0].rule.action == .other)
        #expect(notices[0].rule.matcher == .sender("news@example.com"))
        #expect(notices[0].rule.createdAt == F.now)
        #expect(notices[0].rule.id == MailRule.id(action: .other, matcher: .sender("news@example.com")))
    }

    @Test func ignoredMailSuggestsIgnoring() {
        let memory = (1...4).map { F.correction("c\($0)", from: "promo@example.net", to: .ignored) }
        let notice = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now).first
        #expect(notice?.rule.action == .ignore)
        #expect(notice?.text == "You ignored 4 mails from promo@example.net. Ignore mail from this sender from now on?")
    }

    @Test func twoAreNotAPatternAndOneMailCountsOnce() {
        let two = (1...2).map { F.correction("c\($0)", from: "news@example.com", to: .other) }
        #expect(MailPatterns.notices(memory: two, rules: [], dismissed: [], now: F.now).isEmpty)
        let sameMail = (1...3).map { F.correction("c\($0)", from: "news@example.com", to: .other, mail: "k-1") }
        #expect(MailPatterns.notices(memory: sameMail, rules: [], dismissed: [], now: F.now).isEmpty)
    }

    @Test func aChangeOfMindStopsTheNotice() {
        var memory = (1...3).map { F.correction("c\($0)", from: "news@example.com", to: .other, daysAgo: 3) }
        memory.append(F.correction("c4", from: "news@example.com", to: .important, daysAgo: 1))
        #expect(MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now).isEmpty)
    }

    @Test func severalSendersOfADomainSuggestADomainRule() {
        let memory = [F.correction("c1", from: "a@shop.example.org", to: .other), F.correction("c2", from: "b@shop.example.org", to: .other),
                      F.correction("c3", from: "c@shop.example.org", to: .other)]
        let notices = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now)
        #expect(notices.map(\.id) == ["notice-other-domain-shop.example.org"])
        #expect(notices[0].text == "You moved 3 mails from @shop.example.org to Other. Always put mail from this domain there?")
        // On a free mail domain the senders are strangers to each other: no domain rule.
        #expect(MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now, freeMail: ["shop.example.org"]).isEmpty)
        #expect(MailMatcher.freeMailDomains.isSuperset(of: ["gmail.com", "gmx.net", "web.de", "outlook.com"]))
    }

    @Test func discardedSuggestionsSuggestNoTasks() {
        let memory = (1...3).map {
            MailMemoryItem(id: "d\($0)", kind: .taskDiscarded, date: F.now, mailKey: "k\($0)", from: "parcel@example.com",
                           suggested: TaskSuggestion(title: "Pick up"))
        }
        let notices = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now)
        #expect(notices.map(\.id) == ["notice-noTasks-sender-parcel@example.com"])
        #expect(notices[0].rule.action == .noTasks)
        #expect(notices[0].text == "You discarded 3 task suggestions for mails from parcel@example.com. Stop suggesting tasks for them?")
    }

    @Test func aTaskAddedSinceTheDiscardsStopsTheNotice() {
        var memory = (1...3).map {
            MailMemoryItem(id: "d\($0)", kind: .taskDiscarded, date: F.now.addingTimeInterval(-3 * 86400), mailKey: "k\($0)",
                           from: "parent@example.org", suggested: TaskSuggestion(title: "Antworten"))
        }
        memory.append(MailMemoryItem(id: "a1", kind: .taskAdded, date: F.now.addingTimeInterval(-86400), mailKey: "k9", from: "parent@example.org",
                                     suggested: TaskSuggestion(title: "Termin bestätigen")))
        #expect(MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now).isEmpty)
        for i in 1...2 {
            memory.append(MailMemoryItem(id: "late\(i)", kind: .taskDiscarded, date: F.now.addingTimeInterval(Double(-i) * 60),
                                         mailKey: "k1\(i)", from: "parent@example.org", suggested: TaskSuggestion(title: "Antworten")))
            #expect(MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now).isEmpty)
        }
        memory.append(MailMemoryItem(id: "late3", kind: .taskDiscarded, date: F.now, mailKey: "k13", from: "parent@example.org",
                                     suggested: TaskSuggestion(title: "Antworten")))
        let notices = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now)
        #expect(notices.map(\.rule.action) == [.noTasks])
        #expect(notices.first?.text.hasPrefix("You discarded 3 task suggestions") == true)
    }

    @Test func existingRulesAndDismissedNoticesAreSkipped() {
        let memory = (1...3).map { F.correction("c\($0)", from: "news@shop.example.org", to: .other) }
        let notice = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now)[0]
        #expect(MailPatterns.notices(memory: memory, rules: [notice.rule], dismissed: [], now: F.now).isEmpty)
        let domainRule = MailRule(action: .other, matcher: .domain("example.org"), now: F.now)
        #expect(MailPatterns.notices(memory: memory, rules: [domainRule], dismissed: [], now: F.now).isEmpty)
        let otherAction = MailRule(action: .ignore, matcher: .sender("news@shop.example.org"), now: F.now)
        #expect(MailPatterns.notices(memory: memory, rules: [otherAction], dismissed: [], now: F.now).count == 1)
        #expect(MailPatterns.notices(memory: memory, rules: [], dismissed: [notice.id], now: F.now).isEmpty)
        var deleted = memory
        deleted[0].deleted = true
        #expect(MailPatterns.notices(memory: deleted, rules: [], dismissed: [], now: F.now).isEmpty)
    }

    @Test func noticesComeMostCorrectionsFirst() {
        let memory = (1...3).map { F.correction("a\($0)", from: "a@example.com", to: .other) }
            + (1...5).map { F.correction("b\($0)", from: "b@example.net", to: .important) }
        let notices = MailPatterns.notices(memory: memory, rules: [], dismissed: [], now: F.now)
        #expect(notices.map(\.rule.matcher) == [.sender("b@example.net"), .sender("a@example.com")])
        #expect(notices[0].text == "You marked 5 mails from b@example.net as important. Always treat mail from this sender as important?")
    }
}
