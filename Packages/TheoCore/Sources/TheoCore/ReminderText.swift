import Foundation

/// A reminder asked for in words: "erinnere mich", "mich erinnern", "remind me", "Erinnerung:",
/// "Reminder:", "mit Erinnerung", "with a reminder", and how long before the deadline it should
/// come ("erinnere mich 30 min vorher", "remind me 1 hour before", "Erinnerung 1 Tag vorher",
/// "eine halbe Stunde vorher", "am Vortag", "the day before", "1 Tag und 1 Stunde vorher"). No
/// amount means at the deadline. `QuickParser` only looks for it next to a deadline.
///
/// "Erinnerung" and "reminder" are nouns too ("Erinnerung an Oma schreiben", "reminder email"),
/// so alone they count only with a colon, after "mit", "with", "set" or "add", before an amount,
/// as the last word (not after "a" or "eine": "Send Anna a reminder"), or as the first word when
/// no preposition follows ("Reminder to call mom", but not "Erinnerung an Oma"). The verb counts
/// only for oneself ("remind me", "erinnere mich"): "Remind Anna about the party" is a task.
public enum ReminderText {
    public struct Match: Equatable, Sendable {
        /// Minutes before the deadline, largest first, the unit `Reminders` stores; [0] = at the
        /// deadline.
        public var offsets: [Int]
        /// The words that go from the title, in order (with link words like "to" in "remind me
        /// to call mom").
        public var ranges: [Range<String.Index>]
        /// The reminder words as typed, for the chip ("erinnere mich 1 Stunde vorher").
        public var text: String

        public init(offsets: [Int], ranges: [Range<String.Index>], text: String) {
            self.offsets = offsets
            self.ranges = ranges
            self.text = text
        }
    }

    /// The reminder words in `text`, nil when there are none.
    public static func find(in text: String) -> Match? {
        let tokens = RelativeDate.tokenize(text)
        guard !tokens.isEmpty else { return nil }
        let reader = Reader(tokens: tokens)
        // Token spans to take out of the title, and the ones that make the chip's words.
        var spans: [Range<Int>] = []
        var shown: [Range<Int>] = []
        var minutes: [Int] = []
        var index = 0
        while index < tokens.count {
            // "30 min vorher erinnern", "1 Tag vorher erinnern"
            if let early = reader.offsets(at: index, needsDirection: true), reader.word(early.end) == "erinnern" {
                minutes += early.minutes
                spans.append(index ..< early.end + 1)
                shown.append(index ..< early.end + 1)
                index = early.end + 1
                continue
            }
            guard let phrase = reader.phrase(at: index) else {
                index += 1
                continue
            }
            let start = max(phrase.start, spans.last?.upperBound ?? 0)
            var end = phrase.end
            if let amount = reader.offsets(at: end, needsDirection: false) {
                minutes += amount.minutes
                end = amount.end
            }
            shown.append(max(phrase.wordsStart, start) ..< end)
            end = reader.linkEnd(at: end, isVerb: phrase.isVerb)
            spans.append(start ..< end)
            index = end
        }
        guard !spans.isEmpty else { return nil }

        // An amount elsewhere: "Erinnerung … 1 Tag vorher", "Reminder: … an hour before".
        index = 0
        while index < tokens.count {
            if !spans.contains(where: { $0.contains(index) }), let found = reader.offsets(at: index, needsDirection: true),
               !spans.contains(where: { $0.overlaps(index ..< found.end) }) {
                minutes += found.minutes
                var start = index
                // "… 1 Tag vorher und 1 Stunde vorher": the "und" goes too.
                if let joiner = reader.word(index - 1), ReminderText.joiners.contains(joiner),
                   spans.contains(where: { $0.upperBound == index - 1 }) {
                    start = index - 1
                }
                spans.append(start ..< found.end)
                shown.append(index ..< found.end)
                index = found.end
                continue
            }
            index += 1
        }

        spans.sort { $0.lowerBound < $1.lowerBound }
        shown.sort { $0.lowerBound < $1.lowerBound }
        let ranges = spans.map { tokens[$0.lowerBound].range.lowerBound ..< tokens[$0.upperBound - 1].range.upperBound }
        let words = shown.filter { !$0.isEmpty }.map { span -> String in
            let range = tokens[span.lowerBound].range.lowerBound ..< tokens[span.upperBound - 1].range.upperBound
            return String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        }
        let offsets = minutes.isEmpty ? [0] : Array(Set(minutes)).sorted(by: >)
        return Match(offsets: offsets, ranges: ranges, text: words.joined(separator: " "))
    }

    // MARK: - Words

