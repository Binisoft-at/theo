import Foundation

/// How a task with a deadline repeats. Completing it creates the next occurrence.
public enum Recurrence: Hashable, Sendable {
    case daily
    case weekdays
    case weekly
    case monthly
    case yearly
    case everyDays(Int)
    /// Every N months (quarterly: 3, half-yearly: 6), on the day it started.
    case everyMonths(Int)

    /// The choices every Repeat menu offers.
    public static let common: [Recurrence] = [.daily, .weekdays, .weekly, .everyDays(14), .monthly, .everyMonths(3), .everyMonths(6), .yearly]

    /// Stored form ("daily", "days:3").
    public var raw: String {
        switch self {
        case .daily: "daily"
        case .weekdays: "weekdays"
        case .weekly: "weekly"
        case .monthly: "monthly"
        case .yearly: "yearly"
        case .everyDays(let days): "days:\(days)"
        case .everyMonths(let months): "months:\(months)"
        }
    }

    public init?(raw: String) {
        switch raw {
        case "daily": self = .daily
        case "weekdays": self = .weekdays
        case "weekly": self = .weekly
        case "monthly": self = .monthly
        case "yearly": self = .yearly
        default:
            if raw.hasPrefix("months:"), let months = Int(raw.dropFirst(7)), months > 0 {
                self = months == 1 ? .monthly : (months == 12 ? .yearly : .everyMonths(months))
                return
            }
            guard raw.hasPrefix("days:"), let days = Int(raw.dropFirst(5)), days > 0 else { return nil }
            self = .everyDays(days)
        }
    }

    public var title: String {
        switch self {
        case .daily: return "Every Day"
        case .weekdays: return "Every Weekday"
        case .weekly: return "Every Week"
        case .monthly: return "Every Month"
        case .yearly: return "Every Year"
        case .everyDays(let days):
            if days == 1 { return "Every Day" }
            if days % 7 == 0 { return days == 7 ? "Every Week" : "Every \(days / 7) Weeks" }
            return "Every \(days) Days"
        case .everyMonths(let months):
            if months == 3 { return "Every Quarter" }
            if months == 6 { return "Every Half Year" }
            return months == 1 ? "Every Month" : "Every \(months) Months"
        }
    }

    /// Like `title`, but a weekly repeat names its day: "Every Monday" (from the first due date).
    public func title(firstDue: Date?, calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard self == .weekly, let firstDue else { return title }
        var style = Date.FormatStyle().weekday(.wide)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        style.locale = locale
        return "Every " + firstDue.formatted(style)
    }

