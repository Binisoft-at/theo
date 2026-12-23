import Foundation

/// A new device (or another iCloud account) before iCloud's first delivery: an empty page says
/// the tasks are on their way instead of "Nothing planned", which would read as if they were
/// gone. Only for a while after the wait began, so a delivery that never comes can't keep it
/// waiting forever (the sync line keeps saying what's going on).
public enum FirstSyncWait {
    /// iPhone, iPad and Mac.
    public static let pageLimit: TimeInterval = 90
    /// The watch, whose visits are short.
    public static let watchLimit: TimeInterval = 45

    /// Whether an empty page shows the wait: sync says the first delivery is still on its way
    /// (signed in or not known yet, online, nothing failing), there's nothing to show yet, and
    /// the wait began less than `limit` seconds before `now`.
    public static func showsPlaceholder(state: SyncState, hasTasks: Bool, since start: Date, now: Date,
                                        limit: TimeInterval) -> Bool {
        guard state == .waitingForFirstSync, !hasTasks else { return false }
        let elapsed = now.timeIntervalSince(start)
        return elapsed >= 0 && elapsed < limit
    }
}

/// When a burst of saves and iCloud imports has settled, so everything that follows the store
/// (task numbers, widgets, Spotlight, reminders, the calendar) runs once, back to back, instead
/// of each waking on its own schedule.
public enum SettleTiming {
    /// Quiet this long after the last save or import: settled.
    public static let quiet: TimeInterval = 1.5
    /// A stream of saves (typing, say) still settles this long after it began.
    public static let longest: TimeInterval = 6

    /// Seconds to wait after the latest change of a burst that began at `start`: `quiet`, but
    /// never past `longest` after the start.
    public static func wait(burstStart start: Date, now: Date,
                            quiet: TimeInterval = SettleTiming.quiet,
                            longest: TimeInterval = SettleTiming.longest) -> TimeInterval {
        let left = longest - max(0, now.timeIntervalSince(start))
        return max(0, min(quiet, left))
    }
}

/// Cleanup that deletes for good (trash older than 30 days, blank lines put away) waits until
/// iCloud has delivered since Theo came back (launched, came to the front, the Mac woke). A
/// device that was away for a while still holds an old copy: it would hard-delete tasks
/// another device restored meanwhile, or put away a line that was given a title elsewhere, and
/// iCloud would carry that to every device.
public enum UpkeepGate {
    /// Whether the cleanup may run now: at once on a store that doesn't sync (or can't, signed
    /// out), otherwise once an import has finished since `start` (`imported`). With a
    /// `patience`, also once that long has passed since `start` without one.
    public static func mayRun(storeSyncs: Bool, imported: Bool, since start: Date, now: Date,
                              patience: TimeInterval?) -> Bool {
        if !storeSyncs || imported { return true }
        guard let patience else { return false }
        return now.timeIntervalSince(start) >= patience
    }
}

extension SyncState {
    /// A few words for a small screen (the watch's line under Today) when sync needs a look;
    /// nil when all is well, or when only time or the connection is missing.
    public var shortProblem: String? {
        switch self {
        case .signedOut: return "Not signed in to iCloud"
        case .accountNeedsAttention: return "Account needs attention"
        case .uploadsFailing: return "Changes not syncing"
        case .failing: return "Sync problem"
        case .notSaved: return "Not saved"
        default: return nil
        }
    }
}
