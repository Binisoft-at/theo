import Foundation

/// Task lines as text, for ⌘C / Copy and for lines dragged into another app.
///
/// One task per line, subtasks indented with a tab per level (counted from the shallowest
/// copied line), the priority marks and #tags after the title as they're typed in the bottom
/// bar. Finished lines start with "✓ ". Pasted back into Theo (⌘V on a list, the bottom bar),
/// `Composer.lines` reads the same nesting, the marks and tags come back, and finished lines
/// are left out as with any ticked-off line pasted from Notes (the open lines under one come
/// in a level higher, `Composer.openLines`).
public enum TaskClipboard {
    public struct Line: Equatable, Sendable {
        public var title: String
        public var depth: Int
        public var isDone: Bool
        public var priority: Priority
        public var tags: [String]

        public init(title: String, depth: Int = 0, isDone: Bool = false, priority: Priority = .normal, tags: [String] = []) {
            self.title = title
            self.depth = depth
            self.isDone = isDone
            self.priority = priority
            self.tags = tags
        }
    }

    /// The text for these lines, in the order given. Empty titles are skipped. Depths count from
    /// `baseDepth` (a line of a drag of several, under the shallowest dragged one), else from
    /// the shallowest line given.
    public static func text(_ lines: [Line], baseDepth: Int? = nil) -> String {
        let kept = lines.filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard let base = baseDepth ?? kept.map(\.depth).min() else { return "" }
        return kept.map { line in
            var text = String(repeating: "\t", count: max(0, line.depth - base))
            if line.isDone { text += "✓ " }
            // A title is one line: a line break in it would turn into a second task.
            text += line.title
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            if line.priority != .normal { text += " " + line.priority.marks }
            for tag in line.tags where !tag.isEmpty {
                let bare = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
                if !text.contains("#" + bare) { text += " #" + bare }
            }
            return text
        }
        .joined(separator: "\n")
    }

    /// Pasted text that is the text Theo put on the clipboard: the same apart from line endings
    /// ("\r\n") and blank space at either end, which other apps may add or take away.
    public static func sameText(_ pasted: String, _ copied: String) -> Bool {
        func tidy(_ text: String) -> String {
            text.replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return tidy(pasted) == tidy(copied)
    }

    /// Text pasted into a line, as the line splits it (its title, then the lines after the
    /// break), that is the text Theo cut: words typed before the paste make it other text.
    /// Line endings another app gave it ("\r\n" splits into a line and an empty one) don't count;
    /// Theo's own text has no empty lines.
    public static func isCutText(title: String, rest: [String], cut: String) -> Bool {
        let lines = ([title] + rest).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return sameText(lines.joined(separator: "\n"), cut)
    }
}