    /// The next occurrence after `date`, keeping its time of day.
    public func next(after date: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .daily:
            return calendar.date(byAdding: .day, value: 1, to: date) ?? date
        case .weekdays:
            var next = calendar.date(byAdding: .day, value: 1, to: date) ?? date
            while calendar.isDateInWeekend(next) {
                next = calendar.date(byAdding: .day, value: 1, to: next) ?? next
            }
            return next
        case .weekly:
            return calendar.date(byAdding: .weekOfYear, value: 1, to: date) ?? date
        case .monthly:
            return calendar.date(byAdding: .month, value: 1, to: date) ?? date
        case .yearly:
            return calendar.date(byAdding: .year, value: 1, to: date) ?? date
        case .everyDays(let days):
            return calendar.date(byAdding: .day, value: max(1, days), to: date) ?? date
        case .everyMonths(let months):
            return calendar.date(byAdding: .month, value: max(1, months), to: date) ?? date
        }
    }

    private static let weekdayPattern = "monday|tuesday|wednesday|thursday|friday|saturday|sunday|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonnabend|sonntag"
    private static let numberPattern = #"\d+|one|two|three|four|five|six|seven|eight|nine|ten|zwei|zwo|drei|vier|fünf|sechs|sieben|acht|neun|zehn"#
    private static let everyWeekdayPattern: String = #"\b(?:every|jeden|jede|jeder)\s+(?:"# + weekdayPattern + #")\b"#
    private static let everyWeeksPattern: String = #"\b(?:every|alle)\s+(?:"# + numberPattern + #")\s+(?:weeks?|wochen?)\b"#
    private static let everyDaysPattern: String = #"\b(?:every|alle)\s+(?:"# + numberPattern + #")\s+(?:days|tage)\b"#
    private static let everyMonthsPattern: String = #"\b(?:every|alle)\s+(?:"# + numberPattern + #")\s+(?:months?|monate?)\b"#

    private enum Kind {
        case fixed(Recurrence)
        /// "every Monday", "jeden Montag": weekly from the next such day.
        case weekday
        /// "every 2 weeks", "alle drei Wochen".
        case weeks
        /// "every 3 days", "alle 3 Tage".
        case days
        /// "every 3 months", "alle 6 Monate".
        case months
        /// "monatlich am 15.", "monthly on the 15th": monthly from the next such day.
        case monthlyOnDay
    }

    /// Tried in order; the first match wins.
    private static let patterns: [(String, Kind)] = [
        (#"\b(?:every\s+month|monthly|monatlich|jeden\s+monat)\s+(?:am|on(?:\s+the)?)\s+\d{1,2}(?:\.|st\b|nd\b|rd\b|th\b)?"#, .monthlyOnDay),
        (everyWeekdayPattern, .weekday),
        (#"\b(?:every\s+(?:morning|evening)|jeden\s+(?:morgen|abend))\b"#, .fixed(.daily)),
        (#"\b(?:every\s+other\s+week|every\s+second\s+week|bi-?weekly|fortnightly|zweiwöchentlich|jede\s+zweite\s+woche)\b"#, .fixed(.everyDays(14))),
        (everyWeeksPattern, .weeks),
        (everyDaysPattern, .days),
        (everyMonthsPattern, .months),
        (#"\b(?:quarterly|every\s+quarter|vierteljährlich|quartalsweise|jedes\s+quartal)\b"#, .fixed(.everyMonths(3))),
        (#"\b(?:half-?yearly|semi-?annually|every\s+six\s+months|halbjährlich|jedes\s+halbe\s+jahr)\b"#, .fixed(.everyMonths(6))),
        (#"\b(?:every\s+weekday|weekdays|werktags|jeden\s+werktag)\b"#, .fixed(.weekdays)),
        (#"\b(?:every\s+day|daily|täglich|jeden\s+tag)\b"#, .fixed(.daily)),
        (#"\b(?:every\s+week|weekly|wöchentlich|jede\s+woche)\b"#, .fixed(.weekly)),
        (#"\b(?:every\s+month|monthly|monatlich|jeden\s+monat)\b"#, .fixed(.monthly)),
        (#"\b(?:every\s+year|yearly|annually|jährlich|jedes\s+jahr)\b"#, .fixed(.yearly)),
    ]

    /// Finds "every day", "weekly", "täglich", "every 3 days" ... in text, with its range.
    public static func find(in text: String) -> (recurrence: Recurrence, range: Range<String.Index>)? {
        guard let found = find(in: text, today: Date()) else { return nil }
        return (recurrence: found.recurrence, range: found.range)
    }

    /// Also "every Monday" / "jeden Montag" (weekly, `firstDue` = the next Monday from `today`,
    /// today included), "every other week" / "alle zwei Wochen" (every 14 days) and "every 3
    /// weeks". `firstDue` is nil when the repeat doesn't name a day.
    public static func find(in text: String, today: Date, calendar: Calendar = .current)
        -> (recurrence: Recurrence, range: Range<String.Index>, firstDue: Date?)? {
        for (pattern, kind) in patterns {
            guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
            let words = text[range].lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
            switch kind {
            case .fixed(let recurrence):
                return (recurrence: recurrence, range: range, firstDue: nil)
            case .weekday:
                guard let name = words.last, let weekday = RelativeDate.weekdayNames[name] else { continue }
                let first = RelativeDate.nextWeekday(weekday, from: calendar.startOfDay(for: today), calendar: calendar)
                return (recurrence: .weekly, range: range, firstDue: first)
            case .weeks:
                guard let amount = number(in: words) else { continue }
                return (recurrence: amount == 1 ? Recurrence.weekly : Recurrence.everyDays(amount * 7), range: range, firstDue: nil)
            case .days:
                guard let amount = number(in: words) else { continue }
                return (recurrence: amount == 1 ? Recurrence.daily : Recurrence.everyDays(amount), range: range, firstDue: nil)
            case .monthlyOnDay:
                let digits = text[range].reversed().drop { !$0.isNumber }.prefix { $0.isNumber }
                guard let day = Int(String(digits.reversed())), (1...31).contains(day) else { continue }
                return (recurrence: .monthly, range: range, firstDue: nextDay(day, from: today, calendar: calendar))
            case .months:
                guard let amount = number(in: words) else { continue }
                let recurrence: Recurrence = amount == 1 ? .monthly : (amount == 12 ? .yearly : .everyMonths(amount))
                return (recurrence: recurrence, range: range, firstDue: nil)
            }
        }
        return nil
    }

    /// The next `day` of a month from `today` (today included; the month's last day when it's
    /// shorter).
    static func nextDay(_ day: Int, from today: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: today)
        for offset in 0...12 {
            guard let month = calendar.date(byAdding: .month, value: offset, to: start),
                  let days = calendar.range(of: .day, in: .month, for: month) else { continue }
            var parts = calendar.dateComponents([.year, .month], from: month)
            parts.day = min(day, days.count)
            if let date = calendar.date(from: parts), date >= start { return date }
        }
        return start
    }

    /// The number in "every 3 weeks" / "alle drei Wochen".
    private static func number(in words: [String]) -> Int? {
        guard words.count >= 3, let value = Int(words[1]) ?? RelativeDate.numberWords[words[1]], value > 0, value <= 999 else { return nil }
        return value
    }
}
