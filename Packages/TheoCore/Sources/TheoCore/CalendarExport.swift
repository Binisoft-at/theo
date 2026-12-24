import Foundation

/// Tasks with a deadline and a time as appointments in a calendar the user picks (Settings →
/// Calendar → Add Tasks with a Time). One device writes them; the calendar's own sync (Google,
/// iCloud, Exchange) brings them to the other devices and to the web. This part is
/// platform-free: what a task's appointment says, and what has to change in the calendar.
///
/// Theo leads: an appointment changes when its task does. An appointment moved or edited in
/// the calendar stays as it is until the task changes again, and one deleted there isn't
/// added back while the task keeps its time.
public enum CalendarExport {
    /// What a task's appointment says.
    public struct Entry: Equatable, Sendable {
        public let taskID: UUID
        public let title: String
        public let start: Date
        public let end: Date
        public let notes: String

        public init(taskID: UUID, title: String, start: Date, end: Date, notes: String) {
            self.taskID = taskID
            self.title = title
            self.start = start
            self.end = end
            self.notes = notes
        }

        /// Everything written, in one string: an appointment is rewritten only when this changes.
        public var fingerprint: String {
            [title, String(Int(start.timeIntervalSince1970)), String(Int(end.timeIntervalSince1970)), notes]
                .joined(separator: "\u{1F}")
        }
    }

    /// A task, as the export needs it.
    public struct Source: Sendable {
        public var taskID: UUID
        public var title: String
        public var description: String
        public var due: Date?
        public var dueHasTime: Bool
        /// Power Hours; 0 = none.
        public var estimate: Double
        public var isDone: Bool
        public var isDeleted: Bool

        public init(taskID: UUID, title: String, description: String = "", due: Date?, dueHasTime: Bool,
                    estimate: Double = 0, isDone: Bool = false, isDeleted: Bool = false) {
            self.taskID = taskID
            self.title = title
            self.description = description
            self.due = due
            self.dueHasTime = dueHasTime
            self.estimate = estimate
            self.isDone = isDone
            self.isDeleted = isDeleted
        }
    }

    /// One of Theo's appointments as found in the calendar (its notes carry the task's link).
    public struct Found: Equatable, Sendable {
        public let eventID: String
        public let taskID: UUID
        public let title: String
        public let start: Date
        public let end: Date

        public init(eventID: String, taskID: UUID, title: String, start: Date, end: Date) {
            self.eventID = eventID
            self.taskID = taskID
            self.title = title
            self.start = start
            self.end = end
        }
    }

    /// What the writing device remembers per task: its appointment, the start it was given (a
    /// deleted appointment and a moved task look alike otherwise) and what was written.
    public struct Link: Equatable, Codable, Sendable {
        public var eventID: String
        public var start: Date
        public var written: String

        public init(eventID: String, start: Date, written: String) {
            self.eventID = eventID
            self.start = start
            self.written = written
        }
    }

    public enum Change: Equatable, Sendable {
        case add(Entry)
        case update(eventID: String, Entry)
        case remove(eventID: String)
    }

    /// Without Power Hours an appointment lasts half an hour; with them, an hour per Power Hour
    /// (its 50 minutes of focus and the break), at least 15 minutes and at most 8 hours.
    public static func duration(estimate: Double) -> TimeInterval {
        guard estimate > 0 else { return 30 * 60 }
        let minutes = (estimate * 60 / 5).rounded() * 5
        return min(max(minutes, 15), 8 * 60) * 60
    }

    /// `theo://task/<id>`: opens the task in Theo, and tells Theo's appointments apart.
    public static func link(for taskID: UUID) -> String {
        "theo://task/" + taskID.uuidString
    }

    /// The task whose link is in an appointment's notes or URL.
    public static func taskID(in text: String?) -> UUID? {
        guard let text, let range = text.range(of: "theo://task/", options: .caseInsensitive) else { return nil }
        let rest = text[range.upperBound...].prefix(36)
        return UUID(uuidString: String(rest))
    }

    /// The task's description, then the link back to Theo.
    public static func notes(_ description: String, taskID: UUID) -> String {
        let text = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = "Theo: " + link(for: taskID)
        return text.isEmpty ? link : text + "\n\n" + link
    }

