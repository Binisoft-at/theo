import Foundation

/// The headings of the watch's Undo row (`WatchUndoRow`), in the iPhone's words: what was just
/// done, then "Undo".
public enum UndoText {
    /// After a check-off: "Logged · Undo" for an ongoing task (it stays open, a finished copy
    /// was logged), "Done with 2 subtasks · Undo" when it closed open subtasks with it,
    /// otherwise "Done · Undo".
    public static func checkedOff(openSteps: Int, ongoing: Bool) -> String {
        if ongoing { return "Logged · Undo" }
        if openSteps > 0 { return "Done with " + Counted.text(openSteps, "subtask") + " · Undo" }
        return "Done · Undo"
    }

    /// After a move to another day's plan: "Planned for today · Undo", "Planned for tomorrow ·
    /// Undo", "3 planned for today · Undo". `dayDelta`: days from today to the plan's day (nil:
    /// taken off the plan); another day than today or tomorrow is "Planned · Undo".
    public static func planned(count: Int, dayDelta: Int?) -> String {
        guard let dayDelta else {
            return count > 1 ? "\(count) taken off the plan · Undo" : "Taken off the plan · Undo"
        }
        let day: String?
        switch dayDelta {
        case 0: day = "today"
        case 1: day = "tomorrow"
        default: day = nil
        }
        guard let day else { return count > 1 ? "\(count) planned · Undo" : "Planned · Undo" }
        return count > 1 ? "\(count) planned for \(day) · Undo" : "Planned for \(day) · Undo"
    }
}
