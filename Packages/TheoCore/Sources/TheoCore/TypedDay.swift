import Foundation

/// A day typed into a field that asks only for a day (the Mac's Plan… sheet): "Friday", "fri",
/// "Fr", "morgen", "2.1.", "in 3 days", in English and German, read as `RelativeDate` reads them.
public enum TypedDay {
    /// The start of the day the text names, or nil when it names none (a time alone, "um 9") or a
    /// day that's over.
    /// - Parameter today: the start of the logical day (only its calendar day counts).
    public static func day(in text: String, today: Date, calendar: Calendar = .current) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let base = calendar.startOfDay(for: today)
        // The field is about a day only, so a short weekday ("fri", "Fr") or a date further off
        // counts alone too, as it does after "on" or "am" in a typed line.
        for candidate in [trimmed, "on " + trimmed, "am " + trimmed] {
            guard let match = RelativeDate.find(in: candidate, today: base, calendar: calendar), match.hasDay else { continue }
            let day = calendar.startOfDay(for: match.date)
            return day >= base ? day : nil
        }
        return nil
    }
}
