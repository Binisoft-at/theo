import Foundation

/// Appointments from the calendar (Google, iCloud, Exchange: whatever the device's Calendar app
/// shows) that become work in Theo. Theo asks what an appointment was; the answer is a group
/// ("Nachhilfe") or "not work". A group turns it into a finished task in that group, on the
/// appointment's day, counted in lessons as Power Hours, with its description as notes. Answers can
/// be remembered as rules ("Nachhilfe…" → Nachhilfe), which then assign later appointments on
/// their own. Which appointments were answered is kept in a ledger, so nothing is asked twice.
public enum CalendarAssign {
    /// One appointment, as Theo needs it.
    public struct Event: Equatable, Hashable, Sendable, Identifiable {
        /// Stable across devices: the calendar server's ID with the start (a repeating
        /// appointment shares its ID with every occurrence).
        public let key: String
        public let title: String
        public let start: Date
        public let end: Date
        public let isAllDay: Bool
        public let notes: String
        public let location: String
        /// The calendar's name, for the list.
        public let calendar: String

        public var id: String { key }

        public init(key: String, title: String, start: Date, end: Date, isAllDay: Bool = false,
                    notes: String = "", location: String = "", calendar: String = "") {
            self.key = key
            self.title = title
            self.start = start
            self.end = end
            self.isAllDay = isAllDay
            self.notes = notes
            self.location = location
            self.calendar = calendar
        }

        /// The title as shown, never empty.
        public var shownTitle: String {
            let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Appointment" : trimmed
        }

        /// Its length in Power Hours, counted in lessons (50 minutes: 1 PH, 100 minutes: 2 PH).
        public var powerHours: Double { CalendarAssign.powerHours(start: start, end: end) }

        /// What the finished task keeps as its notes: the description, then the place.
        public var taskNotes: String {
            var parts: [String] = []
            let description = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !description.isEmpty { parts.append(description) }
            let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
            if !place.isEmpty { parts.append("📍 " + place) }
            return parts.joined(separator: "\n")
        }
    }

    /// What an appointment was.
    public enum Target: Equatable, Hashable, Sendable {
        /// Work for this group (nil: Quick Entry, no group).
        case group(UUID?)
        /// Not work: Theo doesn't ask about it again.
        case ignore

        /// "g:<uuid>", "g:" (Quick Entry) or "x".
        public var raw: String {
            switch self {
            case .group(let id): "g:" + (id?.uuidString ?? "")
            case .ignore: "x"
            }
        }

        public init?(raw: String) {
            if raw == "x" { self = .ignore; return }
            guard raw.hasPrefix("g:") else { return nil }
            let id = String(raw.dropFirst(2))
            if id.isEmpty { self = .group(nil); return }
            guard let uuid = UUID(uuidString: id) else { return nil }
            self = .group(uuid)
        }
    }

    /// A remembered answer: appointments whose title contains these words get this target.
    public struct Rule: Equatable, Hashable, Sendable, Identifiable {
        public let id: String
        /// The words to look for, as typed ("Nachhilfe"); matched without case or accents.
        public var keyword: String
        public var target: Target

        public init(id: String = UUID().uuidString, keyword: String, target: Target) {
            self.id = id
            self.keyword = keyword
            self.target = target
        }
    }

    // MARK: - Words

