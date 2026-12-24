import Foundation
import Testing
@testable import TheoCore

@Suite("Task queries")
struct TaskQueryTests {
    private let work = UUID()
    private let sub = UUID()

    private func facts(_ title: String, done: Bool = false, path: [UUID] = [], tags: [String] = [], level: Int = 3,
                       due: Int? = nil, planned: Int? = nil, ongoing: Bool = false, estimate: Double = 0.25) -> TaskQuery.Facts {
        TaskQuery.Facts(title: title, isDone: done, groupPath: path, tags: tags, level: level, daysUntilDue: due,
                        plannedIn: planned, isOngoing: ongoing, estimate: estimate)
    }

    @Test func standardShowsOpenTasks() {
        let query = TaskQuery.standard
        #expect(query.matches(facts("a")))
        #expect(!query.matches(facts("b", done: true)))
        #expect(query.filterCount == 0)
        #expect(query.grouping == .group && query.sort == .priorityDeadline)
    }

    /// "Within 7 days" is the same span as the "due in 7 days" tiles and Upcoming: today and the
    /// six days after it.
    @Test func aWeekIsTodayAndTheSixDaysAfter() {
        var query = TaskQuery()
        query.deadline = .week
        #expect(query.matches(facts("in six days", due: 6)))
        #expect(!query.matches(facts("in seven days", due: 7)))
        #expect(query.matches(facts("overdue", due: -1)))
        query.deadline = .twoWeeks
        #expect(query.matches(facts("in 13 days", due: 13)))
        #expect(!query.matches(facts("in 14 days", due: 14)))
    }

    @Test func filtersNarrowDown() {
        var query = TaskQuery()
        query.groupIDs = [work]
        #expect(query.matches(facts("in a subgroup", path: [sub, work])))
        #expect(!query.matches(facts("quick entry")))
        query = TaskQuery()
        query.deadline = .week
        #expect(query.matches(facts("soon", due: 3)))
        #expect(query.matches(facts("late", due: -2)))
        #expect(!query.matches(facts("later", due: 10)))
        #expect(!query.matches(facts("none")))
        query = TaskQuery()
        query.minLevel = 7
        query.maxEstimate = 0.5
        query.tags = ["calls"]
        #expect(query.matches(facts("x", tags: ["calls"], level: 8, estimate: 0.25)))
        #expect(!query.matches(facts("y", tags: ["calls"], level: 6)))
        #expect(!query.matches(facts("z", tags: ["calls"], level: 9, estimate: 2)))
        #expect(query.filterCount == 3)
        query = TaskQuery()
        query.planned = .unplanned
        query.ongoingOnly = true
        #expect(query.matches(facts("o", ongoing: true)))
        #expect(!query.matches(facts("p", planned: 0, ongoing: true)))
    }

    @Test func searchLooksAtTitleAndNotes() {
        var query = TaskQuery()
        query.search = "Konto"
        #expect(query.matches(TaskQuery.Facts(title: "check the konto", isDone: false, groupPath: [], tags: [], level: 3,
                                              daysUntilDue: nil, plannedIn: nil, isOngoing: false, estimate: 0)))
        #expect(!query.matches(facts("other")))
        // A task's ID finds it, as in every other search.
        query.search = "sl-12"
        #expect(query.matches(TaskQuery.Facts(title: "Water the plants", isDone: false, groupPath: [], tags: [], level: 3,
                                              daysUntilDue: nil, plannedIn: nil, isOngoing: false, estimate: 0,
                                              idLabels: ["SL-12"])))
        #expect(!query.matches(facts("Water the plants")))
    }

    /// The sidebar's counts leave out what a query doesn't check (`QueryBuilder.matchCount`):
    /// without a search the title stays empty, and without a deadline or plan filter so do the
    /// days. The answer has to stay the same.
    @Test func checksSkipFieldsTheyDontUse() {
        var query = TaskQuery()
        query.deadline = .week
        #expect(query.matches(facts("", due: 3)))
        #expect(!query.matches(facts("", due: 10)))
        // Spaces alone aren't a search.
        query.search = "   "
        #expect(query.matches(facts("", due: 3)))
        query.search = "report"
        #expect(!query.matches(facts("", due: 3)))
        #expect(query.matches(facts("Weekly report", due: 3)))
        // No deadline or plan filter: the days don't change the answer.
        let plain = TaskQuery()
        #expect(plain.matches(facts("", due: 2, planned: 1)) == plain.matches(facts("")))
    }

    @Test func sortsByPriorityThenDeadline() {
        let query = TaskQuery.standard
        let items = [facts("low later", level: 3, due: 5), facts("high", level: 9), facts("low soon", level: 3, due: 1)]
        let sorted = items.sorted { query.precedes($0, $1) }.map(\.title)
        #expect(sorted == ["high", "low soon", "low later"])
    }

    /// Two lines with the same title (imported into different groups) keep one order on every
    /// device: the tasks' IDs decide, not the order the store hands them over in.
    @Test func equalTitlesKeepOneOrder() {
        let a = TaskQuery.Facts(title: "Call", isDone: false, groupPath: [], tags: [], level: 5, daysUntilDue: nil,
                                plannedIn: nil, isOngoing: false, estimate: 0, tieKey: "A")
        let b = TaskQuery.Facts(title: "Call", isDone: false, groupPath: [], tags: [], level: 5, daysUntilDue: nil,
                                plannedIn: nil, isOngoing: false, estimate: 0, tieKey: "B")
        for sort in [TaskQuery.Sort.priorityDeadline, .rank, .priority, .title] {
            var query = TaskQuery()
            query.sort = sort
            #expect(query.precedes(a, b))
            #expect(!query.precedes(b, a))
        }
    }

    @Test func roundTripsAndToleratesOldData() {
        var query = TaskQuery()
        query.tags = ["a"]
        query.grouping = .deadline
        query.maxEstimate = 1
        #expect(TaskQuery(raw: query.raw) == query)
        #expect(TaskQuery(raw: "{\"sort\":\"title\"}").sort == .title)
        #expect(TaskQuery(raw: "{\"sort\":\"title\"}").status == .open)
        #expect(TaskQuery(raw: "not json") == .standard)
        #expect(TaskQuery.presets.first?.query == .standard)
    }
}

