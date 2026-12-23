import Foundation
import TheoCore

/// The words Siri and Shortcuts answer with, in the device's language: English, or German from
/// App/Resources/Intents.xcstrings (on the watch Watch/Resources/Intents.xcstrings, which has
/// the iPhone's entries for the watch's answers). A string table of its own ("Intents"), so the
/// app's own interface, which isn't translated, stays as it is. Every answer is looked up with
/// `String(localized: "…", table: "Intents")` (the table name written out, so the build finds
/// the keys), numbers and dates go in as finished text (so every placeholder in the table is
/// %@), and a key changed in code needs its entry there changed too.
enum IntentText {
    /// "today", "tomorrow", "yesterday", else "Friday" or "12 Dec" (in the device's language),
    /// with the time when there is one: "tomorrow 17:00". For the middle of a sentence.
    static func day(_ date: Date, hasTime: Bool, today: Date) -> String {
        var label: String
        switch DateText.dayDelta(date, today: today) {
        case 0: label = String(localized: "today", table: "Intents")
        case 1: label = String(localized: "tomorrow", table: "Intents")
        case -1: label = String(localized: "yesterday", table: "Intents")
        case 2...6: label = date.formatted(.dateTime.weekday(.wide))
        default:
            let sameYear = Calendar.current.isDate(date, equalTo: today, toGranularity: .year)
            label = sameYear
                ? date.formatted(.dateTime.day().month(.abbreviated))
                : date.formatted(.dateTime.day().month(.abbreviated).year())
        }
        if hasTime {
            label += " " + date.formatted(date: .omitted, time: .shortened)
        }
        return label
    }

    /// A deadline for the middle of an answer: "due tomorrow", "due on Friday", "due on 12 Dec
    /// at 17:00" (German "fällig morgen", "fällig am Freitag", "fällig am 12. Dez. um 17:00").
    static func due(_ date: Date, hasTime: Bool, today: Date) -> String {
        let label = Self.day(date, hasTime: false, today: today)
        let nearby = abs(DateText.dayDelta(date, today: today)) <= 1
        var text = nearby
            ? String(localized: "due \(label)", table: "Intents")
            : String(localized: "due on \(label)", table: "Intents")
        if hasTime {
            let time = date.formatted(date: .omitted, time: .shortened)
            text = String(localized: "\(text) at \(time)", table: "Intents")
        }
        return text
    }

    /// A planned day for "planned for …": "Monday, 28 December" (in the device's language).
    static func planDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// How a task repeats, for "repeats …": "every week", "every Monday", "every 2 weeks".
    static func repeats(_ recurrence: Recurrence, firstDue: Date?) -> String {
        switch recurrence {
        case .daily:
            return String(localized: "every day", table: "Intents")
        case .weekdays:
            return String(localized: "every weekday", table: "Intents")
        case .weekly:
            guard let firstDue else { return String(localized: "every week", table: "Intents") }
            let weekday = firstDue.formatted(.dateTime.weekday(.wide))
            return String(localized: "every \(weekday)", table: "Intents")
        case .monthly:
            return String(localized: "every month", table: "Intents")
        case .yearly:
            return String(localized: "every year", table: "Intents")
        case .everyDays(let days):
            if days <= 1 { return String(localized: "every day", table: "Intents") }
            if days == 7 { return repeats(.weekly, firstDue: firstDue) }
            if days % 7 == 0 {
                let weeks = String(days / 7)
                return String(localized: "every \(weeks) weeks", table: "Intents")
            }
            let count = String(days)
            return String(localized: "every \(count) days", table: "Intents")
        case .everyMonths(let months):
            if months <= 1 { return String(localized: "every month", table: "Intents") }
            if months == 3 { return String(localized: "every quarter", table: "Intents") }
            if months == 6 { return String(localized: "every half year", table: "Intents") }
            if months == 12 { return String(localized: "every year", table: "Intents") }
            let count = String(months)
            return String(localized: "every \(count) months", table: "Intents")
        }
    }

    /// Parts of one answer, read as one line: "Added “Call the bank” to Work · due tomorrow".
    static func joined(_ parts: [String]) -> String {
        parts.joined(separator: " · ")
    }

    /// A phrase made for the middle of a sentence, standing on its own (a chip on a card):
    /// "tomorrow 17:00" → "Tomorrow 17:00", "every Monday" → "Every Monday".
    static func capitalizedFirst(_ text: String) -> String {
        guard let initial = text.first else { return text }
        return initial.uppercased() + String(text.dropFirst())
    }
}
