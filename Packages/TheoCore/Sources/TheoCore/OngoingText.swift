import Foundation

/// The words beside an ongoing task (one that never finishes: checking it off logs it).
public enum OngoingText {
    /// "Ongoing · done today" / "Ongoing · yesterday" / "Ongoing · 3d ago", counted in Theo's
    /// days: a check-off at 1 a.m. belongs to the day before, as in History and the Day Review.
    public static func lastDone(_ last: Date?, today: Date, boundary: DayBoundary) -> String {
        guard let last else { return "Ongoing" }
        let days = boundary.days(from: last, to: today)
        if days <= 0 { return "Ongoing · done today" }
        if days == 1 { return "Ongoing · yesterday" }
        return "Ongoing · \(days)d ago"
    }
}
