import Foundation

/// "Stand": where a task was left. When work on a task stops before it's done (switching to
/// something else, an interruption), you note what was worked on and what's still open, and
/// optionally the Power Hours that part took: that part is then split off as a finished task
/// of its own (it counts in the day review and in Thalia), and the task stays open with what's
/// left. Kept with the task (its synced extras), newest last; the STAND button shows the latest.
public struct StandEntry: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var at: Date
    /// What was worked on, or done.
    public var worked: String
    /// What's still open.
    public var open: String
    /// Power Hours booked as done with this stand (the finished part), 0 when none.
    public var powerHoursDone: Double
    /// The Power Hours estimated as still open after it, nil when not given.
    public var powerHoursOpen: Double?
    /// The task's focus time when the stand was noted (seconds), so the next stand knows what
    /// was focused since. nil on stands from before it was kept.
    public var focusSeconds: Double?

    public init(id: String = UUID().uuidString, at: Date, worked: String, open: String,
                powerHoursDone: Double = 0, powerHoursOpen: Double? = nil) {
        self.id = id
        self.at = at
        self.worked = worked
        self.open = open
        self.powerHoursDone = powerHoursDone
        self.powerHoursOpen = powerHoursOpen
    }

    /// Nothing written and nothing booked.
    public var isEmpty: Bool {
        worked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && open.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && powerHoursDone <= 0
    }
}

public enum TaskStand {
    /// Key in a task's synced extras (a JSON array of `StandEntry`).
    public static let key = "stand"
    /// Key on a finished part: the task it was split from.
    public static let partOfKey = "partOf"
    /// At most this many entries are kept per task (the oldest go first).
    public static let limit = 60

    public static func decode(_ raw: String?) -> [StandEntry] {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return ((try? decoder.decode([StandEntry].self, from: data)) ?? []).sorted { $0.at < $1.at }
    }

    /// nil for no entries (the key is removed).
    public static func encode(_ entries: [StandEntry]) -> String? {
        let kept = Array(entries.sorted { $0.at < $1.at }.suffix(limit))
        guard !kept.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(kept) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Everything recorded for a task, added up.
    public struct Summary: Equatable, Sendable {
        public var count: Int
        public var powerHoursDone: Double
        public var latest: StandEntry?
        public var firstAt: Date?
    }

    public static func summary(_ entries: [StandEntry]) -> Summary {
        let sorted = entries.sorted { $0.at < $1.at }
        return Summary(count: sorted.count, powerHoursDone: sorted.reduce(0) { $0 + $1.powerHoursDone },
                       latest: sorted.last, firstAt: sorted.first?.at)
    }

    /// The finished part's title: "Umzug planen – Kartons gepackt", or "Umzug planen (part)"
    /// when nothing was written.
    public static func partTitle(task: String, worked: String) -> String {
        let title = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let done = worked.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        if done.isEmpty { return title.isEmpty ? "Part" : title + " (part)" }
        return title.isEmpty ? done : title + " – " + done
    }

    /// The Power Hours left after booking `done` of `estimate` (never below 0).
    public static func remaining(estimate: Double, done: Double) -> Double {
        max(0, ((estimate - done) * 100).rounded() / 100)
    }

    /// Focus time booked on the task since its last stand, in Power Hours rounded to 0,05: what
    /// a new stand's "done" starts with. 0 when the last stand didn't keep the focus time (it
    /// can't be told what came after it).
    public static func focusSinceLastStand(focusSeconds: Double, entries: [StandEntry]) -> Double {
        let before: Double
        if let last = entries.max(by: { $0.at < $1.at }) {
            guard let seconds = last.focusSeconds else { return 0 }
            before = seconds
        } else {
            before = 0
        }
        let hours = max(0, focusSeconds - before) / (PowerHours.minutesPerPH * 60)
        return (hours * 20).rounded() / 20
    }

    /// The entries recorded during the day from `start` to `end`.
    public static func recorded(_ entries: [StandEntry], from start: Date, to end: Date) -> [StandEntry] {
        entries.filter { $0.at >= start && $0.at < end }.sorted { $0.at < $1.at }
    }
}
