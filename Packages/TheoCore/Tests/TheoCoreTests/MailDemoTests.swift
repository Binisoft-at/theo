import Foundation
import Testing
@testable import TheoCore

@Suite("Mail demo")
struct MailDemoTests {
    typealias F = MailCoreFixture

    let messages = MailDemo.messages(now: MailCoreFixture.now)
    let analyses = MailDemo.analyses(now: MailCoreFixture.now)
    let settings = MailDemo.settings(now: MailCoreFixture.now)

    /// example.com, example.org, example.net or one of their subdomains.
    func isExample(_ address: String) -> Bool {
        let domain = address.hasPrefix("@") ? String(address.dropFirst()) : MailAddress(address: address).domain
        return ["example.com", "example.org", "example.net"].contains { domain == $0 || domain.hasSuffix("." + $0) }
    }

    @Test func onlyExampleDomainsAppear() {
        var addresses = settings.accounts.map(\.address) + settings.groups.flatMap(\.members)
        for m in messages {
            addresses += [m.from, m.replyTo].compactMap { $0?.address } + (m.to + m.cc).map(\.address) + [m.receivedAt]
            if let id = m.messageID { addresses.append(id) }
        }
        addresses += MailDemo.memory(now: F.now).compactMap(\.from)
        for rule in MailDemo.rules(now: F.now) where rule.matcher.kind != "subject" {
            addresses.append(rule.matcher.kind == "sender" ? rule.matcher.value : "@" + rule.matcher.value)
        }
        let strays = addresses.filter { !isExample($0) }
        #expect(strays.isEmpty, "\(strays)")
        let hosts = settings.accounts.map(\.host).filter { !$0.hasPrefix("imap.gmail") && !$0.hasPrefix("imap.gmx") }
        #expect(hosts.allSatisfy { isExample("x@" + $0) })
    }

    @Test func everyAnalysisBelongsToADemoMail() {
        let keys = Set(messages.map(\.key))
        #expect(keys.count == messages.count)
        #expect(Set(analyses.keys).isSubset(of: keys))
        #expect(analyses.values.allSatisfy { keys.contains($0.key) })
        #expect(messages.count >= 22)
        #expect(Set(settings.accounts.map(\.id)) == Set(messages.map(\.accountID)))
        #expect(settings.accounts.map(\.provider) == [.gmail, .gmx, .custom])
        #expect(settings.liveGroups.map(\.name) == ["Tutoring", "Work"])
        #expect(settings.liveGroups.map(\.members) == [["nachhilfe@example.org"], ["alex@example.net"]])
        #expect(settings.language == .german && !settings.instructions.isEmpty)
    }

    @Test func thePageShowsEverySection() {
        let result = MailSections.build(messages: messages, analyses: analyses, decisions: [:], rules: MailDemo.rules(now: F.now),
                                        accounts: settings.accounts, group: nil)
        #expect(result.unsorted.count == 2)
        #expect(result.ignored.count == 1)
        #expect(result.important.count >= 3 && result.normal.count >= 3 && result.other.count >= 3)
        #expect(result.important.count == 3)
        #expect(result.suggestions.count == 4)
        #expect(result.all.count == messages.count)
        #expect(result.all.allSatisfy { $0.account != nil })
        // The groups are the owner's own addresses: the tutoring alias and the work mailbox.
        let tutoring = settings.groups.first { $0.name == "Tutoring" }
        let filtered = MailSections.build(messages: messages, analyses: analyses, decisions: [:], rules: [], accounts: settings.accounts,
                                          group: tutoring)
        #expect(filtered.all.count == 3)
        #expect(filtered.all.allSatisfy { $0.message.receivedAt == "nachhilfe@example.org" })
        let work = settings.groups.first { $0.name == "Work" }
        let workMail = MailSections.build(messages: messages, analyses: analyses, decisions: [:], rules: [], accounts: settings.accounts,
                                          group: work)
        #expect(workMail.all.count == 3)
        #expect(workMail.all.allSatisfy { $0.message.accountID == MailDemo.gmxAccountID })
    }

