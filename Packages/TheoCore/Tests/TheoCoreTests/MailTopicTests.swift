import Foundation
import Testing
@testable import TheoCore

@Suite("Mail topics")
struct MailTopicTests {
    typealias F = MailCoreFixture

    func guess(_ subject: String, text: String = "", from: String = "service@shop.example.com", name: String? = nil,
               automated: Bool = true, listID: String? = nil) -> MailTopic {
        MailTopic.guess(F.mail("g", from: from, fromName: name, subject: subject, text: text, listID: listID, automated: automated))
    }

    @Test func topicsHaveTitlesSymbolsAndDefinitions() {
        #expect(MailTopic.allCases.map(\.rawValue) == ["direct", "planning", "finance", "orders", "info", "promotions"])
        #expect(MailTopic.allCases.map(\.title) == ["Direct", "Planning", "Finance", "Orders", "Info", "Promotions"])
        #expect(MailTopic.allCases.map(\.symbol) == ["person.fill", "calendar", "creditcard.fill", "shippingbox.fill", "info.circle.fill", "tag.fill"])
        #expect(MailTopic.finance.id == "finance")
        #expect(MailTopic.allCases.allSatisfy { !$0.promptDefinition.isEmpty && !$0.promptDefinition.contains("\n") })
    }

    @Test func offersOnAutomatedMailArePromotions() {
        #expect(guess("-50 % auf alles – nur heute!") == .promotions)
        #expect(guess("Nur bis Sonntag: Rabatt auf Hörbücher") == .promotions)
        #expect(guess("Exclusive offer for you", listID: "deals.shop.example.com") == .promotions)
        #expect(guess("Your weekly picks", text: "Save 20% on everything with this coupon.") == .promotions)
        #expect(guess("Unsere Winterangebote sind da") == .promotions)
        // A person's offer is no promotion.
        #expect(guess("Angebot für die Küche", from: "tischlerei.mair@example.org", name: "Karl Mair", automated: false) == .direct)
    }

    @Test func moneyIsFinance() {
        #expect(guess("Ihre Stromrechnung Dezember") == .finance)
        #expect(guess("Your invoice INV-2207 is ready") == .finance)
        #expect(guess("Zahlungserinnerung") == .finance)
        #expect(guess("Ihr Kontoauszug ist bereit") == .finance)
        #expect(guess("Neue Nachricht", from: "service@zahlfix.example.com", name: "Beispielbank") == .finance)
        #expect(guess("Lastschrift angekündigt") == .finance)
        #expect(guess("Your refund has been processed") == .finance)
        #expect(guess("Your receipt from Fruchtwerk", text: "Total: 4,99 €") == .finance)
        // A receipt without an amount is about a purchase.
        #expect(guess("Your receipt from Fruchtwerk", text: "Thanks for your purchase.") == .orders)
        // The subject comes first: an invoice for an order is about money.
        #expect(guess("Rechnung zu Ihrer Bestellung 4411") == .finance)
    }

    @Test func purchasesAndParcelsAreOrders() {
        #expect(guess("Deine Bestellung ist eingegangen") == .orders)
        #expect(guess("Your order has shipped") == .orders)
        #expect(guess("Dein Paket kommt morgen") == .orders)
        #expect(guess("Sendungsverfolgung: 00340 4321") == .orders)
        #expect(guess("Your delivery is on its way") == .orders)
        #expect(guess("Retourenbestätigung") == .orders)
        // The subject decides before the text: payment words further down don't make it finance.
        #expect(guess("Ihre Bestellung 4411", text: "Zahlungsart: Rechnung. Betrag 24,90 €") == .orders)
    }

    @Test func appointmentsArePlanning() {
        #expect(guess("Einladung zum Elternabend") == .planning)
        #expect(guess("Meeting moved to Thursday") == .planning)
        #expect(guess("Terminerinnerung für Montag") == .planning)
        #expect(guess("Ihr Zahnarzttermin am Montag") == .planning)
        #expect(guess("Your booking is confirmed") == .planning)
        #expect(guess("Reservierungsbestätigung") == .planning)
        #expect(guess("Invitation: Team planning, Monday 10:00") == .planning)
        // Words in the text count too, after the subject's.
        #expect(guess("Kurze Info", text: "Die Veranstaltung wird verschoben.") == .planning)
    }

