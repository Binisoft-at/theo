import Foundation

/// Result of parsing a quick-entry line such as
/// `Call mom tomorrow 5pm !! #family @home`.
public struct ParsedEntry: Equatable, Sendable {
    public var title: String
    public var priority: Priority
    public var due: Date?
    public var dueHasTime: Bool
    public var dueText: String?
    public var tags: [String]
    public var groupID: UUID?
    public var groupName: String?
    /// Power Hours ("(0,25PH)").
    public var estimate: Double?
    /// The estimate was written in tutoring hours ("0,5 witl"): Power Hours done during tutoring.
    public var witl: Bool = false
    public var recurrence: Recurrence?
    /// An ongoing task ("∞", "laufend", "ongoing"): never finished, each check-off is logged.
    public var ongoing: Bool
    /// A description typed after " // " ("Call bank // ask about the fee").
    public var notes: String
    /// A reminder asked for in words next to a deadline ("erinnere mich 30 min vorher", "remind
    /// me 1 hour before", "Erinnerung:", "mit Erinnerung"): minutes before the deadline, largest
    /// first, in the unit `Reminders` stores; [0] = at the deadline. nil = none asked for. Only
    /// set when the text has a deadline too; without a time in the text `due` is a whole day
    /// (`dueHasTime` false) and the app picks the time.
    public var reminderOffsets: [Int]?
    /// The reminder words as typed, for the chip ("erinnere mich 1 Stunde vorher", "Remind me").
    /// `Reminders.describe(offsets:)` says the offsets in the app's words ("1 h before").
    public var reminderText: String?
    /// The day a monthly repeat names ("monatlich am 31."): it stays that day after shorter
    /// months instead of moving to the 30th for good. nil when no day was named.
    public var repeatDay: Int? = nil

    public init(
        title: String,
        priority: Priority = .normal,
        due: Date? = nil,
        dueHasTime: Bool = false,
        dueText: String? = nil,
        tags: [String] = [],
        groupID: UUID? = nil,
        groupName: String? = nil,
        estimate: Double? = nil,
        recurrence: Recurrence? = nil,
        ongoing: Bool = false,
        notes: String = "",
        reminderOffsets: [Int]? = nil,
        reminderText: String? = nil
    ) {
        self.title = title
        self.priority = priority
        self.due = due
        self.dueHasTime = dueHasTime
        self.dueText = dueText
        self.tags = tags
        self.groupID = groupID
        self.groupName = groupName
        self.estimate = estimate
        self.recurrence = recurrence
        self.ongoing = ongoing
        self.notes = notes
        self.reminderOffsets = reminderOffsets
        self.reminderText = reminderText
    }

    public var hasExtras: Bool {
        priority != .normal || due != nil || !tags.isEmpty || groupID != nil || estimate != nil || recurrence != nil || ongoing
            || reminderOffsets != nil
    }
}

/// Lightweight natural-language parser for fast entry.
///
/// - `!`, `!!`, `!!!` or `p3`/`p2`/`p1` set the priority
/// - `#tag` adds a tag
/// - `@group` files the task into a group, `@Work/Admin` into the subgroup Admin inside Work;
///   ranked like the suggestions while typing (`TokenCompletion.groups`), so the first
///   suggestion is where it lands
/// - dates and times ("tomorrow 5pm", "morgen 9 Uhr", "bis Freitag", "am 15.12.",
///   "15. Dezember um 10 Uhr", "Dec 15 at 3pm", "morgen bis 17 Uhr", "tonight at 8") become the
///   deadline (see `RelativeDate`; Apple's date detector catches the rest)
/// - `📅 2026-11-04` or `due:2026-11-04` set an exact deadline (also understood by Import)
/// - `0,5PH` / `(1PH)` set the estimate in Power Hours; `0,5 witl` sets it too and marks it as
///   done during tutoring (WITL)
/// - `daily`, `weekly`, `every 3 days`, `täglich`, `jeden Montag`, `alle 2 Wochen` ... make it
///   repeat ("every Monday" also makes the next Monday the deadline)
/// - `∞`, `laufend`, `ongoing` or `andauernd` make it an ongoing task
/// - with a deadline, "remind me", "erinnere mich 30 min vorher", "Erinnerung:" ask for a
///   reminder (see `ReminderText`)
/// - everything after ` // ` is the task's description
public enum QuickParser {
    public struct GroupRef: Sendable {
        public let id: UUID
        public let name: String
        /// The group it sits in (it's a subgroup); nil = top level. Lets "@Work/Admin" find the
        /// subgroup Admin inside Work.
        public let parentID: UUID?

        public init(id: UUID, name: String, parentID: UUID? = nil) {
            self.id = id
            self.name = name
            self.parentID = parentID
        }

