import Foundation

/// The focus timer's day logs ("2026-12-23" → seconds focused), one per device. Each device
/// shares its last days through iCloud, so "Today: … focused" adds up the time focused on the
/// iPhone, the Mac and the watch.
public enum FocusDays {
    /// The days from `firstDay` on: what a device shares (the "yyyy-MM-dd" keys sort by date).
    public static func trimmed(_ log: [String: Double], from firstDay: String) -> [String: Double] {
        log.filter { $0.key >= firstDay }
    }

    /// Seconds focused on `day` in all of `logs` (one per device).
    public static func total(on day: String, logs: [[String: Double]]) -> Double {
        logs.reduce(0) { sum, log in sum + (log[day] ?? 0) }
    }
}