    /// Lowercased, without accents.
    public static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    /// The words of a text, folded: "Mathe-Nachhilfe (Max)" → ["mathe", "nachhilfe", "max"].
    public static func words(_ text: String) -> [String] {
        folded(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// Whether `title` contains the rule's words, in order and next to each other.
    public static func matches(_ title: String, keyword: String) -> Bool {
        contains(words(title), words(keyword))
    }

    /// Whether `needle` (folded words) stands in `haystack` (folded words), in order and next
    /// to each other; never for no words.
    public static func contains(_ haystack: [String], _ needle: [String]) -> Bool {
        guard !needle.isEmpty, haystack.count >= needle.count else { return false }
        for start in 0...(haystack.count - needle.count) where haystack[start..<(start + needle.count)].elementsEqual(needle) {
            return true
        }
        return false
    }

    /// The rule for a title: of those that match, the one with the most words (then the
    /// longest), so "Nachhilfe Max" can go elsewhere than "Nachhilfe".
    public static func rule(for title: String, in rules: [Rule]) -> Rule? {
        rules.filter { matches(title, keyword: $0.keyword) }
            .max { a, b in
                let wordsA = words(a.keyword).count, wordsB = words(b.keyword).count
                if wordsA != wordsB { return wordsA < wordsB }
                return a.keyword.count < b.keyword.count
            }
    }

    /// What several appointments have in common, for a rule: the words they all start with
    /// ("Nachhilfe Max", "Nachhilfe Anna" → "Nachhilfe"), in the first title's spelling. One
    /// title, or titles that share no first word, give the first title as it is.
    public static func keyword(for titles: [String]) -> String {
        let cleaned = titles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = cleaned.first else { return "" }
        guard cleaned.count > 1 else { return first }
        let lists = cleaned.map(words)
        var shared = 0
        while lists.allSatisfy({ $0.count > shared }) && Set(lists.map { $0[shared] }).count == 1 {
            shared += 1
        }
        guard shared > 0 else { return first }
        // The first title's own spelling of those words, up to the end of the last shared one.
        return leadingWords(of: first, count: shared)
    }

    /// The first `count` words of `text` as written (with what's between them).
    static func leadingWords(of text: String, count: Int) -> String {
        var seen = 0
        var inWord = false
        var end = text.startIndex
        for index in text.indices {
            let isWordCharacter = text[index].isLetter || text[index].isNumber
            if isWordCharacter && !inWord {
                inWord = true
            } else if !isWordCharacter && inWord {
                inWord = false
                seen += 1
                if seen == count { break }
            }
            if isWordCharacter { end = text.index(after: index) }
        }
        return String(text[text.startIndex..<end])
    }

    /// The first word, folded: appointments that share it are offered together
    /// ("Nachhilfe Max" and "Nachhilfe Anna": "Also the other 3?").
    public static func seriesKey(_ title: String) -> String {
        words(title).first ?? ""
    }

    // MARK: - Numbers

    /// An appointment's Power Hours, counted in lessons: 50 minutes are one (Theo's Power Hour),
    /// a double lesson of 100 minutes two, a single one of 45 or 60 minutes still one. Other
    /// lengths in proportion, to the half hour (75 minutes: 1,5), never below a quarter.
    public static func powerHours(start: Date, end: Date) -> Double {
        let minutes = end.timeIntervalSince(start) / 60
        guard minutes > 0 else { return 0 }
        return max(0.25, (minutes / 50 * 2).rounded() / 2)
    }

    /// How appointments counted before 1.8: hours on the clock, to the hundredth (100 minutes:
    /// 1,67 PH).
    static func clockHours(start: Date, end: Date) -> Double {
        let hours = end.timeIntervalSince(start) / 3600
        guard hours > 0 else { return 0 }
        return max(0.01, (hours * 100).rounded() / 100)
    }

    /// A task made from an appointment before 1.8 (`key`; it was finished at the appointment's
    /// `end`), counted in lessons: its new Power Hours, or nil when they were changed by hand
    /// since (or already are the new ones).
    public static func recounted(key: String, end: Date, estimate: Double) -> Double? {
        guard let at = key.range(of: "@", options: .backwards), let seconds = Int(key[at.upperBound...]) else { return nil }
        let start = Date(timeIntervalSince1970: TimeInterval(seconds))
        guard end > start, abs(estimate - clockHours(start: start, end: end)) < 0.001 else { return nil }
        let lessons = powerHours(start: start, end: end)
        return abs(lessons - estimate) < 0.001 ? nil : lessons
    }

    /// The key that stays the same for an appointment on every device.
    public static func key(serverID: String?, localID: String, start: Date) -> String {
        let id = serverID.flatMap { $0.isEmpty ? nil : $0 } ?? localID
        return id + "@" + String(Int(start.timeIntervalSince1970))
    }

    // MARK: - What to ask about

    /// Longer than this, an appointment isn't asked about (left out like an all-day one): a
    /// timed one over several days (a trip, a conference) would be one task with a week's
    /// Power Hours on its last day. A long working day of 12 hours is still asked about.
    public static let longestAsked: TimeInterval = 12 * 3600

    /// The appointments Theo asks about: over by `now`, with a length of at most
    /// `longestAsked`, not all-day, and not answered yet. Oldest first.
    public static func pending(_ events: [Event], ledger: Ledger, now: Date) -> [Event] {
        events
            .filter { !$0.isAllDay && $0.end <= now && $0.end > $0.start && ledger.target(for: $0.key) == nil }
            .filter { $0.end.timeIntervalSince($0.start) <= longestAsked }
            .sorted { ($0.start, $0.key) < ($1.start, $1.key) }
    }

    /// The pending ones a rule answers, with its target. `liveGroups`: the groups that still
    /// exist; a rule for a group not among them (deleted) answers nothing, so Theo asks instead
    /// of filing the work under Quick Entry. Nil: not checked. Quick Entry and "not work"
    /// always apply.
    public static func automatic(_ pending: [Event], rules: [Rule], liveGroups: Set<UUID>? = nil)
        -> [(event: Event, target: Target)] {
        pending.compactMap { event -> (event: Event, target: Target)? in
            guard let match = rule(for: event.title, in: rules) else { return nil }
            if let liveGroups, case .group(let id?) = match.target, !liveGroups.contains(id) { return nil }
            return (event: event, target: match.target)
        }
    }

    /// Others like `event` among `pending` (same first word), not counting itself.
    public static func similar(to event: Event, in pending: [Event]) -> [Event] {
        let series = seriesKey(event.title)
        guard !series.isEmpty else { return [] }
        return pending.filter { $0.key != event.key && seriesKey($0.title) == series }
    }

    // MARK: - Ledger

    /// Which appointments were answered, and how; kept in iCloud so every device knows.
    public struct Ledger: Equatable, Sendable {
        public struct Entry: Equatable, Sendable {
            public var target: Target
            /// The appointment's start, to forget old entries.
            public var start: Date
        }

        public private(set) var entries: [String: Entry] = [:]

        public init(entries: [String: Entry] = [:]) {
            self.entries = entries
        }

        public func target(for key: String) -> Target? { entries[key]?.target }

        public mutating func set(_ target: Target?, for event: Event) {
            if let target {
                entries[event.key] = Entry(target: target, start: event.start)
            } else {
                entries[event.key] = nil
            }
        }

        /// Forgets what's older than `date` (those appointments aren't asked about any more).
        public mutating func prune(before date: Date) {
            entries = entries.filter { $0.value.start >= date }
        }

        /// Both devices' answers together; for the same appointment the one that isn't
        /// "not work" wins (work is what has a task).
        public func merged(with other: Ledger) -> Ledger {
            var result = self
            for (key, entry) in other.entries {
                if let mine = result.entries[key], mine.target != .ignore { continue }
                result.entries[key] = entry
            }
            return result
        }

        /// As JSON: {"key": "g:<uuid>|<seconds>"}.
        public var encoded: String {
            let values = entries.mapValues { $0.target.raw + "|" + String(Int($0.start.timeIntervalSince1970)) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(values) else { return "{}" }
            return String(decoding: data, as: UTF8.self)
        }

        public init(encoded: String?) {
            guard let encoded, let data = encoded.data(using: .utf8),
                  let values = try? JSONDecoder().decode([String: String].self, from: data) else { return }
            for (key, value) in values {
                let parts = value.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2, let target = Target(raw: parts[0]), let seconds = Double(parts[1]) else { continue }
                entries[key] = Entry(target: target, start: Date(timeIntervalSince1970: seconds))
            }
        }
    }

    // MARK: - Rules as text

    /// Rules as JSON (a list of {id, keyword, target}).
    public static func encode(_ rules: [Rule]) -> String {
        let values = rules.map { ["id": $0.id, "keyword": $0.keyword, "target": $0.target.raw] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(values) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decodeRules(_ text: String?) -> [Rule] {
        guard let text, let data = text.data(using: .utf8),
              let values = try? JSONDecoder().decode([[String: String]].self, from: data) else { return [] }
        return values.compactMap { value in
            guard let id = value["id"], let keyword = value["keyword"], !words(keyword).isEmpty,
                  let raw = value["target"], let target = Target(raw: raw) else { return nil }
            return Rule(id: id, keyword: keyword, target: target)
        }
    }

    /// `rules` with one for `keyword` (an existing rule with the same words takes the new target).
    public static func remembering(_ keyword: String, as target: Target, in rules: [Rule]) -> [Rule] {
        let wanted = words(keyword)
        guard !wanted.isEmpty else { return rules }
        var result = rules
        if let index = result.firstIndex(where: { words($0.keyword) == wanted }) {
            result[index].target = target
            result[index].keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            result.append(Rule(keyword: keyword.trimmingCharacters(in: .whitespacesAndNewlines), target: target))
        }
        return result
    }
}