        /// Each group's names from the outermost group in, its own name last (["Work", "Admin"]).
        /// A parent that isn't in the list, or a loop, ends the path.
        public static func paths(_ groups: [GroupRef]) -> [UUID: [String]] {
            var byID: [UUID: GroupRef] = [:]
            for group in groups where byID[group.id] == nil {
                byID[group.id] = group
            }
            var result: [UUID: [String]] = [:]
            for group in groups {
                var names = [group.name]
                var seen: Set<UUID> = [group.id]
                var current = group
                while let parentID = current.parentID, !seen.contains(parentID), let parent = byID[parentID] {
                    names.insert(parent.name, at: 0)
                    seen.insert(parentID)
                    current = parent
                }
                result[group.id] = names
            }
            return result
        }
    }

    public struct Options: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let dates = Options(rawValue: 1 << 0)
        public static let priority = Options(rawValue: 1 << 1)
        public static let tags = Options(rawValue: 1 << 2)
        public static let group = Options(rawValue: 1 << 3)
        public static let estimate = Options(rawValue: 1 << 4)
        public static let recurrence = Options(rawValue: 1 << 5)
        /// Only `📅 2026-11-04` / `due:2026-11-04`, never guessed dates (used by Import).
        public static let exactDates = Options(rawValue: 1 << 6)
        /// `∞`, `laufend`, `ongoing`, `andauernd`.
        public static let ongoing = Options(rawValue: 1 << 7)
        /// "remind me", "erinnere mich 30 min vorher", "Erinnerung:" next to a deadline.
        public static let reminders = Options(rawValue: 1 << 8)
        public static let all: Options = [.dates, .priority, .tags, .group, .estimate, .recurrence, .exactDates, .ongoing, .reminders]