    /// Before "Erinnerung"/"reminder" they make it a reminder: "mit Erinnerung", "set a reminder".
    static let nounLeaders: Set<String> = ["mit", "with", "set", "add", "setze", "plus"]

    /// After a leading "Erinnerung"/"reminder" they make it the noun: "Erinnerung an Oma
    /// schreiben", "Reminder email to the team".
    static let nounFollowers: Set<String> = [
        "an", "ans", "für", "fürs", "zum", "zur", "von", "vom", "bei", "beim", "der", "des",
        "schreiben", "schicken", "senden", "verschicken", "nachricht",
        "for", "about", "of", "from", "on", "at", "send", "message",
        "mail", "mails", "email", "emails", "e-mail", "e-mails",
    ]

    /// Before a last "Erinnerung"/"reminder" they make it the noun: "Send Anna a reminder".
    static let articles: Set<String> = [
        "a", "an", "the", "my", "your", "her", "his", "their", "our",
        "eine", "einer", "die", "der", "meine", "deine", "seine", "ihre", "unsere", "keine",
    ]

    /// "und", "and": between two amounts ("1 Tag und 1 Stunde vorher").
    static let joiners: Set<String> = ["und", "and", "&", "+"]

    /// After an amount: before the deadline.
    static let directions: Set<String> = [
        "vorher", "davor", "zuvor", "früher", "before", "beforehand", "ahead", "earlier", "prior", "early",
    ]

    /// Minutes in one of each unit.
    static let units: [String: Int] = [
        "min": 1, "mins": 1, "minute": 1, "minuten": 1, "minutes": 1,
        "h": 60, "std": 60, "stunde": 60, "stunden": 60, "hour": 60, "hours": 60, "hr": 60, "hrs": 60,
        "tag": 1440, "tage": 1440, "tagen": 1440, "day": 1440, "days": 1440,
        "woche": 10080, "wochen": 10080, "week": 10080, "weeks": 10080,
    ]

