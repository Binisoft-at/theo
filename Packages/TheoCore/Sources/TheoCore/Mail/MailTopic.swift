import Foundation

/// What a mail is about, apart from what it asks of the owner (its category): the Mail page
/// has one page per topic. Claude names it; the owner can move a mail to another one; until
/// either has, `guess` stands in.
public enum MailTopic: String, Codable, Sendable, CaseIterable, Identifiable {
    case direct, planning, finance, orders, info, promotions

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .direct: "Direct"
        case .planning: "Planning"
        case .finance: "Finance"
        case .orders: "Orders"
        case .info: "Info"
        case .promotions: "Promotions"
        }
    }

    /// The SF Symbol of its page.
    public var symbol: String {
        switch self {
        case .direct: "person.fill"
        case .planning: "calendar"
        case .finance: "creditcard.fill"
        case .orders: "shippingbox.fill"
        case .info: "info.circle.fill"
        case .promotions: "tag.fill"
        }
    }

    /// What belongs here, as the prompt explains it.
    public var promptDefinition: String {
        switch self {
        case .direct:
            "a real person wrote to the owner personally (also replies, parents, colleagues, clients), not machine-sent."
        case .planning:
            "appointments, invitations, meetings, schedules, school, club and course organisation, reservations and bookings, and changes to any of them."
        case .finance:
            "invoices, bills, payments and payment requests, bank and card, payment services, taxes, insurance, salary, refunds, subscription billing."
        case .orders:
            "purchases and order confirmations, shipping and delivery, returns, digital purchase receipts."
        case .info:
            "account and security notices, service and product updates, newsletters, social networks, other notifications."
        case .promotions:
            "advertising, offers, sales, discount codes, marketing."
        }
    }

    /// A local guess for a mail Claude hasn't sorted (no key yet, or still waiting). The
    /// subject and sender are read first, then the start of the text, each time in this order:
    /// offer words on automated or list mail → promotions; money words → finance; order and
    /// shipping words → orders; appointment words → planning. Without any of them, a mail that
    /// isn't automated, list or no-reply mail is direct, everything else info.
    public static func guess(_ m: MailMessage) -> MailTopic {
        let automated = m.isAutomated || m.listID != nil
        let head = [m.subject, m.sender?.name ?? "", m.sender?.address ?? ""].joined(separator: " ")
        let body = String(m.text.prefix(600))
        let amount = MailTopicWords.hasAmount(m.subject + " " + body)
        for part in [head, body] {
            let words = CalendarAssign.words(part)
            if automated && (MailTopicWords.promotions.matches(words) || MailTopicWords.hasPercent(part)) { return .promotions }
            if MailTopicWords.finance.matches(words) || (amount && MailTopicWords.receipts.matches(words)) { return .finance }
            if MailTopicWords.orders.matches(words) || MailTopicWords.receipts.matches(words) { return .orders }
            if MailTopicWords.planning.matches(words) { return .planning }
        }
        if !automated && !MailTopicWords.isMachineSender(m.sender?.address ?? "") { return .direct }
        return .info
    }
}

/// The words `MailTopic.guess` looks for, folded (lowercase, no accents: "überweisung" is
/// "uberweisung"). A plain entry matches a word that starts with it ("rechnung" in
/// "Rechnungsnummer"), "*" in front a word that holds it anywhere (German compounds:
/// "Stromrechnung"), "=" in front only the whole word ("sale", not "salesforce").
enum MailTopicWords {
    struct List {
        let starts: [String]
        let inside: [String]
        let whole: Set<String>

        init(_ entries: [String]) {
            starts = entries.filter { !$0.hasPrefix("*") && !$0.hasPrefix("=") }
            inside = entries.filter { $0.hasPrefix("*") }.map { String($0.dropFirst()) }
            whole = Set(entries.filter { $0.hasPrefix("=") }.map { String($0.dropFirst()) })
        }

        func matches(_ words: [String]) -> Bool {
            words.contains { word in
                whole.contains(word) || starts.contains(where: word.hasPrefix) || inside.contains(where: word.contains)
            }
        }
    }

    static let promotions = List([
        "*rabatt", "=sale", "*angebot", "*gutschein", "=deal", "=deals", "discount", "coupon", "promo", "offer",
        "=sparen", "=gratis", "=aktion"
    ])

    static let finance = List([
        "*rechnung", "invoice", "*zahlung", "payment", "=pay", "paypal", "*uberweisung", "*lastschrift", "abbuchung",
        "kontoauszug", "*mahnung", "=beleg", "=belege", "*bank", "iban", "steuer", "finanzamt", "*versicherung",
        "insurance", "salary", "=gehalt", "refund", "erstattung", "ruckerstattung", "gutschrift", "billing", "=bill", "=bills"
    ])

    /// Receipts: finance with an amount, else orders.
    static let receipts = List(["receipt", "quittung", "kassenbon"])

    static let orders = List([
        "bestell", "*bestellung", "order", "*versand", "=shipped", "shipping", "shipment", "*lieferung", "liefer",
        "geliefert", "deliver", "paket", "parcel", "*sendung", "tracking", "*retoure", "zugestellt", "*zustellung", "dispatched"
    ])

    static let planning = List([
        "termin", "*arzttermin", "*einladung", "invit", "*meeting", "*reservierung", "reservation", "*buchung", "booking",
        "=booked", "verschieb", "verschoben", "kalender", "calendar", "*schedul", "appointment", "*elternabend",
        "*veranstaltung", "treffen", "=rsvp"
    ])

    /// Parts of an address that a machine sends from.
    static let machineSenders = [
        "noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "do_not_reply", "mailer-daemon", "postmaster",
        "notification", "notify", "newsletter", "bounce", "automated"
    ]

    static func isMachineSender(_ address: String) -> Bool {
        let local = address.split(separator: "@").first.map { $0.lowercased() } ?? ""
        return machineSenders.contains(where: local.contains)
    }

    /// "-50 %", "20% off".
    static func hasPercent(_ text: String) -> Bool {
        text.range(of: #"[0-9] ?%"#, options: .regularExpression) != nil
    }

    /// "84,20 €", "€ 12", "$9.99", "12.50 EUR", "EUR 12".
    static func hasAmount(_ text: String) -> Bool {
        text.range(of: #"([0-9][.,][0-9]{2} ?(€|eur\b|usd\b|chf\b|\$|£))|((€|\$|£|\beur|\busd|\bchf) ?[0-9])"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }
}