        /// Words (whole tokens) that make a task ongoing.
        public static let ongoingWords: Set<String> = ["∞", "laufend", "ongoing", "andauernd"]
    }

    #if canImport(Darwin)
    private static let detector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)
    #endif

    /// The first date Apple's date detector finds in `text`. Linux's Foundation has no detector:
    /// there only Theo's own reading (`RelativeDate`) understands dates.
    private static func detectedDate(in text: String) -> (date: Date, range: Range<String.Index>)? {
        #if canImport(Darwin)
        guard let detector else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = detector.matches(in: text, options: [], range: range).first, let date = match.date,
              let found = Range(match.range, in: text) else { return nil }
        return (date, found)
        #else
        return nil
        #endif
    }

    /// - Parameters:
    ///   - now: the logical day the words are measured from: "morgen" is the day after it.
    ///     Pass the start of the logical day (`app.dayStart`), so "tomorrow" typed at 01:30 is
    ///     still the day after the day you're in. Defaults to the moment of the call.
    ///   - clock: the current moment; a time alone ("um 9") that has passed is tomorrow's.
    public static func parse(
        _ fullText: String,
        groups: [GroupRef],
        options: Options = .all,
        now: Date = Date(),
        clock: Date = Date(),
        calendar: Calendar = .current
    ) -> ParsedEntry {
        let today = calendar.startOfDay(for: now)
        let split = splitNote(fullText)
        var entry = ParsedEntry(title: split.title.trimmingCharacters(in: .whitespacesAndNewlines))
        entry.notes = split.note
        var kept: [String] = []
        var source = split.title
        let text = split.title

        if options.contains(.exactDates) || options.contains(.dates), let found = exactDate(in: source, calendar: calendar) {
            entry.due = found.date
            entry.dueText = String(source[found.range])
            source.removeSubrange(found.range)
        }
        if options.contains(.estimate), let found = PowerHours.find(in: source) {
            entry.estimate = found.value
            entry.witl = found.isWITL
            source.replaceSubrange(Self.withLeadingComma(found.range, in: source), with: " ")
        }
        // "every Monday": the first one is the deadline unless the text names another date.
        var repeatFirstDue: Date?
        // "every morning at 6": the repeat took the morning, the 6 still means 06:00.
        var repeatPart: RelativeDate.DayPart?
        if options.contains(.recurrence), let found = Recurrence.find(in: source, today: today, calendar: calendar) {
            entry.recurrence = found.recurrence
            repeatFirstDue = found.firstDue
            let words = source[found.range].lowercased()
            if found.recurrence == .monthly, found.firstDue != nil {
                let digits = words.reversed().drop { !$0.isNumber }.prefix { $0.isNumber }
                entry.repeatDay = Int(String(digits.reversed()))
            }
            if words.contains("morning") || words.contains("morgen") {
                repeatPart = .morning
            } else if words.contains("evening") || words.contains("abend") {
                repeatPart = .evening
            }
            source.replaceSubrange(found.range, with: " ")
        }

        for token in source.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init) {
            let lower = token.lowercased()
            if options.contains(.priority), let priority = priority(for: lower) {
                entry.priority = priority
                continue
            }
            if options.contains(.ongoing), Options.ongoingWords.contains(lower) {
                entry.ongoing = true
                continue
            }
            if options.contains(.tags), token.count > 1, token.hasPrefix("#") {
                let tag = Tags.clean(token)
                if !tag.isEmpty, tag.rangeOfCharacter(from: CharacterSet.decimalDigits.inverted) != nil {
                    entry.tags.append(tag)
                    continue
                }
            }
            if options.contains(.group), token.count > 1, token.hasPrefix("@"), let match = matchGroup(String(lower.dropFirst()), in: groups) {
                entry.groupID = match.id
                entry.groupName = match.name
                continue
            }
            kept.append(token)
        }

        var title = kept.joined(separator: " ")

        if options.contains(.dates), entry.due == nil, !title.isEmpty {
            if let match = RelativeDate.find(in: title, today: today, now: clock, calendar: calendar, impliedPart: repeatPart) {
                // Our own reading wins; the detector would read "15.12" as a time. Its range
                // already has the connectors that went with the date ("bis Freitag", "on
                // Friday"), so nothing else goes: "Log in tomorrow" stays "Log in".
                let remaining = removing([match.range], from: title)
                if !remaining.isEmpty {
                    var due = match.date
                    // "Standup jeden Montag 9 Uhr": the time belongs to the first Monday.
                    if !match.hasDay, let first = repeatFirstDue {
                        let time = calendar.dateComponents([.hour, .minute], from: match.date)
                        due = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: first) ?? first
                    }
                    entry.due = match.hasTime ? due : calendar.startOfDay(for: due)
                    entry.dueHasTime = match.hasTime
                    entry.dueText = String(title[match.range])
                    title = remaining
                }
            } else if let detected = detectedDate(in: title) {
                let date = detected.date
                let swiftRange = detected.range
                let matched = String(title[swiftRange])
                let remaining = removing([swiftRange], from: title, connectorsBefore: detectorConnectors(before: matched))
                // Bare numbers ("09.09", "2026") are references more often than deadlines, and
                // day words our own reading turned down ("am Morgen", "ab Montag", "Jan 3") stay
                // text, like a part of the day alone ("Joggen morgens" is a habit, not a deadline).
                let onlyDigits = matched.allSatisfy { $0.isNumber || $0 == "." || $0 == " " }
                let words = RelativeDate.tokenize(matched)
                let declined = words.contains { RelativeDate.knownWords.contains($0.word) }
                    || words.allSatisfy { RelativeDate.dayParts.contains($0.word) }
                let blocked = title[..<swiftRange.lowerBound].split(separator: " ").last
                    .map { RelativeDate.blockers.contains($0.lowercased()) } ?? false
                if !remaining.isEmpty, !onlyDigits, !declined, !blocked {
                    let hasTime = containsTime(matched)
                    entry.due = hasTime ? date : calendar.startOfDay(for: date)
                    entry.dueHasTime = hasTime
                    entry.dueText = matched
                    title = remaining
                }
            }
        }
        if entry.due == nil, let repeatFirstDue {
            entry.due = repeatFirstDue
            entry.dueHasTime = false
        }
        // A repeat whose first time has already passed today ("every Wednesday 7am" typed on a
        // Wednesday at 8) starts with the next one, not overdue.
        if let recurrence = entry.recurrence, entry.dueHasTime, var due = entry.due, due <= clock {
            var steps = 0
            while due <= clock && steps < 400 {
                due = recurrence.next(after: due, anchorDay: entry.repeatDay, calendar: calendar)
                steps += 1
            }
            entry.due = due
        }

        // "erinnere mich 30 min vorher", "remind me": only next to a deadline, so "Erinnerung an
        // Oma schreiben" stays a title. Words alone ("Erinnerung morgen 9 Uhr") stay the title.
        if options.contains(.reminders), entry.due != nil, let reminder = ReminderText.find(in: title) {
            entry.reminderOffsets = reminder.offsets
            entry.reminderText = reminder.text
            let remaining = removing(reminder.ranges, from: title)
            if !remaining.isEmpty { title = remaining }
        }

        entry.title = collapseSpaces(title)
        entry.tags = Tags.normalize(entry.tags)
        if entry.title.isEmpty {
            entry.title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return entry
    }

    /// An estimate at the end of the text takes the comma before it along: "Worksheet 3, 0,5
    /// witl" leaves "Worksheet 3", not "Worksheet 3,".
    static func withLeadingComma(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        guard text[range.upperBound...].allSatisfy(\.isWhitespace) else { return range }
        var probe = range.lowerBound
        while probe > text.startIndex {
            let before = text.index(before: probe)
            if text[before].isWhitespace {
                probe = before
                continue
            }
            return text[before] == "," ? before ..< range.upperBound : range
        }
        return range
    }

    /// "Call bank // ask about the fee" → ("Call bank", "ask about the fee"). Links like
    /// "https://…" aren't split: the separator needs a space on both sides.
    public static func splitNote(_ text: String) -> (title: String, note: String) {
        guard let range = text.range(of: " // ") else { return (text, "") }
        let note = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (String(text[..<range.lowerBound]), note)
    }

    /// `📅 2026-11-04` or `due:2026-11-04`.
    static func exactDate(in text: String, calendar: Calendar = .current) -> (date: Date, range: Range<String.Index>)? {
        guard let range = text.range(of: #"(?:📅|due:)\s*\d{4}-\d{2}-\d{2}"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let digits = text[range].split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard digits.count == 3 else { return nil }
        var components = DateComponents()
        components.year = digits[0]
        components.month = digits[1]
        components.day = digits[2]
        guard let date = calendar.date(from: components) else { return nil }
        return (calendar.startOfDay(for: date), range)
    }

    public static func priority(for lower: String) -> Priority? {
        switch lower {
        case "!": .low
        case "!!": .medium
        case "!!!": .high
        case "p3": .low
        case "p2": .medium
        case "p1": .high
        default: nil
        }
    }

    /// `query` is what follows the `@`: a name ("admin") or a path to a subgroup ("work/admin",
    /// "wo/adm"). Ranked exactly like the suggestions while typing (`TokenCompletion.groups`),
    /// so "@gar" lands where the first suggestion says: equal first (also a path's last names;
    /// of two with the same name the one less deep, so "@Work" is the top-level Work), then the
    /// start of a name or a word, then a part of one; shorter first, then in list order. Case,
    /// accents and spaces don't matter, and "work/" is Work itself.
    public static func matchGroup(_ query: String, in groups: [GroupRef]) -> GroupRef? {
        let paths = GroupRef.paths(groups)
        let candidates = groups.map { paths[$0.id] ?? [$0.name] }
        let parts = query.split(separator: "/").map { TokenCompletion.squash(String($0)) }.filter { !$0.isEmpty }
        if parts.count > 1, let best = TokenCompletion.rankedPaths(candidates, parts: parts).first {
            return groups[best]
        }
        // A name read whole, also a slash in a name ("Q3/Q4") and "work/" (Work itself).
        let name = TokenCompletion.squash(query)
        guard !name.isEmpty, let best = TokenCompletion.rankedPaths(candidates, parts: [name]).first else { return nil }
        return groups[best]
    }

    /// Whether what the detector matched names a time: a colon time ("14:30"), am/pm, "Uhr" or a
    /// time word. A dotted "15.12" is a day and month, never a time.
    static func containsTime(_ s: String) -> Bool {
        let lower = s.lowercased()
        if lower.range(of: #"\b(?:noon|midnight|morning|evening|tonight|afternoon|night|o'clock|uhr)\b"#, options: .regularExpression) != nil {
            return true
        }
        if lower.range(of: #"\d\s*(?:am|pm|a\.m|p\.m)\b"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\d{1,2}:\d{2}"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\bat \d"#, options: .regularExpression) != nil { return true }
        return false
    }

    /// What the date detector leaves in front of its date and goes with it ("by" in "by oct 30
    /// send it"). "in" and "from" only before an amount ("in 2 hours", "from 3 to 5"), so "Log
    /// in", "Check in" and "Move from" keep theirs. "ab" never: "ab Montag" isn't a deadline.
    private static func detectorConnectors(before matched: String) -> Set<String> {
        var result: Set<String> = ["at", "on", "by", "due", "until", "before", "for", "bis", "am", "um", "zum", "für", "vor"]
        if let first = RelativeDate.tokenize(matched).first?.word,
           first.first?.isNumber == true || RelativeDate.numberWords[first] != nil {
            result.formUnion(["in", "from"])
        }
        return result
    }

    /// `text` without the words in `ranges`, and without the `connectorsBefore` left right in
    /// front of each of them. Only what went with the date or reminder goes: "Log in tomorrow"
    /// keeps "Log in". Commas, dashes and colons left at either end go too.
    static func removing(_ ranges: [Range<String.Index>], from text: String, connectorsBefore: Set<String> = []) -> String {
        var pieces: [String] = []
        var cursor = text.startIndex
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) where range.lowerBound >= cursor {
            var words = text[cursor ..< range.lowerBound].split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            while let last = words.last, connectorsBefore.contains(last.lowercased()) {
                words.removeLast()
            }
            pieces.append(words.joined(separator: " "))
            cursor = range.upperBound
        }
        pieces.append(String(text[cursor...]))
        let joined = collapseSpaces(pieces.joined(separator: " ")).replacingOccurrences(of: " ,", with: ",")
        return joined.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",-–:")))
    }

    private static func collapseSpaces(_ s: String) -> String {
        s.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
