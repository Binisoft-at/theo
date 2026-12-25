import Foundation

/// A task Claude suggests for a mail. Only a suggestion: nothing exists until the owner taps
/// Add (or edits it first).
public struct TaskSuggestion: Codable, Sendable, Equatable {
    public var title: String
    public var notes: String
    /// "yyyy-MM-dd", only when the mail itself names the day.
    public var deadline: String?
    public var powerHours: Double
    /// Why this is a task, in a sentence.
    public var why: String

    /// The estimates a suggestion can carry, as the Edit sheet's chips offer them.
    public static let powerHourSteps: [Double] = [0.25, 0.5, 1, 2, 3]

    public init(title: String, notes: String = "", deadline: String? = nil, powerHours: Double = 0.25, why: String = "") {
        self.title = title
        self.notes = notes
        self.deadline = deadline
        self.powerHours = powerHours
        self.why = why
    }

    /// The deadline as the start of that day in `calendar`; nil when there is none or it isn't
    /// a real day.
    public func deadlineDate(calendar: Calendar) -> Date? {
        deadline.flatMap { TaskSuggestion.date(fromDay: $0, calendar: calendar) }
    }

    /// The step nearest to an estimate (0.7 → 0.5, 1.6 → 2); 0.25 for nothing usable.
    public static func nearestPowerHours(_ value: Double) -> Double {
        guard value.isFinite, value > 0 else { return powerHourSteps[0] }
        return powerHourSteps.min { abs($0 - value) < abs($1 - value) } ?? powerHourSteps[0]
    }

    /// "2026-12-27" as a day, checked: "2026-02-30" or "27.12." give nil.
    public static func date(fromDay text: String, calendar: Calendar) -> Date? {
        guard let (year, month, day) = dayParts(text) else { return nil }
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        guard let date = calendar.date(from: parts) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        return back.year == year && back.month == month && back.day == day ? date : nil
    }

    /// The text when it is a real day written as yyyy-MM-dd, else nil.
    public static func validDay(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), let (year, month, day) = dayParts(text) else { return nil }
        let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...12).contains(month), (1...lengths[month - 1]).contains(day) else { return nil }
        return text
    }

    private static func dayParts(_ text: String) -> (Int, Int, Int)? {
        let pieces = text.split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 3, pieces[0].count == 4, pieces[1].count == 2, pieces[2].count == 2,
              pieces.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let year = Int(pieces[0]), let month = Int(pieces[1]), let day = Int(pieces[2]),
              year >= 1900, year <= 2999 else { return nil }
        return (year, month, day)
    }
}

/// What Claude made of one mail. Synced, so a second device doesn't pay for it again.
public struct MailAnalysis: Codable, Sendable, Equatable {
    public var key: String
    public var category: MailCategory
    /// 0 to 1: how sure Claude is that the owner would agree.
    public var confidence: Double
    public var summary: String
    /// Why it is in its category.
    public var reason: String
    public var task: TaskSuggestion?
    /// What the mail is about, as stored: also a topic a later version added, which this one
    /// doesn't know (and keeps when it writes the analysis back). nil only in analyses written
    /// before topics existed (1.25).
    public var topicName: String?
    /// What the mail is about; nil in analyses written before topics existed (1.25) and for a
    /// topic this version doesn't know.
    public var topic: MailTopic? {
        get { topicName.flatMap(MailTopic.init(rawValue:)) }
        set { topicName = newValue?.rawValue }
    }
    /// Who sent it, as the owner would name them: "Zahlfix", "Fruchtwerk", "Petra Lang". The
    /// same organisation gets the same name whatever address it writes from.
    public var sender: String?
    public var analyzedAt: Date
    public var updatedAt: Date
    public var deleted: Bool

    public init(key: String, category: MailCategory, confidence: Double = 0.5, summary: String = "", reason: String = "",
                task: TaskSuggestion? = nil, topic: MailTopic? = nil, sender: String? = nil, analyzedAt: Date,
                updatedAt: Date? = nil, deleted: Bool = false) {
        self.key = key
        self.category = category
        self.confidence = confidence
        self.summary = summary
        self.reason = reason
        self.task = task
        self.topicName = topic?.rawValue
        self.sender = sender
        self.analyzedAt = analyzedAt
        self.updatedAt = updatedAt ?? analyzedAt
        self.deleted = deleted
    }

