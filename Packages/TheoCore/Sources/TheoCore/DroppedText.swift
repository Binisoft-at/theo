import Foundation

extension Composer {
    /// The pasted or dropped lines that become tasks, by Import from Notes' rule
    /// (`NotesImport.kept`): a ticked-off line is left out, and Notes doesn't tick the lines
    /// under a ticked one, so the open lines under it still come in, one level higher for each
    /// ticked line above them.
    public static func openLines(_ lines: [Line]) -> [Line] {
        var result: [Line] = []
        // The levels of the ticked lines above the current one.
        var skipped: [Int] = []
        for var line in lines {
            while let last = skipped.last, line.level <= last { skipped.removeLast() }
            if line.done {
                skipped.append(line.level)
                continue
            }
            line.level = max(0, line.level - skipped.count)
            result.append(line)
        }
        return result
    }

    /// Text dragged in from another app (a sentence from Mail, a list from Notes) as task lines:
    /// read like a pasted list (`lines`), without its ticked-off lines (`openLines`), and at
    /// most `limit` of them, so a whole page dropped by mistake stays manageable. `cut` says
    /// there were more.
    public static func openLines(_ text: String, limit: Int) -> (lines: [Line], cut: Bool) {
        let kept = openLines(lines(text))
        let most = max(limit, 0)
        guard kept.count > most else { return (kept, false) }
        return (Array(kept.prefix(most)), true)
    }
}
