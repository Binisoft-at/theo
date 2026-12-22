import Foundation

extension DayBoundary {
    /// The logical day a date picked outside Theo means (the Day in Shortcuts' Plan Task): a
    /// date alone, at midnight, is that calendar day; a moment ("Current Date" at 1:30 at night)
    /// is the day it belongs to, as everywhere in Theo.
    public func start(ofPicked date: Date) -> Date {
        let midnight = calendar.startOfDay(for: date)
        guard date == midnight else { return start(of: date) }
        // Noon on the clock is always inside the calendar day's logical day (it starts by 12).
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: midnight) ?? midnight.addingTimeInterval(12 * 3600)
        return start(of: noon)
    }
}