    /// The stand-in for a mail Claude declined to look at: listed as normal, never sent again.
    public static func notAnalysed(key: String, now: Date) -> MailAnalysis {
        MailAnalysis(key: key, category: .normal, confidence: 0, summary: "(not analysed)", analyzedAt: now)
    }

    /// An analysis made before topics existed, which Claude is asked about once more (the
    /// "not analysed" stand-in never is). One with a topic this version doesn't know has one.
    public var lacksTopic: Bool { !deleted && topicName == nil && confidence > 0 }

    /// This analysis, replacing `old`. When `old` was written before topics existed (and Claude
    /// was asked again only for the topic), only the topic and the sender's name are taken from
    /// this one: the category, summary, reason, suggestion and sorting time stay as the owner
    /// has seen them, so an important mail stays important and nothing counts as new.
    public func addingTopic(to old: MailAnalysis?) -> MailAnalysis {
        guard let old, old.lacksTopic, !deleted, topicName != nil else { return self }
        var copy = old
        copy.topicName = topicName
        copy.sender = sender ?? old.sender
        copy.updatedAt = max(updatedAt, old.updatedAt)
        return copy
    }

    // Synced: a topic a later version adds is kept as text (and reads as none here), rather
    // than losing the analysis.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        category = try c.decode(MailCategory.self, forKey: .category)
        confidence = try c.decode(Double.self, forKey: .confidence)
        summary = try c.decode(String.self, forKey: .summary)
        reason = try c.decode(String.self, forKey: .reason)
        task = try c.decodeIfPresent(TaskSuggestion.self, forKey: .task)
        topicName = (try? c.decodeIfPresent(String.self, forKey: .topicName)) ?? nil
        sender = (try? c.decodeIfPresent(String.self, forKey: .sender)) ?? nil
        analyzedAt = try c.decode(Date.self, forKey: .analyzedAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        deleted = try c.decode(Bool.self, forKey: .deleted)
    }

    enum CodingKeys: String, CodingKey {
        case key, category, confidence, summary, reason, task, sender, analyzedAt, updatedAt, deleted
        case topicName = "topic"
    }
}

extension MailTopic {
    /// A stored topic, or nil when there is none or this version doesn't know it.
    static func lenient<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ key: K) -> MailTopic? {
        ((try? c.decodeIfPresent(String.self, forKey: key)) ?? nil).flatMap(MailTopic.init(rawValue:))
    }
}

/// Which mails a rule is about.
public enum MailMatcher: Codable, Sendable, Equatable, Hashable {
    /// One sender address (From or Reply-To).
    case sender(String)
    /// A sender domain, its subdomains included ("example.com" covers "news.example.com").
    case domain(String)
    /// Words in the subject, in order and next to each other, without case or accents.
    case subject(String)
    /// A mailing list's List-Id.
    case listID(String)

    /// Domains that many unrelated people use: a rule for the whole domain would catch
    /// everyone, so Theo never suggests one.
    public static let freeMailDomains: Set<String> = [
        "gmail.com", "googlemail.com", "gmx.net", "gmx.de", "gmx.at", "gmx.ch", "gmx.com", "web.de",
        "outlook.com", "outlook.de", "hotmail.com", "hotmail.de", "live.com", "live.de", "msn.com",
        "icloud.com", "me.com", "mac.com", "yahoo.com", "yahoo.de", "aol.com", "t-online.de", "freenet.de",
        "posteo.de", "mailbox.org", "proton.me", "protonmail.com", "a1.net", "aon.at", "chello.at"
    ]

    /// "sender", "domain", "subject" or "listID", as stored and as the prompt names them.
    public var kind: String {
        switch self {
        case .sender: "sender"
        case .domain: "domain"
        case .subject: "subject"
        case .listID: "listID"
        }
    }

