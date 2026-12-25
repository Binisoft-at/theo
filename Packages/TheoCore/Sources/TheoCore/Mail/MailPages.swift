import Foundation

/// The mails of one sender on a topic page ("Zahlfix 3").
public struct MailSenderBundle: Identifiable, Sendable, Equatable {
    /// The entries' `senderKey`.
    public var id: String
    /// The newest entry's `senderName`.
    public var name: String
    /// Newest first.
    public var entries: [MailEntry]
    public var newest: Date
    /// Entries in Important.
    public var importantCount: Int

    public init(id: String, name: String, entries: [MailEntry], newest: Date, importantCount: Int) {
        self.id = id
        self.name = name
        self.entries = entries
        self.newest = newest
        self.importantCount = importantCount
    }
}

/// One topic's page: its mail bundled by sender.
public struct MailTopicPage: Identifiable, Sendable, Equatable {
    public var topic: MailTopic
    public var id: String { topic.rawValue }
    /// Bundles with important mail first, then the newest; bundles of only Other mail last.
    public var bundles: [MailSenderBundle]
    /// Entries on the page.
    public var count: Int
    public var importantCount: Int

    public init(topic: MailTopic, bundles: [MailSenderBundle], count: Int, importantCount: Int) {
        self.topic = topic
        self.bundles = bundles
        self.count = count
        self.importantCount = importantCount
    }
}

/// A page of the Mail page: Important, or a topic's.
public enum MailPageID: Hashable, Sendable {
    case important
    case topic(MailTopic)

    /// "important", "direct", … for storage and launch arguments.
    public var rawValue: String {
        switch self {
        case .important: "important"
        case .topic(let topic): topic.rawValue
        }
    }

    public init?(rawValue: String) {
        if rawValue == "important" {
            self = .important
        } else if let topic = MailTopic(rawValue: rawValue) {
            self = .topic(topic)
        } else {
            return nil
        }
    }
}

/// The Mail page as pages: Important first, then one page per topic with mail.
public struct MailPagesResult: Sendable, Equatable {
    /// The Important section (newest first).
    public var important: [MailEntry]
    /// Normal mail with a task suggestion still open, newest first: shown on the Important page under
    /// "More Suggestions" so a suggested task is never hidden in a topic page only. (Other mail with
    /// a suggestion still open, which only a rule or the owner's move leaves, is listed too.)
    public var moreSuggestions: [MailEntry]
    /// Only topics with at least one entry, in `MailTopic.allCases` order.
    public var topics: [MailTopicPage]
    /// Not on any topic page.
    public var ignored: [MailEntry]
    /// Entries on the topic pages that Claude hasn't looked at yet (they are there by guess).
    public var unsortedCount: Int

    public init() {
        important = []
        moreSuggestions = []
        topics = []
        ignored = []
        unsortedCount = 0
    }

    /// The pages to show: .important always first, then each topic page.
    public var pageIDs: [MailPageID] { [.important] + topics.map { .topic($0.topic) } }

    public func page(_ topic: MailTopic) -> MailTopicPage? {
        topics.first { $0.topic == topic }
    }

    /// The pages of `sections`. Important mail is on the Important page and on its topic's page;
    /// normal, not yet sorted and other mail on its topic's page; ignored mail on none. On a page,
    /// a bundle holds one sender's entries, newest first; bundles with important mail come first
    /// (newest first), then the others by their newest mail, and bundles of only Other mail after
    /// all of them. Ties go by key, so the order is always the same. `sortable`: the mails Claude
    /// is ever asked about (the newest ones); only those count as waiting to be sorted.
    public static func build(_ sections: MailSectionsResult, sortable: Set<String>? = nil) -> MailPagesResult {
        var result = MailPagesResult()
        result.important = sections.important
        result.ignored = sections.ignored
        let listed = sections.important + sections.normal + sections.unsorted + sections.other
        result.unsortedCount = listed.filter { $0.analysis == nil && (sortable?.contains($0.message.key) ?? true) }.count
        result.moreSuggestions = (sections.normal + sections.unsorted + sections.other)
            .filter { $0.suggestion != nil }
            .sorted { MailSections.newestFirst($0.message, $1.message) }
        let byTopic = Dictionary(grouping: listed, by: \.topic)
        for topic in MailTopic.allCases {
            guard let entries = byTopic[topic], !entries.isEmpty else { continue }
            let bundles = Dictionary(grouping: entries, by: \.senderKey).map { key, group -> MailSenderBundle in
                let sorted = group.sorted { MailSections.newestFirst($0.message, $1.message) }
                return MailSenderBundle(id: key, name: sorted[0].senderName, entries: sorted, newest: sorted[0].message.date,
                                        importantCount: sorted.filter { $0.category == .important }.count)
            }
            result.topics.append(MailTopicPage(topic: topic, bundles: bundles.sorted(by: bundleOrder), count: entries.count,
                                               importantCount: entries.filter { $0.category == .important }.count))
        }
        return result
    }

    /// Important first, then newest first; bundles of only Other mail last.
    static func bundleOrder(_ a: MailSenderBundle, _ b: MailSenderBundle) -> Bool {
        func rank(_ bundle: MailSenderBundle) -> Int {
            if bundle.importantCount > 0 { return 0 }
            return bundle.entries.allSatisfy { $0.category == .other } ? 2 : 1
        }
        let ra = rank(a), rb = rank(b)
        if ra != rb { return ra < rb }
        if a.newest != b.newest { return a.newest > b.newest }
        return a.id < b.id
    }
}
