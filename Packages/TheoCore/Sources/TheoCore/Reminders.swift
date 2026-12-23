import Foundation

/// When to be notified about a task with a time: offsets in minutes before the time. Negative
/// offsets are follow-up nudges after the time.
public enum Reminders {
    /// Quick picks: at the time, 5/15/30 minutes, 1/2 hours and 1/2 days before.
    public static let presets: [Int] = [0, 5, 15, 30, 60, 120, 1440, 2880]

    /// Stored form: "" is the default (a notification at the time), "off" is none, otherwise
    /// comma-separated minutes.
    public static func offsets(from raw: String) -> [Int] {
        switch raw {
        case "": return [0]
        case "off": return []
        default:
            let values = raw.split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            return Array(Set(values)).sorted(by: >)
        }
    }

    public static func raw(for offsets: [Int]) -> String {
        let unique = Array(Set(offsets)).sorted(by: >)
        if unique.isEmpty { return "off" }
        if unique == [0] { return "" }
        return unique.map(String.init).joined(separator: ",")
    }

    /// Follow-up nudges after the time: `count` notifications, `every` minutes apart.
    public static func nudges(count: Int, every minutes: Int) -> [Int] {
        guard count > 0, minutes > 0 else { return [] }
        return (1...count).map { -$0 * minutes }
    }

    /// "At time", "15 min before", "1 h 30 min before", "1 day before", "2 weeks before",
    /// "10 min after".
    public static func describe(_ minutes: Int) -> String {
        if minutes == 0 { return "At time" }
        let amount = abs(minutes)
        let text: String
        if amount % 10080 == 0 {
            let weeks = amount / 10080
            text = weeks == 1 ? "1 week" : "\(weeks) weeks"
        } else if amount % 1440 == 0 {
            let days = amount / 1440
            text = days == 1 ? "1 day" : "\(days) days"
        } else if amount >= 60 {
            text = amount % 60 == 0 ? "\(amount / 60) h" : "\(amount / 60) h \(amount % 60) min"
        } else {
            text = "\(amount) min"
        }
        return text + (minutes > 0 ? " before" : " after")
    }

    /// The units a reminder can be set in by hand (a task's details): any amount of minutes,
    /// hours, days or weeks before the time.
    public enum Unit: Int, CaseIterable, Identifiable, Sendable {
        case minutes = 1
        case hours = 60
        case days = 1440
        case weeks = 10080

        public var id: Int { rawValue }

        /// Minutes in one of it.
        public var minutes: Int { rawValue }

        /// "Minutes", "Hours", "Days", "Weeks" (the unit picker).
        public var title: String {
            switch self {
            case .minutes: "Minutes"
            case .hours: "Hours"
            case .days: "Days"
            case .weeks: "Weeks"
            }
        }

        /// How many of it can be picked: up to 12 weeks ahead (a deadline that far off still
        /// gets its reminder; 90 days and 2000 hours are as far).
        public var range: ClosedRange<Int> {
            switch self {
            case .minutes: 1...600
            case .hours: 1...2000
            case .days: 1...90
            case .weeks: 1...12
            }
        }
    }

    /// An offset in minutes as the largest unit that fits it whole: 120 → (2, .hours),
    /// 10080 → (1, .weeks), 90 → (90, .minutes). Picks the controls for a custom reminder.
    public static func amountAndUnit(_ minutes: Int) -> (amount: Int, unit: Unit) {
        let amount = abs(minutes)
        guard amount > 0 else { return (0, .minutes) }
        for unit in Unit.allCases.reversed() where amount % unit.minutes == 0 {
            return (amount / unit.minutes, unit)
        }
        return (amount, .minutes)
    }

    /// `amount` of `unit` as an offset in minutes, kept within the unit's range.
    public static func offset(_ amount: Int, _ unit: Unit) -> Int {
        min(max(amount, unit.range.lowerBound), unit.range.upperBound) * unit.minutes
    }

    /// Several offsets for one chip, earliest first: "1 day before, 1 h before"; "At time" for [0].
    public static func describe(offsets: [Int]) -> String {
        Array(Set(offsets)).sorted(by: >).map { describe($0) }.joined(separator: ", ")
    }

    /// The moments to notify that are still ahead, in order. Whole days count on the clock
    /// ("1 day before" 9:00 is 9:00 the day before, also across a clock change).
    public static func fireDates(due: Date, offsets: [Int], after now: Date, calendar: Calendar = .current) -> [Date] {
        offsets.map { fireDate(due: due, offset: $0, calendar: calendar) }.filter { $0 > now }.sorted()
    }

    /// When a reminder `minutes` before `due` fires: whole days count on the calendar ("1 day
    /// before" keeps the time across a clock change), the rest in minutes.
    public static func fireDate(due: Date, offset minutes: Int, calendar: Calendar) -> Date {
        let days = minutes / 1440
        let rest = minutes - days * 1440
        let day = days == 0 ? due : (calendar.date(byAdding: .day, value: -days, to: due) ?? due.addingTimeInterval(-Double(days) * 86_400))
        return day.addingTimeInterval(-Double(rest) * 60)
    }
}

// MARK: - Banner text

extension Reminders {
    /// A reminder banner's line under the task: "Now · 16:00", "1 day left · Tomorrow 16:00",
    /// "Still open · was due Yesterday 16:00". `offset` as in `describe(_:)`.
    public static func bodyText(offset: Int, due: Date, firing: Date) -> String {
        let time = dueText(due, firing: firing)
        switch offset {
        case 0: return "Now · \(time)"
        case 1...: return "\(describe(offset).replacingOccurrences(of: " before", with: "")) left · \(time)"
        default: return "Still open · was due \(time)"
        }
    }