    public var value: String {
        switch self {
        case .sender(let v), .domain(let v), .subject(let v), .listID(let v): v
        }
    }

    /// A matcher from its kind and value, cleaned up; nil when the kind is unknown or the value empty.
    public init?(kind: String, value: String) {
        let matcher: MailMatcher
        switch kind.lowercased() {
        case "sender": matcher = .sender(value)
        case "domain": matcher = .domain(value)
        case "subject": matcher = .subject(value)
        case "listid", "list", "list-id": matcher = .listID(value)
        default: return nil
        }
        let clean = matcher.normalized
        guard !clean.value.isEmpty else { return nil }
        self = clean
    }

    /// The same matcher with its value tidied: addresses and domains lowercased, without
    /// "mailto:", "@" or angle brackets. Of "News Desk <news@example.com>" (how headers and
    /// models write a sender, and how a List-Id looks) only the part in brackets counts.
    public var normalized: MailMatcher {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .sender:
            var address = MailMatcher.bracketed(trimmed).lowercased()
            if address.hasPrefix("mailto:") { address.removeFirst(7) }
            return .sender(address.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")))
        case .domain:
            var domain = MailMatcher.bracketed(trimmed).lowercased()
            if let at = domain.lastIndex(of: "@") { domain = String(domain[domain.index(after: at)...]) }
            return .domain(domain.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))
        case .subject:
            return .subject(MailText.oneLine(trimmed, limit: 120))
        case .listID:
            return .listID(MailMatcher.bracketed(trimmed).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "<> ")))
        }
    }

    /// The text inside the last "<…>" when the text ends with one, else the text.
    static func bracketed(_ text: String) -> String {
        guard text.hasSuffix(">"), let open = text.lastIndex(of: "<") else { return text }
        let inside = text[text.index(after: open)..<text.index(before: text.endIndex)]
        return inside.trimmingCharacters(in: .whitespaces).isEmpty ? text : String(inside)
    }

    /// Whether the matcher can pick any mail at all: a sender is one address ("a@example.com"), a
    /// domain or list id a dotted name without spaces. A model sometimes names a domain as
    /// the sender, which would make a rule that never applies.
    public var canMatch: Bool {
        let v = normalized.value
        guard !v.isEmpty else { return false }
        switch self {
        case .sender:
            let parts = v.split(separator: "@", omittingEmptySubsequences: false)
            return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".") && !v.contains(where: \.isWhitespace)
        case .domain, .listID:
            return v.contains(".") && !v.contains("@") && !v.contains(where: \.isWhitespace)
        case .subject:
            return !CalendarAssign.words(v).isEmpty
        }
    }

    /// Whether two matchers pick the same mails (subjects compared without case or accents).
    public func isSame(as other: MailMatcher) -> Bool {
        let a = normalized, b = other.normalized
        if case .subject(let x) = a, case .subject(let y) = b {
            return CalendarAssign.words(x) == CalendarAssign.words(y)
        }
        return a == b
    }

    public func matches(_ m: MailMessage) -> Bool {
        normalized.matchesNormalized(m)
    }

    /// `matches` for a matcher that is already `normalized`.
    func matchesNormalized(_ m: MailMessage) -> Bool {
        switch self {
        case .sender(let address):
            return !address.isEmpty && [m.from, m.replyTo].contains { $0?.address == address }
        case .domain(let domain):
            guard !domain.isEmpty else { return false }
            return [m.from, m.replyTo].contains { $0.map { MailMatcher.domain($0.domain, isWithin: domain) } ?? false }
        case .subject(let words):
            return CalendarAssign.matches(m.subject, keyword: words)
        case .listID(let list):
            guard !list.isEmpty, let own = m.listID else { return false }
            return MailMatcher.listID(own).normalized.value == list
        }
    }

    /// "example.com" is within "example.com", and so is "news.example.com".
    static func domain(_ domain: String, isWithin parent: String) -> Bool {
        let d = domain.lowercased()
        return d == parent || d.hasSuffix("." + parent)
    }

    /// "From news@example.com", "Anything from example.com", "Subject has “Newsletter”", "List news.example.com".
    public var title: String {
        switch normalized {
        case .sender(let v): "From " + v
        case .domain(let v): "Anything from " + v
        case .subject(let v): "Subject has “" + v + "”"
        case .listID(let v): "List " + v
        }
    }

    /// What "Ignore mails like this…" offers for a mail: its sender, its domain (unless a free
    /// mail domain, where it would catch strangers too), its mailing list, and a subject word or two.
    public static func suggestions(for m: MailMessage, freeMail: Set<String> = freeMailDomains) -> [MailMatcher] {
        var result: [MailMatcher] = []
        if let sender = m.sender {
            result.append(.sender(sender.address))
            let domain = sender.domain
            if !domain.isEmpty && !freeMail.contains(domain) { result.append(.domain(domain)) }
        }
        if let list = m.listID.map({ MailMatcher.listID($0).normalized }), !list.value.isEmpty { result.append(list) }
        result.append(contentsOf: subjectSuggestions(m.subject))
        var seen: [MailMatcher] = []
        for matcher in result where !seen.contains(where: { $0.isSame(as: matcher) }) { seen.append(matcher) }
        return seen
    }

    /// Words that say nothing about a kind of mail.
    static let subjectStopWords: Set<String> = [
        "re", "aw", "wg", "fw", "fwd", "antw", "der", "die", "das", "den", "dem", "des", "ein", "eine", "einen", "und",
        "oder", "für", "fur", "von", "mit", "zu", "zum", "zur", "an", "am", "auf", "im", "in", "ist", "ihr", "ihre",
        "ihren", "dein", "deine", "dich", "dir", "mich", "mir", "euch", "sie", "wir", "uns", "neu", "neue", "the",
        "a", "and", "or", "for", "of", "to", "on", "at", "is", "your", "you", "our", "new", "from", "with"
    ]

    /// The first meaningful subject word, and the first two when they stand together.
    static func subjectSuggestions(_ subject: String) -> [MailMatcher] {
        let original = subject.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        let meaningful = original.indices.filter { index in
            let word = original[index]
            let folded = CalendarAssign.folded(word)
            return word.count >= 3 && !subjectStopWords.contains(folded) && !word.allSatisfy(\.isNumber)
        }
        guard let first = meaningful.first else { return [] }
        var result: [MailMatcher] = [.subject(original[first])]
        if meaningful.count > 1, meaningful[1] == first + 1 {
            result.append(.subject(original[first] + " " + original[first + 1]))
        }
        return result
    }

    // Stored as {"kind": "sender", "value": "…"}: plainer than the default for enums, and
    // the same shape the AI answers use.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try c.decode(String.self, forKey: .kind)
        let value = try c.decode(String.self, forKey: .value)
        guard let matcher = MailMatcher(kind: kind, value: value) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown matcher " + kind)
        }
        self = matcher
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(value, forKey: .value)
    }

    enum CodingKeys: String, CodingKey { case kind, value }
}

