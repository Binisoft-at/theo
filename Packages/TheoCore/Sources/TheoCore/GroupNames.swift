import Foundation

/// Group names as people type them where a group can be made (Move to… → New Group).
public enum GroupNames {
    /// The group already called `name`, ignoring case, accents, spaces and punctuation ("work",
    /// " Work ", "WORK" all find Work; "Workshop" doesn't). A top-level group comes before a
    /// subgroup of the same name. nil for an empty name or when no group has it. Exact, unlike
    /// `QuickParser.matchGroup`, which would also find "Gardening" for "Garden".
    public static func existing(named name: String, in groups: [QuickParser.GroupRef]) -> QuickParser.GroupRef? {
        let key = matchKey(name)
        guard !key.isEmpty else { return nil }
        let same = groups.filter { matchKey($0.name) == key }
        return same.first(where: { $0.parentID == nil }) ?? same.first
    }

    /// Letters and digits, folded ("Theo Launch" → "theolaunch"); a name without any (only an
    /// emoji) as typed, folded and trimmed.
    static func matchKey(_ name: String) -> String {
        let squashed = TokenCompletion.squash(name)
        if !squashed.isEmpty { return squashed }
        return TokenCompletion.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
