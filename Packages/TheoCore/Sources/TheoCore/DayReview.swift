import Foundation

/// Numbers for looking back at a day: how much got done, compared with the days before.
public enum DayReview {
    /// One day's result.
    public struct Day: Equatable, Sendable {
        public var start: Date
        public var powerHours: Double
        public var done: Int
        /// The part of `powerHours` done during tutoring (WITL); the rest are focus hours.
        public var witl: Double

        public init(start: Date, powerHours: Double, done: Int, witl: Double = 0) {
            self.start = start
            self.powerHours = powerHours
            self.done = done
            self.witl = witl
        }
    }

    /// Average Power Hours per day. Every day counts, a day without anything done as 0.
    public static func average(_ days: [Day]) -> Double {
        guard !days.isEmpty else { return 0 }
        return days.reduce(0) { $0 + $1.powerHours } / Double(days.count)
    }

    /// Days with work needed before there is a usual day: the same on Today, Plan, the Day
    /// Review and the This Week widget.
    public static let usualMinimumDays = 2

    /// What a usual working day gets done: the average Power Hours of the days that had anything
    /// finished, so days off and the days before Theo was used don't pull it down. 0 while fewer
    /// than `minimumDays` such days are known: one day says little.
    public static func activeAverage(_ days: [Day], minimumDays: Int = DayReview.usualMinimumDays) -> Double {
        let active = days.filter { $0.done > 0 }
        guard !active.isEmpty, active.count >= minimumDays else { return 0 }
        return active.reduce(0) { $0 + $1.powerHours } / Double(active.count)
    }

    /// Whether a day's plan (open and done Power Hours) is clearly more than a usual day gets
    /// done: more than `factor` times the average. Never without an average to compare with.
    public static func isOverplanned(planned: Double, average: Double, factor: Double = 1.3) -> Bool {
        guard average > 0.0001 else { return false }
        return planned > average * factor + 1e-9
    }

    /// The day against the average (1 = an average day); nil without anything to compare with.
    public static func ratio(_ value: Double, average: Double) -> Double? {
        average > 0.0001 ? value / average : nil
    }

    /// 1 for the best of these days, 2 for the second best …
    public static func rank(of value: Double, among days: [Day]) -> Int {
        days.filter { $0.powerHours > value + 1e-9 }.count + 1
    }

    /// Share of the day's tasks that got done, 0...1 (0 when there were none).
    public static func share(done: Int, open: Int) -> Double {
        let total = done + open
        return total > 0 ? Double(done) / Double(total) : 0
    }

    /// "+0,5 PH", "−1 PH", "±0 PH".
    public static func signed(_ delta: Double, locale: Locale = .current) -> String {
        if abs(delta) < 0.005 { return "±" + PowerHours.format(0, locale: locale) }
        return (delta > 0 ? "+" : "−") + PowerHours.format(abs(delta), locale: locale)
    }
}

/// How far a day's plan got, counted the same way wherever its ring is drawn (Today, the Day
/// Review, the widgets, the watch): what is still open, what got done on the plan, and what got
/// done without being planned (shown apart, as "done beyond the plan").
public struct PlanProgress: Equatable, Sendable {
    public var open = 0
    public var plannedDone = 0
    public var extraDone = 0

    public init() {}

    public mutating func add(isDone: Bool, wasPlanned: Bool) {
        if !isDone {
            open += 1
        } else if wasPlanned {
            plannedDone += 1
        } else {
            extraDone += 1
        }
    }

    /// The ring and "of the plan": done on the plan out of the plan.
    public var share: Double { DayReview.share(done: plannedDone, open: open) }
}

/// Spreadsheet text. Fields are quoted when they need it (RFC 4180).
public enum CSV {
    /// Where the decimal mark is a comma (German, Austrian …), spreadsheets expect `;` between
    /// fields and a comma in numbers.
    public struct Format: Equatable, Sendable {
        public var separator: Character
        public var decimalComma: Bool

        public init(separator: Character, decimalComma: Bool) {
            self.separator = separator
            self.decimalComma = decimalComma
        }

        public static let standard = Format(separator: ",", decimalComma: false)
        public static let semicolon = Format(separator: ";", decimalComma: true)

        public static func `for`(_ locale: Locale) -> Format {
            locale.decimalSeparator == "," ? .semicolon : .standard
        }
    }

    public static func field(_ value: String, format: Format = .standard) -> String {
        let needsQuotes = value.contains(format.separator) || value.contains("\"") || value.contains("\n") || value.contains("\r")
        guard needsQuotes else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func number(_ value: Double, format: Format = .standard) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return format.decimalComma ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    /// A header line and the rows, with CRLF line ends.
    public static func document(header: [String], rows: [[String]], format: Format = .standard) -> String {
        ([header] + rows)
            .map { $0.map { field($0, format: format) }.joined(separator: String(format.separator)) }
            .joined(separator: "\r\n") + "\r\n"
    }
}