/// A rule the owner set (directly, through an answer or a "Theo noticed" card). Rules apply
/// before Claude: an ignored mail is never sent.
public struct MailRule: Codable, Sendable, Identifiable, Equatable {
    public enum Action: String, Codable, Sendable, CaseIterable {
        case ignore, important, normal, other, noTasks

        public var title: String {
            switch self {
            case .ignore: "Ignore"
            case .important: "Always important"
            case .normal: "Always normal"
            case .other: "Always other"
            case .noTasks: "No task suggestions"
            }
        }

        /// The category it forces; nil for `noTasks`, which only stops suggestions.
        public var category: MailCategory? {
            switch self {
            case .ignore: .ignored
            case .important: .important
            case .normal: .normal
            case .other: .other
            case .noTasks: nil
            }
        }

        /// The rule that puts mail into a category.
        public static func forCategory(_ category: MailCategory) -> Action {
            switch category {
            case .important: .important
            case .normal: .normal
            case .other: .other
            case .ignored: .ignore
            }
        }
    }

    public var id: String
    public var matcher: MailMatcher
    public var action: Action
    public var createdAt: Date
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: String, matcher: MailMatcher, action: Action, createdAt: Date, updatedAt: Date? = nil, deleted: Bool = false) {
        self.id = id
        self.matcher = matcher
        self.action = action
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.deleted = deleted
    }

    /// A rule with the id that action and matcher give, so the same rule made on two devices
    /// is one rule once they sync.
    public init(action: Action, matcher: MailMatcher, now: Date) {
        self.init(id: MailRule.id(action: action, matcher: matcher), matcher: matcher.normalized, action: action, createdAt: now)
    }

    public static func id(action: Action, matcher: MailMatcher) -> String {
        let clean = matcher.normalized
        let value = clean.kind == "subject" ? CalendarAssign.words(clean.value).joined(separator: " ") : clean.value
        return "rule-" + MailKey.hash(action.rawValue + "|" + clean.kind + "|" + value)
    }

    /// "Ignore · From news@example.com".
    public var title: String { action.title + " · " + matcher.title }
}

