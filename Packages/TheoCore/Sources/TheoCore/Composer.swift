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
    /// As in Import from Notes, plus the emoji forms the iOS keyboard types ("☑️", "✔️").
    private static let doneMarkers = ["- [x] ", "- [X] ", "* [x] ", "* [X] ", "[x] ", "[X] ", "☑ ", "☑️ ", "☒ ", "✓ ", "✔ ", "✔️ ", "✅ "]
    private static let listMarkers = ["- [ ] ", "* [ ] ", "[ ] ", "☐ ", "• ", "◦ ", "- ", "* ", "– "]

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

    /// Pasted text as task lines. Indentation nests a line under the one above (at most one
    /// level deeper) and stepping back out finds the line it lines up with, by the rule Import
    /// from Notes uses too (`Indentation.Levels`: 2 or 4 spaces per level, a tab is 4 columns).
    /// List markers ("- ", "• ", "[ ] " ...) are dropped, and ticked ones ("- [x] ", "☑ ") mark
    /// the line as done.
    public static func lines(_ text: String) -> [Line] {
        var result: [Line] = []
        var levels = Indentation.Levels()
        for raw in text.components(separatedBy: .newlines) {
            let measured = Indentation.measure(raw)
            var title = String(measured.body)
            var done = false
            if let marker = doneMarkers.first(where: { title.hasPrefix($0) }) {
                title = String(title.dropFirst(marker.count))
                done = true
            } else if let marker = listMarkers.first(where: { title.hasPrefix($0) }) {
                title = String(title.dropFirst(marker.count))
            }
            title = title.trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty else { continue }
            result.append(Line(title: title, level: levels.next(width: measured.width), done: done))
        }
        return result
    }
}
