import Foundation

/// Who sent a mail, as the Mail page bundles it: every mail of one shop or service together,
/// whatever address it wrote from.
public enum MailSenders {
    /// The key of mail without any sender.
    static let unknownKey = "(unknown)"

    /// Words in a display name that don't say who it is ("Service Zahlfix", "Zahlfix-Team").
    static let noiseWords: Set<String> = [
        "noreply", "no-reply", "no_reply", "donotreply", "do-not-reply", "info", "service", "services", "team", "support",
        "newsletter", "kundenservice", "kundendienst", "customer", "notification", "notifications", "notify", "mailer"
    ]

    /// Words at the start of a display name that only lead in ("Dein Fruchtwerk-Team").
    static let leadWords: Set<String> = ["das", "der", "die", "dein", "deine", "ihr", "ihre", "euer", "eure", "your", "the"]

    /// Endings of two parts ("co.uk"): the organisation is the part before them. The reserved
    /// example domains count as such, so the made-up organisations of the demo and the tests
    /// ("zahlfix.example.com") behave like real ones.
    static let twoPartSuffixes: Set<String> = [
        "co.uk", "org.uk", "ac.uk", "gov.uk", "me.uk", "com.au", "net.au", "org.au", "co.nz", "co.za", "co.jp", "co.in",
        "com.br", "com.tr", "com.mx", "co.at", "or.at", "gv.at", "ac.at", "example.com", "example.org", "example.net"
    ]

    /// "Service Zahlfix <service@zahlfix.example>" → "Zahlfix": the display name without noise
    /// words (noreply, info, service, team, support, newsletter, "via …", quotes, a part in
    /// brackets) or, when nothing is left or there is no name, the organisation part of the domain
    /// capitalised ("zahlfix.de" → "Zahlfix", "mail.example-shop.com" → "Example-shop"); for
    /// free-mail domains (gmail, gmx, web.de, outlook, icloud, yahoo, …) the name in the address
    /// ("petra.lang@gmail.com" → "Petra Lang"). Never empty: else the address, else "Unknown".
    public static func fallbackName(_ m: MailMessage) -> String {
        guard let sender = m.sender else { return "Unknown" }
        // A name that is an address says no more than the address itself.
        if let name = sender.name.flatMap(cleanName), !name.contains("@") {
            return looksLikeDomain(name) ? (organisation(name) ?? name) : name
        }
        let domain = sender.domain
        if !domain.isEmpty {
            if MailMatcher.freeMailDomains.contains(domain) {
                if let person = personName(fromLocalPart: sender.address) { return person }
            } else if let org = organisation(domain) {
                return org
            }
        }
        return sender.address.isEmpty ? "Unknown" : sender.address
    }

    /// The bundling key: Claude's `name` lowercased and without accents, when it gave one (so
    /// "Zahlfix" from zahlfix.de and zahlfix.com bundle); else for an organisation's domain the
    /// registrable domain ("mail.zahlfix.de" → "zahlfix.de"); else the sender's address.
    public static func key(name: String?, message: MailMessage) -> String {
        if let name = name.map({ MailText.oneLine($0, limit: 200) }), !name.isEmpty {
            return CalendarAssign.folded(name)
        }
        guard let sender = message.sender, !sender.address.isEmpty else { return unknownKey }
        let domain = sender.domain
        if domain.isEmpty || MailMatcher.freeMailDomains.contains(domain) { return sender.address }
        return registrableDomain(domain)
    }

    /// An entry's bundling key: `senderKey` as `MailSections` set it, else the key of its own
    /// analysis's sender name.
    public static func key(for entry: MailEntry) -> String {
        entry.senderKey.isEmpty ? key(name: entry.analysis?.sender, message: entry.message) : entry.senderKey
    }

