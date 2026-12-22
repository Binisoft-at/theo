import Foundation

extension Composer {
    /// Text dragged in from another app (a sentence from Mail, a list from Notes) as task lines:
    /// read like a pasted list (`lines`), with ticked-off lines and the lines under them left
    /// out, and at most `limit` of them, so a whole page dropped by mistake stays manageable.
    /// `cut` says there were more.
    public static func openLines(_ text: String, limit: Int) -> (lines: [Line], cut: Bool) {
        var result: [Line] = []
        var skipBelow: Int?
        for line in lines(text) {
            if let level = skipBelow {
                if line.level > level { continue }
                skipBelow = nil
            }
            if line.done {
                skipBelow = line.level
                continue
            }
            guard result.count < max(limit, 0) else { return (result, true) }
            result.append(line)
        }
        return (result, false)
    }
}
