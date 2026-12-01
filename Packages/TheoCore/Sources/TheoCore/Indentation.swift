import Foundation

/// How deep a pasted or imported line is nested, from its leading spaces and tabs. One rule for
/// the composer (`Composer.lines`) and for Import from Notes (`NotesImport.parse`), so a list
/// nests the same way in both, whether it's indented with tabs, 2 spaces (Notes) or 4 spaces
/// per level (Markdown, mail, chatbots).
public enum Indentation {
    /// Columns a tab moves to: the next multiple of 4 ("\t" = 4, "  \t" = 4, "\t  " = 6).
    public static let tabWidth = 4

    /// The leading whitespace as a width in columns (a space or no-break space is 1, a tab
    /// moves to the next multiple of `tabWidth`), and the rest of the line.
    public static func measure(_ line: String) -> (width: Int, body: Substring) {
        var width = 0
        var body = Substring(line)
        while let first = body.first, first == " " || first == "\t" || first == "\u{00A0}" {
            if first == "\t" {
                width = (width / tabWidth + 1) * tabWidth
            } else {
                width += 1
            }
            body = body.dropFirst()
        }
        return (width, body)
    }

    /// Turns widths into levels the way Python reads indentation: deeper than the line above is
    /// one level deeper (never more, however far it's indented); otherwise the line goes back
    /// to the level of the nearest line above whose width is at most its own. With 4 spaces per
    /// level, a line back at 4 after one at 8 is a sibling of the line at 4, not of the one at 8.
    /// Widths count in steps of two columns, so a single stray space nests nothing.
    public struct Levels {
        private var lines: [(width: Int, level: Int)] = []

        public init() {}

        /// The level of the next line, `width` columns in. It counts as the line above for the
        /// next one.
        public mutating func next(width: Int) -> Int {
            let level = peek(width: width)
            lines.append((width: Self.stepped(width), level: level))
            return level
        }

        /// The level a line `width` columns in would get, without counting it (a note under a
        /// task, say).
        public func peek(width: Int) -> Int {
            let columns = Self.stepped(width)
            guard let above = lines.last else { return 0 }
            if columns > above.width { return above.level + 1 }
            return lines.last(where: { $0.width <= columns })?.level ?? 0
        }

        /// 1 → 0, 3 → 2: an odd column left over doesn't count.
        private static func stepped(_ width: Int) -> Int {
            max(0, width - width % 2)
        }

        /// Starts over, as after a heading.
        public mutating func reset() {
            lines.removeAll()
        }
    }
}