    @Test func peopleAreDirectAndMachinesInfo() {
        #expect(guess("Kurze Frage zum Wochenende", from: "tobias.weber@example.net", name: "Tobias Weber", automated: false) == .direct)
        #expect(guess("Hi there", from: "friend@example.org", automated: false) == .direct)
        #expect(guess("Your account", from: "noreply@service.example.com", automated: false) == .info)
        #expect(guess("Status", from: "do-not-reply@service.example.com", automated: false) == .info)
        #expect(guess("Weekly digest", from: "news@example.com", automated: false, listID: "digest.example.com") == .info)
        #expect(guess("Neue Anmeldung bei deinem Konto") == .info)
        #expect(guess("Anna hat deinen Beitrag kommentiert") == .info)
        // An empty mail without a sender is info.
        let bare = MailMessage(key: "k", accountID: "a", date: F.now, receivedAt: "alex@example.com", isAutomated: true)
        #expect(MailTopic.guess(bare) == .info)
    }

    @Test func wordsMatchByStartInsideOrWhole() {
        let list = MailTopicWords.List(["bestell", "*rechnung", "=sale"])
        #expect(list.matches(["bestellbestatigung"]))
        #expect(list.matches(["stromrechnung"]))
        #expect(list.matches(["sale"]))
        #expect(!list.matches(["salesforce", "nachbestellen"]))
        #expect(MailTopicWords.hasAmount("Betrag: 84,20 €") && MailTopicWords.hasAmount("Total $9.99") && MailTopicWords.hasAmount("EUR 12"))
        #expect(!MailTopicWords.hasAmount("Order 12.2026"))
        #expect(MailTopicWords.hasPercent("-50 % auf alles") && MailTopicWords.hasPercent("20% off"))
        #expect(MailTopicWords.isMachineSender("no_reply@example.com") && !MailTopicWords.isMachineSender("petra@example.com"))
    }
}

@Suite("Mail topics in stored data")
struct MailTopicStorageTests {
    typealias F = MailCoreFixture

    @Test func analysesFromBeforeTopicsStillRead() throws {
        let old = MailAnalysis(key: "k1", category: .important, confidence: 0.9, summary: "s", reason: "r",
                               task: TaskSuggestion(title: "Pay"), analyzedAt: F.now)
        let text = MailSync.encode(old)
        #expect(!text.contains("topic") && !text.contains("sender"))
        let back = try #require(MailSync.decode(MailAnalysis.self, from: text))
        #expect(back == old && back.topic == nil && back.sender == nil)

        let modern = MailAnalysis(key: "k2", category: .normal, topic: .finance, sender: "Zahlfix", analyzedAt: F.now)
        let modernText = MailSync.encode(modern)
        #expect(modernText.contains(#""sender":"Zahlfix""#) && modernText.contains(#""topic":"finance""#))
        #expect(MailSync.decode(MailAnalysis.self, from: modernText) == modern)

        // A topic of a later version reads as none; the rest of the analysis stays.
        let newer = try #require(MailSync.decode(MailAnalysis.self, from: modernText.replacingOccurrences(of: #""topic":"finance""#,
                                                                                                    with: #""topic":"travel""#)))
        #expect(newer.topic == nil && newer.sender == "Zahlfix" && newer.category == .normal)
        // What was required still is.
        #expect(MailSync.decode(MailAnalysis.self, from: modernText.replacingOccurrences(of: #""key":"k2","#, with: "")) == nil)
        // A whole list keeps every analysis.
        let list = MailSync.decode([MailAnalysis].self, from: "[" + modernText.replacingOccurrences(of: "finance", with: "travel") + "," + text + "]")
        #expect(list?.map(\.key) == ["k2", "k1"])
    }

