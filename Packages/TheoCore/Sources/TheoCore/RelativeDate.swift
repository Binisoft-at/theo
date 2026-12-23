import Foundation

/// Dates and times the way people type them, in English and German: "morgen", "bis Freitag",
/// "next week", "in 3 Tagen", "am 15.12. um 14 Uhr", "15. Dezember um 10 Uhr", "Dec 15 at 3pm",
/// "tomorrow 5pm". Deterministic and measured from the logical day, so "morgen" typed at 01:30
/// means the day after the day you're still in.
///
/// Whole words only: "Morgenroutine" or "Montagsmeeting" never match, and short weekdays
/// ("fr", "do", "mon") count only right after a connector ("bis Fr") or capitalised right
/// before a time ("Mi 15 Uhr"), so "Mail an Fr. Müller" or "do the laundry" stay text.
/// "Morgen" as a noun ("am Morgen", "guten Morgen") isn't a date, and "ab Montag" (starting
/// Monday) isn't a deadline. A part of the day goes with its day or time ("heute Abend",
/// "morgen früh", "um 8 abends" = 20:00).
///
/// Month names count in German (also "Jänner", "Feber", "Mär", "Mrz", "Okt", "Dez", with or
/// without a dot) and English, day first or month first ("15. Dezember", "15 Dez.", "Dec 15",
/// "December 15th", "15th of December"), with a year if one follows. Without a year a day that
/// has passed this year is next year's. "Jan" is a name too, so "Jan 3" needs more to be a date
/// ("Jan 3rd", "15. Jan", "on Jan 3", a year or a time after it); "May" and "March" count only
/// capitalised.
///
/// Times: a bare hour ("um 3", "at 3", "halb 3") from 1 to 7 is in the afternoon or evening
/// (15:00, 14:30) unless a morning word goes with it ("um 6 früh", "morgens um 6", "in der Früh",
/// "am Morgen"); "Uhr", minutes or am/pm keep the hour as typed, and after midnight a bare hour
/// still ahead that night is that one ("um 2" at 01:30 is 02:00). "halb 3" is 2:30, "viertel
/// nach 3" 3:15, "viertel vor 4" and "dreiviertel 4" 3:45. "noon" and "Mittag" are 12:00,
/// "midnight" and "Mitternacht" 23:59 (so the deadline stays on its day), after a day or after
/// "um", "at", "zu", "bis", "by", "until" ("Midnight snack" stays a title). Without a time an evening ("heute Abend", "tonight", "this evening") is 19:00, a
/// night ("heute Nacht") 22:00 and a noon ("Freitag Mittag") 12:00; when that has already passed
/// today it's the next full hour. After a day, "bis", "by", "spätestens", "until" or "before"
/// lead to its time: "morgen bis 17 Uhr", "Friday by noon".
public enum RelativeDate {
    public struct Match: Equatable, Sendable {
        /// Start of the day, or that day at the time when `hasTime`.
        public var date: Date
        public var hasTime: Bool
        /// False for a time alone ("um 9"): today at that time, or tomorrow once it has passed.
        public var hasDay: Bool
        /// The words that were taken, with the connectors right before them ("bis Freitag").
        public var range: Range<String.Index>

        public init(date: Date, hasTime: Bool, hasDay: Bool = true, range: Range<String.Index>) {
            self.date = date
            self.hasTime = hasTime
            self.hasDay = hasDay
            self.range = range
        }
    }

    /// The parts of a day.
    enum DayPart: Equatable, Sendable {
        case morning
        case noon
        case afternoon
        case evening
        case night

        /// The time a day gets from its part alone: "heute Abend" 19:00, "heute Nacht" 22:00,
        /// "Freitag Mittag" 12:00. Mornings and afternoons stay whole days ("morgen früh").
        var defaultHour: Int? {
            switch self {
            case .noon: return 12
            case .evening: return 19
            case .night: return 22
            case .morning, .afternoon: return nil
            }
        }
    }

    /// A clock time as typed.
    struct Clock: Equatable {
        var hour: Int
        var minute: Int
        /// The index after its last word.
        var end: Int
        /// A bare hour ("um 3", "at 3", "halb 3"): no "Uhr", minutes or am/pm.
        var isBare = false
        /// Never moved by a part of the day: "5pm", "9 am", "noon", "midnight".
        var isExact = false

        /// The hour and minute it means next to `part`, and how many days later it is ("um 2
        /// nachts" is after midnight). A bare hour from 1 to 7 alone is p.m.
        func resolved(part: DayPart?) -> (hour: Int, minute: Int, days: Int) {
            if isExact { return (hour, minute, 0) }
            switch part {
            case .some(.morning):
                return (hour, minute, 0)
            case .some(.noon):
                return ((1...7).contains(hour) ? hour + 12 : hour, minute, 0)
            case .some(.afternoon), .some(.evening):
                return ((1...11).contains(hour) ? hour + 12 : hour, minute, 0)
            case .some(.night):
                if (0...4).contains(hour) { return (hour, minute, 1) }
                if hour == 12 { return (0, minute, 1) }
                return ((5...11).contains(hour) ? hour + 12 : hour, minute, 0)
            case .none:
                return (isBare && (1...7).contains(hour) ? hour + 12 : hour, minute, 0)
            }
        }
    }

    /// A day as read, with the index after its last word and the part of the day it names
    /// ("tonight", "this evening").
    struct DayRead {
        var date: Date
        var end: Int
        var part: DayPart? = nil
    }

    /// The first date (with a time right before or after it), else the first time alone.
    /// - Parameters:
    ///   - today: the start of the logical day (only its calendar day counts).
    ///   - now: the current moment; a time alone that has already passed moves to tomorrow.
    ///     nil leaves it on today.
    public static func find(in text: String, today: Date, now: Date? = nil, calendar: Calendar = .current) -> Match? {
        find(in: text, today: today, now: now, calendar: calendar, impliedPart: nil)
    }

