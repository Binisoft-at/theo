import Foundation

/// Turns a pasted Apple Notes daily note (or a Markdown checklist) into lines to import.
public enum NotesImport {
    public struct Line: Identifiable, Sendable {
        public let id = UUID()
        public var title: String
        public var done: Bool
        public var indent: Int
        public var isHeading: Bool
        /// Heading level: 1 for `#` (a group), 2 for `##` (a subgroup inside it) ...
        public var level: Int
        /// A `> …` line: a note for the task above, not a task of its own.
        public var isNote: Bool

        public init(title: String, done: Bool, indent: Int, isHeading: Bool, level: Int = 1, isNote: Bool = false) {
            self.title = title
            self.done = done
            self.indent = indent
            self.isHeading = isHeading
            self.level = level
            self.isNote = isNote
        }
    }

    private static let openMarkers = ["- [ ] ", "* [ ] ", "[ ] ", "☐ ", "○ ", "◯ ", "◦ ", "• ", "▪ ", "‣ ", "- ", "* ", "+ ", "– "]
    /// With the emoji forms the iPhone keyboard types ("☑️", "✔️": another character than "☑", "✔").
    private static let doneMarkers = ["- [x] ", "- [X] ", "* [x] ", "* [X] ", "[x] ", "[X] ", "☑ ", "☑\u{FE0F} ", "☒ ",
                                      "✓ ", "✔ ", "✔\u{FE0F} ", "✅ ", "● "]

    /// Parses pasted text. Headings are lines starting with `#` or ending with `:`; optionally any
    /// line without a checkbox marker is treated as a heading too. Lines starting with `>` are
    /// notes for the task above.
    ///
    /// Nesting follows the composer's rule (`Indentation.Levels`): a task indented deeper than
    /// the one above is its subtask, one level deeper at most, and stepping back out lines up
    /// with the nearest task above that is indented no further, so a list with 4 spaces per
    /// level imports as it reads and as the preview shows it. A heading starts afresh; notes
    /// don't count as the line above.
    public static func parse(_ text: String, plainLinesAreHeadings: Bool) -> [Line] {
        var result: [Line] = []
        var levels = Indentation.Levels()
        // The level of a heading that is only a date (a daily note's title, "# Mittwoch, 23.
        // Dezember"): no group, and the headings under it count from it ("## Work" is a group).
        var dateHeading: Int?
        for rawLine in text.components(separatedBy: .newlines) {
            guard !rawLine.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let measured = Indentation.measure(rawLine)
            let unnumbered = withoutListNumber(String(measured.body).trimmingCharacters(in: .whitespaces))
            var line = unnumbered.text
            let numbered = unnumbered.numbered

            if line.hasPrefix(">") {
                let note = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if !note.isEmpty {
                    let indent = min(levels.peek(width: measured.width), maxIndent)
                    result.append(Line(title: note, done: false, indent: indent, isHeading: false, isNote: true))
                }
                continue
            }

            // A heading is "# Title" (with a space); "#wichtig #zuhause" is a line of tags, not a group.
            let hashes = line.prefix(while: { $0 == "#" }).count
            if hashes > 0, hashes <= 6, line.dropFirst(hashes).first == " " {
                let title = line.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                if isDateOnly(title) {
                    dateHeading = hashes
                    levels.reset()
                    continue
                }
                if !title.isEmpty {
                    var level = hashes
                    if let outer = dateHeading {
                        if hashes > outer { level = hashes - outer } else { dateHeading = nil }
                    }
                    result.append(Line(title: title, done: false, indent: 0, isHeading: true, level: level))
                    levels.reset()
                }
                continue
            }
            // Only tags: nothing to do there.
            let words = line.split(separator: " ")
            if !words.isEmpty, words.allSatisfy({ $0.hasPrefix("#") }) { continue }

            let marked = withoutListMark(line)
            line = marked.text
            var marker = marked.done
            // A numbered line is a task, never a heading.
            if marker == nil && numbered { marker = false }
            line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            // A line that is only a date ("Mo 23.12.", a daily note's title): no task, and the
            // lines under it start afresh.
            if isDateOnly(line) {
                levels.reset()
                continue
            }

            // "Label:" is a heading at the left edge only; indented, it's a line of the list.
            if marker == nil, (line.hasSuffix(":") && measured.width == 0) || plainLinesAreHeadings {
                let title = line.hasSuffix(":") ? String(line.dropLast()) : line
                result.append(Line(title: title.trimmingCharacters(in: .whitespaces), done: false, indent: 0, isHeading: true))
                levels.reset()
                continue
            }
            let indent = min(levels.next(width: measured.width), maxIndent)
            result.append(Line(title: line, done: marker ?? false, indent: indent, isHeading: false))
        }
        return result
    }

