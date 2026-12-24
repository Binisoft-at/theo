import Foundation

/// The iPhone hands the watch face's snapshot (today's page for Theo's complications) straight
/// to the watch whenever it writes a new one, so a change made on the iPhone shows on the wrist
/// within seconds instead of after iCloud's own delivery to the watch. watchOS allows about 50
/// of these wake-ups a day (`remainingComplicationUserInfoTransfers`), so they are spaced out:
/// the first one in a while goes at once, a burst of changes sends one (the last), and once the
/// day's allowance runs low, one every half hour at most.
public enum WatchFacePush {
    /// The transfer's keys: the snapshot as Theo writes it to its file (JSON), and when iCloud
    /// had last delivered to the iPhone as it made it (left out when never).
    public static let snapshotKey = "snapshot"
    public static let phoneImportKey = "phoneImport"

    /// From this many transfers left: at most one a minute.
    public static let plentyLeft = 20
    /// The pause between two transfers while plenty is left: a burst of check-offs sends one.
    public static let shortGap: TimeInterval = 60
    /// The pause between two transfers once fewer are left.
    public static let longGap: TimeInterval = 30 * 60

    /// The pause between two transfers with `remaining` left for the day.
    public static func gap(remaining: Int) -> TimeInterval {
        remaining >= plentyLeft ? shortGap : longGap
    }

    /// Seconds to wait before the next transfer may go (0: now), or nil when none should go
    /// (the day's allowance is used up: iCloud brings the change, as before). `lastSent`: when
    /// the last one went. A clock set back since counts as just sent.
    public static func wait(remaining: Int, lastSent: Date?, now: Date) -> TimeInterval? {
        guard remaining > 0 else { return nil }
        guard let lastSent else { return 0 }
        let since = max(0, now.timeIntervalSince(lastSent))
        return max(0, gap(remaining: remaining) - since)
    }

    /// Seconds to wait before the snapshot may go as the application context instead (0: now):
    /// without a Theo complication on the face (Theo only in the Smart Stack), or once the day's
    /// transfers are used up. That has no daily cap, but each one the watch takes keeps it
    /// awake a few seconds, so they are spaced too: a minute apart without a complication on
    /// the face, half an hour apart once the allowance is used up (`complicationOnFace`).
    public static func contextWait(complicationOnFace: Bool, lastSent: Date?, now: Date) -> TimeInterval {
        guard let lastSent else { return 0 }
        let since = max(0, now.timeIntervalSince(lastSent))
        return max(0, (complicationOnFace ? longGap : shortGap) - since)
    }
}

/// What the watch makes of a snapshot the iPhone sent (`WatchFacePush`). The face takes it only
/// while it knows more than the watch's own copy of the tasks: the watch hasn't heard from
/// iCloud since the iPhone made it, and everything changed on the watch itself has already
/// reached the iPhone through iCloud (otherwise a task just ticked off on the wrist would come
/// back on the face). The face then keeps it until iCloud has brought the watch up to date, the
/// watch changes something itself, the day it shows is over, or two hours have passed.
public enum PhoneSnapshot {
    /// What the watch knows about its own copy of the tasks.
    public struct WatchState: Equatable, Sendable {
        /// When iCloud last finished delivering changes to the watch.
        public var lastImport: Date?
        /// When something was last saved on the watch itself.
        public var lastSave: Date?
        /// When that save had reached iCloud (the end of the upload that took it); nil while
        /// it hasn't.
        public var lastSaveUploaded: Date?
        /// When that last delivery began (nil: not known, as from before this was kept). Only
        /// a delivery that began after the iPhone's change could be in iCloud has brought it.
        public var lastImportStarted: Date?

        public init(lastImport: Date? = nil, lastSave: Date? = nil, lastSaveUploaded: Date? = nil,
                    lastImportStarted: Date? = nil) {
            self.lastImport = lastImport
            self.lastSave = lastSave
            self.lastSaveUploaded = lastSaveUploaded
            self.lastImportStarted = lastImportStarted
        }

        /// Something saved on the watch hasn't reached iCloud yet (Today's sync line says so).
        public var hasUnsentChanges: Bool { lastSave != nil && lastSaveUploaded == nil }
    }

    /// The longest the face keeps the iPhone's snapshot without iCloud catching up on the watch.
    public static let keepLimit: TimeInterval = 2 * 60 * 60

    /// A delivery that began this soon after the iPhone made its snapshot may have begun before
    /// the iPhone's change reached iCloud, so it doesn't count as having brought it (nor one that
    /// ended this soon, when its beginning isn't known).
    public static let deliveryMargin: TimeInterval = 10

    /// Whether the face takes a snapshot the iPhone made at `made` (its day ends at `dayEnd`).
    /// `phoneImport`: when iCloud had last delivered to the iPhone as it made it (when that
    /// delivery began; older iPhone builds send its end).
    /// `lastTaken`: when the iPhone made the last snapshot the face took (an older one that
    /// arrives late is left alone).
    public static func accepts(made: Date, dayEnd: Date, phoneImport: Date?, watch: WatchState,
                               lastTaken: Date?, now: Date) -> Bool {
        guard now < dayEnd else { return false }
        if let lastTaken, made <= lastTaken { return false }
        // iCloud has brought the watch up to date since: its own snapshot is as new.
        if deliveredSince(made, watch: watch) { return false }
        // Something changed on the watch: only once it has gone up to iCloud and the iPhone has
        // heard from iCloud after that.
        if watch.lastSave != nil {
            guard let uploaded = watch.lastSaveUploaded, let phoneImport, phoneImport > uploaded else { return false }
        }
        return true
    }

    /// Whether the face keeps the iPhone's snapshot (made at `made`, its day ending at `dayEnd`)
    /// instead of the one the watch would write from its own copy now.
    public static func keeps(made: Date, dayEnd: Date, watch: WatchState, now: Date) -> Bool {
        guard now < dayEnd, now.timeIntervalSince(made) < keepLimit else { return false }
        if deliveredSince(made, watch: watch) { return false }
        // Changed on the watch since: what was just done on the wrist shows.
        if let lastSave = watch.lastSave, lastSave >= made { return false }
        return true
    }

    /// iCloud delivered to the watch clearly after the iPhone made its snapshot: a delivery
    /// that began then (a watch import takes a while, and one that began before the iPhone's
    /// upload landed can end well after it without bringing it). Without a known beginning, one
    /// that ended then.
    private static func deliveredSince(_ made: Date, watch: WatchState) -> Bool {
        guard let lastImport = watch.lastImport else { return false }
        if let started = watch.lastImportStarted {
            return started.timeIntervalSince(made) >= deliveryMargin
        }
        return lastImport.timeIntervalSince(made) >= deliveryMargin
    }
}