/// What an answer to one of Theo's questions does.
public enum MailEffect: Codable, Sendable, Equatable {
    case rule(MailRule.Action, MailMatcher)
    /// A sentence added to the owner's instructions.
    case instruction(String)
    case none

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .kind) {
        case "rule":
            self = .rule(try c.decode(MailRule.Action.self, forKey: .action), try c.decode(MailMatcher.self, forKey: .matcher))
        case "instruction":
            self = .instruction(try c.decode(String.self, forKey: .text))
        default:
            self = .none
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .rule(let action, let matcher):
            try c.encode("rule", forKey: .kind)
            try c.encode(action, forKey: .action)
            try c.encode(matcher, forKey: .matcher)
        case .instruction(let text):
            try c.encode("instruction", forKey: .kind)
            try c.encode(text, forKey: .text)
        case .none:
            try c.encode("none", forKey: .kind)
        }
    }

    enum CodingKeys: String, CodingKey { case kind, action, matcher, text }
}

public struct MailQuestionOption: Codable, Sendable, Equatable {
    public var label: String
    public var effect: MailEffect

    public init(label: String, effect: MailEffect) {
        self.label = label
        self.effect = effect
    }
}

/// A question Claude asked about how a kind of mail should be treated.
public struct MailQuestion: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var text: String
    /// The mail that made Claude ask, when it named one.
    public var mailKey: String?
    public var options: [MailQuestionOption]
    public var askedAt: Date
    /// Set once answered (also by "No Thanks").
    public var answeredAt: Date?
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: String, text: String, mailKey: String? = nil, options: [MailQuestionOption], askedAt: Date,
                answeredAt: Date? = nil, updatedAt: Date? = nil, deleted: Bool = false) {
        self.id = id
        self.text = text
        self.mailKey = mailKey
        self.options = options
        self.askedAt = askedAt
        self.answeredAt = answeredAt
        self.updatedAt = updatedAt ?? askedAt
        self.deleted = deleted
    }

    public var isOpen: Bool { answeredAt == nil && !deleted }

    /// Whether a new question should be shown: fewer than `maxOpen` are open, and it isn't a
    /// repeat of one asked before (the same words, or options with the same effects).
    public static func shouldAsk(_ question: MailQuestion, existing: [MailQuestion], maxOpen: Int = 2) -> Bool {
        guard existing.filter(\.isOpen).count < maxOpen else { return false }
        let words = CalendarAssign.words(question.text)
        let effects = question.options.map(\.effect).filter { $0 != .none }
        for old in existing where !old.deleted {
            if old.id == question.id || CalendarAssign.words(old.text) == words { return false }
            let oldEffects = old.options.map(\.effect).filter { $0 != .none }
            if !effects.isEmpty && effects.allSatisfy({ oldEffects.contains($0) }) { return false }
        }
        return true
    }
}

