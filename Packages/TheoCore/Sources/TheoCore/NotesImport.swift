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
        for rawLine in text.components(separatedBy: .newlines) {
            guard !rawLine.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let measured = Indentation.measure(rawLine)
            var line = String(measured.body).trimmingCharacters(in: .whitespaces)
            // "1.<tab>Call the bank", "2)<tab>…", "3) …": a numbered list. A date like "3. Mai"
            // has a space after the dot and keeps its number.
            var numbered = false
            if let range = line.range(of: #"^\d{1,3}(\.\t|\)[\t ])\s*"#, options: .regularExpression) {
                line.removeSubrange(range)
                numbered = true
            }
            // Many apps copy a list as "•<tab>Fix the bike".
            line = line.replacingOccurrences(of: "\t", with: " ")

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
                if !title.isEmpty {
                    result.append(Line(title: title, done: false, indent: 0, isHeading: true, level: hashes))
                    levels.reset()
                }
                continue
            }
            // Only tags: nothing to do there.
            let words = line.split(separator: " ")
            if !words.isEmpty, words.allSatisfy({ $0.hasPrefix("#") }) { continue }

            var marker: Bool?
            if let m = doneMarkers.first(where: { line.hasPrefix($0) }) {
                line = String(line.dropFirst(m.count))
                marker = true
            } else if let m = openMarkers.first(where: { line.hasPrefix($0) }) {
                line = String(line.dropFirst(m.count))
                marker = false
            }
            // A numbered line is a task, never a heading.
            if marker == nil && numbered { marker = false }
            line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }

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
