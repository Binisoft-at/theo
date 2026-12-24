import Foundation
import SwiftData
import TheoCore

/// Sample content for screenshots (`-TheoDemo`). Never used for real stores, so nothing is
/// ever duplicated through iCloud.
@MainActor
enum DemoData {
    static func seed(_ context: ModelContext) {
        // `-TheoFirstSync`: a new device before iCloud's first delivery has nothing yet.
        // `-TheoNoTasks`: nothing at all, and nothing on its way (the empty pages with Theo).
        let args = ProcessInfo.processInfo.arguments
        guard !args.contains("-TheoFirstSync"), !args.contains("-TheoNoTasks") else { return }
        let store = TaskStore(context: context)
        let boundary = DayBoundary.current
        let today = boundary.start(of: Date())
        let cal = Calendar.current

        let work = store.addGroup(name: "Work", symbol: "briefcase", color: .blue)
        let launch = store.addGroup(name: "Theo Launch", symbol: "sparkles", color: .purple, isProject: true)
        launch.dueDate = cal.date(byAdding: .day, value: 9, to: cal.startOfDay(for: today))
        let home = store.addGroup(name: "Home", symbol: "house", color: .orange)
        let health = store.addGroup(name: "Health", symbol: "figure.run", color: .green)

        func add(_ title: String, _ group: TaskGroup?, indent: Int = 0, priority: Priority = .normal,
                 dueDays: Int? = nil, hour: Int? = nil, tags: [String] = [], doneHoursAgo: Double? = nil,
                 createdDaysAgo: Int = 0, notes: String = "") {
            let entry = ParsedEntry(title: title)
            let task = store.addTask(entry, defaultGroupID: group?.uuid, placement: .bottom)
            task.indent = indent
            task.priority = priority
            // The marks and the importance they stand for agree, as everywhere in the app.
            task.importance = Matrix.importance(for: priority, current: task.importance)
            task.tags = tags
            task.notes = notes
            if let dueDays {
                let day = cal.date(byAdding: .day, value: dueDays, to: cal.startOfDay(for: today)) ?? today
                if let hour {
                    task.dueDate = cal.date(byAdding: .hour, value: hour, to: day)
                    task.dueHasTime = true
                } else {
                    task.dueDate = day
                }
            }
            task.createdAt = cal.date(byAdding: .day, value: -createdDaysAgo, to: Date()) ?? Date()
            if let doneHoursAgo {
                task.isDone = true
                // Inside Theo's day even when the screenshots run just after it began, so every
                // shot of one run counts the same work as today's.
                task.completedAt = max(today.addingTimeInterval(60), Date().addingTimeInterval(-doneHoursAgo * 3600))
            }
        }

        add("Call dentist to move appointment", nil, priority: .medium, dueDays: 0, hour: 16)
        add("Buy birthday gift for Ana", nil, tags: ["family"], createdDaysAgo: 2)
        add("Look into standing desk", nil)

        add("Finish Q4 roadmap draft", work, priority: .high, dueDays: 1, tags: ["focus"], createdDaysAgo: 3,
            notes: "Share with Lena before the planning meeting")
        add("Collect numbers from finance", work, indent: 1)
        add("Write summary slide", work, indent: 1)
        add("Reply to Marco about the offsite", work, dueDays: 0)
        add("Review pull requests", work, tags: ["dev"])
        add("1:1 prep notes", work, doneHoursAgo: 2)

        add("Design app icon", launch, priority: .high, doneHoursAgo: 1)
        add("TestFlight build", launch, priority: .high, dueDays: 2)
        add("Write App Store description", launch, priority: .low, dueDays: 6)
        add("Record demo video", launch, dueDays: 8)

        add("Pay electricity bill", home, priority: .medium, dueDays: -1, tags: ["bills"], createdDaysAgo: 4)
        add("Groceries", home)
        add("Oat milk, eggs, spinach", home, indent: 1)
        add("Fix squeaky door", home, doneHoursAgo: 5)

        add("30 min run", health, dueDays: 0, hour: 18)
        add("Book physio session", health, priority: .low)

        // Work that never ends: checked off yesterday, back today.
        add("Answer client mail", work)

        // A subgroup that's switched off (its task stays off Today and the other lists).
        let admin = store.addGroup(name: "Admin", symbol: "tray.full", color: .graphite, parent: work.uuid)
        add("Expense report", admin)

        // History for the previous days.
        for day in 1...6 {
            for index in 0..<(2 + day % 3) {
                let entry = ParsedEntry(title: ["Inbox zero", "Gym", "Read 20 pages", "Meal prep", "Team standup notes", "Plan weekend"][(day + index) % 6])
                let task = store.addTask(entry, defaultGroupID: [work, home, health][index % 3].uuid, placement: .bottom)
                task.isDone = true
                // Midday of that (Theo) day, whatever the clock says now.
                task.completedAt = cal.date(byAdding: .hour, value: 8, to: boundary.dayStart(byAdding: -day, to: today))
                task.createdAt = cal.date(byAdding: .day, value: -day - 1, to: Date()) ?? Date()
            }
        }

        // Importance levels and estimates, and most of it planned for today.
        let samples: [(level: Int, estimate: Double, planned: Bool)] = [
            (9, 0.5, true), (6, 1, true), (4, 0.25, true), (2, 0, false), (7, 0.75, true),
            (5, 2, false), (8, 0.25, true), (3, 0, true), (10, 1, true), (4, 0.5, false),
        ]
        // Sorted by title so every launch (and every screenshot) gets the same values. The level
        // stays within the band of the priority each task was written with above.
        let todayKey = cal.startOfDay(for: today)
        let open = store.liveTasks().filter { !$0.isDone }.sorted { $0.title < $1.title }
        for (index, task) in open.enumerated() {
            let sample = samples[index % samples.count]
            let level = switch task.priority {
            case .high: 9 + index % 2
            case .medium: 7 + index % 2
            case .low: 5 + index % 2
            case .normal: 2 + index % 3
            }
            task.importance = Matrix.importance(forLevel: level)
            task.priority = Matrix.priority(forImportance: task.importance)
            task.estimate = sample.estimate
            task.plannedDay = sample.planned ? todayKey : nil
            task.plannedSince = sample.planned ? todayKey : nil
        }
        // Carried over: on the plan since earlier days (the rows count the days).
        func calendarDay(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: todayKey) ?? todayKey }
        for (title, since) in [("Pay electricity bill", -3), ("Call dentist to move appointment", -1)] {
            if let task = open.first(where: { $0.title == title }), task.plannedDay != nil {
                task.plannedSince = calendarDay(since)
            }
        }
        // For Today's carry-over strip: one task planned for yesterday and left open, and one due
        // today that isn't planned. Added after the samples so the values above stay the same.
        let books = store.addTask(ParsedEntry(title: "Return library books"), defaultGroupID: home.uuid, placement: .bottom)
        books.importance = Matrix.importance(forLevel: 4)
        books.priority = Matrix.priority(forImportance: books.importance)
        books.estimate = 0.5
        books.createdAt = cal.date(byAdding: .day, value: -3, to: Date()) ?? Date()
        books.plannedDay = calendarDay(-1)
        books.plannedSince = calendarDay(-2)
        let permit = store.addTask(ParsedEntry(title: "Renew parking permit"), defaultGroupID: home.uuid, placement: .bottom)
        permit.importance = Matrix.importance(forLevel: 6)
        permit.priority = Matrix.priority(forImportance: permit.importance)
        permit.estimate = 0.25
        permit.dueDate = todayKey
        permit.createdAt = cal.date(byAdding: .day, value: -5, to: Date()) ?? Date()
        // Planned for the days ahead: tomorrow's page, the watch's Tomorrow and the This Week
        // widget have something to show.
        let daysAhead: [(title: String, group: TaskGroup, hours: Double, offset: Int)] = [
            ("Prepare the sprint review", work, 1.0, 1), ("Call the landlord", home, 0.25, 1),
            ("Draft the newsletter", launch, 1.5, 2), ("Long run", health, 1.0, 3),
        ]
        for (title, group, hours, offset) in daysAhead {
            let ahead = store.addTask(ParsedEntry(title: title), defaultGroupID: group.uuid, placement: .bottom)
            ahead.importance = Matrix.importance(forLevel: 5)
            ahead.priority = Matrix.priority(forImportance: ahead.importance)
            ahead.estimate = hours
            ahead.plannedDay = calendarDay(offset)
            ahead.plannedSince = todayKey
        }
        // Work hands its tasks 1 PH and #work; a task that had its own estimate shows the
        // suggestion instead of being changed.
        admin.isActive = false
        work.ownTraits = GroupTraits(estimate: 1, tags: ["work"])
        work.isFavorite = true
        // A saved view, as a favourite.
        var dueSoon = TaskQuery()
        dueSoon.deadline = .week
        dueSoon.grouping = .deadline
        dueSoon.sort = .deadline
        let view = SavedView(name: "Due This Week", query: dueSoon, sortOrder: 1)
        view.isFavorite = true
        view.symbol = "calendar"
        view.colorName = TheoColor.orange.rawValue
        context.insert(view)
        if let mail = open.first(where: { $0.title == "Answer client mail" }) {
            mail.isOngoing = true
            // Clearly yesterday's (Theo's day before today's), at any time of the run.
            mail.lastDoneAt = today.addingTimeInterval(-22 * 3600)
            mail.plannedDay = todayKey
            if mail.plannedSince == nil { mail.plannedSince = todayKey }
        }
        if let reviews = open.first(where: { $0.title == "Review pull requests" }) {
            reviews.estimate = 0.5
            reviews.plannedDay = todayKey
            if reviews.plannedSince == nil { reviews.plannedSince = todayKey }
            reviews.traitProposalGroupID = work.uuid
        }
        // Done during tutoring (WITL): counted like any Power Hours, listed on their own in
        // Today's header and the Day Review. One today, one yesterday for the chart.
        for (title, hours, daysAgo) in [("Sort the worksheets", 0.5, 0), ("Mark the practice tests", 1.0, 1)] {
            let tutoring = store.addTask(ParsedEntry(title: title), defaultGroupID: work.uuid, placement: .bottom)
            tutoring.estimate = hours
            tutoring.isWITL = true
            tutoring.isDone = true
            // Today's inside Theo's day, yesterday's at its midday, whenever the shots run.
            let finishedToday = max(today.addingTimeInterval(60), Date().addingTimeInterval(-2 * 3600))
            tutoring.completedAt = daysAgo == 0 ? finishedToday
                : cal.date(byAdding: .hour, value: 8, to: boundary.dayStart(byAdding: -daysAgo, to: today))
            tutoring.plannedDay = calendarDay(-daysAgo)
            tutoring.plannedSince = tutoring.plannedDay
        }
        // `-TheoDayDone`: the day's plan all checked off, with what earlier days left open and
        // what is due by today planned in and done too (Today never calls a day done while
        // those wait), so Today and the watch show a finished day.
        if ProcessInfo.processInfo.arguments.contains("-TheoDayDone") {
            let finished = store.liveTasks().filter { task in
                guard !task.isDone else { return false }
                if task.isPlanned(for: today) || task.isLeftOver(before: today) { return true }
                guard task.plannedDay == nil, let due = task.dueLocal else { return false }
                return DateText.dayDelta(due, today: today) <= 0
            }
            for task in finished where !task.isPlanned(for: today) {
                task.plannedDay = todayKey
                task.plannedSince = todayKey
            }
            store.setDone(finished, true)
        }
        store.save()
    }
}