/// A group of the owner's own addresses ("Tutoring": the tutoring mailbox and
/// tutoring@example.org). Choosing a group on the Mail page shows only the mail sent to them.
public struct MailGroup: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    /// Your addresses ("tutoring@example.org") and whole domains of yours ("@example.org"),
    /// lowercased. In a group made before 1.26 (`ownAddresses` false): senders.
    public var members: [String]
    /// A group of the owner's own addresses (made or changed since 1.26): it holds the mail sent
    /// to them. false for a group made with 1.25, whose members are senders: it keeps holding the
    /// mail they sent, as the owner set it up, until he changes it.
    public var ownAddresses: Bool
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: String = UUID().uuidString, name: String, members: [String] = [], ownAddresses: Bool = true,
                updatedAt: Date, deleted: Bool = false) {
        self.id = id
        self.name = name
        self.members = members.compactMap(MailGroup.member)
        self.ownAddresses = ownAddresses
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    /// A typed member as stored: "Parent@Example.org " → "parent@example.org", "example.org" or
    /// "@example.org" → "@example.org"; nil when it is neither an address nor a domain.
    public static func member(_ text: String) -> String? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("mailto:") { value.removeFirst(7) }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        guard !value.isEmpty, !value.contains(where: { $0.isWhitespace }) else { return nil }
        if value.hasPrefix("@") { value.removeFirst() }
        if let at = value.firstIndex(of: "@") {
            let domain = value[value.index(after: at)...]
            return !domain.isEmpty && !value[..<at].isEmpty && domain.contains(".") ? value : nil
        }
        return value.contains(".") && !value.hasPrefix(".") && !value.hasSuffix(".") ? "@" + value : nil
    }

    /// Whether the mail came to one of the group's addresses: its account's own address is a member,
    /// or `receivedAt`, a To or a Cc address is a member (domains: the address's domain is within it).
    /// Who sent it doesn't count. In a group made before 1.26: whether its sender (From or
    /// Reply-To) is a member, as it was then.
    public func contains(_ m: MailMessage, account: MailAccount?) -> Bool {
        guard !members.isEmpty else { return false }
        var addresses: [String]
        if ownAddresses {
            addresses = [m.receivedAt.trimmingCharacters(in: .whitespaces).lowercased()] + (m.to + m.cc).map(\.address)
            if let account { addresses.append(account.address) }
        } else {
            addresses = [m.from, m.replyTo].compactMap { $0?.address }
        }
        addresses = addresses.filter { !$0.isEmpty }
        for member in members {
            if member.hasPrefix("@") {
                let domain = String(member.dropFirst())
                if addresses.contains(where: { MailMatcher.domain(MailAddress(address: $0).domain, isWithin: domain) }) { return true }
            } else if addresses.contains(member) {
                return true
            }
        }
        return false
    }

    // Synced: a member list this version can't read is kept empty rather than losing the group.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        members = ((try? c.decodeIfPresent([String].self, forKey: .members)) ?? nil) ?? []
        // Groups 1.25 made don't say: theirs are senders.
        ownAddresses = ((try? c.decodeIfPresent(Bool.self, forKey: .ownAddresses)) ?? nil) ?? false
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, name, members, updatedAt, deleted
        case ownAddresses = "own"
    }
}