    @Test func decisionsAndMemoryFromBeforeTopicsStillRead() throws {
        let old = MailDecision(key: "k", category: .other, task: .added, taskID: "t1", updatedAt: F.now)
        let text = MailSync.encode(old)
        #expect(!text.contains("topic"))
        #expect(MailSync.decode(MailDecision.self, from: text) == old)
        let moved = MailDecision(key: "k", topic: .orders, updatedAt: F.now)
        #expect(MailSync.decode(MailDecision.self, from: MailSync.encode(moved)) == moved)
        let unknown = MailSync.encode(moved).replacingOccurrences(of: #""topic":"orders""#, with: #""topic":"travel""#)
        let read = try #require(MailSync.decode(MailDecision.self, from: unknown))
        #expect(read.topic == nil && read.key == "k")

        let item = MailMemoryItem(id: "m1", kind: .correction, date: F.now, from: "a@example.com", subject: "Hi",
                                  aiCategory: .normal, ownerCategory: .other)
        let itemText = MailSync.encode(item)
        #expect(!itemText.contains("Topic"))
        #expect(MailSync.decode(MailMemoryItem.self, from: itemText) == item)
        let topicMove = MailMemoryItem(id: "m2", kind: .correction, date: F.now, aiTopic: .info, ownerTopic: .finance)
        let moveText = MailSync.encode(topicMove)
        #expect(MailSync.decode(MailMemoryItem.self, from: moveText) == topicMove)
        let later = try #require(MailSync.decode(MailMemoryItem.self, from: moveText.replacingOccurrences(of: #""aiTopic":"info""#,
                                                                                                   with: #""aiTopic":"travel""#)))
        #expect(later.aiTopic == nil && later.ownerTopic == .finance)
    }

    @Test func twinsShareTheTopicTheOwnerChose() {
        let a = F.mail("a", messageID: "same@mail.example.org"), b = F.mail("a", account: F.gmx, messageID: "same@mail.example.org")
        let decisions = [b.key: MailDecision(key: b.key, topic: .finance, updatedAt: F.now),
                         a.key: MailDecision(key: a.key, category: .other, updatedAt: F.now)]
        let merged = MailMessage.decisionsWithTwins(decisions, messages: [a], accountIDs: [F.gmail.id, F.gmx.id])
        #expect(merged[a.key]?.category == .other && merged[a.key]?.topic == .finance)
    }
}

@Suite("Mail groups of your own addresses")
struct MailOwnerGroupTests {
    typealias F = MailCoreFixture

    func message(account: MailAccount = MailCoreFixture.own, from: String = "parent@example.org", receivedAt: String? = nil,
                 to: [String] = [], cc: [String] = []) -> MailMessage {
        MailMessage(key: account.id + "|" + UUID().uuidString, accountID: account.id, date: F.now, from: MailAddress(address: from),
                    to: to.map { MailAddress(address: $0) }, cc: cc.map { MailAddress(address: $0) },
                    receivedAt: receivedAt ?? account.address)
    }

    @Test func aGroupHoldsMailSentToItsAddresses() {
        let tutoring = MailGroup(id: "g", name: "Tutoring", members: ["tutoring@example.org"], updatedAt: F.now)
        #expect(tutoring.contains(message(receivedAt: "Tutoring@Example.org"), account: F.own))
        #expect(tutoring.contains(message(to: ["tutoring@example.org"]), account: F.own))
        #expect(tutoring.contains(message(to: ["hello@example.org"], cc: ["tutoring@example.org"]), account: F.own))
        #expect(!tutoring.contains(message(), account: F.own))
        // Who sent it doesn't count.
        #expect(!tutoring.contains(message(from: "tutoring@example.org"), account: F.own))

        // An account's own address takes all of its mail, whatever alias it came to.
        let work = MailGroup(id: "w", name: "Work", members: [F.gmx.address], updatedAt: F.now)
        #expect(work.contains(message(account: F.gmx, receivedAt: "alias@example.net"), account: F.gmx))
        #expect(!work.contains(message(account: F.gmx, receivedAt: "alias@example.net"), account: nil))
        #expect(!work.contains(message(account: F.gmail), account: F.gmail))

        let domain = MailGroup(id: "d", name: "Own", members: ["@example.org"], updatedAt: F.now)
        #expect(domain.contains(message(receivedAt: "info@shop.example.org"), account: nil))
        #expect(domain.contains(message(account: F.gmail, to: ["me@example.org"]), account: F.gmail))
        #expect(!domain.contains(message(account: F.gmail, from: "x@example.org", receivedAt: "a@myexample.org"), account: F.gmail))
        #expect(!MailGroup(id: "e", name: "Empty", updatedAt: F.now).contains(message(), account: F.own))
    }

