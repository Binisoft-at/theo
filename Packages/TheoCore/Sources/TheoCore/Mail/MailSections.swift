import Foundation

/// One mail on the Mail page, with everything known about it.
public struct MailEntry: Identifiable, Sendable, Equatable {
    public var message: MailMessage
    public var account: MailAccount?
    /// Where it is listed (normal for a mail that isn't sorted yet).
    public var category: MailCategory
    public var analysis: MailAnalysis?
    /// The task suggestion still to decide on: nil once decided, when a rule says no tasks,
    /// for ignored mail, or when Claude suggested none.
    public var suggestion: TaskSuggestion?
    public var decision: MailDecision?
    /// Its topic page: the owner's choice, else Claude's, else `MailTopic.guess`.
    public var topic: MailTopic
    /// True when neither the owner nor Claude chose the topic.
    public var topicIsGuess: Bool
    /// Who sent it, as the page names them: Claude's name for the sender, else
    /// `MailSenders.fallbackName`.
    public var senderName: String
    /// What sender bundles group by (`MailSenders.key`).
    public var senderKey: String

    public var id: String { message.key }

    /// Whether the owner decided its category or its suggestion. A topic he moved it to alone
    /// doesn't settle a mail.
    public var isSettled: Bool { decision.map { $0.category != nil || $0.task != nil } ?? false }

    public init(message: MailMessage, account: MailAccount?, category: MailCategory, analysis: MailAnalysis?,
                suggestion: TaskSuggestion?, decision: MailDecision?, topic: MailTopic = .info, topicIsGuess: Bool = true,
                senderName: String = "", senderKey: String = "") {
        self.message = message
        self.account = account
        self.category = category
        self.analysis = analysis
        self.suggestion = suggestion
        self.decision = decision
        self.topic = topic
        self.topicIsGuess = topicIsGuess
        self.senderName = senderName
        self.senderKey = senderKey
    }
}

public struct MailSectionsResult: Sendable, Equatable {
    public var important: [MailEntry]
    public var normal: [MailEntry]
    public var other: [MailEntry]
    public var ignored: [MailEntry]
    /// Not analysed yet (or there is no Claude): listed newest first, unsorted.
    public var unsorted: [MailEntry]

    public init(important: [MailEntry] = [], normal: [MailEntry] = [], other: [MailEntry] = [],
                ignored: [MailEntry] = [], unsorted: [MailEntry] = []) {
        self.important = important
        self.normal = normal
        self.other = other
        self.ignored = ignored
        self.unsorted = unsorted
    }

    /// Important mails the owner hasn't decided anything about (moving one to another topic
    /// doesn't count: it still needs him).
    public var importantCount: Int { important.filter { !$0.isSettled }.count }

    /// Important mails not dealt with yet, for the sidebar's count: not settled by the owner
    /// (`MailEntry.isSettled`), and either a suggestion still open or sorted after `seenUntil`
    /// (when he last looked at the page). Looking is enough for a mail without a suggestion:
    /// moving it out of Important would teach Claude the opposite. When it was sorted counts, not
    /// its Date header, so a mail with an old date that was only just sorted still counts.
    public func unseenImportantCount(seenUntil: Date) -> Int {
        important.filter { entry in
            !entry.isSettled && (entry.suggestion != nil || (entry.analysis?.analyzedAt ?? entry.message.date) > seenUntil)
        }.count
    }

    /// Every entry, in page order.
    public var all: [MailEntry] { important + normal + unsorted + other + ignored }

    /// The suggestions still open, in page order.
    public var suggestions: [MailEntry] { all.filter { $0.suggestion != nil } }
}

/// Sorting mail into the page's sections.
public enum MailSections {
    /// The sections for the mails of one group of the owner's addresses (nil: all). A mail's
    /// category is the owner's own choice, else what a rule forces, else Claude's; without any of
    /// them it is unsorted. Only a rule or the owner hides a mail as ignored. Mails of a deleted
    /// account are left out. Each section is newest first.
    ///
    /// Each entry also gets its topic and sender. A mail Claude hasn't named the sender of yet
    /// takes the name Claude gave other mail from the same domain (or free-mail address), so it
    /// joins their bundle.
    public static func build(messages: [MailMessage], analyses: [String: MailAnalysis], decisions: [String: MailDecision],
                             rules: [MailRule], accounts: [MailAccount], group: MailGroup?) -> MailSectionsResult {
        let accountsByID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt >= b.updatedAt ? a : b })
        var result = MailSectionsResult()
        let shown = messages.filter { m in
            if accountsByID[m.accountID]?.deleted == true { return false }
            return group.map { $0.contains(m, account: accountsByID[m.accountID]) } ?? true
        }
        let prepared = MailRules.Prepared(rules)
        // From all mail, so a group shows the same names as All.
        let learned = learnedNames(messages, analyses: analyses)
        for m in shown.sorted(by: newestFirst) {
            let verdict = prepared.verdict(for: m)
            let decision = decisions[m.key].flatMap { $0.deleted ? nil : $0 }
            let analysis = analyses[m.key].flatMap { $0.deleted ? nil : $0 }
            // Claude is never asked to ignore; should an answer say so anyway, it counts as Other.
            let claude = analysis.map { $0.category == .ignored ? MailCategory.other : $0.category }
            let category = decision?.category ?? verdict.forced ?? claude
            var suggestion = analysis?.task
            if decision?.task != nil || verdict.noTasks || category == .ignored { suggestion = nil }
            let chosen = decision?.topic ?? analysis?.topic
            let named = claudeName(analysis) ?? learned[MailSenders.key(name: nil, message: m)]
            let entry = MailEntry(message: m, account: accountsByID[m.accountID], category: category ?? .normal,
                                  analysis: analysis, suggestion: suggestion, decision: decision,
                                  topic: chosen ?? MailTopic.guess(m), topicIsGuess: chosen == nil,
                                  senderName: named ?? MailSenders.fallbackName(m), senderKey: MailSenders.key(name: named, message: m))
            switch category {
            case .important: result.important.append(entry)
            case .normal: result.normal.append(entry)
            case .other: result.other.append(entry)
            case .ignored: result.ignored.append(entry)
            case nil: result.unsorted.append(entry)
            }
        }
        return result
    }

    /// Claude's name for the sender, tidied; nil when it gave none.
    static func claudeName(_ analysis: MailAnalysis?) -> String? {
        guard let raw = analysis?.sender else { return nil }
        let name = MailText.oneLine(raw, limit: MailBrain.senderLimit)
        return name.isEmpty ? nil : name
    }

    /// The name Claude gave each sender domain (or free-mail address): the most frequent, on a
    /// tie the first alphabetically.
    static func learnedNames(_ messages: [MailMessage], analyses: [String: MailAnalysis]) -> [String: String] {
        var tally: [String: [String: Int]] = [:]
        for m in messages {
            guard let name = claudeName(analyses[m.key].flatMap({ $0.deleted ? nil : $0 })) else { continue }
            let key = MailSenders.key(name: nil, message: m)
            if key != MailSenders.unknownKey { tally[key, default: [:]][name, default: 0] += 1 }
        }
        return tally.compactMapValues { names in
            names.min { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }?.key
        }
    }

    static func newestFirst(_ a: MailMessage, _ b: MailMessage) -> Bool {
        a.date != b.date ? a.date > b.date : a.key < b.key
    }
}
