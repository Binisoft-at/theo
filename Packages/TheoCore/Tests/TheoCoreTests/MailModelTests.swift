import Foundation
import Testing
@testable import TheoCore

@Suite("Mail model")
struct MailModelTests {
    typealias F = MailCoreFixture

    @Test func keysUseTheMessageIDElseTheUID() {
        #expect(MailKey.make(accountID: "acc-g", messageID: "<Ab.C@Mail.Example.org>", uidValidity: 3, uid: 9) == "acc-g|ab.c@mail.example.org")
        #expect(MailKey.make(accountID: "acc-g", messageID: " x@example.org ", uidValidity: 3, uid: 9) == "acc-g|x@example.org")
        #expect(MailKey.make(accountID: "acc-g", messageID: nil, uidValidity: 3, uid: 9) == "acc-g|uid:3:9")
        #expect(MailKey.make(accountID: "acc-g", messageID: "<>", uidValidity: 3, uid: 9) == "acc-g|uid:3:9")
    }

    @Test func keyHashesAreFNV1a() {
        #expect(MailKey.hash("") == "cbf29ce484222325")
        #expect(MailKey.hash("a") == "af63dc4c8601ec8c")
        #expect(MailKey.hash("foobar") == "85944171f73967e8")
        #expect(MailKey.hash("acc-g|demo@example.org") == "689a98c82e37217b")
        #expect(MailKey.hash("b").count == 16)
    }

    @Test func fetchedMailsBecomeMessages() {
        let fetched = FetchedMail(uid: 42, messageID: "Note-1@mail.example.org", gmailMessageID: 0x18d4_3e4e_053a_5f79, date: F.now,
                                  from: MailAddress(name: "Sam Example", address: "sam@example.org"), to: [MailAddress(address: "alex@example.com")],
                                  subject: "Hello", listID: "list.example.org", isAutomated: true, text: "Body")
        let m = MailMessage(fetched: fetched, account: F.gmail, uidValidity: 5)
        #expect(m.key == "acc-g|note-1@mail.example.org")
        #expect(m.messageID == "Note-1@mail.example.org")
        #expect(m.uid == 42 && m.uidValidity == 5)
        #expect(m.gmailMessageID == 0x18d4_3e4e_053a_5f79)
        #expect(m.receivedAt == "alex@example.com")
        #expect(m.sender?.address == "sam@example.org")
        #expect(m.isAutomated && m.listID == "list.example.org" && m.text == "Body")

        let undated = MailMessage(fetched: FetchedMail(uid: 1), account: F.gmail, uidValidity: 5, now: F.now)
        #expect(undated.date == F.now)
        // A mail dated years ahead would sit on top of its section for good: a day ahead at most.
        let ahead = MailMessage(fetched: FetchedMail(uid: 2, date: F.now.addingTimeInterval(400 * 86_400)), account: F.gmail,
                                uidValidity: 5, now: F.now)
        #expect(ahead.date == F.now.addingTimeInterval(86_400))
        #expect(undated.key == "acc-g|uid:5:1")
        #expect(undated.sender == nil)
    }