    @Test func aGroupFrom125KeepsHoldingItsSenders() throws {
        // 1.25 wrote groups without "own": their members are senders, and stay so.
        let text = #"{"deleted":false,"id":"g","members":["parent@example.org","@school.example.com"],"name":"Nachhilfe","updatedAt":"2026-12-01T10:00:00.000Z"}"#
        let old = try #require(MailSync.decode(MailGroup.self, from: text))
        #expect(!old.ownAddresses)
        #expect(old.contains(message(from: "parent@example.org"), account: F.own))
        #expect(old.contains(message(from: "teacher@school.example.com"), account: F.own))
        #expect(!old.contains(message(from: "x@example.com", to: ["parent@example.org"]), account: F.own))
        // A new group says so, and an older version's copy without it doesn't win.
        let mine = MailGroup(id: "g", name: "Nachhilfe", members: ["tutoring@example.org"], updatedAt: old.updatedAt)
        #expect(mine.ownAddresses && MailSync.encode(mine).contains(#""own":true"#))
        var stripped = mine
        stripped.ownAddresses = false
        #expect(MailSync.merge([stripped], [mine]).first?.ownAddresses == true)
        #expect(MailSync.merge([mine], [stripped]).first?.ownAddresses == true)

        // Claude hears of them as sender groups.
        let settings = MailSettings(accounts: [F.own], groups: [old, MailGroup(id: "w", name: "Work", members: ["work@example.org"],
                                                                                updatedAt: F.now)])
        let block = MailBrain.memoryBlock(settings: settings, rules: [], memory: [], today: F.now, calendar: F.utc)
        #expect(block.contains("address groups (mail to these addresses is about the group's matter):\n- Work: work@example.org"))
        #expect(block.contains("sender groups (senders that belong together; the name says what about):\n- Nachhilfe: parent@example.org, @school.example.com"))
    }

    @Test func yourAddressesAreTheAccountsThenWhatMailCameTo() {
        var gone = F.gmx
        gone.deleted = true
        var messages = (0..<3).map { _ in message(receivedAt: "tutoring@example.org") }
        messages += [message(receivedAt: "Alias@Example.org"), message(receivedAt: "alias@example.org"), message(receivedAt: "hello@example.org"),
                     message(receivedAt: ""),
                     message(account: F.gmx, receivedAt: "old@example.net")]
        messages += (0..<35).map { i in message(account: F.gmail, receivedAt: "a\(i)@example.com") }
        let known = MailOwnerAddresses.known(accounts: [F.own, gone, F.gmail], messages: messages)
        #expect(Array(known.prefix(5)) == ["hello@example.org", "alex@example.com", "tutoring@example.org", "alias@example.org",
                                           "a0@example.com"])
        #expect(!known.contains("old@example.net") && !known.contains(""))
        #expect(known.count == 2 + 30)
        #expect(Set(known).count == known.count)
        #expect(MailOwnerAddresses.known(accounts: [], messages: []).isEmpty)
    }
}

@Suite("Mail senders")
struct MailSendersTests {
    typealias F = MailCoreFixture

    func from(_ address: String, _ name: String? = nil) -> MailMessage {
        F.mail("s", from: address, fromName: name)
    }