@Suite("Backups")
struct BackupTests {
    @Test func roundTrips() throws {
        let group = Backup.Group(uuid: UUID(), name: "Work", symbol: "briefcase", colorName: "blue", sortOrder: 1,
                                 isCollapsed: false, isProject: false, notes: "", dueDate: nil, createdAt: Date(timeIntervalSince1970: 0),
                                 parentUUID: nil, isActive: true, traitImportance: 0.8, traitEstimate: nil, traitTagsRaw: "",
                                 traitDueDays: 3, extrasRaw: "")
        let task = Backup.Task(uuid: UUID(), title: "Call", notes: "n", isDone: false, completedAt: nil,
                               createdAt: Date(timeIntervalSince1970: 100), sortOrder: 2, indent: 1, priorityRaw: 2, dueDate: nil,
                               dueHasTime: false, deferredUntil: nil, tagsRaw: "a,b", groupUUID: group.uuid, estimate: 0.25,
                               focusSeconds: 0, urgency: 0, importance: 0.3, plannedDay: nil, recurrenceRaw: "",
                               remindersRaw: "", traitProposalGroupID: nil, extrasRaw: "{\"ongoing\":\"1\"}")
        let backup = Backup(createdAt: Date(timeIntervalSince1970: 1_000), groups: [group], tasks: [task], views: [])
        let restored = try Backup.decode(backup.encoded())
        #expect(restored.groups == [group])
        #expect(restored.tasks == [task])
        #expect(restored.version == Backup.currentVersion)
    }

    @Test func keepsTheNewestFiles() {
        let names = ["Theo Backup 2026-11-01 0900.json", "Theo Backup 2026-11-03 0900.json", "Theo Backup 2026-11-02 0900.json", "other.txt"]
        #expect(Backup.expired(names, keep: 2) == ["Theo Backup 2026-11-01 0900.json"])
    }

    /// Every backup of the last two days; then one a day for a month, one a week for half a
    /// year, one a month for two years.
    @Test func backupsAreKeptInSteps() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Vienna")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12))!
        let names = [
            "Theo Backup 2026-12-03 0900.json", "Theo Backup 2026-12-03 0800 2.json", // today: both stay
            "Theo Backup 2026-11-20 2100.json", "Theo Backup 2026-11-20 0900.json",   // same day: newest stays
            "Theo Backup 2026-09-02 0900.json", "Theo Backup 2026-09-01 0900.json",   // same week (Wed, Tue)
            "Theo Backup 2025-06-20 0900.json", "Theo Backup 2025-06-02 0900.json",   // same month
            "Theo Backup 2023-01-01 0900.json",                                       // too old
            "notes.txt",
        ]
        let expired = Set(Backup.expiredTiered(names, now: now, calendar: calendar))
        #expect(expired == ["Theo Backup 2026-11-20 0900.json", "Theo Backup 2026-09-01 0900.json",
                            "Theo Backup 2025-06-02 0900.json", "Theo Backup 2023-01-01 0900.json"])
        #expect(Backup.date(ofFileName: "Theo Backup 2026-12-03 0800 2.json", calendar: calendar)
                == calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 8)))
    }

    @Test func backupFileNamesCarryTheMinute() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(Backup.fileName(for: Date(timeIntervalSince1970: 0), calendar: calendar) == "Theo Backup 1970-01-01 0000.json")
    }
}