    @Test func theReceivingAddressPrefersDeliveredToThenOwnThenAliases() {
        func received(_ fetched: FetchedMail, _ account: MailAccount = MailCoreFixture.own) -> String {
            MailMessage(fetched: fetched, account: account, uidValidity: 1).receivedAt
        }
        #expect(received(FetchedMail(uid: 1, to: [MailAddress(address: "other@example.net")], deliveredTo: "tutor@example.org")) == "tutor@example.org")
        #expect(received(FetchedMail(uid: 1, deliveredTo: "GMX delivery to alex@example.net"), F.gmx) == "alex@example.net")
        #expect(received(FetchedMail(uid: 1, deliveredTo: "not an address")) == "hello@example.org")
        // The server wrote the mailbox itself after resolving an alias: the alias in To counts.
        #expect(received(FetchedMail(uid: 1, to: [MailAddress(address: "nachhilfe@example.org")], deliveredTo: "hello@example.org"))
                == "nachhilfe@example.org")
        #expect(received(FetchedMail(uid: 1, to: [MailAddress(address: "tutor@example.org"), MailAddress(address: "hello@example.org")])) == "hello@example.org")
        #expect(received(FetchedMail(uid: 1, to: [MailAddress(address: "friend@example.net")], cc: [MailAddress(address: "hello@example.org")])) == "hello@example.org")
        #expect(received(FetchedMail(uid: 1, to: [MailAddress(address: "list@example.net"), MailAddress(address: "tutor@example.org")])) == "tutor@example.org")
        #expect(received(FetchedMail(uid: 1, to: [MailAddress(address: "list@example.net")])) == "hello@example.org")
        #expect(received(FetchedMail(uid: 1)) == "hello@example.org")
    }

    @Test func aMailInTwoAccountsIsKeptOnce() {
        // Sent to two of the owner's addresses, or forwarded from one to the other.
        let a = MailMessage(key: "a|x@example.com", accountID: "a", messageID: "<X@example.com>", date: F.now, receivedAt: "")
        let b = MailMessage(key: "b|x@example.com", accountID: "b", messageID: "x@example.com", date: F.now, receivedAt: "")
        let lone = MailMessage(key: "b|uid:1:2", accountID: "b", date: F.now, receivedAt: "")
        #expect(MailMessage.withoutTwins([b, lone, a]).map(\.key) == [lone.key, a.key])
        #expect(MailMessage.withoutTwins([a, b]).map(\.key) == [a.key])
        #expect(MailBrain.pending(messages: MailMessage.withoutTwins([b, a]), analyses: [:], rules: []).map(\.key) == [a.key])
        // The copy already analysed (or decided on) stays, whichever account it is in.
        #expect(MailMessage.withoutTwins([a, b], rank: { $0 == b.key ? 1 : 0 }).map(\.key) == [b.key])
        // The one decided on beats the one only analysed.
        #expect(MailMessage.withoutTwins([a, b], rank: { $0 == a.key ? 1 : 2 }).map(\.key) == [b.key])
        #expect(MailMessage.withoutTwins([lone]).map(\.key) == [lone.key])
    }

    @Test func aDecisionOnTheOtherCopyHoldsForTheKeptOne() {
        // This device kept a's copy; another device listed only b's and the owner added its task.
        let a = MailMessage(key: "a|x@example.com", accountID: "a", messageID: "<X@example.com>", date: F.now, receivedAt: "")
        let lone = MailMessage(key: "a|uid:1:2", accountID: "a", date: F.now, receivedAt: "")
        let added = MailDecision(key: "b|x@example.com", task: .added, taskID: "T1", updatedAt: F.now)
        let filled = MailMessage.decisionsWithTwins([added.key: added], messages: [a, lone], accountIDs: ["a", "b"])
        #expect(filled[a.key]?.task == .added && filled[a.key]?.taskID == "T1")
        #expect(filled[lone.key] == nil)
        let analyses = [a.key: F.analysis(a, .important, task: TaskSuggestion(title: "Pay the invoice"))]
        // Matched by key alone, the kept copy would still offer the task.
        let byKey = MailSections.build(messages: [a], analyses: analyses, decisions: [added.key: added], rules: [], accounts: [], group: nil)
        #expect(byKey.important.first?.suggestion != nil)
        let sections = MailSections.build(messages: [a], analyses: analyses, decisions: filled, rules: [], accounts: [], group: nil)
        #expect(sections.important.map(\.message.key) == [a.key])
        #expect(sections.important.first?.suggestion == nil && sections.important.first?.decision?.task == .added)
        #expect(sections.unseenImportantCount(seenUntil: .distantPast) == 0)
        // Its own choice wins field by field; the other copy's fills what it left open.
        let moved = MailDecision(key: a.key, category: .other, updatedAt: F.now)
        let both = MailMessage.decisionsWithTwins([added.key: added, moved.key: moved], messages: [a], accountIDs: ["a", "b"])
        #expect(both[a.key]?.category == .other && both[a.key]?.task == .added)
        // A taken-back decision on the other copy counts for nothing.
        var undone = added
        undone.deleted = true
        #expect(MailMessage.decisionsWithTwins([added.key: undone], messages: [a], accountIDs: ["a", "b"])[a.key] == nil)
    }

    @Test func replyGoesToReplyToButTheSenderIsFrom() {
        let m = F.mail("a", from: "calendar@example.com", replyTo: "person@example.com")
        #expect(m.sender?.address == "calendar@example.com")
        #expect(m.replyAddress?.address == "person@example.com")
    }

    @Test func providersAreGuessedFromTheAddress() {
        // Only the domain counts, so the tests give just that.
        #expect(MailProvider.guess(address: " @Gmail.com ") == .gmail)
        #expect(MailProvider.guess(address: "@googlemail.com") == .gmail)
        #expect(MailProvider.guess(address: "@gmx.net") == .gmx)
        #expect(MailProvider.guess(address: "@gmx.at") == .gmx)
        #expect(MailProvider.guess(address: "@web.de") == .webDe)
        #expect(MailProvider.guess(address: "someone@example.org") == .custom)
        #expect(MailProvider.guess(address: "nobody") == .custom)
        #expect(MailProvider.gmail.defaultHost == "imap.gmail.com")
        #expect(MailProvider.webDe.defaultWebmail == "https://web.de/")
        #expect(MailProvider.custom.defaultHost == nil)
        #expect(MailProvider.allCases.filter(\.isGmail) == [.gmail])
    }

    @Test func newAccountsGetTheServerALabelAndAFreeColour() {
        let first = MailAccount.new(address: " Alex@Example.com ", provider: .gmail, now: F.now, existing: [], id: "a1")
        #expect(first.id == "a1")
        #expect(first.address == "alex@example.com" && first.username == "alex@example.com")
        #expect(first.label == "Gmail" && first.host == "imap.gmail.com" && first.port == 993)
        #expect(first.colorIndex == 0 && first.enabled && !first.deleted && first.updatedAt == F.now)

        let second = MailAccount.new(address: "work@example.com", provider: .gmail, now: F.now, existing: [first], id: "a2")
        #expect(second.label == "Gmail (work)")
        #expect(second.colorIndex == 1)

        let own = MailAccount.new(address: "hello@example.org", provider: .custom, now: F.now, existing: [first, second], id: "a3")
        #expect(own.label == "example.org" && own.host == "imap.example.org" && own.colorIndex == 2)

        var gone = second
        gone.deleted = true
        #expect(MailAccount.new(address: "x@example.net", provider: .gmx, now: F.now, existing: [first, gone], id: "a4").colorIndex == 1)
    }

    @Test func suggestionsKeepTheirDeadlineHonest() {
        #expect(TaskSuggestion(title: "Pay", deadline: "2026-12-27").deadlineDate(calendar: F.utc) == F.utc.date(from: DateComponents(year: 2026, month: 12, day: 27)))
        #expect(TaskSuggestion(title: "Pay", deadline: "2026-02-30").deadlineDate(calendar: F.utc) == nil)
        #expect(TaskSuggestion(title: "Pay", deadline: "27.12.2026").deadlineDate(calendar: F.utc) == nil)
        #expect(TaskSuggestion(title: "Pay").deadlineDate(calendar: F.utc) == nil)
        #expect(TaskSuggestion.validDay("2028-02-29") == "2028-02-29")
        #expect(TaskSuggestion.validDay("2027-02-29") == nil)
        #expect(TaskSuggestion.validDay("2026-13-01") == nil)
        #expect(TaskSuggestion.validDay("2026-1-01") == nil)
        #expect(TaskSuggestion.validDay(" 2026-12-01 ") == "2026-12-01")
        #expect(TaskSuggestion.validDay(nil) == nil)
    }

    @Test func powerHoursSnapToTheChips() {
        #expect(TaskSuggestion.nearestPowerHours(0.1) == 0.25)
        #expect(TaskSuggestion.nearestPowerHours(0.4) == 0.5)
        #expect(TaskSuggestion.nearestPowerHours(0.8) == 1)
        #expect(TaskSuggestion.nearestPowerHours(1.6) == 2)
        #expect(TaskSuggestion.nearestPowerHours(9) == 3)
        #expect(TaskSuggestion.nearestPowerHours(0) == 0.25)
        #expect(TaskSuggestion.nearestPowerHours(-2) == 0.25)
        #expect(TaskSuggestion.nearestPowerHours(.nan) == 0.25)
    }

    @Test func matchersMatchSendersDomainsSubjectsAndLists() {
        let m = F.mail("a", from: "news@letters.example.com", replyTo: "reply@example.net", subject: "AW: Mathe-Nachhilfe Termine",
                       listID: "Weekly.Example.com")
        #expect(MailMatcher.sender("News@Letters.example.com").matches(m))
        #expect(MailMatcher.sender("reply@example.net").matches(m))
        #expect(!MailMatcher.sender("news@example.com").matches(m))
        #expect(MailMatcher.domain("example.com").matches(m))
        #expect(MailMatcher.domain("@letters.example.com").matches(m))
        #expect(!MailMatcher.domain("ample.com").matches(m))
        #expect(MailMatcher.subject("nachhilfe").matches(m))
        #expect(MailMatcher.subject("Nachhilfe Termine").matches(m))
        #expect(!MailMatcher.subject("Termine Nachhilfe").matches(m))
        #expect(MailMatcher.listID("<weekly.example.com>").matches(m))
        #expect(!MailMatcher.listID("other.example.com").matches(m))
        #expect(!MailMatcher.sender("").matches(m))
        #expect(!MailMatcher.listID("weekly.example.com").matches(F.mail("b")))
    }

    @Test func matchersAreCleanedUp() {
        #expect(MailMatcher(kind: "sender", value: " mailto:<News@Example.com> ") == .sender("news@example.com"))
        #expect(MailMatcher(kind: "domain", value: "@Example.org.") == .domain("example.org"))
        #expect(MailMatcher(kind: "listID", value: "<List.Example.org>") == .listID("list.example.org"))
        #expect(MailMatcher(kind: "subject", value: "  Weekly   news ") == .subject("Weekly news"))
        #expect(MailMatcher(kind: "colour", value: "red") == nil)
        #expect(MailMatcher(kind: "sender", value: "  ") == nil)
        #expect(MailMatcher(kind: "sender", value: "News Desk <News@Example.com>") == .sender("news@example.com"))
        #expect(MailMatcher.subject("Café News").isSame(as: .subject("cafe news")))
        #expect(!MailMatcher.subject("News").isSame(as: .sender("news")))
        #expect(MailMatcher.domain("example.org").title == "Anything from example.org")
    }

    @Test func ignoreSuggestionsOfferSenderDomainListAndSubjectWords() {
        let newsletter = F.mail("a", from: "news@letters.example.com", subject: "Re: Weekly Digest: 12 new posts",
                                listID: "digest.example.com")
        #expect(MailMatcher.suggestions(for: newsletter) == [
            .sender("news@letters.example.com"), .domain("letters.example.com"), .listID("digest.example.com"),
            .subject("Weekly"), .subject("Weekly Digest")
        ])
        let person = F.mail("b", from: "friend@free.example.net", subject: "Für dich")
        #expect(MailMatcher.suggestions(for: person, freeMail: ["free.example.net"]) == [.sender("friend@free.example.net")])
        #expect(MailMatcher.suggestions(for: person) == [.sender("friend@free.example.net"), .domain("free.example.net")])
        let spread = F.mail("c", from: "shop@example.net", subject: "Angebote der Woche")
        #expect(MailMatcher.suggestions(for: spread) == [.sender("shop@example.net"), .domain("example.net"), .subject("Angebote")])
    }

    @Test func rulesGetIDsFromWhatTheyDo() {
        let a = MailRule(action: .ignore, matcher: .sender("News@Example.com"), now: F.now)
        let b = MailRule(action: .ignore, matcher: .sender("news@example.com"), now: F.now.addingTimeInterval(60))
        #expect(a.id == b.id)
        #expect(a.matcher == .sender("news@example.com"))
        #expect(a.id != MailRule(action: .other, matcher: .sender("news@example.com"), now: F.now).id)
        #expect(MailRule(action: .noTasks, matcher: .subject("Café"), now: F.now).id == MailRule(action: .noTasks, matcher: .subject("cafe"), now: F.now).id)
        #expect(a.title == "Ignore · From news@example.com")
        #expect(MailRule.Action.forCategory(.ignored) == .ignore)
        #expect(MailRule.Action.noTasks.category == nil)
    }

    @Test func groupsHoldAddressesAndDomains() {
        let group = MailGroup(id: "g", name: "Tutoring", members: ["Tutor@Example.org", "example.net", "@school.example.com", "nonsense", ""],
                              updatedAt: F.now)
        #expect(group.members == ["tutor@example.org", "@example.net", "@school.example.com"])
        // The mailbox it came to counts, never who sent it.
        #expect(group.contains(F.mail("a", account: F.gmx), account: F.gmx))
        #expect(!group.contains(F.mail("b", from: "tutor@example.org"), account: F.gmail))
        #expect(!group.contains(F.mail("c", from: "anyone@example.net"), account: F.gmail))
        #expect(MailGroup.member("mailto:<A@B.example>") == "a@b.example")
        #expect(MailGroup.member("two words@example.org") == nil)
        #expect(MailGroup.member("@") == nil)
        #expect(MailGroup.member("a@b") == nil)
    }

    @Test func memoryItemsReadAsOneLine() {
        let correction = MailMemoryItem(id: "1", kind: .correction, date: F.now, from: "News@Example.com", subject: "Weekly\nnews",
                                        aiCategory: .other, ownerCategory: .important, text: "they send the timetable")
        #expect(correction.promptLine == "Correction: from news@example.com, subject \"Weekly news\": you said other, owner says important — they send the timetable")
        let edited = MailMemoryItem(id: "2", kind: .taskEdited, date: F.now, from: "boss@example.com", subject: "Numbers",
                                    suggested: TaskSuggestion(title: "Reply"), final: TaskSuggestion(title: "Send numbers", deadline: "2026-12-30", powerHours: 1))
        #expect(edited.promptLine == "Task edited before adding: from boss@example.com, subject \"Numbers\": you suggested \"Reply\" (0.25 PH), owner made it \"Send numbers\" (due 2026-12-30, 1 PH)")
        let discarded = MailMemoryItem(id: "3", kind: .taskDiscarded, date: F.now, from: "shop@example.net",
                                       suggested: TaskSuggestion(title: "Pick up parcel", powerHours: 0.5), text: "Already done")
        #expect(discarded.promptLine == "Task suggestion discarded: from shop@example.net: \"Pick up parcel\" (0.5 PH) — Already done")
        #expect(MailMemoryItem(id: "4", kind: .note, date: F.now, text: "School mail is always important.").promptLine
                == "Owner's note: School mail is always important.")
        #expect(MailMemoryItem(id: "5", kind: .answer, date: F.now, text: "Newsletters: other").promptLine == "Owner's answer to your question: Newsletters: other")
        let added = MailMemoryItem(id: "6", kind: .taskAdded, about: F.mail("a", from: "sam@example.org", subject: "Bill"), date: F.now,
                                   suggested: TaskSuggestion(title: "Pay bill"))
        #expect(added.mailKey == F.mail("a").key)
        #expect(added.promptLine == "Task added as suggested: from sam@example.org, subject \"Bill\": \"Pay bill\" (0.25 PH)")
        let long = MailMemoryItem(id: "7", kind: .note, date: F.now, text: String(repeating: "word ", count: 200))
        #expect(long.promptLine.count <= 400)
        let moved = MailMemoryItem(id: "8", kind: .correction, about: F.mail("b", from: "Service@Zahlfix.example.com", subject: "Geld \"erhalten\""),
                                   date: F.now, aiTopic: .info, ownerTopic: .finance)
        #expect(moved.promptLine == "Topic correction: moved mail from service@zahlfix.example.com (\"Geld 'erhalten'\") from info to finance")
        let bare = MailMemoryItem(id: "9", kind: .correction, date: F.now, ownerTopic: .orders, text: "receipts")
        #expect(bare.promptLine == "Topic correction: moved a mail from no topic to orders — receipts")
        let both = MailMemoryItem(id: "10", kind: .correction, date: F.now, from: "a@example.com", aiCategory: .normal, ownerCategory: .other,
                                  aiTopic: .direct, ownerTopic: .promotions)
        #expect(both.promptLine == "Correction: from a@example.com: you said normal, owner says other, and moved it from direct to promotions")
    }

    @Test func questionsAreNotRepeated() {
        let sender = MailMatcher.sender("news@example.com")
        func question(_ id: String, _ text: String, _ effect: MailEffect, answered: Bool = false) -> MailQuestion {
            MailQuestion(id: id, text: text, options: [MailQuestionOption(label: "Yes", effect: effect), MailQuestionOption(label: "No", effect: .none)],
                         askedAt: MailCoreFixture.now, answeredAt: answered ? MailCoreFixture.now : nil)
        }
        let open = question("q1", "Newsletter from news: important?", .rule(.important, sender))
        #expect(MailQuestion.shouldAsk(question("q2", "Something else?", .instruction("x")), existing: [open]))
        #expect(!MailQuestion.shouldAsk(question("q3", "newsletter FROM news — important?", .instruction("y")), existing: [open]))
        #expect(!MailQuestion.shouldAsk(question("q4", "Other words", .rule(.important, sender)), existing: [question("q0", "Old", .rule(.important, sender), answered: true)]))
        let two = [open, question("q5", "Second?", .instruction("z"))]
        #expect(!MailQuestion.shouldAsk(question("q6", "Third?", .instruction("w")), existing: two))
        #expect(open.isOpen && !question("q7", "x", .none, answered: true).isOpen)
    }

    @Test func taskNotesSayWhereTheTaskCameFrom() {
        let m = F.mail("a", minutesAgo: 0, from: "sam@example.org", fromName: "Sam Example", subject: "Invoice 12")
        let notes = m.taskNotes(summary: "Pay 20 € by Friday.", suggestionNotes: "IBAN AT00 0000", calendar: F.utc)
        #expect(notes == "Pay 20 € by Friday.\nIBAN AT00 0000\nFrom: Sam Example <sam@example.org> · Subject: Invoice 12 · Received: 2026-12-23 04:26")
        #expect(m.taskNotes(summary: nil, calendar: F.utc) == "From: Sam Example <sam@example.org> · Subject: Invoice 12 · Received: 2026-12-23 04:26")
    }

    @Test func matchersAndEffectsStoreAsPlainJSON() {
        #expect(MailSync.encode(MailMatcher.domain("example.org")) == #"{"kind":"domain","value":"example.org"}"#)
        let effects: [MailEffect] = [.rule(.noTasks, .listID("list.example.org")), .instruction("Bills matter."), .none]
        let text = MailSync.encode(effects)
        #expect(text == #"[{"action":"noTasks","kind":"rule","matcher":{"kind":"listID","value":"list.example.org"}},{"kind":"instruction","text":"Bills matter."},{"kind":"none"}]"#)
        #expect(MailSync.decode([MailEffect].self, from: text) == effects)
        #expect(MailSync.decode(MailMatcher.self, from: #"{"kind":"colour","value":"red"}"#) == nil)
    }

    @Test func messagesKeepLargeGmailIDsExactly() {
        let m = F.mail("a", gmailID: 0xFFFF_FFFF_FFFF_FFF1)
        let back = MailSync.decode(MailMessage.self, from: MailSync.encode(m))
        #expect(back == m)
        #expect(back?.gmailMessageID == 0xFFFF_FFFF_FFFF_FFF1)
    }

    @Test func intervalsAndNames() {
        #expect(MailInterval.tenMinutes.seconds == 600)
        #expect(MailInterval.onOpen.seconds == nil)
        #expect(MailLanguage.german.promptName == "German")
        #expect(MailLanguage.mailLanguage.title == "The email's language")
        #expect(MailCategory.allCases.map(\.title) == ["Important", "Normal", "Other", "Ignored"])
        #expect(MailAnalysis.notAnalysed(key: "k", now: F.now).summary == "(not analysed)")
    }
}
