import Foundation

/// A task ticked in one of the Mac's desktop widgets while Theo is quit is only noted there (a
/// widget never opens the task store), and Theo checks it off when it next runs. Done at once,
/// that would meet the tasks as they were when Theo quit: an ongoing task logged on the iPhone
/// meanwhile would be logged a second time, a task reopened there on purpose ticked again. So
/// noted ticks wait for iCloud's first delivery since Theo started, but never longer than
/// `patience`.
public enum WidgetCheckOffWait {
    /// The longest noted ticks wait for iCloud's first delivery after Theo started.
    public static let patience: TimeInterval = 45

    /// Whether noted ticks wait now: there are some, the tasks sync through iCloud, nothing has
    /// arrived since `launch`, and that was less than `patience` before `now`.
    public static func waits(hasPending: Bool, syncs: Bool, imported: Bool, since launch: Date, now: Date,
                             patience: TimeInterval = WidgetCheckOffWait.patience) -> Bool {
        guard hasPending, syncs, !imported else { return false }
        let elapsed = now.timeIntervalSince(launch)
        return elapsed >= 0 && elapsed < patience
    }
}
