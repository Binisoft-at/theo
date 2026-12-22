import Foundation

/// The focus timer as the Lock Screen and the Dynamic Island show it (iPhone's Live Activity):
/// the current phase's whole span for the bar, when it runs out, and when the break that follows
/// by itself would be over. The timer keeps only the stretch since the last start or Resume; the
/// phase's full length (the time before a pause and every "+5 min" counted) comes from the app,
/// so the bar goes on from where it was instead of starting empty.
public struct FocusActivityTimes: Equatable, Sendable {
    /// Where the bar starts: the phase's end minus its full length.
    public var phaseStart: Date
    /// When the phase runs out. While paused: when it would if it went on now.
    public var phaseEnd: Date
    /// While a focus phase runs: when the break after it ends (it starts by itself).
    public var breakEnd: Date?
    /// When the countdown shown is over, so the activity can say what comes next (nil while
    /// paused: nothing runs out).
    public var staleDate: Date?

    public init(phaseStart: Date, phaseEnd: Date, breakEnd: Date?, staleDate: Date?) {
        self.phaseStart = phaseStart
        self.phaseEnd = phaseEnd
        self.breakEnd = breakEnd
        self.staleDate = staleDate
    }

    /// - Parameters:
    ///   - startedAt: When the current stretch started counting.
    ///   - duration: The stretch's length in seconds.
    ///   - pausedRemaining: Time left while paused (or while the next round waits for a tap).
    ///   - fullLength: The phase's full length so far, every "+5 min" included.
    ///   - isFocus: A focus phase (false: a break).
    ///   - breakLength: How long the break after a focus phase lasts, in seconds.
    public static func make(
        startedAt: Date,
        duration: TimeInterval,
        pausedRemaining: TimeInterval?,
        fullLength: TimeInterval,
        isFocus: Bool,
        breakLength: TimeInterval,
        now: Date
    ) -> FocusActivityTimes {
        let running = pausedRemaining == nil
        let end: Date
        let left: TimeInterval
        if let paused = pausedRemaining {
            left = max(0, paused)
            end = now.addingTimeInterval(left)
        } else {
            end = startedAt.addingTimeInterval(max(0, duration))
            left = max(0, end.timeIntervalSince(now))
        }
        // Never shorter than what's left, and never empty: the bar's range must not be.
        let length = max(fullLength, left, 1)
        return FocusActivityTimes(
            phaseStart: end.addingTimeInterval(-length),
            phaseEnd: end,
            breakEnd: running && isFocus ? end.addingTimeInterval(max(0, breakLength)) : nil,
            staleDate: running ? end : nil
        )
    }
}