    /// "30", "1,5", "eine", "an", "anderthalb" as a number.
    static func number(_ word: String) -> Double? {
        if let value = RelativeDate.numberWords[word] { return Double(value) }
        if word == "anderthalb" || word == "eineinhalb" { return 1.5 }
        let dotted = word.replacingOccurrences(of: ",", with: ".")
        guard dotted.range(of: #"^\d{1,3}(?:\.\d{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        return Double(dotted)
    }

    /// "30min", "15m", "1h", "2std", "1d" in one word, in minutes.
    static func attachedAmount(_ word: String) -> Int? {
        guard word.range(of: #"^\d{1,3}(?:min|m|h|std|d)$"#, options: .regularExpression) != nil else { return nil }
        let digits = String(word.prefix(while: { $0.isNumber }))
        let unit = String(word.dropFirst(digits.count))
        guard let value = Int(digits), value > 0 else { return nil }
        switch unit {
        case "min", "m": return value
        case "h", "std": return value * 60
        case "d": return value * 1440
        default: return nil
        }
    }

    private struct Reader {
        let tokens: [RelativeDate.Token]

        func word(_ index: Int) -> String? {
            index >= 0 && index < tokens.count ? tokens[index].word : nil
        }

        /// The reminder words at `index`: where they start (with a "bitte", "set a" or "und"
        /// before them), where the words themselves start, where they end, and whether it's the
        /// verb ("erinnere mich", "remind me").
        func phrase(at index: Int) -> (start: Int, wordsStart: Int, end: Int, isVerb: Bool)? {
            guard let w = word(index) else { return nil }
            let end: Int
            let isVerb: Bool
            switch w {
            case "erinnere", "erinner", "erinnre":
                guard word(index + 1) == "mich" else { return nil }
                end = index + 2
                isVerb = true
            case "remind":
                guard word(index + 1) == "me" else { return nil }
                end = index + 2
                isVerb = true
            case "mich":
                guard word(index + 1) == "erinnern" else { return nil }
                end = index + 2
                isVerb = true
            case "erinnerung", "reminder":
                guard isNoun(at: index) else { return nil }
                end = index + 1
                isVerb = false
            default:
                return nil
            }
            var start = index
            if isVerb {
                if let previous = word(start - 1), previous == "bitte" || previous == "please" { start -= 1 }
            } else {
                var leader = start
                if let previous = word(leader - 1), previous == "a" || previous == "eine" || previous == "einer" { leader -= 1 }
                if let previous = word(leader - 1), ReminderText.nounLeaders.contains(previous) { start = leader - 1 }
            }
            let wordsStart = start
            if let previous = word(start - 1), previous == "und" || previous == "and" { start -= 1 }
            return (start, wordsStart, end, isVerb)
        }

        /// "Erinnerung"/"reminder" as a reminder, not the noun in a title (see the type's notes).
        private func isNoun(at index: Int) -> Bool {
            if tokens[index].raw.hasSuffix(":") { return true }
            var leader = index
            if let previous = word(leader - 1), previous == "a" || previous == "eine" || previous == "einer" { leader -= 1 }
            if let previous = word(leader - 1), ReminderText.nounLeaders.contains(previous) { return true }
            if offsets(at: index + 1, needsDirection: false) != nil { return true }
            guard let next = word(index + 1) else {
                // The last word, but not "Send Anna a reminder", "Oma eine Erinnerung schicken".
                guard let previous = word(index - 1) else { return true }
                return !ReminderText.articles.contains(previous)
            }
            return index == 0 && !ReminderText.nounFollowers.contains(next)
        }

        /// After the reminder words, the words that only link them to the task: "to" in "remind
        /// me to call mom", "an (den)" in "erinnere mich an den Zahnarzt", "daran", "dass", "that".
        func linkEnd(at index: Int, isVerb: Bool) -> Int {
            guard let w = word(index) else { return index }
            guard isVerb else { return w == "to" ? index + 1 : index }
            if ["to", "about", "that", "daran", "dass", "ans"].contains(w) { return index + 1 }
            if w == "an" {
                if let article = word(index + 1), ["den", "die", "das", "dem", "der"].contains(article) { return index + 2 }
                return index + 1
            }
            return index
        }

        /// Amounts at `index` ("30 min", "1 Stunde", "eine halbe Stunde", "1h", "an hour",
        /// several with "und"/"and" between) and the "vorher"/"before" after them, or "am
        /// Vortag" / "the day before". With `needsDirection` the "vorher" must be there.
        func offsets(at index: Int, needsDirection: Bool) -> (minutes: [Int], end: Int)? {
            if let end = dayBefore(at: index) { return ([1440], end) }
            var minutes: [Int] = []
            var end = index
            while let found = amount(at: end) {
                minutes.append(found.minutes)
                end = found.end
                guard let joiner = word(end), ReminderText.joiners.contains(joiner), amount(at: end + 1) != nil else { break }
                end += 1
            }
            guard !minutes.isEmpty else { return nil }
            if let after = direction(at: end) {
                end = after
            } else if needsDirection {
                return nil
            }
            return (minutes, end)
        }

        /// "am Vortag", "Vortag", "the day before".
        private func dayBefore(at index: Int) -> Int? {
            guard let w = word(index) else { return nil }
            if w == "vortag" { return index + 1 }
            if w == "am", word(index + 1) == "vortag" { return index + 2 }
            if w == "the", word(index + 1) == "day", word(index + 2) == "before" { return index + 3 }
            return nil
        }

        /// One amount in minutes, with the index after it.
        private func amount(at index: Int) -> (minutes: Int, end: Int)? {
            guard let w = word(index) else { return nil }
            if let minutes = ReminderText.attachedAmount(w) { return (minutes, index + 1) }
            // "eine halbe Stunde", "half an hour"
            if w == "ein" || w == "eine" || w == "einer", let half = word(index + 1), half == "halbe" || half == "halben",
               let unit = word(index + 2), ReminderText.units[unit] == 60 {
                return (30, index + 3)
            }
            if w == "halbe" || w == "halben", let unit = word(index + 1), ReminderText.units[unit] == 60 {
                return (30, index + 2)
            }
            if w == "half", word(index + 1) == "an", word(index + 2) == "hour" { return (30, index + 3) }
            guard let value = ReminderText.number(w), let unitWord = word(index + 1), let unit = ReminderText.units[unitWord] else {
                return nil
            }
            // "an hour", "a day"; an "an" before anything else is German ("Erinnerung an Tag 3").
            if w == "an", unitWord != "hour" { return nil }
            if w == "a", !["minute", "hour", "day", "week"].contains(unitWord) { return nil }
            let minutes = Int((value * Double(unit)).rounded())
            guard minutes > 0, minutes <= 90 * 1440 else { return nil }
            return (minutes, index + 2)
        }

        /// "vorher", "before", "in advance", "im Voraus": the index after it.
        private func direction(at index: Int) -> Int? {
            guard let w = word(index) else { return nil }
            if ReminderText.directions.contains(w) { return index + 1 }
            if w == "in", word(index + 1) == "advance" { return index + 2 }
            if w == "im", word(index + 1) == "voraus" { return index + 2 }
            return nil
        }
    }
}
