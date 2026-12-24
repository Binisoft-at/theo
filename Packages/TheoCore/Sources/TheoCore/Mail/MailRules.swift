import Foundation

/// Applying the owner's rules to a mail, before and instead of Claude.
public enum MailRules {
    public struct Verdict: Equatable, Sendable {
        /// The category the rules force; nil when no category rule matches.
        public var forced: MailCategory?
        /// A rule says not to suggest tasks for this mail.
        public var noTasks: Bool

        public init(forced: MailCategory? = nil, noTasks: Bool = false) {
            self.forced = forced
            self.noTasks = noTasks
        }
    }

    /// What the live rules say about a mail. When several category rules match, ignore beats
    /// important beats other beats normal: hiding is what the owner asked for most explicitly,
    /// and an important mail must never end up quietly under Other.
    public static func verdict(for m: MailMessage, rules: [MailRule]) -> Verdict {
        Prepared(rules).verdict(for: m)
    }

    /// The live rules made ready once for many mails (a page of 500 mails against every rule):
    /// each matcher normalized and each subject rule's words folded once, a mail's subject
    /// folded once for all subject rules.
    public struct Prepared: Sendable {
        private let entries: [(action: MailRule.Action, matcher: MailMatcher, words: [String])]

        public init(_ rules: [MailRule]) {
            entries = rules.filter { !$0.deleted }.map { rule in
                let matcher = rule.matcher.normalized
                if case .subject(let keyword) = matcher { return (rule.action, matcher, CalendarAssign.words(keyword)) }
                return (rule.action, matcher, [])
            }
        }

        public func verdict(for m: MailMessage) -> Verdict {
            var subjectWords: [String]?
            var actions = Set<MailRule.Action>()
            for entry in entries {
                let hit: Bool
                if case .subject = entry.matcher {
                    let words = subjectWords ?? CalendarAssign.words(m.subject)
                    subjectWords = words
                    hit = CalendarAssign.contains(words, entry.words)
                } else {
                    hit = entry.matcher.matchesNormalized(m)
                }
                if hit { actions.insert(entry.action) }
            }
            let order: [MailRule.Action] = [.ignore, .important, .other, .normal]
            return Verdict(forced: order.first(where: actions.contains)?.category, noTasks: actions.contains(.noTasks))
        }
    }

    /// The live rules that match a mail.
    public static func matching(_ m: MailMessage, rules: [MailRule]) -> [MailRule] {
        rules.filter { !$0.deleted && $0.matcher.matches(m) }
    }

    /// Whether a live rule already does the same (same action, same mails).
    public static func hasEquivalent(_ rule: MailRule, in rules: [MailRule]) -> Bool {
        rules.contains { !$0.deleted && $0.action == rule.action && $0.matcher.isSame(as: rule.matcher) }
    }

    /// The rules with a new one added. A category rule replaces the other category rules for
    /// the same mails (they are turned into tombstones), so "always important" and "ignore"
    /// for one sender never both stand. A rule that already exists changes nothing. Each
    /// changed rule is dated after the version it replaces, also when that one came from a
    /// device whose clock is ahead: the sync keeps the newer version.
    public static func adding(_ rule: MailRule, to rules: [MailRule], now: Date) -> [MailRule] {
        if hasEquivalent(rule, in: rules) { return rules }
        var result = rules.map { old -> MailRule in
            guard !old.deleted, rule.action.category != nil, old.action.category != nil,
                  old.action != rule.action, old.matcher.isSame(as: rule.matcher) else { return old }
            var gone = old
            gone.deleted = true
            gone.updatedAt = after(old.updatedAt, now)
            return gone
        }
        var added = rule
        added.deleted = false
        added.updatedAt = max(rule.updatedAt, now)
        if let index = result.firstIndex(where: { $0.id == rule.id }) {
            added.updatedAt = after(result[index].updatedAt, added.updatedAt)
            result[index] = added
        } else {
            result.append(added)
        }
        return result
    }

    /// `now`, but at least a millisecond after `previous` (the sync keeps dates to the
    /// millisecond, so less would read as the same time).
    static func after(_ previous: Date, _ now: Date) -> Date {
        max(now, previous.addingTimeInterval(0.001))
    }
}

/// A "Theo noticed" card: a pattern in the owner's own corrections and a rule that would save
/// him the work.
public struct MailNotice: Identifiable, Sendable, Equatable {
    /// Stable for the pattern, so a dismissed card stays dismissed.
    public var id: String
    public var text: String
    /// The title of the button that adds the rule ("Ignore", "Always Other").
    public var acceptTitle: String
    public var rule: MailRule

    public init(id: String, text: String, acceptTitle: String, rule: MailRule) {
        self.id = id
        self.text = text
        self.acceptTitle = acceptTitle
        self.rule = rule
    }
}

/// Patterns in the memory that suggest a rule. Local and deterministic: no AI.
public enum MailPatterns {
    /// How many corrections or discards make a pattern.
    public static let threshold = 3