    /// The names Claude already gave, for the prompt, so it keeps using them: each with an example
    /// domain (or address, for free mail), most frequent first, at most `limit`.
    public static func knownNames(analyses: [MailAnalysis], messages: [MailMessage], limit: Int = 40) -> [(name: String, from: String)] {
        let byKey = Dictionary(messages.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var spellings: [String: [String: Int]] = [:]
        var froms: [String: [String: Int]] = [:]
        var counts: [String: Int] = [:]
        for analysis in analyses where !analysis.deleted {
            guard let raw = analysis.sender, let m = byKey[analysis.key] else { continue }
            let name = MailText.oneLine(raw, limit: MailBrain.senderLimit)
            guard !name.isEmpty else { continue }
            let from = key(name: nil, message: m)
            guard from != unknownKey else { continue }
            let folded = CalendarAssign.folded(name)
            counts[folded, default: 0] += 1
            spellings[folded, default: [:]][name, default: 0] += 1
            froms[folded, default: [:]][from, default: 0] += 1
        }
        func mostCommon(_ tally: [String: Int]?) -> String {
            (tally ?? [:]).min { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }?.key ?? ""
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(max(0, limit))
            .map { (name: mostCommon(spellings[$0.key]), from: mostCommon(froms[$0.key])) }
    }

    /// "Zahlfix.de" is a domain written as a name; "J.Novak" is not.
    static func looksLikeDomain(_ name: String) -> Bool {
        guard !name.contains(where: \.isWhitespace), let dot = name.lastIndex(of: "."), name.first != "." else { return false }
        let ending = name[name.index(after: dot)...]
        return (2...6).contains(ending.count) && ending.allSatisfy { $0.isLetter && $0.isLowercase }
    }

    /// "mail.zahlfix.de" → "zahlfix.de", "shop.example.co.uk" → "example.co.uk".
    static func registrableDomain(_ domain: String) -> String {
        let labels = domain.lowercased().split(separator: ".").map(String.init)
        guard labels.count > 2 else { return labels.joined(separator: ".") }
        let lastTwo = labels.suffix(2).joined(separator: ".")
        return labels.suffix(twoPartSuffixes.contains(lastTwo) ? 3 : 2).joined(separator: ".")
    }

    /// The organisation in a domain, capitalised: "mail.example-shop.com" → "Example-shop".
    static func organisation(_ domain: String) -> String? {
        let registrable = registrableDomain(domain)
        guard let first = registrable.split(separator: ".").first, !first.isEmpty, registrable.contains(".") else { return nil }
        return capitalised(String(first))
    }

    /// "petra.lang87+shop@…" → "Petra Lang".
    static func personName(fromLocalPart address: String) -> String? {
        var local = Substring(address.split(separator: "@").first ?? "")
        if let plus = local.firstIndex(of: "+") { local = local[..<plus] }
        let pieces = local.split(whereSeparator: { $0 == "." || $0 == "_" || $0 == "-" })
            .map { String($0.reversed().drop(while: \.isNumber).reversed()) }
            .filter { !$0.isEmpty }
        guard !pieces.isEmpty else { return nil }
        return pieces.map(capitalised).joined(separator: " ")
    }

    static func capitalised(_ word: String) -> String {
        guard let first = word.first else { return word }
        return first.uppercased() + word.dropFirst()
    }

    /// A display name without noise: nil when nothing is left.
    static func cleanName(_ raw: String) -> String? {
        var text = raw
        // "Petra Lang via Planit" was sent by a service for Petra Lang.
        if let via = text.range(of: " via ", options: .caseInsensitive) { text = String(text[..<via.lowerBound]) }
        // "Martin Roth (Calendar)", "Zahlfix [Info]".
        text = text.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: #"["“”„«»]"#, with: " ", options: .regularExpression)
        let separators = CharacterSet(charactersIn: "'‘’‚,;:|·–—-_*").union(.whitespaces)
        var words: [String] = []
        for token in text.split(whereSeparator: \.isWhitespace) {
            if noiseWords.contains(token.lowercased().trimmingCharacters(in: separators)) { continue }
            // "Fruchtwerk-Team" → "Fruchtwerk"; "Service-Zahlfix" → "Zahlfix".
            let parts = token.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            let kept = parts.filter { !noiseWords.contains($0.lowercased().trimmingCharacters(in: separators)) }
            let word = kept.joined(separator: "-").trimmingCharacters(in: separators)
            if !word.isEmpty && !noiseWords.contains(word.lowercased()) { words.append(word) }
        }
        while words.count > 1, let first = words.first, leadWords.contains(first.lowercased()) { words.removeFirst() }
        let name = MailText.oneLine(words.joined(separator: " "), limit: MailBrain.senderLimit)
        return name.isEmpty ? nil : name
    }
}

/// The owner's own addresses, for groups.
public enum MailOwnerAddresses {
    /// How many addresses besides the accounts' own are offered.
    static let otherLimit = 30

    /// The owner's addresses to pick from for a group: each live account's address first (in account
    /// order), then every other `receivedAt` seen in `messages` that isn't an account address, most
    /// frequent first (at most 30 of them). Lowercased, no duplicates.
    public static func known(accounts: [MailAccount], messages: [MailMessage]) -> [String] {
        var result: [String] = []
        for account in accounts where !account.deleted {
            let address = account.address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !address.isEmpty && !result.contains(address) { result.append(address) }
        }
        let gone = Set(accounts.filter(\.deleted).map(\.id))
        var counts: [String: Int] = [:]
        for m in messages where !gone.contains(m.accountID) {
            let address = m.receivedAt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard address.contains("@"), !result.contains(address) else { continue }
            counts[address, default: 0] += 1
        }
        let others = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(otherLimit).map(\.key)
        return result + others
    }
}