    /// The deepest subtask level an import makes.
    static let maxIndent = 4

    /// How Import reads a line's words: Power Hours, marks, tags, ∞, an exact date ("📅
    /// 2026-11-04") and a deadline that says it's one ("bis 23.12.", "deadline Freitag"), as a
    /// line typed in a list reads them. A day alone ("Montag") stays in the title.
    public static let parseOptions: QuickParser.Options = [.priority, .tags, .estimate, .exactDates, .ongoing, .markedDates]

    /// "1.<tab>Call the bank", "2)<tab>…", "3) …": a numbered list's number goes. A date like
    /// "3. Mai" has a space after the dot and keeps its number. Tabs become spaces: many apps
    /// copy a list as "•<tab>Fix the bike". Import and a pasted list (`Composer.lines`) read
    /// lines alike.
    public static func withoutListNumber(_ line: String) -> (text: String, numbered: Bool) {
        var text = line
        var numbered = false
        if text.first?.isNumber == true, let range = text.range(of: #"^\d{1,3}(\.\t|\)[\t ])\s*"#, options: .regularExpression) {
            text.removeSubrange(range)
            numbered = true
        }
        return (text.replacingOccurrences(of: "\t", with: " "), numbered)
    }

    /// The line without its list mark ("- [ ] ", "• ", "☑ " ...): `done` is true for a ticked
    /// one, false for an open one, nil when the line starts with none.
    public static func withoutListMark(_ line: String) -> (text: String, done: Bool?) {
        if let mark = doneMarkers.first(where: { line.hasPrefix($0) }) {
            return (String(line.dropFirst(mark.count)), true)
        }
        if let mark = openMarkers.first(where: { line.hasPrefix($0) }) {
            return (String(line.dropFirst(mark.count)), false)
        }
        return (line, nil)
    }

