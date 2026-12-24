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

    /// A task's text folded (and spelled out), by its raw text: a search runs over every task
    /// again for each word typed, and each store change while results show, so a task is folded
    /// once per change of its text instead of once per query. Keyed on the raw text, so an edit
    /// is folded anew and an answer is never stale. NSCache is thread-safe and lets go of
    /// entries under pressure.
    private final class Folded {
        let value: String
        init(_ value: String) { self.value = value }
    }

    nonisolated(unsafe) private static let plainCache: NSCache<NSString, Folded> = {
        let cache = NSCache<NSString, Folded>()
        cache.countLimit = 12_000
        return cache
    }()

    nonisolated(unsafe) private static let germanCache: NSCache<NSString, Folded> = {
        let cache = NSCache<NSString, Folded>()
        cache.countLimit = 12_000
        return cache
    }()

    private static func cached(_ text: String, in cache: NSCache<NSString, Folded>, _ make: (String) -> String) -> String {
        let key = NSString(string: text)
        if let known = cache.object(forKey: key) { return known.value }
        let value = make(text)
        cache.setObject(Folded(value), forKey: key)
        return value
    }

    public static func matches(_ query: String, title: String, notes: String = "", tags: [String] = [],
                               groupNames: [String] = [], idLabels: [String] = []) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let haystack = ([title, notes] + groupNames).joined(separator: " ")
        let text = cached(haystack, in: plainCache, fold)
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
                german = (text: cached(haystack, in: germanCache, transliterated), tags: tags.map(transliterated))
            }
            if let german, german.text.contains(spelled) || german.tags.contains(where: { $0.contains(spelled) }) { continue }
            return false
        }
        return true
    }
}
