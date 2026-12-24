import Foundation

/// Text rules of the quick-entry bar beyond the per-line shortcuts in `QuickParser`:
/// a leading "- " files the line as a subtask, and pasted lists keep their nesting.
public enum Composer {
    public struct Line: Equatable, Sendable {
        public var title: String
        public var level: Int
        /// Ticked off in the pasted list ("- [x] ", "☑ ", "✅ "): the composer skips it.
        public var done: Bool

        public init(title: String, level: Int, done: Bool = false) {
            self.title = title
            self.level = level
            self.done = done
        }
    }

    private static let subtaskMarkers = ["- ", "– ", "— ", "> ", "↳ ", "↳"]

    /// The text after a leading subtask marker ("- book flights" → "book flights"), or nil when
    /// the line doesn't start with one. The result can be empty while the user is still typing.
    public static func subtaskBody(_ text: String) -> String? {
        let trimmed = text.drop(while: { $0 == " " })
        for marker in subtaskMarkers where trimmed.hasPrefix(marker) {
            return trimmed.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// What Return does in the composer.
    public enum ReturnAction: Equatable, Sendable {
        /// Add what's typed (`text` without an empty last step).
        case add(String)
        /// Stay in the field: a new step line follows (`text` is the field's new content).
        case nextStep(String)
    }

    /// The indented step line that "Subtasks" starts and Return continues.
    public static let stepPrefix = "  - "

    /// Return typed into the multi-line field arrives as a line break in the text. A single line
    /// break that appeared anywhere (Return at the end or in the middle of the text) is Return:
    /// the text as it was before. Anything else (a paste, even one ending in a line break) is
    /// text, so nil.
    public static func returnTyped(old: String, new: String) -> String? {
        guard new.count == old.count + 1 else { return nil }
        var o = old.startIndex
        var n = new.startIndex
        while o < old.endIndex, old[o] == new[n] {
            o = old.index(after: o)
            n = new.index(after: n)
        }
        guard new[n].isNewline, new[new.index(after: n)...] == old[o...] else { return nil }
        return old
    }

    /// A task with its subtasks typed in one go: after "Subtasks" (or a typed indented "- "),
    /// Return starts the next step, and Return on an empty step adds the task with its steps.
    /// Anything else is added as it is.
    public static func onReturn(_ text: String) -> ReturnAction {
        var lines = text.components(separatedBy: "\n")
        guard lines.count >= 2, let last = lines.last, let step = stepLine(last) else { return .add(text) }
        if step.body.isEmpty {
            lines.removeLast()
            return .add(lines.joined(separator: "\n"))
        }
        return .nextStep(text + "\n" + step.indent + "- ")
    }

    /// The text with a first step line started under its (one-line) task.
    public static func startingSteps(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed + "\n" + stepPrefix
    }

    /// An indented list line: its indentation and what follows the marker.
    private static func stepLine(_ line: String) -> (indent: String, body: String)? {
        let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
        guard !indent.isEmpty else { return nil }
        let rest = line.dropFirst(indent.count)
        for marker in ["- ", "-", "• ", "•", "* "] where rest.hasPrefix(marker) {
            return (indent, rest.dropFirst(marker.count).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }

    /// Pasted text as task lines, read the way Import from Notes reads a note. Indentation nests
    /// a line under the one above (at most one level deeper) and stepping back out finds the
    /// line it lines up with (`Indentation.Levels`: 2 or 4 spaces per level, a tab is 4
    /// columns). List numbers ("1.<tab>") and marks ("- ", "• ", "[ ] ", "▪ " ...) are dropped,
    /// and ticked ones ("- [x] ", "☑ ") mark the line as done. A "> " line is the description of
    /// the line above (" // " in its text). Headings ("# Garden"), lines of tags only
    /// ("#wichtig #zuhause") and lines that are only a date ("Mo 23.12.") aren't tasks.
    public static func lines(_ text: String) -> [Line] {
        var result: [Line] = []
        var levels = Indentation.Levels()
        for raw in text.components(separatedBy: .newlines) {
            let measured = Indentation.measure(raw)
            // Not trimmed before the mark goes: a bare "- " is an empty line, not a task "-".
            let body = NotesImport.withoutListNumber(String(measured.body)).text
            if body.hasPrefix(">"), let last = result.indices.last {
                let note = body.dropFirst().trimmingCharacters(in: .whitespaces)
                if !note.isEmpty {
                    result[last].title += (result[last].title.contains(" // ") ? " · " : " // ") + note
                }
                continue
            }
            let hashes = body.prefix(while: { $0 == "#" }).count
            if hashes > 0, hashes <= 6, body.dropFirst(hashes).first == " " {
                levels.reset()
                continue
            }
            let words = body.split(separator: " ")
            if !words.isEmpty, words.allSatisfy({ $0.hasPrefix("#") }) { continue }
            let marked = NotesImport.withoutListMark(body)
            let title = marked.text.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }
            if NotesImport.isDateOnly(title) {
                levels.reset()
                continue
            }
            result.append(Line(title: title, level: levels.next(width: measured.width), done: marked.done ?? false))
        }
        return result
    }
}