    /// - Parameter impliedPart: the part of the day a time without one gets, when the words
    ///   that named it were taken by something else ("every morning at 6" is 06:00).
    static func find(in text: String, today: Date, now: Date?, calendar: Calendar, impliedPart: DayPart?) -> Match? {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return nil }
        let base = calendar.startOfDay(for: today)
        let reader = WordReader(tokens: tokens, base: base, calendar: calendar)

        for index in tokens.indices {
            guard let day = reader.day(at: index) else { continue }
            var start = index
            var end = day.end
            var part = day.part
            // "heute Abend", "morgen früh", "Freitag Nachmittag": the part of the day goes too.
            if let found = reader.dayPart(at: end, after: tokens[end - 1].word) {
                part = found.part
                end = found.end
            }
            var clock: Clock?
            if let after = reader.time(afterDayAt: end) {
                clock = after
                end = after.end
                if let found = reader.dayPart(at: end) {
                    part = found.part
                    end = found.end
                }
            } else if let before = reader.time(endingAt: index) {
                clock = before.clock
                start = before.start
            }
            if start > 0, blockers.contains(tokens[start - 1].word) { continue }
            start = reader.connectorStart(before: start, timeFirst: start < index)
            let range = tokens[start].range.lowerBound ..< tokens[end - 1].range.upperBound
            if let clock {
                let resolved = clock.resolved(part: part ?? impliedPart)
                guard let timed = calendar.date(bySettingHour: resolved.hour, minute: resolved.minute, second: 0, of: day.date),
                      var date = calendar.date(byAdding: .day, value: resolved.days, to: timed) else { continue }
                // "heute Abend um 8" typed at 01:30, before the day starts: the coming evening,
                // as without a time. "heute Nacht um 3" is still ahead and stays.
                if let now, date <= now, !calendar.isDate(date, inSameDayAs: now),
                   day.part != nil || tokens[index].word == "heute" || tokens[index].word == "today",
                   calendar.isDate(day.date, inSameDayAs: base), calendar.startOfDay(for: now) > base,
                   let next = calendar.date(byAdding: .day, value: 1, to: date) {
                    date = next
                }
                return Match(date: date, hasTime: true, range: range)
            }
            if let hour = part?.defaultHour, var date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day.date) {
                if let now, date <= now {
                    if calendar.isDate(date, inSameDayAs: now) {
                        // "heute Abend" typed at 21:00: the next full hour, not a deadline already missed.
                        date = calendar.dateInterval(of: .hour, for: now)?.end ?? date
                    } else if day.part != nil || tokens[index].word == "heute" || tokens[index].word == "today",
                              calendar.isDate(day.date, inSameDayAs: base), calendar.startOfDay(for: now) > base {
                        // "heute Abend" typed at 01:30, before the day starts: the night is still on,
                        // an evening or noon already over is the coming one.
                        date = part == .night
                            ? (calendar.dateInterval(of: .hour, for: now)?.end ?? date)
                            : (calendar.date(byAdding: .day, value: 1, to: date) ?? date)
                    }
                }
                return Match(date: date, hasTime: true, range: range)
            }
            return Match(date: day.date, hasTime: false, range: range)
        }

        for index in tokens.indices {
            guard let clock = reader.time(at: index) else { continue }
            if index > 0, blockers.contains(tokens[index - 1].word) { continue }
            var start = index
            var end = clock.end
            var part: DayPart?
            // "um 8 abends", "um 7 am Morgen"; "morgens um 7", "in der Früh um 6".
            if let found = reader.dayPart(at: end) {
                part = found.part
                end = found.end
            } else if let found = reader.dayPart(endingAt: index) {
                part = found.part
                start = found.start
            }
            let resolved = clock.resolved(part: part ?? impliedPart)
            guard let timed = calendar.date(bySettingHour: resolved.hour, minute: resolved.minute, second: 0, of: base),
                  var date = calendar.date(byAdding: .day, value: resolved.days, to: timed) else { continue }
            if let now {
                // After midnight a bare "um 2" is the one coming up that night, not 14:00.
                if part == nil, impliedPart == nil, clock.isBare, (1...7).contains(clock.hour),
                   calendar.startOfDay(for: now) > base,
                   let early = calendar.date(bySettingHour: clock.hour, minute: clock.minute, second: 0, of: now), early > now {
                    date = early
                }
                if date <= now {
                    date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
                }
            }
            start = reader.connectorStart(before: start, timeFirst: true)
            return Match(date: date, hasTime: true, hasDay: false, range: tokens[start].range.lowerBound ..< tokens[end - 1].range.upperBound)
        }
        return nil
    }

    // MARK: - Words

    /// Calendar weekdays (1 = Sunday … 7 = Saturday) by their full names.
    static let weekdayNames: [String: Int] = [
        "sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7,
        "sonntag": 1, "montag": 2, "dienstag": 3, "mittwoch": 4, "donnerstag": 5, "freitag": 6, "samstag": 7, "sonnabend": 7,
    ]

    /// Short names; they only count after a connector, after "next", or capitalised before a time
    /// (English ones lowercase too, before a time with "Uhr", minutes or am/pm).
    static let shortWeekdays: [String: Int] = [
        "sun": 1, "mon": 2, "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6, "sat": 7,
        "so": 1, "mo": 2, "di": 3, "mi": 4, "do": 5, "fr": 6, "sa": 7,
    ]

    /// German weekdays, full and short: an "am" before one is German ("um 3 am Montag"), not a.m.
    static let germanWeekdays: Set<String> = [
        "sonntag", "montag", "dienstag", "mittwoch", "donnerstag", "freitag", "samstag", "sonnabend",
        "so", "mo", "di", "mi", "do", "fr", "sa",
    ]

    /// Months by name, German (with the Austrian "Jänner" and "Feber") and English, full and
    /// short. A trailing dot is never part of a word ("Dez." reads "dez").
    static let monthNames: [String: Int] = [
        "januar": 1, "jänner": 1, "jaenner": 1, "jän": 1, "jan": 1, "january": 1,
        "februar": 2, "feber": 2, "feb": 2, "febr": 2, "february": 2,
        "märz": 3, "maerz": 3, "mär": 3, "mrz": 3, "march": 3, "mar": 3,
        "april": 4, "apr": 4,
        "mai": 5, "may": 5,
        "juni": 6, "jun": 6, "june": 6,
        "juli": 7, "jul": 7, "july": 7,
        "august": 8, "aug": 8,
        "september": 9, "sep": 9, "sept": 9,
        "oktober": 10, "okt": 10, "october": 10, "oct": 10,
        "november": 11, "nov": 11,
        "dezember": 12, "dez": 12, "december": 12, "dec": 12,
    ]

    /// Months that are English words too ("you may", "march on"): only capitalised.
    static let capitalisedMonths: Set<String> = ["may", "march"]

    /// Parts of the day as one word ("heute Abend", "morgen früh", "um 8 abends").
    static let dayPartWords: [String: DayPart] = [
        "früh": .morning, "morgens": .morning, "vormittag": .morning, "vormittags": .morning, "morning": .morning,
        "mittag": .noon, "mittags": .noon,
        "nachmittag": .afternoon, "nachmittags": .afternoon, "afternoon": .afternoon,
        "abend": .evening, "abends": .evening, "evening": .evening,
        "nacht": .night, "nachts": .night, "night": .night,
    ]

    /// Parts of the day after "am", "in der", "in the" or "this" ("am Morgen", "in der Früh",
    /// "in the evening", "this evening", "diese Nacht").
    static let dayPartNouns: [String: DayPart] = [
        "morgen": .morning, "früh": .morning, "vormittag": .morning, "morning": .morning,
        "mittag": .noon,
        "nachmittag": .afternoon, "afternoon": .afternoon,
        "abend": .evening, "evening": .evening,
        "nacht": .night, "night": .night,
    ]

    /// Parts of the day. Alone they set no date: "Joggen morgens" is a habit.
    static let dayParts: Set<String> = Set(dayPartWords.keys)

    /// Day words this reader knows. When it turned them down ("am Morgen", "Mail an Fr. Müller",
    /// "ab Montag", "Jan 3 Bücher"), the system's date detector mustn't take them either.
    static let knownWords: Set<String> = Set(weekdayNames.keys).union(shortWeekdays.keys).union(monthNames.keys)
        .union(["heute", "morgen", "übermorgen", "today", "tomorrow", "tonight"])

    /// "in a week", "in drei Tagen", "alle zwei Wochen".
    static let numberWords: [String: Int] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "ein": 1, "eine": 1, "einem": 1, "einen": 1, "einer": 1, "eins": 1, "zwei": 2, "zwo": 2, "drei": 3, "vier": 4,
        "fünf": 5, "sechs": 6, "sieben": 7, "acht": 8, "neun": 9, "zehn": 10,
    ]

    /// Taken along with the date ("bis Freitag", "on Friday").
    static let connectors: Set<String> = [
        "am", "bis", "um", "zum", "vor", "für", "spätestens",
        "on", "by", "at", "due", "until", "before", "for",
    ]

    /// May stand before another connector and go with the date too: "bis zum 15.12.", "bis
    /// spätestens am Freitag", "due by Friday". "Log on by Friday" keeps its "on".
    static let leadingConnectors: Set<String> = ["bis", "spätestens", "due"]

    /// After one of these a day.month date is a deadline even when it's far off or past.
    static let dateConnectors: Set<String> = [
        "am", "bis", "zum", "vor", "für", "spätestens", "on", "by", "due", "until", "before", "for",
    ]

    /// Between a day and its time: "morgen bis 17 Uhr", "Friday by 5pm", "Freitag spätestens 12 Uhr".
    static let deadlineTimeWords: Set<String> = ["bis", "spätestens", "vor", "by", "until", "till", "before"]

    /// Noon and midnight by name; times only after "um", "at", a day or `noonConnectors`.
    static let noonWords: Set<String> = ["noon", "mittag", "midnight", "mitternacht"]
    static let noonConnectors: Set<String> = ["zu", "bis", "spätestens", "vor", "by", "until", "till", "before"]

    /// After one of these a short weekday ("bis Fr", "by fri") is a date, German names after
    /// German words and English after English, so "work on so many things" stays text.
    static let shortDayConnectors: Set<String> = ["am", "bis", "zum", "vor", "spätestens", "on", "by", "due", "until", "before"]
    static let englishDayConnectors: Set<String> = ["on", "by", "due", "until", "before"]
    static let englishShortWeekdays: Set<String> = ["sun", "mon", "tue", "tues", "wed", "thu", "thur", "thurs", "fri", "sat"]

    /// A date right after these isn't a deadline: "ab Montag" means starting then, and
    /// "every Monday" / "jeden Montag" is a repeat.
    static let blockers: Set<String> = ["ab", "every", "jeden", "jede", "jeder", "alle"]

    static let nextWords: Set<String> = ["next", "nächsten", "nächste", "nächster", "nächstes", "kommenden", "kommende", "kommender"]
    static let thisWords: Set<String> = ["this", "diesen", "diese", "dieser", "dieses"]

    /// Words before "Morgen" that make it the noun (the morning), not tomorrow.
    static let morningArticles: Set<String> = [
        "am", "jeden", "jede", "jeder", "guten", "den", "der", "dem", "des", "diesen", "diesem", "dieser",
        "heute", "gestern", "ein", "einen", "eines", "schönen", "frühen", "zum", "vom", "every", "this",
    ]

    /// A number before one of these is an amount, never an hour: "um 3 Tage verschieben",
    /// "bis 5 Seiten", "at 3 km".
    static let amountWords: Set<String> = [
        "tag", "tage", "tagen", "woche", "wochen", "monat", "monate", "monaten", "jahr", "jahre", "jahren",
        "stunde", "stunden", "std", "minute", "minuten", "min", "sekunden",
        "day", "days", "week", "weeks", "month", "months", "year", "years", "hour", "hours", "minutes", "mins", "seconds",
        "h", "km", "kg", "g", "m", "l", "liter", "kilo", "stück", "stk", "mal", "times", "x",
        "leute", "personen", "people", "persons", "seiten", "pages", "punkte", "points",
        "euro", "eur", "€", "$", "%", "prozent", "percent",
    ]

    /// The next `weekday` (1 = Sunday … 7 = Saturday) from `base`, today included.
    static func nextWeekday(_ weekday: Int, from base: Date, calendar: Calendar) -> Date {
        let current = calendar.component(.weekday, from: base)
        let offset = (weekday - current + 7) % 7
        return calendar.date(byAdding: .day, value: offset, to: base) ?? base
    }

    /// "next Friday": the next such day after today, a week later when that day is still in this
    /// (Monday-based) week.
    static func weekdayNextWeek(_ weekday: Int, from base: Date, calendar: Calendar) -> Date {
        let current = calendar.component(.weekday, from: base)
        var offset = (weekday - current + 7) % 7
        if offset == 0 { offset = 7 }
        let daysSinceMonday = (current + 5) % 7
        if offset <= 6 - daysSinceMonday { offset += 7 }
        return calendar.date(byAdding: .day, value: offset, to: base) ?? base
    }

    // MARK: - Tokens

    struct Token {
        /// As typed, without surrounding brackets, quotes or commas.
        let raw: String
        /// Lower-cased, keeping dots ("15.12.", "fr.").
        let lower: String
        /// Lower-cased without a trailing dot or colon ("fr", "morgen").
        let word: String
        let range: Range<String.Index>
    }

    private static let edgeCharacters: Set<Character> = [
        "(", ")", "[", "]", "{", "}", ",", ";", "!", "?", "\"", "'", "„", "“", "”", "«", "»", "‚", "‘", "’",
    ]

    static func tokenize(_ text: String) -> [Token] {
        var result: [Token] = []
        var index = text.startIndex
        while index < text.endIndex {
            while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
            guard index < text.endIndex else { break }
            var end = index
            while end < text.endIndex, !text[end].isWhitespace { end = text.index(after: end) }
            var lower = index
            var upper = end
            while lower < upper, edgeCharacters.contains(text[lower]) { lower = text.index(after: lower) }
            while upper > lower, edgeCharacters.contains(text[text.index(before: upper)]) { upper = text.index(before: upper) }
            if lower < upper {
                let raw = String(text[lower ..< upper])
                let lowered = raw.lowercased()
                var word = lowered
                while word.count > 1, let last = word.last, last == "." || last == ":" { word.removeLast() }
                result.append(Token(raw: raw, lower: lowered, word: word, range: lower ..< upper))
            }
            index = end
        }
        return result
    }

    // MARK: - Reading days and times

    private struct WordReader {
        let tokens: [Token]
        let base: Date
        let calendar: Calendar

        func word(_ index: Int) -> String? {
            index >= 0 && index < tokens.count ? tokens[index].word : nil
        }

        func days(_ value: Int) -> Date {
            calendar.date(byAdding: .day, value: value, to: base) ?? base
        }

        /// A part of the day starting at `index` ("Abend", "früh", "am Morgen", "in der Früh",
        /// "in the evening", "at night"), with the index after it; after "heute" also "Morgen"
        /// (this morning).
        func dayPart(at index: Int, after previous: String? = nil) -> (part: DayPart, end: Int)? {
            guard let w = word(index) else { return nil }
            if w == "morgen", previous == "heute" || previous == "today" { return (DayPart.morning, index + 1) }
            if let part = RelativeDate.dayPartWords[w] { return (part, index + 1) }
            if w == "am", let noun = word(index + 1), let part = RelativeDate.dayPartNouns[noun] { return (part, index + 2) }
            if w == "in", let article = word(index + 1), article == "der" || article == "the",
               let noun = word(index + 2), let part = RelativeDate.dayPartNouns[noun] {
                return (part, index + 3)
            }
            if w == "at", word(index + 1) == "night" { return (DayPart.night, index + 2) }
            return nil
        }

        /// A part of the day that ends right before `index` ("morgens um 7", "in der Früh um 6").
        func dayPart(endingAt index: Int) -> (part: DayPart, start: Int)? {
            for start in max(0, index - 3) ..< max(0, index) {
                if let found = dayPart(at: start), found.end == index { return (found.part, start) }
            }
            return nil
        }

        /// Steps back over the connectors right before `index`: one ("bis Freitag", "on
        /// Friday"), and a second or third only ahead of it ("bis zum", "bis spätestens am",
        /// "due by"). Before a time also "from" ("from 3pm"); "Move from Friday" keeps it.
        func connectorStart(before index: Int, timeFirst: Bool = false) -> Int {
            var start = index
            while start > 0, index - start < 3 {
                let previous = tokens[start - 1].word
                if start < index {
                    guard RelativeDate.leadingConnectors.contains(previous) else { break }
                } else {
                    guard RelativeDate.connectors.contains(previous) || (timeFirst && previous == "from") else { break }
                    // "9 am Montag": an "am" right after a number belongs to the time, not the date.
                    if previous == "am", start >= 2, Int(tokens[start - 2].word) != nil { break }
                }
                start -= 1
            }
            return start
        }

        /// A day starting at `index`.
        func day(at index: Int) -> DayRead? {
            guard let w = word(index) else { return nil }
            let previous = word(index - 1)

            switch w {
            case "heute", "today":
                return DayRead(date: days(0), end: index + 1)
            case "tonight":
                return DayRead(date: days(0), end: index + 1, part: .evening)
            case "tomorrow":
                return DayRead(date: days(1), end: index + 1)
            case "morgen":
                guard isTomorrow(at: index) else { return nil }
                return DayRead(date: days(1), end: index + 1)
            case "übermorgen", "uebermorgen":
                return DayRead(date: days(2), end: index + 1)
            case "the":
                // "by the end of the week", "the end of next week"
                if word(index + 1) == "end", let week = endOfWeek(at: index + 1) {
                    return week
                }
                if word(index + 1) == "day", word(index + 2) == "after", word(index + 3) == "tomorrow" {
                    return DayRead(date: days(2), end: index + 4)
                }
                if word(index + 1) == "weekend" {
                    return DayRead(date: QuickDate.weekend.date(from: base, calendar: calendar), end: index + 2)
                }
                if word(index + 1) == "end", word(index + 2) == "of", let month = word(index + 3), month == "month" || month == "the" {
                    return endOfMonth(at: index + 1)
                }
                // "the 15th of December"
                return monthDate(at: index + 1)
            case "day":
                if word(index + 1) == "after", word(index + 2) == "tomorrow" { return DayRead(date: days(2), end: index + 3) }
                return nil
            case "monatsende":
                return endOfMonth(at: index)
            case "end", "ende":
                return endOfWeek(at: index) ?? endOfMonth(at: index)
            case "übernächste", "übernächsten", "uebernaechste", "uebernaechsten":
                // "übernächste Woche": the Monday a week after next week's.
                guard word(index + 1) == "woche" else { return nil }
                let monday = QuickDate.nextWeek.date(from: base, calendar: calendar)
                return DayRead(date: calendar.date(byAdding: .day, value: 7, to: monday) ?? monday, end: index + 2)
            case "in":
                return inSomeDays(at: index)
            case "weekend", "wochenende":
                // Only "am Wochenende", "bis Wochenende", "on weekend": alone it's just a word.
                guard let previous, RelativeDate.connectors.contains(previous) else { return nil }
                return DayRead(date: QuickDate.weekend.date(from: base, calendar: calendar), end: index + 1)
            default:
                break
            }

            if RelativeDate.nextWords.contains(w), let following = word(index + 1) {
                if following == "week" || following == "woche" {
                    return DayRead(date: QuickDate.nextWeek.date(from: base, calendar: calendar), end: index + 2)
                }
                // "nächstes Wochenende", "next weekend": its Saturday, by the same rule as "next Saturday".
                if following == "weekend" || following == "wochenende" {
                    return DayRead(date: RelativeDate.weekdayNextWeek(7, from: base, calendar: calendar), end: index + 2)
                }
                if let weekday = RelativeDate.weekdayNames[following] ?? RelativeDate.shortWeekdays[following] {
                    return DayRead(date: RelativeDate.weekdayNextWeek(weekday, from: base, calendar: calendar), end: index + 2)
                }
                return nil
            }
            if RelativeDate.thisWords.contains(w), let following = word(index + 1) {
                if following == "weekend" || following == "wochenende" {
                    return DayRead(date: QuickDate.weekend.date(from: base, calendar: calendar), end: index + 2)
                }
                if let weekday = RelativeDate.weekdayNames[following] ?? RelativeDate.shortWeekdays[following] {
                    return DayRead(date: RelativeDate.nextWeekday(weekday, from: base, calendar: calendar), end: index + 2)
                }
                // "this evening", "diesen Abend", "diese Nacht"
                if let part = RelativeDate.dayPartNouns[following] {
                    return DayRead(date: days(0), end: index + 2, part: part)
                }
                return nil
            }
            if let weekday = RelativeDate.weekdayNames[w] {
                return DayRead(date: RelativeDate.nextWeekday(weekday, from: base, calendar: calendar), end: index + 1)
            }
            if let weekday = RelativeDate.shortWeekdays[w] {
                // "bis Fr", or written like a calendar entry: "Mi 15 Uhr Zahnarzt". Never an
                // acronym ("on SAT prep").
                let raw = tokens[index].raw
                guard raw.count < 3 || raw != raw.uppercased() else { return nil }
                let isEnglish = RelativeDate.englishShortWeekdays.contains(w)
                let afterConnector = previous.map {
                    RelativeDate.shortDayConnectors.contains($0) && RelativeDate.englishDayConnectors.contains($0) == isEnglish
                } ?? false
                // Before a time: capitalised, or an English one before a marked time ("call Bob fri
                // 3pm", "dentist mon 9:30"; the keyboard only capitalises the first word). German
                // "so" and "do" still need a capital, and a bare hour ("at 3") doesn't count.
                let timeAfter = time(at: index + 1)
                let beforeTime = (raw.first?.isUppercase == true && timeAfter != nil) || (isEnglish && timeAfter?.isBare == false)
                guard afterConnector || beforeTime else { return nil }
                return DayRead(date: RelativeDate.nextWeekday(weekday, from: base, calendar: calendar), end: index + 1)
            }
            if let date = numericDate(at: index) {
                return DayRead(date: date, end: index + 1)
            }
            return monthDate(at: index)
        }

        /// "morgen" is tomorrow unless it's the noun: after an article ("am Morgen", "guten
        /// Morgen") or capitalised in the middle of a sentence, unless "bis" or a time makes it a day.
        private func isTomorrow(at index: Int) -> Bool {
            let previous = word(index - 1)
            if let previous, RelativeDate.morningArticles.contains(previous) { return false }
            guard index > 0, tokens[index].raw.first?.isUppercase == true else { return true }
            return previous == "bis" || time(at: index + 1) != nil
        }

        /// "end of month", "end of the month", "Ende des Monats", "Ende Monat", "Monatsende".
        private func endOfMonth(at index: Int) -> DayRead? {
            let w = word(index)
            var last: Int?
            if w == "monatsende" {
                last = index + 1
            } else if w == "end", word(index + 1) == "of" {
                if word(index + 2) == "month" { last = index + 3 }
                if word(index + 2) == "the", word(index + 3) == "month" { last = index + 4 }
            } else if w == "ende" {
                if word(index + 1) == "des", word(index + 2) == "monats" { last = index + 3 }
                if word(index + 1) == "monat" || word(index + 1) == "monats" { last = index + 2 }
            }
            guard let end = last, let month = calendar.dateInterval(of: .month, for: base),
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: month.end) else { return nil }
            return DayRead(date: calendar.startOfDay(for: lastDay), end: end)
        }

        /// "Ende der Woche", "Ende dieser Woche", "Ende Woche", "end of the week", "end of week":
        /// this week's Friday (the coming one on a Saturday or Sunday). "Ende nächster Woche",
        /// "Ende der nächsten Woche", "end of next week": next week's Friday.
        private func endOfWeek(at index: Int) -> DayRead? {
            var at = index + 1
            if word(index) == "end" {
                guard word(at) == "of" else { return nil }
                at += 1
            }
            if let article = word(at), ["der", "dieser", "the", "this"].contains(article) {
                at += 1
            }
            var later = false
            if let next = word(at), RelativeDate.nextWords.contains(next) || next == "naechster" || next == "naechsten" {
                later = true
                at += 1
            }
            guard let unit = word(at), unit == "woche" || unit == "week" else { return nil }
            let friday = later
                ? RelativeDate.weekdayNextWeek(6, from: base, calendar: calendar)
                : RelativeDate.nextWeekday(6, from: base, calendar: calendar)
            return DayRead(date: friday, end: at + 1)
        }

        /// "in 3 days", "in einer Woche", "in zwei Monaten".
        private func inSomeDays(at index: Int) -> DayRead? {
            guard let amountWord = word(index + 1), let unit = word(index + 2) else { return nil }
            guard let amount = Int(amountWord) ?? RelativeDate.numberWords[amountWord], amount > 0, amount <= 999 else { return nil }
            let component: Calendar.Component
            let value: Int
            switch unit {
            case "day", "days", "tag", "tage", "tagen":
                component = .day
                value = amount
            case "week", "weeks", "woche", "wochen":
                component = .day
                value = amount * 7
            case "month", "months", "monat", "monate", "monaten":
                component = .month
                value = amount
            default:
                return nil
            }
            guard let date = calendar.date(byAdding: component, value: value, to: base) else { return nil }
            return DayRead(date: date, end: index + 3)
        }

        /// "15.12.", "15.12", "15.12.2026", "15.12.26". After a connector it's a deadline, and
        /// without a year a past day rolls to next year. Without a connector it must look like a
        /// date ("15.12", not "1.5") and fall within the next six months (183 days): numbers
        /// in notes are often references to the past ("Anfrage 09.09 keine Antwort").
        private func numericDate(at index: Int) -> Date? {
            let text = tokens[index].lower
            guard let range = text.range(of: #"^\d{1,2}\.\d{1,2}(?:\.(?:\d{4}|\d{2})?)?$"#, options: .regularExpression),
                  range == text.startIndex ..< text.endIndex else { return nil }
            // "15.12 Uhr" is a time.
            if word(index + 1) == "uhr" { return nil }
            let parts = text.split(separator: ".", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2, let day = Int(parts[0]), let month = Int(parts[1]) else { return nil }
            var year: Int?
            if parts.count == 3, let typed = Int(parts[2]) {
                year = parts[2].count == 2 ? 2000 + typed : typed
            }
            let hasConnector = word(index - 1).map { RelativeDate.dateConnectors.contains($0) } ?? false
            if !hasConnector {
                let looksLikeADate = (parts[0].count == 2 && parts[1].count == 2) || text.hasSuffix(".") || year != nil
                guard looksLikeADate else { return nil }
            }
            let currentYear = calendar.component(.year, from: base)
            guard var date = validDate(day: day, month: month, year: year ?? currentYear) else { return nil }
            if year == nil, date < base, let next = validDate(day: day, month: month, year: currentYear + 1) {
                date = next
            }
            if !hasConnector {
                let delta = calendar.dateComponents([.day], from: base, to: date).day ?? -1
                guard delta >= 0, delta <= 183 else { return nil }
            }
            return date
        }

        /// A day with a month name: "15. Dezember", "15 Dez.", "15.Dez", "15th of December",
        /// "Dec 15", "December 15th", "Dec 15, 2027", "15. Jänner 2027".
        private func monthDate(at index: Int) -> DayRead? {
            guard let w = word(index) else { return nil }
            // Day first: "15. Dezember", "15 Dec", "15th of December".
            if let day = dayOfMonth(w) {
                var monthIndex = index + 1
                if word(monthIndex) == "of" { monthIndex += 1 }
                guard let month = monthNumber(at: monthIndex) else { return nil }
                if word(monthIndex) == "jan", !isClearlyJanuary(day: index, month: monthIndex, after: monthIndex + 1) { return nil }
                return dated(day: day, month: month, yearAt: monthIndex + 1)
            }
            // In one word: "15.Dez", "15.Dezember".
            if let dot = w.firstIndex(of: "."), let day = Int(w[..<dot]), (1...31).contains(day),
               let month = RelativeDate.monthNames[String(w[w.index(after: dot)...])] {
                return dated(day: day, month: month, yearAt: index + 1)
            }
            // Month first: "Dec 15", "December 15th".
            guard let month = monthNumber(at: index), let typedDay = word(index + 1), let day = dayOfMonth(typedDay) else { return nil }
            if w == "jan", !isClearlyJanuary(day: index + 1, month: index, after: index + 2) { return nil }
            return dated(day: day, month: month, yearAt: index + 2)
        }

        /// "Jan" is a name too ("Jan 3 Bücher geben", "20 Jan schulden"): it's January with a dot
        /// or an ending ("15. Jan", "Jan. 3", "Jan 3rd"), after a connector ("on Jan 3"), or with
        /// a year or a time after it.
        private func isClearlyJanuary(day: Int, month: Int, after: Int) -> Bool {
            let dayToken = tokens[day]
            if dayToken.lower.hasSuffix(".") || dayToken.word.contains(where: { $0.isLetter }) { return true }
            if tokens[month].lower.hasSuffix(".") { return true }
            if let previous = word(min(day, month) - 1), RelativeDate.dateConnectors.contains(previous) { return true }
            return typedYear(at: after) != nil || time(at: after) != nil
        }

        /// "15", "15th", "1st" (a trailing dot is already gone) as a day of the month.
        private func dayOfMonth(_ w: String) -> Int? {
            guard w.range(of: #"^\d{1,2}(?:st|nd|rd|th)?$"#, options: .regularExpression) != nil,
                  let day = Int(w.prefix(while: { $0.isNumber })), (1...31).contains(day) else { return nil }
            return day
        }

        private func monthNumber(at index: Int) -> Int? {
            guard let w = word(index), let month = RelativeDate.monthNames[w] else { return nil }
            if RelativeDate.capitalisedMonths.contains(w), tokens[index].raw.first?.isUppercase != true { return nil }
            return month
        }

        private func typedYear(at index: Int) -> Int? {
            guard let w = word(index), w.count == 4, let value = Int(w), (2000...2199).contains(value) else { return nil }
            return value
        }

        /// The day, in the year typed at `index` if there is one; else this year's, or next
        /// year's once it has passed.
        private func dated(day: Int, month: Int, yearAt index: Int) -> DayRead? {
            let typed = typedYear(at: index)
            let currentYear = calendar.component(.year, from: base)
            guard var date = validDate(day: day, month: month, year: typed ?? currentYear) else { return nil }
            if typed == nil, date < base, let next = validDate(day: day, month: month, year: currentYear + 1) {
                date = next
            }
            return DayRead(date: date, end: typed == nil ? index : index + 1)
        }

        private func validDate(day: Int, month: Int, year: Int) -> Date? {
            guard (1...31).contains(day), (1...12).contains(month) else { return nil }
            guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
            let check = calendar.dateComponents([.year, .month, .day], from: date)
            guard check.day == day, check.month == month, check.year == year else { return nil }
            return calendar.startOfDay(for: date)
        }

        /// A time starting at `index`: "14:30", "14 Uhr", "14.30 Uhr", "um 9", "at 5", "5pm",
        /// "9:30 am", "halb 3", "noon", "zu Mittag", "bis Mittag".
        func time(at index: Int) -> Clock? {
            guard let w = word(index) else { return nil }
            if w == "um" || w == "at" || w == "gegen" {
                return clock(at: index + 1, needsMarker: false, allowsDot: w != "at")
            }
            // "bis Mittag", "zu Mittag", "by noon", "until midnight"; but "zu Mittag essen" is
            // having lunch.
            if RelativeDate.noonConnectors.contains(w), let next = word(index + 1), RelativeDate.noonWords.contains(next),
               !(w == "zu" && word(index + 2) == "essen") {
                return clock(at: index + 1, needsMarker: false, allowsDot: false)
            }
            return clock(at: index, needsMarker: true, allowsDot: false)
        }

        /// A time right after a day: "morgen 9 Uhr", "tomorrow at 5pm", "Friday noon", and with a
        /// deadline word in between "morgen bis 17 Uhr", "Friday by noon", "Freitag spätestens 12
        /// Uhr", where a bare hour counts too ("tomorrow by 5").
        func time(afterDayAt index: Int) -> Clock? {
            if let direct = time(at: index) { return direct }
            if let w = word(index), w == "noon" || w == "midnight" || w == "mitternacht" {
                return clock(at: index, needsMarker: false, allowsDot: false)
            }
            var next = index
            while next < index + 2, let w = word(next), RelativeDate.deadlineTimeWords.contains(w) { next += 1 }
            guard next > index else { return nil }
            if let found = time(at: next) { return found }
            // A bare hour, but no "15.12": after "bis" that's a date.
            return clock(at: next, needsMarker: false, allowsDot: false)
        }

        /// A time that ends right before `index` (directly, or with "am"/"on" in between, as in
        /// "um 14 Uhr am Freitag"). With "am" in between that reading comes first, so "um 3 am
        /// Montag" is Monday 15:00, not 3 a.m.
        func time(endingAt index: Int) -> (clock: Clock, start: Int)? {
            var ends = [index]
            if let previous = word(index - 1), previous == "am" || previous == "on" { ends.insert(index - 1, at: 0) }
            for end in ends {
                for start in max(0, end - 5) ..< max(0, end) {
                    if let found = time(at: start), found.end == end { return (found, start) }
                }
            }
            return nil
        }

        /// The clock part: with `needsMarker`, only what is a time on its own (a colon, "Uhr",
        /// am/pm, "halb 3", "noon"); after "um" or "at" a plain hour counts too.
        private func clock(at index: Int, needsMarker: Bool, allowsDot: Bool) -> Clock? {
            guard index < tokens.count else { return nil }
            let text = tokens[index].lower
            let w = tokens[index].word
            let next = word(index + 1)

            // "noon", "Mittag", "midnight", "Mitternacht" after "um", "at", "bis", "by" or a day
            // ("Midnight snack" stays a title). Midnight is 23:59, so the deadline stays on its day.
            if !needsMarker, w == "noon" || w == "mittag" {
                return Clock(hour: 12, minute: 0, end: index + 1, isExact: true)
            }
            if !needsMarker, w == "midnight" || w == "mitternacht" {
                return Clock(hour: 23, minute: 59, end: index + 1, isExact: true)
            }
            if let read = fraction(at: index) { return read }

            // "5pm", "9:30am", "5p.m."
            if text.range(of: #"^\d{1,2}(?::\d{2})?(?:am|pm|a\.m\.?|p\.m\.?)$"#, options: .regularExpression) != nil {
                let digits = String(text.prefix(while: { $0.isNumber || $0 == ":" }))
                guard let parsed = hourMinute(digits), let twelve = twelveHour(parsed.hour, parsed.minute, isPM: text.contains("p")) else {
                    return nil
                }
                return Clock(hour: twelve.hour, minute: twelve.minute, end: index + 1, isExact: true)
            }
            // "14uhr", "14:30uhr"
            if text.range(of: #"^\d{1,2}(?:[:.]\d{2})?uhr$"#, options: .regularExpression) != nil {
                guard let parsed = hourMinute(String(text.dropLast(3))) else { return nil }
                return Clock(hour: parsed.hour, minute: parsed.minute, end: index + 1)
            }
            let isColon = text.range(of: #"^\d{1,2}:\d{2}$"#, options: .regularExpression) != nil
            let isDotted = text.range(of: #"^\d{1,2}\.\d{2}$"#, options: .regularExpression) != nil
            let isHour = text.range(of: #"^\d{1,2}$"#, options: .regularExpression) != nil
            guard isColon || isDotted || isHour, let parsed = hourMinute(text) else { return nil }

            if next == "uhr" {
                return Clock(hour: parsed.hour, minute: parsed.minute, end: index + 2)
            }
            // "9 am", "5 p.m." (an hour above 12 before "am" is German: "um 14 am Freitag", and so
            // is an "am" before a German day after "um": "um 3 am Montag", "um 7 am Morgen").
            if let next, ["am", "pm", "a.m", "p.m"].contains(next), !isDotted,
               !(next == "am" && !needsMarker && isGermanAm(at: index + 1)),
               let twelve = twelveHour(parsed.hour, parsed.minute, isPM: next.hasPrefix("p")) {
                return Clock(hour: twelve.hour, minute: twelve.minute, end: index + 2, isExact: true)
            }
            if isColon { return Clock(hour: parsed.hour, minute: parsed.minute, end: index + 1) }
            guard !needsMarker else { return nil }
            if isDotted && !allowsDot { return nil }
            // "um 3 Tage verschieben", "bis 5 Seiten": an amount, not an hour.
            if isHour, let next, RelativeDate.amountWords.contains(next) { return nil }
            return Clock(hour: parsed.hour, minute: parsed.minute, end: index + 1, isBare: isHour)
        }

        /// "halb 3" (2:30), "viertel nach 3" (3:15), "viertel vor 4" and "dreiviertel 4" (3:45),
        /// "half past 3", "quarter past 3", "quarter to 4". Read like a bare hour, so 1 to 7 is p.m.
        private func fraction(at index: Int) -> Clock? {
            guard let w = word(index) else { return nil }
            let hourIndex: Int
            let minute: Int
            let earlier: Bool
            switch w {
            case "halb":
                hourIndex = index + 1
                minute = 30
                earlier = true
            case "dreiviertel":
                hourIndex = index + 1
                minute = 45
                earlier = true
            case "viertel":
                if word(index + 1) == "nach" {
                    hourIndex = index + 2
                    minute = 15
                    earlier = false
                } else if word(index + 1) == "vor" {
                    hourIndex = index + 2
                    minute = 45
                    earlier = true
                } else {
                    return nil
                }
            case "quarter":
                if word(index + 1) == "past" || word(index + 1) == "after" {
                    hourIndex = index + 2
                    minute = 15
                    earlier = false
                } else if word(index + 1) == "to" || word(index + 1) == "before" {
                    hourIndex = index + 2
                    minute = 45
                    earlier = true
                } else {
                    return nil
                }
            case "half":
                guard word(index + 1) == "past" else { return nil }
                hourIndex = index + 2
                minute = 30
                earlier = false
            default:
                return nil
            }
            guard let typed = word(hourIndex), typed.range(of: #"^\d{1,2}$"#, options: .regularExpression) != nil,
                  let value = Int(typed), (1...12).contains(value) else { return nil }
            var end = hourIndex + 1
            if word(end) == "uhr" {
                end += 1
            } else if let after = word(end), RelativeDate.amountWords.contains(after) {
                return nil
            }
            var hour = earlier ? value - 1 : value
            if hour == 0 { hour = 12 }
            return Clock(hour: hour, minute: minute, end: end, isBare: true)
        }

        /// An "am" that's German, before a weekday, a date or a part of the day ("am Montag",
        /// "am 15.12.", "am Morgen"), not a.m.
        private func isGermanAm(at index: Int) -> Bool {
            guard let after = word(index + 1) else { return false }
            if RelativeDate.germanWeekdays.contains(after) || RelativeDate.dayPartNouns[after] != nil { return true }
            if after == "wochenende" || after == "monatsende" || after == "ende" { return true }
            return after.first?.isNumber == true
        }

        /// "9", "9:30", "14.30" as hour and minute, nil when it isn't a time of day.
        private func hourMinute(_ text: String) -> (hour: Int, minute: Int)? {
            let parts = text.split(whereSeparator: { $0 == ":" || $0 == "." }).map(String.init)
            guard parts.count == 1 || parts.count == 2, let hour = Int(parts[0]) else { return nil }
            let typedMinute = parts.count == 2 ? Int(parts[1]) : 0
            guard let minute = typedMinute, (0...23).contains(hour), (0...59).contains(minute) else { return nil }
            return (hour: hour, minute: minute)
        }

        private func twelveHour(_ hour: Int, _ minute: Int, isPM: Bool) -> (hour: Int, minute: Int)? {
            guard (1...12).contains(hour) else { return nil }
            if isPM { return (hour: hour == 12 ? 12 : hour + 12, minute: minute) }
            return (hour: hour == 12 ? 0 : hour, minute: minute)
        }
    }
}