    @Test func fallbackNamesDropTheNoise() {
        #expect(MailSenders.fallbackName(from("service@zahlfix.example.com", "Service Zahlfix")) == "Zahlfix")
        #expect(MailSenders.fallbackName(from("team@fruchtwerk.example.com", "Dein Fruchtwerk-Team")) == "Fruchtwerk")
        #expect(MailSenders.fallbackName(from("news@paketblitz.example.com", "\u{201E}Paketblitz\u{201C} | Newsletter")) == "Paketblitz")
        #expect(MailSenders.fallbackName(from("doc@planit.example.com", "Petra Lang via Planit")) == "Petra Lang")
        #expect(MailSenders.fallbackName(from("calendar@team.example.com", "Martin Roth (Calendar)")) == "Martin Roth")
        #expect(MailSenders.fallbackName(from("j.novak@example.org", "J.Novak")) == "J.Novak")
        #expect(MailSenders.fallbackName(from("shop@buecherwurm.example.com", "Bücherwurm.de")) == "Bücherwurm")
        // Nothing left of the name, a name that is an address, or no name: the organisation in the domain.
        #expect(MailSenders.fallbackName(from("info@lernzentrum.example.org", "Info")) == "Lernzentrum")
        #expect(MailSenders.fallbackName(from("noreply@zahlfix.de", "noreply@zahlfix.de")) == "Zahlfix")
        #expect(MailSenders.fallbackName(from("noreply@mail.example-shop.com")) == "Example-shop")
        #expect(MailSenders.fallbackName(from("billing@zahlfix.co.uk")) == "Zahlfix")
        // Free mail: the name in the address.
        #expect(MailSenders.fallbackName(from("petra.lang@gmail.com")) == "Petra Lang")
        #expect(MailSenders.fallbackName(from("p_lang87+shop@gmx.de", "Info")) == "P Lang")
        #expect(MailSenders.fallbackName(from("12345@web.de")) == "12345@web.de")
        // Never empty.
        #expect(MailSenders.fallbackName(from("undisclosed")) == "undisclosed")
        let nobody = MailMessage(key: "k", accountID: "a", date: F.now, receivedAt: "alex@example.com")
        #expect(MailSenders.fallbackName(nobody) == "Unknown")
    }

    @Test func keysBundleOneSenderAcrossItsAddresses() {
        let de = from("service@zahlfix.de"), com = from("news@mail.zahlfix.com")
        #expect(MailSenders.key(name: "Zahlfix", message: de) == "zahlfix")
        #expect(MailSenders.key(name: " ZAHLFIX ", message: com) == "zahlfix")
        #expect(MailSenders.key(name: "Bücherwurm", message: de) == "bucherwurm")
        #expect(MailSenders.key(name: nil, message: com) == "zahlfix.com")
        #expect(MailSenders.key(name: "  ", message: from("a@news.zahlfix.de")) == "zahlfix.de")
        #expect(MailSenders.key(name: nil, message: from("x@shop.example.co.uk")) == "example.co.uk")
        #expect(MailSenders.key(name: nil, message: from("x@post.zahlfix.co.at")) == "zahlfix.co.at")
        #expect(MailSenders.key(name: nil, message: from("x@id.fruchtwerk.example.com")) == "fruchtwerk.example.com")
        #expect(MailSenders.key(name: nil, message: from("Petra.Lang@gmail.com")) == "petra.lang@gmail.com")
        let entry = MailEntry(message: de, account: nil, category: .normal, analysis: MailAnalysis(key: de.key, category: .normal, sender: "Zahlfix",
                                                                                                  analyzedAt: F.now),
                              suggestion: nil, decision: nil)
        #expect(MailSenders.key(for: entry) == "zahlfix")
        var keyed = entry
        keyed.senderKey = "zahlfix.de"
        #expect(MailSenders.key(for: keyed) == "zahlfix.de")
        #expect(MailSenders.registrableDomain("zahlfix.de") == "zahlfix.de")
        #expect(MailSenders.registrableDomain("localhost") == "localhost")
    }