    @Test func everyTopicHasAPageWithBundles() {
        let sections = MailSections.build(messages: messages, analyses: analyses, decisions: [:], rules: MailDemo.rules(now: F.now),
                                          accounts: settings.accounts, group: nil)
        let pages = MailPagesResult.build(sections)
        #expect(pages.topics.map(\.topic) == MailTopic.allCases)
        #expect(pages.important.count == 3 && pages.unsortedCount == 2 && pages.ignored.count == 1)
        #expect(!pages.moreSuggestions.isEmpty)
        #expect(pages.page(.finance).map { $0.count >= 4 && $0.importantCount == 1 } == true)
        let bundles = pages.topics.flatMap(\.bundles)
        for key in ["zahlfix", "paketblitz", "fruchtwerk", "seitenweise"] {
            #expect(bundles.contains { $0.id == key && (2...4).contains($0.entries.count) }, "\(key)")
        }
        // A bundle of only Other mail comes after the rest of its page.
        let orders = pages.page(.orders)?.bundles ?? []
        #expect(orders.last?.id == "fruchtwerk")
        #expect(analyses.values.allSatisfy { $0.topic != nil && !($0.sender ?? "").isEmpty })
        #expect(sections.unsorted.allSatisfy { $0.topicIsGuess })
        let ids = pages.pageIDs.map(\.rawValue)
        #expect(ids.first == "important" && ids.contains("finance"))
    }

    @Test func theDemoIsBelievable() {
        let addresses = Dictionary(uniqueKeysWithValues: settings.accounts.map { ($0.id, $0.address) })
        #expect(messages.contains { m in m.receivedAt != addresses[m.accountID] })
        #expect(messages.contains { $0.subject.contains("Nachhilfe") })
        #expect(messages.contains { $0.subject.lowercased().contains("slides") })
        #expect(messages.allSatisfy { $0.date <= F.now && $0.date > F.now.addingTimeInterval(-7 * 86400) })
        let tasks = analyses.values.compactMap(\.task)
        #expect(tasks.allSatisfy { ($0.deadline == nil || TaskSuggestion.validDay($0.deadline) != nil) && TaskSuggestion.powerHourSteps.contains($0.powerHours) })
        #expect(tasks.filter { $0.deadline != nil }.count == 3)
        #expect(analyses.values.allSatisfy { !$0.summary.isEmpty && !$0.reason.isEmpty && (0...1).contains($0.confidence) })
        #expect(messages.filter { $0.accountID == MailDemo.gmailAccountID }.contains { $0.gmailMessageID != nil })
        #expect(MailDemo.key("lesson") == messages.first { $0.subject.contains("Nachhilfe") }?.key)
    }

    @Test func oneQuestionIsOpen() {
        let questions = MailDemo.questions(now: F.now)
        #expect(questions.filter(\.isOpen).count == 1)
        #expect(questions.allSatisfy { (2...4).contains($0.options.count) })
        #expect(questions.allSatisfy { $0.mailKey.map { key in messages.contains { $0.key == key } } ?? true })
        let memory = MailDemo.memory(now: F.now)
        #expect(!memory.isEmpty && memory.allSatisfy { !$0.promptLine.isEmpty })
        #expect(Set(memory.map(\.id)).count == memory.count)
        let rules = MailDemo.rules(now: F.now)
        #expect(Set(rules.map(\.id)).count == rules.count)
        // The shots show a "Theo noticed" card too.
        let notices = MailPatterns.notices(memory: memory, rules: rules, dismissed: [], now: F.now)
        #expect(notices.count == 1)
        #expect(notices.first?.acceptTitle == "Always Other")
    }

    @Test func modelsAndUsageAreMadeUp() {
        let models = MailDemo.models(now: F.now)
        #expect(models.map(\.id).contains(settings.modelID ?? ""))
        #expect(models.allSatisfy { $0.id.hasPrefix("demo-") && $0.displayName.hasPrefix("Demo") })
        #expect(MailDemo.usage(now: F.now).requests > 0)
        let text = MailSync.encode(MailDemo.messages(now: F.now)) + MailSync.encode(settings) + MailSync.encode(models)
        let lower = text.lowercased()
        #expect(!["@gmail.com", "@googlemail.com", "@gmx.net", "@web.de"].contains(where: lower.contains))
    }
}
