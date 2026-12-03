import Foundation

/// One rule for every search field (the search page, All Tasks, saved views, Plan): every word
/// typed has to be there, in any order, case and accents don't matter ("muller" finds
/// "Müller"), in the title, the description, the tags or the group's name; "#tag" words look
/// at the tags only, and an ID ("SL-12") finds its task.
public enum TaskSearch {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    public static func matches(_ query: String, title: String, notes: String = "", tags: [String] = [],
                               groupNames: [String] = [], idLabels: [String] = []) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let text = fold(([title, notes] + groupNames).joined(separator: " "))
        let foldedTags = tags.map(fold)
        let ids = Set(idLabels.map { $0.uppercased() })
        for word in words {
            if word.hasPrefix("#") {
                let tag = fold(String(word.drop { $0 == "#" }))
                guard tag.isEmpty || foldedTags.contains(where: { $0.hasPrefix(tag) }) else { return false }
                continue
            }
            if ids.contains(word.uppercased()) { continue }
            let folded = fold(word)
            if text.contains(folded) || foldedTags.contains(where: { $0.contains(folded) }) { continue }
            return false
        }
        return true
    }
}