    @Test func knownNamesComeMostFrequentFirst() {
        let mails = [from("a@zahlfix.de"), from("b@zahlfix.de"), from("c@mail.zahlfix.com"), from("d@fruchtwerk.example.com"),
                     from("e@zahlfix.de"), from("f@buecherwurm.example.com"), from("g@lernzentrum.example.org")]
            .enumerated().map { index, m -> MailMessage in
                var copy = m
                copy.key = "k\(index)"
                return copy
            }
        var gone = MailAnalysis(key: "k6", category: .other, sender: "Lernzentrum", analyzedAt: F.now)
        gone.deleted = true
        let analyses = [
            MailAnalysis(key: "k0", category: .normal, sender: "Zahlfix", analyzedAt: F.now),
            MailAnalysis(key: "k1", category: .normal, sender: "Zahlfix", analyzedAt: F.now),
            MailAnalysis(key: "k2", category: .normal, sender: "zahlfix", analyzedAt: F.now),
            MailAnalysis(key: "k3", category: .other, sender: "Fruchtwerk", analyzedAt: F.now),
            MailAnalysis(key: "k4", category: .other, sender: nil, analyzedAt: F.now),
            MailAnalysis(key: "k5", category: .other, sender: " Bücherwurm\n", analyzedAt: F.now),
            gone,
            MailAnalysis(key: "elsewhere", category: .other, sender: "Stranger", analyzedAt: F.now)
        ]
        let known = MailSenders.knownNames(analyses: analyses, messages: mails)
        #expect(known.map(\.name) == ["Zahlfix", "Bücherwurm", "Fruchtwerk"])
        #expect(known.map(\.from) == ["zahlfix.de", "buecherwurm.example.com", "fruchtwerk.example.com"])
        #expect(MailSenders.knownNames(analyses: analyses, messages: mails, limit: 1).map(\.name) == ["Zahlfix"])
        #expect(MailSenders.knownNames(analyses: [], messages: mails).isEmpty)
    }
}

@Suite("Mail pages")
struct MailPagesTests {
    typealias F = MailCoreFixture

    func sections(_ messages: [MailMessage], analyses: [MailAnalysis], decisions: [MailDecision] = [],
                  rules: [MailRule] = []) -> MailSectionsResult {
        MailSections.build(messages: messages, analyses: Dictionary(uniqueKeysWithValues: analyses.map { ($0.key, $0) }),
                           decisions: Dictionary(uniqueKeysWithValues: decisions.map { ($0.key, $0) }), rules: rules,
                           accounts: [F.gmail], group: nil)
    }

    @Test func onlyMailThatWillBeSortedWaitsForIt() {
        let new = F.mail("new", minutesAgo: 5), old = F.mail("old", minutesAgo: 9000)
        // A rule put the old one in Other; only the newest mails ever go to Claude.
        let rule = MailRule(id: "r", matcher: .sender(old.from?.address ?? ""), action: .other, createdAt: F.now, updatedAt: F.now)
        let result = sections([new, old], analyses: [], rules: [rule])
        #expect(MailPagesResult.build(result).unsortedCount == 2)
        #expect(MailPagesResult.build(result, sortable: [new.key]).unsortedCount == 1)
        #expect(MailDecision(key: "k", updatedAt: F.now).choosesNothing)
        #expect(!MailDecision(key: "k", topic: .finance, updatedAt: F.now).choosesNothing)
    }

