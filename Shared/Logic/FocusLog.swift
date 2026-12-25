import Foundation
import TheoCore

/// Focused time per logical day, for "Today: … focused" (the focus timer, Siri's Stop Focus).
/// Each device keeps its own log here and shares its last two weeks through iCloud's key-value
/// store under a key of its own ("focusLog.<this device>"), so the iPhone, the Mac and the
/// watch never overwrite each other; a day's total is this device's time plus the others'.
/// The demo and the in-memory store keep to this device.
enum FocusLog {
    private static let key = "focusLog"
    /// This device's own name in iCloud: made once, never synced.
    private static let deviceKey = "focusLog.device"
    private static let cloudPrefix = "focusLog."
    /// Days shared through iCloud: the totals need today; the rest is slack for a device that
    /// was away.
    private static let sharedDays = 14

    private static func dayKey(_ date: Date) -> String {
        let start = DayBoundary.current.start(of: date)
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: start)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Only Theo's real store shares its time (never the demo or a store held in memory).
    private static var shares: Bool {
        !Persistence.isDemo && Persistence.storeKind != .memory
    }

    /// Also who wrote a break (`FocusBreakShare`).
    static var deviceID: String {
        let defaults = UserDefaults.standard
        if let id = defaults.string(forKey: deviceKey), !id.isEmpty { return id }
        let id = UUID().uuidString
        defaults.set(id, forKey: deviceKey)
        return id
    }

    private static var localLog: [String: Double] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    }

    static func add(_ seconds: TimeInterval, on date: Date) {
        var log = localLog
        log[dayKey(date), default: 0] += seconds
        UserDefaults.standard.set(log, forKey: key)
        guard shares else { return }
        let boundary = DayBoundary.current
        let firstDay = dayKey(boundary.dayStart(byAdding: -(sharedDays - 1), to: boundary.start(of: Date())))
        let shared: [String: Any] = FocusDays.trimmed(log, from: firstDay)
        let cloud = NSUbiquitousKeyValueStore.default
        cloud.set(shared, forKey: cloudPrefix + deviceID)
        cloud.synchronize()
    }

    /// This device's time on that day plus what the other devices shared for it.
    static func seconds(on date: Date) -> TimeInterval {
        let day = dayKey(date)
        let own = localLog[day] ?? 0
        guard shares else { return own }
        // This device's own entry comes back from iCloud too: it's counted from here. (Read
        // without making a name: a device that never shared has no entry.)
        let ownKey: String? = UserDefaults.standard.string(forKey: deviceKey).map { cloudPrefix + $0 }
        let others: [[String: Double]] = NSUbiquitousKeyValueStore.default.dictionaryRepresentation.compactMap { entry -> [String: Double]? in
            guard entry.key.hasPrefix(cloudPrefix), entry.key != ownKey else { return nil }
            return entry.value as? [String: Double]
        }
        return own + FocusDays.total(on: day, logs: others)
    }

    /// An iCloud key-value change that brought nothing but other devices' focus logs. Those
    /// come with every pause and stop elsewhere: the calendar bridges, which look again at
    /// every change, have nothing to do for them.
    static func onlyFocusLogs(_ note: Notification) -> Bool {
        guard let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String], !keys.isEmpty else { return false }
        return keys.allSatisfy(isLogKey)
    }

    /// Whether an iCloud key-value key is a device's focus log.
    static func isLogKey(_ key: String) -> Bool {
        key.hasPrefix(cloudPrefix)
    }
}
