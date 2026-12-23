import Foundation

/// A count with its noun, in the singular for one: "1 subtask", "3 subtasks", "0 tasks". For the
/// interface's English; a plural that isn't the noun with an "s" goes in as `many`.
public enum Counted {
    public static func text(_ count: Int, _ one: String, _ many: String? = nil) -> String {
        count == 1 ? "1 " + one : "\(count) " + (many ?? (one + "s"))
    }
}
