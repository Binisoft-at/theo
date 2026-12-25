import Foundation

/// When a device's focus timer gives its next break, shared with the owner's other devices
/// through iCloud: the Mac's timer runs out, and the iPhone in the pocket rings for the break
/// and opens Maria's short Ultra-Rest. Small JSON, kept in the key-value store (one key per
/// device) and on the timer's task (`extrasRaw`), whose change wakes the iPhone.
public struct FocusBeacon: Codable, Equatable, Sendable {
    /// The writer (`FocusLog`'s id for this device, never synced as a setting).
    public var device: String
    /// "Mac", "iPad" or "iPhone": where the timer runs, for the banner's words.
    public var place: String
    /// When the break starts (a focus stretch that runs) or started (a break that runs now).
    /// nil: no break coming (paused, stopped, or the next round waits for a tap).
    public var breakAt: Date?
    /// The break's length in minutes.
    public var breakMinutes: Int
    /// What the timer runs on (the task's title, or "Focus").
    public var title: String
    public var updatedAt: Date

    public init(device: String, place: String, breakAt: Date?, breakMinutes: Int, title: String, updatedAt: Date) {
        self.device = device
        self.place = place
        self.breakAt = breakAt
        self.breakMinutes = breakMinutes
        self.title = title
        self.updatedAt = updatedAt
    }

    /// The text kept in iCloud: sorted keys, dates in whole milliseconds.
    public var raw: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .millisecondsSince1970
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    public init?(raw: String) {
        guard !raw.isEmpty, let data = raw.data(using: .utf8) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let beacon = try? decoder.decode(FocusBeacon.self, from: data) else { return nil }
        self = beacon
    }

    /// Says the same about the break (who, when, how long, on what), whenever it was written:
    /// a device writes its beacon again only when this changes, not on every save of the timer.
    public func samePlan(as other: FocusBeacon?) -> Bool {
        guard let other else { return false }
        return device == other.device && place == other.place && breakMinutes == other.breakMinutes
            && title == other.title && FocusBreakPlan.sameMoment(breakAt, other.breakAt)
    }

    /// The latest word among the copies of several devices and places (the key-value store
    /// and the tasks): the newest one, by when it was written.
    public static func newest(_ beacons: [FocusBeacon]) -> FocusBeacon? {
        beacons.max { a, b in
            if a.updatedAt != b.updatedAt { return a.updatedAt < b.updatedAt }
            // Equal times: always the same one, whatever the order they came in.
            return a.raw < b.raw
        }
    }
}

/// What a device does about another device's break.
public enum BreakAlert: Equatable, Sendable {
    /// Nothing (no break coming, the device's own timer, or already said).
    case none
    /// A banner booked for this moment, the break's start.
    case at(Date)
    /// The break has begun already and nobody said so here yet: now.
    case now
}

public enum FocusBreakPlan {
    /// A break more than this far ahead isn't believed (a clock that's off): no focus stretch
    /// is that long.
    public static let furthestAhead: TimeInterval = 6 * 3600
    /// A break that began longer ago than this is no longer announced: by then the banner
    /// would only be in the way.
    public static let latestNotice: TimeInterval = 3 * 60

    /// How many break starts a device remembers as said (`alerted`).
    public static let rememberedAlerts = 6

    /// `alerted`: the break starts this device already booked a banner for or announced.
    public static func alert(for beacon: FocusBeacon?, ownDevice: String, now: Date, alerted: [Date]) -> BreakAlert {
        guard let beacon, beacon.device != ownDevice, let start = beacon.breakAt else { return .none }
        if start > now {
            return start.timeIntervalSince(now) <= furthestAhead ? .at(start) : .none
        }
        let end = start.addingTimeInterval(Double(max(beacon.breakMinutes, 1)) * 60)
        guard now < end, now.timeIntervalSince(start) <= latestNotice,
              !alerted.contains(where: { sameMoment($0, start) }) else { return .none }
        return .now
    }

    /// What to do about several devices' words: each device's newest one counts, so an iPad's
    /// "nothing coming" never takes back the Mac's break. A break to say now comes first, else
    /// the soonest one ahead; nothing only when no device has a break coming.
    public static func decide(_ beacons: [FocusBeacon], ownDevice: String, now: Date, alerted: [Date]) -> BreakDecision {
        let latest = Dictionary(grouping: beacons.filter { $0.device != ownDevice }, by: \.device)
            .values.compactMap { FocusBeacon.newest($0) }
            .sorted { $0.device < $1.device }
        var soonest: BreakDecision?
        for beacon in latest {
            switch alert(for: beacon, ownDevice: ownDevice, now: now, alerted: alerted) {
            case .now:
                return BreakDecision(alert: .now, beacon: beacon)
            case .at(let date):
                if case .at(let other)? = soonest?.alert, other <= date { continue }
                soonest = BreakDecision(alert: .at(date), beacon: beacon)
            case .none:
                continue
            }
        }
        return soonest ?? BreakDecision(alert: .none, beacon: nil)
    }

    /// `alerted` with `start` added, the oldest let go past `rememberedAlerts`.
    public static func remembering(_ start: Date, in alerted: [Date]) -> [Date] {
        var kept = alerted.filter { !sameMoment($0, start) }
        kept.append(start)
        return Array(kept.suffix(rememberedAlerts))
    }

    /// Two moments within a second of each other (both nil counts as the same).
    public static func sameMoment(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a.timeIntervalSince(b)) < 1
        default: return false
        }
    }
}

/// What a device does about the breaks of its owner's other devices, and whose break it is.
public struct BreakDecision: Equatable, Sendable {
    public var alert: BreakAlert
    public var beacon: FocusBeacon?

    public init(alert: BreakAlert, beacon: FocusBeacon?) {
        self.alert = alert
        self.beacon = beacon
    }
}

/// The break screen's way out: Keep Working counts only when it's held down for a while, so
/// going on is a choice and not a reflex.
public enum HoldToKeepWorking {
    public static let seconds: TimeInterval = 10
    /// The lengths offered in Settings; 10 minutes unless changed.
    public static let choices = [5, 10, 15, 25]
    public static let standardMinutes = 10

    /// How far the hold has come, 0 (not pressed) to 1 (done).
    public static func progress(pressedAt: Date?, now: Date, seconds: TimeInterval = HoldToKeepWorking.seconds) -> Double {
        guard let pressedAt, seconds > 0 else { return 0 }
        return min(max(now.timeIntervalSince(pressedAt) / seconds, 0), 1)
    }

    /// Whole seconds still to hold ("Keep holding: 7").
    public static func secondsLeft(pressedAt: Date?, now: Date, seconds: TimeInterval = HoldToKeepWorking.seconds) -> Int {
        guard let pressedAt else { return Int(seconds.rounded(.up)) }
        return max(0, Int((seconds - now.timeIntervalSince(pressedAt)).rounded(.up)))
    }

    /// A stored choice, or the standard one when it's missing or not on offer.
    public static func minutes(stored: Int) -> Int {
        choices.contains(stored) ? stored : standardMinutes
    }
}

/// The break's clock on the break screen: "9:42", "0:05".
public enum BreakCountdown {
    public static func text(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds.rounded(.up)))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }
}

/// The owner's other apps, opened from Theo.
public enum SiblingApps {
    /// Maria's short Ultra-Rest break, started at once (`maria://play/<practice id>`).
    public static let mariaUltraRest = "maria://play/ultra-rest-short"
    public static let mariaScheme = "maria"
}