    /// A line that is nothing but a date, with or without its weekday: "Mo 23.12.", "Mittwoch,
    /// 23. Dezember", "Wednesday, December 23", "23.12.2026", "2026-12-23" (a trailing ":" too).
    /// A daily note's title or a day's line in a running note, never a task. "3. Mai Zahnarzt"
    /// has more to it and isn't one.
    public static func isDateOnly(_ text: String) -> Bool {
        var line = text.trimmingCharacters(in: .whitespaces)
        if line.hasSuffix(":") { line.removeLast() }
        line = line.trimmingCharacters(in: .whitespaces)
        // A cheap look first: every line of a note and of a paste comes through here.
        guard !line.isEmpty, line.count <= 40, line.contains(where: \.isNumber) else { return false }
        return line.range(of: dateOnlyPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private static let dateOnlyPattern: String = {
        let weekday = #"(?:mo|di|mi|do|fr|sa|so|mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|monday|tuesday|wednesday|thursday|friday|saturday|sunday)\.?,?\s+"#
        let month = #"(?:jan|jän|feb|mär|mar|apr|mai|may|jun|jul|aug|sep|okt|oct|nov|dez|dec)[a-zä]*\.?"#
        let dotted = #"\d{1,2}\.\s?\d{1,2}\.?(?:\s?\d{2,4})?"#
        let dayMonth = #"\d{1,2}\.?\s+"# + month + #"(?:\s+\d{4})?"#
        let monthDay = month + #"\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s+\d{4})?"#
        let iso = #"\d{4}-\d{2}-\d{2}"#
        return "^(?:\(weekday))?(?:\(dotted)|\(dayMonth)|\(monthDay)|\(iso))$"
    }()
}

extension NotesImport {
    /// What an import brings in; the preview, its count and the import itself all use this.
    /// With `skipDone` a finished line is left out with its notes. Notes doesn't tick the
    /// lines under a ticked one, so the open lines under it still come in, one level higher
    /// for each finished line above them.
    public static func kept(_ lines: [Line], skipDone: Bool) -> [Line] {
        guard skipDone else { return lines }
        var result: [Line] = []
        // The indents of the finished lines above the current one.
        var skipped: [Int] = []
        var droppingNotes = false
        for var line in lines {
            if line.isHeading {
                skipped = []
                droppingNotes = false
                result.append(line)
                continue
            }
            if line.isNote {
                if !droppingNotes {
                    line.indent = max(0, line.indent - skipped.count)
                    result.append(line)
                }
                continue
            }
            while let last = skipped.last, line.indent <= last { skipped.removeLast() }
            if line.done {
                skipped.append(line.indent)
                droppingNotes = true
                continue
            }
            droppingNotes = false
            line.indent = max(0, line.indent - skipped.count)
            result.append(line)
        }
        return result
    }
}

extension NotesImport {
    /// A note's line as Import reads it (`parseOptions`); the preview and the import both use
    /// this. A deadline written as a day and month with no year ("bis 20.12.", "bis 3. Dezember")
    /// that has passed is overdue: in a note carried over from day to day it isn't next year's,
    /// also over New Year ("bis 20.12." on 3 January is last December's, while "bis 31.7." then
    /// stays this July's). Typed entry still reads such a day as next year's.
    public static func read(_ title: String, now: Date, clock: Date = Date(), calendar: Calendar = .current) -> ParsedEntry {
        var entry = QuickParser.parse(title, groups: [], options: parseOptions, now: now, clock: clock, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        // The date reader gives this year's day, or next year's once it has passed; the one a
        // year before is the only other that can be nearer. It's taken when the day has passed
        // this year, or, for a day still ahead this year, only when last year's lies at most
        // about three months back (a note carried over New Year), so a deadline months ahead
        // never arrives overdue.
        guard let due = entry.due, let text = entry.dueText, namesDayWithoutYear(text),
              let earlier = calendar.date(byAdding: .year, value: -1, to: due),
              today.timeIntervalSince(earlier) < due.timeIntervalSince(today),
              calendar.component(.year, from: due) > calendar.component(.year, from: today)
                || today.timeIntervalSince(earlier) <= 92 * 86_400 else { return entry }
        entry.due = earlier
        return entry
    }

    /// The words of a deadline name a day and month and no year: "20.12.", "bis 20. Dezember",
    /// "15.Dez", "15th of December", "Dec 20". "20.12.2026", "20.12.26" and "2026-12-20" have one.
    static func namesDayWithoutYear(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.range(of: #"\d{4}|\d{1,2}\.\d{1,2}\.\d{2}"#, options: .regularExpression) != nil { return false }
        let month = "(?:jan|jän|feb|mär|mar|apr|mai|may|jun|jul|aug|sep|okt|oct|nov|dez|dec)"
        let dotted = #"\d{1,2}\.\s?\d{1,2}"#
        let dayMonth: String = #"\d{1,2}(?:st|nd|rd|th)?\.?\s*(?:of\s+)?"# + month
        let monthDay: String = month + #"[a-zä]*\.?\s+\d{1,2}"#
        return lower.range(of: dotted, options: .regularExpression) != nil
            || lower.range(of: dayMonth, options: .regularExpression) != nil
            || lower.range(of: monthDay, options: .regularExpression) != nil
    }
}