    /// Notices, most corrections first:
    /// - three or more mails from one sender moved to the same category suggest a rule for the
    ///   sender; from one domain (several senders, not a free mail domain) a rule for the domain;
    /// - three or more discarded suggestions from one sender suggest "no task suggestions"
    ///   (counted since the owner last took a task from that sender).
    /// A pattern is skipped when the owner changed his mind since (his newest correction for that
    /// sender says something else), when an equivalent rule exists, or when its id is dismissed.
    public static func notices(memory: [MailMemoryItem], rules: [MailRule], dismissed: Set<String>, now: Date,
                               freeMail: Set<String> = MailMatcher.freeMailDomains) -> [MailNotice] {
        let live = memory.filter { !$0.deleted }
        var found: [(notice: MailNotice, count: Int)] = []

        let corrections = live.filter { $0.kind == .correction && $0.ownerCategory != nil && !($0.from ?? "").isEmpty }
        let bySender = Dictionary(grouping: corrections) { $0.from ?? "" }
        for (sender, items) in bySender {
            guard let newest = items.max(by: { $0.date < $1.date }), let category = newest.ownerCategory else { continue }
            let count = distinctMails(items.filter { $0.ownerCategory == category })
            guard count >= threshold else { continue }
            found.append((notice(action: .forCategory(category), matcher: .sender(sender), count: count, now: now), count))
        }

        let byDomain = Dictionary(grouping: corrections) { MailAddress(address: $0.from ?? "").domain }
        for (domain, items) in byDomain where !domain.isEmpty && !freeMail.contains(domain) {
            guard let newest = items.max(by: { $0.date < $1.date }), let category = newest.ownerCategory else { continue }
            let agreeing = items.filter { $0.ownerCategory == category }
            let senders = Set(agreeing.compactMap(\.from))
            let count = distinctMails(agreeing)
            guard senders.count >= 2, count >= threshold else { continue }
            found.append((notice(action: .forCategory(category), matcher: .domain(domain), count: count, now: now), count))
        }

        // A task the owner took from a sender (as suggested or edited) shows its suggestions
        // can be useful: only discards after the newest one count.
        let taskDecisions = live.filter { [.taskAdded, .taskEdited, .taskDiscarded].contains($0.kind) && !($0.from ?? "").isEmpty }
        for (sender, items) in Dictionary(grouping: taskDecisions, by: { $0.from ?? "" }) {
            let lastTaken = items.filter { $0.kind != .taskDiscarded }.map(\.date).max()
            let count = distinctMails(items.filter { item in
                item.kind == .taskDiscarded && lastTaken.map { item.date > $0 } ?? true
            })
            guard count >= threshold else { continue }
            found.append((notice(action: .noTasks, matcher: .sender(sender), count: count, now: now), count))
        }

        return found
            .filter { !dismissed.contains($0.notice.id) && !covered($0.notice.rule, by: rules) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.notice.id < $1.notice.id }
            .map(\.notice)
    }

    /// The number of different mails among the items: moving one mail back and forth is one.
    static func distinctMails(_ items: [MailMemoryItem]) -> Int {
        Set(items.map { $0.mailKey ?? $0.id }).count
    }

    /// Whether a live rule already does what the notice suggests, also through a domain rule
    /// that covers the sender.
    static func covered(_ rule: MailRule, by rules: [MailRule]) -> Bool {
        if MailRules.hasEquivalent(rule, in: rules) { return true }
        guard case .sender(let address) = rule.matcher else { return false }
        let domain = MailAddress(address: address).domain
        return rules.contains { old in
            guard !old.deleted, old.action == rule.action, case .domain(let parent) = old.matcher.normalized else { return false }
            return MailMatcher.domain(domain, isWithin: parent)
        }
    }

    static func notice(action: MailRule.Action, matcher: MailMatcher, count: Int, now: Date) -> MailNotice {
        let rule = MailRule(action: action, matcher: matcher, now: now)
        let isDomain = matcher.kind == "domain"
        let who = isDomain ? "@" + matcher.value : matcher.value
        let them = isDomain ? "mail from this domain" : "mail from this sender"
        let text: String
        let accept: String
        switch action {
        case .ignore:
            text = "You ignored \(count) mails from \(who). Ignore \(them) from now on?"
            accept = "Ignore"
        case .important:
            text = "You marked \(count) mails from \(who) as important. Always treat \(them) as important?"
            accept = "Always Important"
        case .normal:
            text = "You moved \(count) mails from \(who) to Normal. Always put \(them) there?"
            accept = "Always Normal"
        case .other:
            text = "You moved \(count) mails from \(who) to Other. Always put \(them) there?"
            accept = "Always Other"
        case .noTasks:
            text = "You discarded \(count) task suggestions for mails from \(who). Stop suggesting tasks for them?"
            accept = "No Suggestions"
        }
        return MailNotice(id: "notice-" + action.rawValue + "-" + matcher.kind + "-" + matcher.value, text: text,
                          acceptTitle: accept, rule: rule)
    }
}