    @Test func topicPagesBundleMailBySender() throws {
        let task = TaskSuggestion(title: "Pay")
        let bill = F.mail("bill", minutesAgo: 50, from: "billing@zahlfix.example.com")
        let paid = F.mail("paid", minutesAgo: 10, from: "service@zahlfix.example.com")
        let statement = F.mail("statement", minutesAgo: 30, from: "service@bank.example.com")
        let receipt = F.mail("receipt", minutesAgo: 5, from: "no_reply@fruchtwerk.example.com")
        let receipt2 = F.mail("receipt2", minutesAgo: 70, from: "no_reply@fruchtwerk.example.com")
        let parcel = F.mail("parcel", minutesAgo: 60, from: "noreply@paketblitz.example.com")
        let friend = F.mail("friend", minutesAgo: 1, from: "tobias@example.net", subject: "Samstag?")
        let deals = F.mail("deals", minutesAgo: 2, from: "deals@shop.example.com")
        let analyses = [
            F.analysis(bill, .important, task: task, topic: .finance, sender: "Zahlfix"),
            F.analysis(paid, .other, topic: .finance, sender: "Zahlfix"),
            F.analysis(statement, .normal, task: task, topic: .finance, sender: "Beispielbank"),
            F.analysis(receipt, .other, topic: .orders, sender: "Fruchtwerk"),
            F.analysis(receipt2, .other, topic: .orders, sender: "Fruchtwerk"),
            F.analysis(parcel, .normal, topic: .orders, sender: "Paketblitz"),
            F.analysis(deals, .other, topic: .promotions, sender: "Deals")
        ]
        let rules = [MailRule(action: .ignore, matcher: .domain("shop.example.com"), now: F.now)]
        let built = sections([bill, paid, statement, receipt, receipt2, parcel, friend, deals], analyses: analyses, rules: rules)
        let pages = MailPagesResult.build(built)

        #expect(pages.important.map(\.id) == [bill.key])
        #expect(pages.ignored.map(\.id) == [deals.key])
        // Only pages with mail, in the topics' order; ignored mail is on none.
        #expect(pages.topics.map(\.topic) == [.direct, .finance, .orders])
        #expect(pages.pageIDs == [.important, .topic(.direct), .topic(.finance), .topic(.orders)])
        #expect(pages.page(.promotions) == nil)
        #expect(pages.unsortedCount == 1)
        #expect(pages.page(.direct)?.bundles.first?.entries.first?.topicIsGuess == true)

        let finance = try #require(pages.page(.finance))
        #expect(finance.count == 3 && finance.importantCount == 1 && finance.id == "finance")
        // The important mail is on its topic's page too; its sender's bundle comes first.
        #expect(finance.bundles.map(\.id) == ["zahlfix", "beispielbank"])
        #expect(finance.bundles.first?.entries.map(\.id) == [paid.key, bill.key])
        #expect(finance.bundles.first?.name == "Zahlfix" && finance.bundles.first?.importantCount == 1)
        #expect(finance.bundles.first?.newest == paid.date)

        // A bundle of only Other mail goes last, even when it is newer.
        let orders = pages.page(.orders)
        #expect(orders?.bundles.map(\.id) == ["paketblitz", "fruchtwerk"])
        #expect(orders?.bundles.last?.entries.map(\.id) == [receipt.key, receipt2.key])

        // Suggestions outside Important are on the Important page too.
        #expect(pages.moreSuggestions.map(\.id) == [statement.key])
        #expect(MailPagesResult.build(MailSectionsResult()) == MailPagesResult())
    }

    @Test func bundlesWithoutImportantMailGoNewestFirstThenByKey() {
        let a = F.mail("a", minutesAgo: 10, from: "x@alpha.example.com"), b = F.mail("b", minutesAgo: 10, from: "x@beta.example.com")
        let c = F.mail("c", minutesAgo: 5, from: "x@gamma.example.com"), d = F.mail("d", minutesAgo: 20, from: "x@delta.example.com")
        let analyses = [a, b, c, d].map { F.analysis($0, $0 == d ? .important : .normal, topic: .info) }
        let pages = MailPagesResult.build(sections([a, b, c, d], analyses: analyses))
        #expect(pages.page(.info)?.bundles.map(\.id) == ["delta.example.com", "gamma.example.com", "alpha.example.com", "beta.example.com"])
        #expect(pages.page(.info)?.bundles.map(\.name) == ["Delta", "Gamma", "Alpha", "Beta"])
        #expect(MailPagesResult.build(sections([a, b, c, d], analyses: analyses)) == pages)
    }

    @Test func pageIDsReadAndWriteAsText() {
        #expect(MailPageID.important.rawValue == "important")
        #expect(MailPageID.topic(.finance).rawValue == "finance")
        #expect(MailPageID(rawValue: "important") == .important)
        #expect(MailTopic.allCases.allSatisfy { MailPageID(rawValue: $0.rawValue) == .topic($0) })
        #expect(MailPageID(rawValue: "travel") == nil && MailPageID(rawValue: "") == nil)
    }
}