    /// A snooze's line: "Snoozed · due 16:00", or "Snoozed · was due 16:00" once that time
    /// has passed when it rings.
    public static func snoozeText(due: Date, firing: Date) -> String {
        let time = dueText(due, firing: firing)
        return due < firing ? "Snoozed · was due \(time)" : "Snoozed · due \(time)"
    }

    /// The deadline as a banner names it: the time alone when the banner comes on that day,
    /// otherwise with the day as the lists say it ("Tomorrow 16:00", "Friday 16:00",
    /// "6 Jan 16:00"). Times and dates follow the device's region.
    public static func dueText(_ due: Date, firing: Date) -> String {
        if Calendar.current.isDate(due, inSameDayAs: firing) {
            return due.formatted(date: .omitted, time: .shortened)
        }
        return DateText.due(due, hasTime: true, today: firing)
    }
}

// MARK: - Notification hygiene

extension Reminders {
    /// Every Theo reminder request starts with this, followed by its task's UUID:
    /// "theo.task.<uuid>.<offset>" for the reminders, "theo.task.<uuid>.snooze" for a snooze.
    public static let idPrefix = "theo.task."
    /// Snoozes made by earlier versions: "theo.snooze.<uuid>".
    public static let legacySnoozePrefix = "theo.snooze."
    static let snoozeSuffix = ".snooze"

    /// The request for one reminder of a task.
    public static func identifier(task: UUID, offset: Int) -> String {
        idPrefix + task.uuidString + "." + String(offset)
    }

    /// One snooze per task, so a second snooze replaces the first.
    public static func snoozeIdentifier(task: UUID) -> String {
        idPrefix + task.uuidString + snoozeSuffix
    }

    public static func isSnooze(_ identifier: String) -> Bool {
        identifier.hasPrefix(legacySnoozePrefix)
            || (identifier.hasPrefix(idPrefix) && identifier.hasSuffix(snoozeSuffix))
    }

    /// The task a Theo reminder belongs to; nil for anything else (the focus timer, say).
    public static func taskID(in identifier: String) -> UUID? {
        let rest: Substring
        if identifier.hasPrefix(idPrefix) {
            rest = identifier.dropFirst(idPrefix.count)
        } else if identifier.hasPrefix(legacySnoozePrefix) {
            rest = identifier.dropFirst(legacySnoozePrefix.count)
        } else {
            return nil
        }
        // A UUID string is 36 characters; what follows is the offset or ".snooze".
        return UUID(uuidString: String(rest.prefix(36)))
    }

    /// Notifications to take away: those of tasks that no longer want reminders (done,
    /// deleted, without a time, reminders off, in a switched-off group). Anything that
    /// belongs to no task stays.
    public static func staleIdentifiers(_ items: [(id: String, taskID: UUID?)], keep: Set<UUID>) -> [String] {
        items.compactMap { item -> String? in
            guard let task = item.taskID, !keep.contains(task) else { return nil }
            return item.id
        }
    }

    /// Pending requests to remove before the reminders are rebuilt: every regular Theo
    /// reminder (they are added again from the tasks), plus the snoozes, old-style ones
    /// included, of tasks that no longer want reminders. A snooze of a task that still
    /// does stays until it fires.
    public static func pendingToRemove(_ identifiers: [String], keep: Set<UUID>) -> [String] {
        var regular: [String] = []
        var snoozes: [(id: String, taskID: UUID?)] = []
        for id in identifiers {
            if isSnooze(id) {
                snoozes.append((id: id, taskID: Reminders.taskID(in: id)))
            } else if id.hasPrefix(idPrefix) {
                regular.append(id)
            }
        }
        return regular + staleIdentifiers(snoozes, keep: keep)
    }

    /// Snoozes made for a deadline their task no longer has (moved here or on another device):
    /// they would ring with the old time, or for a task now due another day. `due` is the
    /// deadline a snooze was made for (seconds since 1970), `currentDue` each timed task's
    /// deadline now. Older snoozes that don't record one stay, and so do those of tasks not in
    /// `currentDue` (`pendingToRemove` decides about those).
    public static func outdatedSnoozes(_ snoozes: [(id: String, taskID: UUID?, due: Double?)], currentDue: [UUID: Double]) -> [String] {
        snoozes.compactMap { item -> String? in
            guard let task = item.taskID, let snoozed = item.due, let now = currentDue[task], abs(now - snoozed) > 1 else { return nil }
            return item.id
        }
    }

    /// "Tomorrow" or "Next Week" from a banner moves the deadline to that day only when it is
    /// earlier, so a reminder sent days ahead never pulls a deadline closer.
    public static func pushesDeadline(_ due: Date?, by days: Int, today: Date, calendar: Calendar = .current) -> Bool {
        guard let due else { return false }
        return DateText.dayDelta(due, today: today, calendar: calendar) < days
    }

    /// An ongoing task never finishes: once it was checked off from its earliest reminder for
    /// the current deadline on, the remaining reminders for that deadline are moot.
    public static func isSettled(lastDone: Date?, due: Date, offsets: [Int]) -> Bool {
        guard let lastDone, let earliest = offsets.max() else { return false }
        return lastDone >= due.addingTimeInterval(-Double(earliest) * 60)
    }
}
