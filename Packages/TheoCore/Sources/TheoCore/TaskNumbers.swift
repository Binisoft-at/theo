import Foundation

/// Task IDs: every task has a number of its own across Theo ("T-57") and, in a group, a number
/// within that group under the group's prefix ("SL-12" for the twelfth task of Stammloop). A
/// grouped task shows its group ID; a task without a group shows its T-number.
///
/// Numbers are handed out in the order tasks were created (also for the ones that existed
/// before IDs did) and never change after that, except to settle a clash: two devices that
/// added tasks while apart can hand out the same number, and once they see each other's tasks
/// the older task keeps it and the newer one gets the next free number. Every device works this
/// out the same way, so they all end up with the same IDs.
public enum TaskNumbers {
    /// Keys in a task's synced extras.
    public static let numberKey = "num"
    public static let groupNumberKey = "gnum"
    /// Key in a group's synced extras.
    public static let prefixKey = "prefix"
    /// Prefix of the Theo-wide number.
    public static let mainPrefix = "T"

    /// A task's number within a group: which group it was counted in, and the count.
    public struct GroupNumber: Equatable, Hashable, Sendable {
        public var groupID: String
        public var number: Int

        public init(groupID: String, number: Int) {
            self.groupID = groupID
            self.number = number
        }

        /// "<group uuid>:12", as stored.
        public var raw: String { groupID + ":" + String(number) }

        public init?(raw: String) {
            guard let colon = raw.lastIndex(of: ":"), let number = Int(raw[raw.index(after: colon)...]), number > 0 else { return nil }
            let group = String(raw[..<colon])
            guard !group.isEmpty else { return nil }
            self.init(groupID: group, number: number)
        }
    }

    /// A task as numbering needs it.
    public struct Record: Equatable, Sendable {
        public var id: String
        public var createdAt: Date
        /// The group it's in now (nil: none).
        public var groupID: String?
        public var number: Int?
        public var groupNumber: GroupNumber?

        public init(id: String, createdAt: Date, groupID: String?, number: Int? = nil, groupNumber: GroupNumber? = nil) {
            self.id = id
            self.createdAt = createdAt
            self.groupID = groupID
            self.number = number
            self.groupNumber = groupNumber
        }
    }

    /// What has to change for one task.
    public struct Change: Equatable, Sendable {
        public var id: String
        /// The new Theo-wide number, nil when it stays.
        public var number: Int?
        /// The new group number, nil when it stays.
        public var groupNumber: GroupNumber?
    }

    /// The numbers to hand out: to tasks that have none, a group number to tasks without one in
    /// their current group, and a new number to the newer task of every clash. Deterministic.
    public static func assign(_ records: [Record]) -> [Change] {
        let ordered = records.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        var changes: [String: Change] = [:]
        func change(_ id: String) -> Change { changes[id] ?? Change(id: id, number: nil, groupNumber: nil) }

        // Theo-wide numbers.
        var next = (records.compactMap(\.number).max() ?? 0) + 1
        var taken: Set<Int> = []
        for record in ordered {
            if let number = record.number, number > 0, !taken.contains(number) {
                taken.insert(number)
                continue
            }
            var update = change(record.id)
            update.number = next
            taken.insert(next)
            next += 1
            changes[record.id] = update
        }

        // Numbers within each group.
        var nextInGroup: [String: Int] = [:]
        for record in records {
            guard let group = record.groupID, let current = record.groupNumber, current.groupID == group else { continue }
            nextInGroup[group] = max(nextInGroup[group] ?? 1, current.number + 1)
        }
        var takenInGroup: [String: Set<Int>] = [:]
        for record in ordered {
            guard let group = record.groupID else { continue }
            if let current = record.groupNumber, current.groupID == group, current.number > 0,
               !(takenInGroup[group]?.contains(current.number) ?? false) {
                takenInGroup[group, default: []].insert(current.number)
                continue
            }
            let number = nextInGroup[group] ?? 1
            nextInGroup[group] = number + 1
            takenInGroup[group, default: []].insert(number)
            var update = change(record.id)
            update.groupNumber = GroupNumber(groupID: group, number: number)
            changes[record.id] = update
        }
        return ordered.compactMap { changes[$0.id] }
    }

    /// "SL-12".
    public static func label(prefix: String, number: Int) -> String {
        prefix + "-" + String(number)
    }

    /// A prefix as typed: letters and digits, upper case, at most 6 ("sl" → "SL").
    public static func cleanPrefix(_ text: String) -> String {
        String(text.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
            .map(Character.init).prefix(6))
    }

    /// A prefix for a group without one, made from its name and different from `taken`:
    /// the initials of several words ("Geld & Finanzen" → "GF", "Business Software" → "BS"),
    /// else the first two letters ("Stammloop" → "ST"); longer or numbered when taken.
    public static func defaultPrefix(for name: String, taken: Set<String> = []) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !$0.isEmpty }
        let letters = cleanPrefix(words.joined())
        var candidates: [String] = []
        if words.count > 1 {
            candidates.append(cleanPrefix(words.compactMap(\.first).map(String.init).joined()))
        }
        for length in 2...4 where letters.count >= length {
            candidates.append(String(letters.prefix(length)))
        }
        if letters.count == 1 { candidates.append(letters) }
        let base = candidates.first { !$0.isEmpty } ?? "G"
        if let free = candidates.first(where: { !$0.isEmpty && $0 != mainPrefix && !taken.contains($0) }) { return free }
        var suffix = 2
        while taken.contains(base + String(suffix)) || base + String(suffix) == mainPrefix { suffix += 1 }
        return base + String(suffix)
    }

    /// A group as prefix settling needs it.
    public struct PrefixHolder: Equatable, Sendable {
        public var id: String
        public var createdAt: Date
        public var name: String
        public var prefix: String?

        public init(id: String, createdAt: Date, name: String, prefix: String?) {
            self.id = id
            self.createdAt = createdAt
            self.name = name
            self.prefix = prefix
        }
    }

    /// New prefixes for groups whose prefix clashes, by group id: two groups with the same
    /// prefix (typed twice, or made on two devices while apart) or a group with the Theo-wide
    /// "T". As with numbers, the older group keeps it and the newer one gets a fresh one from its
    /// name, different from every prefix kept and from `alsoTaken` (deleted groups'). Groups
    /// without a clash are not in the result. Deterministic, so every device settles alike.
    public static func settlePrefixes(_ groups: [PrefixHolder], alsoTaken: Set<String> = []) -> [String: String] {
        let ordered = groups.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        var kept: Set<String> = []
        var clashing: [PrefixHolder] = []
        for group in ordered {
            guard let prefix = group.prefix, !prefix.isEmpty else { continue }
            if prefix == mainPrefix || kept.contains(prefix) {
                clashing.append(group)
            } else {
                kept.insert(prefix)
            }
        }
        var taken = kept.union(alsoTaken)
        var result: [String: String] = [:]
        for group in clashing {
            let fresh = defaultPrefix(for: group.name, taken: taken)
            taken.insert(fresh)
            result[group.id] = fresh
        }
        return result
    }

    /// Whether `text` looks like an ID ("sl-12", "T-57"), for search.
    public static func parseLabel(_ text: String) -> (prefix: String, number: Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).uppercased()
        guard let dash = trimmed.lastIndex(of: "-") else { return nil }
        let prefix = String(trimmed[..<dash])
        guard !prefix.isEmpty, prefix == cleanPrefix(prefix), let number = Int(trimmed[trimmed.index(after: dash)...]), number > 0 else {
            return nil
        }
        return (prefix, number)
    }
}