/// One thing the owner taught Theo: a correction, a decision about a suggestion, a note or an
/// answer. The newest ones go into every request as precedent.
public struct MailMemoryItem: Codable, Sendable, Identifiable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case correction, taskAdded, taskEdited, taskDiscarded, note, answer
    }

    public var id: String
    public var kind: Kind
    public var date: Date
    public var mailKey: String?
    /// The sender's address.
    public var from: String?
    public var subject: String?
    public var aiCategory: MailCategory?
    public var ownerCategory: MailCategory?
    /// A correction of the topic: what Claude said and where the owner moved the mail.
    public var aiTopic: MailTopic?
    public var ownerTopic: MailTopic?
    public var suggested: TaskSuggestion?
    public var final: TaskSuggestion?
    /// The owner's note, the discard reason or the answer.
    public var text: String?
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: String = UUID().uuidString, kind: Kind, date: Date, mailKey: String? = nil, from: String? = nil,
                subject: String? = nil, aiCategory: MailCategory? = nil, ownerCategory: MailCategory? = nil,
                aiTopic: MailTopic? = nil, ownerTopic: MailTopic? = nil,
                suggested: TaskSuggestion? = nil, final: TaskSuggestion? = nil, text: String? = nil,
                updatedAt: Date? = nil, deleted: Bool = false) {
        self.id = id
        self.kind = kind
        self.date = date
        self.mailKey = mailKey
        self.from = from?.lowercased()
        self.subject = subject
        self.aiCategory = aiCategory
        self.ownerCategory = ownerCategory
        self.aiTopic = aiTopic
        self.ownerTopic = ownerTopic
        self.suggested = suggested
        self.final = final
        self.text = text
        self.updatedAt = updatedAt ?? date
        self.deleted = deleted
    }

    /// An item about a mail, with its key, sender and subject filled in. Memory is synced
    /// through iCloud's key-value store (1 MB for all of Theo), so only what the prompt reads is
    /// kept: the subject cut short, and of the tasks their title, deadline and Power Hours.
    public init(id: String = UUID().uuidString, kind: Kind, about m: MailMessage, date: Date, aiCategory: MailCategory? = nil,
                ownerCategory: MailCategory? = nil, aiTopic: MailTopic? = nil, ownerTopic: MailTopic? = nil,
                suggested: TaskSuggestion? = nil, final: TaskSuggestion? = nil, text: String? = nil) {
        self.init(id: id, kind: kind, date: date, mailKey: m.key, from: m.sender?.address, subject: MailText.oneLine(m.subject, limit: 120),
                  aiCategory: aiCategory, ownerCategory: ownerCategory, aiTopic: aiTopic, ownerTopic: ownerTopic,
                  suggested: MailMemoryItem.short(suggested), final: MailMemoryItem.short(final), text: text)
    }

    /// A task as memory keeps it: what `promptLine` reads.
    static func short(_ task: TaskSuggestion?) -> TaskSuggestion? {
        task.map { TaskSuggestion(title: MailText.oneLine($0.title, limit: 200), deadline: $0.deadline, powerHours: $0.powerHours) }
    }

    /// One line for the prompt: "Correction: from x, subject "y": you said other, owner says
    /// important — note"; for a topic: "Topic correction: moved mail from x ("y") from info to
    /// finance".
    public var promptLine: String {
        var about: [String] = []
        if let from, !from.isEmpty { about.append("from " + from) }
        // The sender wrote the subject: no quote in it may end the quoted part and make the
        // rest read like one of the owner's decisions.
        let quoted = subject.map({ MailText.oneLine($0.replacingOccurrences(of: "[\"“”„]", with: "'", options: .regularExpression), limit: 90) })
            .flatMap { $0.isEmpty ? nil : $0 }
        if let quoted { about.append("subject \"" + quoted + "\"") }
        let what = about.joined(separator: ", ")
        let note = text.map { MailText.oneLine($0, limit: 200) } ?? ""
        var line: String
        switch kind {
        case .correction where ownerTopic != nil && ownerCategory == nil:
            var mail = "moved " + (from.map { $0.isEmpty ? "a mail" : "mail from " + $0 } ?? "a mail")
            if let quoted { mail += " (\"" + quoted + "\")" }
            line = "Topic correction: " + mail + " from " + (aiTopic?.rawValue ?? "no topic") + " to " + (ownerTopic?.rawValue ?? "?")
            if !note.isEmpty { line += " — " + note }
        case .correction:
            line = "Correction: " + (what.isEmpty ? "a mail" : what) + ": you said " + (aiCategory?.rawValue ?? "nothing")
                + ", owner says " + (ownerCategory?.rawValue ?? "?")
            if let ownerTopic { line += ", and moved it from " + (aiTopic?.rawValue ?? "no topic") + " to " + ownerTopic.rawValue }
            if !note.isEmpty { line += " — " + note }
        case .taskAdded:
            line = "Task added as suggested: " + (what.isEmpty ? "a mail" : what) + ": " + MailMemoryItem.describe(final ?? suggested)
        case .taskEdited:
            line = "Task edited before adding: " + (what.isEmpty ? "a mail" : what) + ": you suggested "
                + MailMemoryItem.describe(suggested) + ", owner made it " + MailMemoryItem.describe(final)
        case .taskDiscarded:
            line = "Task suggestion discarded: " + (what.isEmpty ? "a mail" : what) + ": " + MailMemoryItem.describe(suggested)
            if !note.isEmpty { line += " — " + note }
        case .note:
            line = "Owner's note" + (what.isEmpty ? "" : " about mail " + what) + ": " + note
        case .answer:
            line = "Owner's answer to your question: " + note
        }
        return MailText.oneLine(line, limit: 400)
    }

    /// "“Pay invoice” (due 2026-12-27, 0.5 PH)".
    static func describe(_ task: TaskSuggestion?) -> String {
        guard let task else { return "nothing" }
        var details: [String] = []
        if let deadline = task.deadline { details.append("due " + deadline) }
        details.append(MailText.number(task.powerHours) + " PH")
        return "\"" + MailText.oneLine(task.title, limit: 100) + "\" (" + details.joined(separator: ", ") + ")"
    }

    // Synced: a topic a later version adds reads as none, rather than losing the item.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decode(Kind.self, forKey: .kind)
        date = try c.decode(Date.self, forKey: .date)
        mailKey = try c.decodeIfPresent(String.self, forKey: .mailKey)
        from = try c.decodeIfPresent(String.self, forKey: .from)
        subject = try c.decodeIfPresent(String.self, forKey: .subject)
        aiCategory = try c.decodeIfPresent(MailCategory.self, forKey: .aiCategory)
        ownerCategory = try c.decodeIfPresent(MailCategory.self, forKey: .ownerCategory)
        aiTopic = MailTopic.lenient(c, .aiTopic)
        ownerTopic = MailTopic.lenient(c, .ownerTopic)
        suggested = try c.decodeIfPresent(TaskSuggestion.self, forKey: .suggested)
        final = try c.decodeIfPresent(TaskSuggestion.self, forKey: .final)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        deleted = try c.decode(Bool.self, forKey: .deleted)
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, date, mailKey, from, subject, aiCategory, ownerCategory, aiTopic, ownerTopic, suggested, final, text, updatedAt, deleted
    }
}