    /// The appointment a task should have: one with a deadline and a time, not deleted.
    /// Finished ones say so with a ✓.
    public static func entry(for source: Source) -> Entry? {
        guard !source.isDeleted, source.dueHasTime, let due = source.due else { return nil }
        var title = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = "Task" }
        if source.isDone { title = "✓ " + title }
        return Entry(taskID: source.taskID, title: title, start: due,
                     end: due.addingTimeInterval(duration(estimate: source.estimate)),
                     notes: notes(source.description, taskID: source.taskID))
    }

    /// Which calendar the writing device adds to.
    public enum CalendarChoice: Equatable, Sendable {
        /// The picked one: it's there and takes appointments.
        case use(String)
        /// None picked yet: the device's default calendar becomes the pick.
        case pickDefault
        /// The picked one is gone (deleted, its account removed) or no longer takes
        /// appointments: nothing is written, and Settings says so, rather than another calendar
        /// quietly taking its place.
        case missing
    }

    /// `picked`: the calendar ID Settings holds; `usable`: the IDs of the calendars on this
    /// device that take appointments.
    public static func choice(picked: String?, usable: Set<String>) -> CalendarChoice {
        guard let picked, !picked.isEmpty else { return .pickDefault }
        return usable.contains(picked) ? .use(picked) : .missing
    }

    /// The writing device hasn't brought the calendar in line for this long: other devices say
    /// so instead of "adds them now".
    public static let writerQuietAfter: TimeInterval = 3 * 24 * 3600

    /// Settings' line on a device that doesn't add the appointments while `name` ("iPhone")
    /// does. `lastSeen`: when that device last brought the calendar in line (nil: unknown, it
    /// may run an older Theo). `sameKind`: this device is one too, so the writer may be this very
    /// one before Theo was reinstalled (its ID went with the old install).
    public static func otherWriterNote(name: String, lastSeen: Date?, now: Date, sameKind: Bool = false) -> String {
        let who = "Theo on another \(name), or on this one before it was reinstalled,"
        guard let lastSeen else {
            if sameKind {
                return "\(who) adds them, as far as Theo knows. If no other \(name) runs Theo, turn this on here."
            }
            return "Your \(name) adds them, as far as Theo knows. If it no longer runs Theo, or Theo was reinstalled there, turn this on here."
        }
        if now.timeIntervalSince(lastSeen) > writerQuietAfter {
            if sameKind {
                return "\(who) was adding them but hasn't for a while. Turn this on to add them from this \(name)."
            }
            return "Your \(name) was adding them but hasn't for a while (a new \(name), or Theo reinstalled there?). Turn this on to add them from this device."
        }
        if sameKind {
            return "\(who) adds them now. Turning this on adds them from this \(name) instead."
        }
        return "Your \(name) adds them now. Turning this on adds them from this device instead."
    }

    /// Tasks due longer ago than this get no new appointment (nothing is filled in backwards).
    public static let addsFrom: TimeInterval = -24 * 3600
    /// A finished task's appointment is left alone (and forgotten) once it's this old.
    public static let keepsFinishedFor: TimeInterval = 30 * 24 * 3600

    /// What has to change in the calendar, and the links afterwards (an added appointment's
    /// link is set by whoever adds it, once it has an ID).
    /// - `sources`: every task this device knows, deleted ones included.
    /// - `links`: what this device wrote before.
    /// - `found`: Theo's appointments in the calendar (by the link in their notes), the linked
    ///   ones included wherever they are.
    public static func plan(_ sources: [Source], links: [UUID: Link], found: [Found], now: Date)
        -> (changes: [Change], links: [UUID: Link]) {
        let foundByEvent = Dictionary(found.map { ($0.eventID, $0) }, uniquingKeysWith: { first, _ in first })
        let foundByTask = Dictionary(grouping: found, by: \.taskID)
        let sourceByTask = Dictionary(sources.map { ($0.taskID, $0) }, uniquingKeysWith: { first, _ in first })
        var changes: [Change] = []
        var kept: [UUID: Link] = [:]
        /// Appointments that belong to a task that keeps one.
        var claimed: Set<String> = []

        for id in sourceByTask.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let source = sourceByTask[id], let entry = entry(for: source) else { continue }
            let link = links[id]
            let current = link.flatMap { foundByEvent[$0.eventID] }
                ?? foundByTask[id]?.sorted(by: { $0.eventID < $1.eventID }).first
            if source.isDone, entry.start < now.addingTimeInterval(-keepsFinishedFor) {
                // Long finished: the appointment stays as it is, and Theo lets go of it.
                if let current { claimed.insert(current.eventID) }
                continue
            }
            if let current {
                claimed.insert(current.eventID)
                let written: String
                if let link, link.eventID == current.eventID {
                    written = link.written
                } else {
                    // Found by its link (another device wrote it): unchanged if it reads the same.
                    let same = current.title == entry.title && current.start == entry.start && current.end == entry.end
                    written = same ? entry.fingerprint : ""
                }
                if written != entry.fingerprint {
                    changes.append(.update(eventID: current.eventID, entry))
                }
                kept[id] = Link(eventID: current.eventID, start: entry.start, written: entry.fingerprint)
            } else if let link, link.start == entry.start {
                // Deleted in the calendar while the task kept its time: it stays away.
                kept[id] = link
            } else if !source.isDone, entry.start >= now.addingTimeInterval(addsFrom) {
                changes.append(.add(entry))
            }
        }
        // The rest of what Theo wrote goes: the task was deleted or lost its time, and second
        // copies of one task's appointment. A task this device doesn't know (yet) keeps its
        // appointment: it may still be on its way from iCloud.
        var removed: Set<String> = []
        for item in found.sorted(by: { $0.eventID < $1.eventID })
            where !claimed.contains(item.eventID) && !removed.contains(item.eventID) && sourceByTask[item.taskID] != nil {
            removed.insert(item.eventID)
            changes.append(.remove(eventID: item.eventID))
        }
        return (changes, kept)
    }
}
