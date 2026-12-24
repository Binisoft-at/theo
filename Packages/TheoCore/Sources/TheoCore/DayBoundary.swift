import Foundation

/// Theo thinks in "logical days" like a daily note: a day starts at a configurable hour
/// (default 4:00) so late-night work still belongs to the day it started.
public struct DayBoundary: Sendable {
    public var startHour: Int
    public var calendar: Calendar

    public init(startHour: Int = 4, calendar: Calendar = .current) {
        self.startHour = min(max(startHour, 0), 12)
        self.calendar = calendar
    }

    /// Start of the logical day containing `date`: `startHour` o'clock on the clock, also on the
    /// days the clocks change (counting hours from midnight would land on 3 or 5 then).
    public func start(of date: Date) -> Date {
        let midnight = calendar.startOfDay(for: date)
        let today = at(startHour, on: midnight)
        if date >= today { return today }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: midnight) ?? midnight.addingTimeInterval(-86_400)
        return at(startHour, on: calendar.startOfDay(for: yesterday))
    }

    private func at(_ hour: Int, on midnight: Date) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: midnight)
            ?? calendar.date(byAdding: .hour, value: hour, to: midnight) ?? midnight
    }

    /// When the next logical day starts. Almost always a calendar day later at the same hour;
    /// on a day whose start hour the clocks skipped (2:00 on the spring-forward day, so it
    /// started at 3:00) the next day still starts at 2:00, not at 3:00.
    public func end(ofDayStarting start: Date) -> Date {
        let next = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        // Cheap check first: this runs for every finished line a page looks at. A moment that
        // isn't a day's start (a midnight key) keeps "a calendar day later", as before.
        guard calendar.component(.hour, from: next) != startHour, self.start(of: start) == start else { return next }
        return self.start(of: next)
    }

    public func dayStart(byAdding days: Int, to start: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: start) ?? start.addingTimeInterval(TimeInterval(days) * 86_400)
    }

    /// Whole logical days between two dates (0 = same day).
    public func days(from: Date, to: Date) -> Int {
        let a = calendar.startOfDay(for: start(of: from))
        let b = calendar.startOfDay(for: start(of: to))
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }
}

public enum DateText {
    public static func pageTitle(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    public static func shortDay(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Calendar-day difference between a due date and the logical "today".
    public static func dayDelta(_ date: Date, today: Date, calendar: Calendar = .current) -> Int {
        let a = calendar.startOfDay(for: today)
        let b = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: a, to: b).day ?? 0
    }

    public static func due(_ date: Date, hasTime: Bool, today: Date) -> String {
        let delta = dayDelta(date, today: today)
        var label: String
        switch delta {
        case 0: label = "Today"
        case 1: label = "Tomorrow"
        case -1: label = "Yesterday"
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

    /// The name of the day the Today tab shows: "Today", "Yesterday", "Tomorrow", else the
    /// weekday with its date ("Tue, 15 Dec").
    public static func pageName(_ date: Date, today: Date) -> String {
        switch dayDelta(date, today: today) {
        case 0: return "Today"
        case -1: return "Yesterday"
        case 1: return "Tomorrow"
        default: return shortDay(date)
        }
    }

    public static func relativeSection(_ date: Date, today: Date) -> String {
        switch dayDelta(date, today: today) {
        case 0: return "Today"
        case -1: return "Yesterday"
        default: return pageTitle(date)
        }
    }
}

/// Quick picks used by menus and the date sheet.
public enum QuickDate: String, CaseIterable, Identifiable, Sendable {
    case today, tomorrow, weekend, nextWeek

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .today: "Today"
        case .tomorrow: "Tomorrow"
        case .weekend: "This Weekend"
        case .nextWeek: "Next Week"
        }
    }

    public var symbol: String {
        switch self {
        case .today: "sun.max"
        case .tomorrow: "sunrise"
        case .weekend: "sofa"
        case .nextWeek: "calendar.badge.clock"
        }
    }

    public func date(from today: Date, calendar cal: Calendar = .current) -> Date {
        let base = cal.startOfDay(for: today)
        switch self {
        case .today:
            return base
        case .tomorrow:
            return cal.date(byAdding: .day, value: 1, to: base) ?? base
        case .weekend:
            // Next Saturday (or today if it already is Saturday or Sunday).
            let weekday = cal.component(.weekday, from: base) // 1 = Sunday ... 7 = Saturday
            if weekday == 1 { return base } // Sunday: still this weekend
            let offset = (7 - weekday + 7) % 7
            return cal.date(byAdding: .day, value: offset, to: base) ?? base
        case .nextWeek:
            // Next Monday.
            let weekday = cal.component(.weekday, from: base)
            var offset = (2 - weekday + 7) % 7
            if offset == 0 { offset = 7 }
            return cal.date(byAdding: .day, value: offset, to: base) ?? base
        }
    }
}
