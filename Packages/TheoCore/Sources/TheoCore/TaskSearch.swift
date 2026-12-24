import Foundation

/// One rule for every search field (the search page, All Tasks, saved views, Plan): every word
/// typed has to be there, in any order, case and accents don't matter ("muller" finds
/// "Müller"), in the title, the description, the tags or the group's name; "#tag" words look
/// at the tags only, and an ID ("SL-12") finds its task. German spelled without umlauts finds
/// them too, and the other way round ("Mueller" and "Müller", "Strasse" and "Straße").
public enum TaskSearch {
    public static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    /// German as spelled without umlauts ("Müller" → "mueller", "Straße" → "strasse"), folded
    /// like `fold`. Compared letter by letter, so an umlaut pasted as "u" and two dots counts too.
    public static func transliterated(_ text: String) -> String {
        var result = ""
        for character in text.lowercased() {
            switch character {
            case "ä": result += "ae"
            case "ö": result += "oe"
            case "ü": result += "ue"
            case "ß": result += "ss"
            default: result.append(character)
            }
        }
        return fold(result)
    }

    /// How German writes an umlaut (or ß) without it.
    private static let spelledOut = ["ae", "oe", "ue", "ss"]

    public static func matches(_ query: String, title: String, notes: String = "", tags: [String] = [],
                               groupNames: [String] = [], idLabels: [String] = []) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let text = fold(([title, notes] + groupNames).joined(separator: " "))
        let foldedTags = tags.map(fold)
        let ids = Set(idLabels.map { $0.uppercased() })
        // The umlauts spelled out, made only for a word the plain rule misses.
        var german: (text: String, tags: [String])?
        for word in words {
            if word.hasPrefix("#") {
                let tag = fold(String(word.drop { $0 == "#" }))
                guard tag.isEmpty || foldedTags.contains(where: { $0.hasPrefix(tag) }) else { return false }
                continue
            }
            if ids.contains(word.uppercased()) { continue }
            let folded = fold(word)
            if text.contains(folded) || foldedTags.contains(where: { $0.contains(folded) }) { continue }
            // Only a word with an umlaut, or one spelled out ("ue", "ss"), can read differently.
            let spelled = transliterated(word)
            guard spelled != folded || Self.spelledOut.contains(where: { folded.contains($0) }) else { return false }
            if german == nil {
                german = (text: transliterated(([title, notes] + groupNames).joined(separator: " ")), tags: tags.map(transliterated))
            }
            if let german, german.text.contains(spelled) || german.tags.contains(where: { $0.contains(spelled) }) { continue }
            return false
        }
        return true
    }
}