/// The owner's decisions about one mail: a category or topic he set and what happened to its
/// suggestion.
public struct MailDecision: Codable, Sendable, Equatable {
    public enum TaskState: String, Codable, Sendable {
        case added, discarded
    }

    public var key: String
    /// The category he chose; nil keeps Claude's or the rule's.
    public var category: MailCategory?
    /// The topic he moved it to; wins over Claude's.
    public var topic: MailTopic?
    public var task: TaskState?
    /// The task made from the suggestion, when added.
    public var taskID: String?
    public var updatedAt: Date
    public var deleted: Bool

    public init(key: String, category: MailCategory? = nil, topic: MailTopic? = nil, task: TaskState? = nil, taskID: String? = nil,
                updatedAt: Date, deleted: Bool = false) {
        self.key = key
        self.category = category
        self.topic = topic
        self.task = task
        self.taskID = taskID
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    /// Nothing chosen (no category, topic or task): as good as no decision, kept as a tombstone.
    public var choosesNothing: Bool { category == nil && topic == nil && task == nil && taskID == nil }

    // Synced: a topic a later version adds reads as none, rather than losing the decision.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        category = try c.decodeIfPresent(MailCategory.self, forKey: .category)
        topic = MailTopic.lenient(c, .topic)
        task = try c.decodeIfPresent(TaskState.self, forKey: .task)
        taskID = try c.decodeIfPresent(String.self, forKey: .taskID)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        deleted = try c.decode(Bool.self, forKey: .deleted)
    }

    enum CodingKeys: String, CodingKey { case key, category, topic, task, taskID, updatedAt, deleted }
}
