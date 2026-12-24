import AppIntents
import Foundation
import SwiftData
import TheoCore

// Siri, the Shortcuts app and the Action button on Apple Watch. The watch app has its own
// intents (the iPhone's don't run here): they use the one container the watch app opened at
// launch (`WatchStore`), never a second one, and never the demo data or a store held in memory.
// The German phrases are in Watch/Resources/AppShortcuts.xcstrings, under each shortcut's first
// phrase; a phrase changed here needs its entry there changed too. The names and answers are
// English or German like the iPhone's (`IntentText`, the "Intents" table): the same keys, with
// their German copied into Watch/Resources/Intents.xcstrings. A key changed here needs its
// entry there too.

/// Adds one task, understood like a line typed on the iPhone: "Call Anna tomorrow 5pm !! @Work".
/// On today's plan unless it's due on a later day, as everywhere else.
struct WatchAddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Add Task", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Adds a task to Theo. Understands !!, dates, #tags, @groups, PH and repeats.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("What's the task?", table: "Intents")))
    var text: String

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to Theo")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = try WatchIntentError.container()
        let today = DayBoundary.current.start(of: Date())
        // Dictation can run over several lines: one task, its words on one line.
        let line = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard let added = WatchCapture.add(line, groupID: nil, plansFor: today, context: container.mainContext) else {
            throw WatchIntentError.nothingToAdd
        }
        // The complications show it now, and it reaches iCloud (the iPhone and Mac) before
        // watchOS suspends Theo again.
        WatchBackground.writer?.writeNow()
        WatchUploadHold.holdAfterSave()
        let groups = TaskStore(context: container.mainContext).liveGroups()
        let message = Self.answer(for: added.task, groups: groups, today: today)
        return .result(dialog: "\(message)")
    }

    /// "Added “Call the bank” to Work · due tomorrow at 17:00 · on today's plan", in the words the
    /// iPhone's Siri uses (English or German).
    @MainActor
    private static func answer(for task: TaskItem, groups: [TaskGroup], today: Date) -> String {
        let title = task.trimmedTitle
        let place = task.group.flatMap { $0.deletedAt == nil ? GroupTree.path(of: $0, in: groups) : nil }
            ?? String(localized: "Quick Entry", table: "Intents")
        var parts = [String(localized: "Added “\(title)” to \(place)", table: "Intents")]
        if let due = task.dueLocal {
            parts.append(IntentText.due(due, hasTime: task.dueHasTime, today: today))
        }
        if let recurrence = task.recurrence {
            let rule = IntentText.repeats(recurrence, firstDue: task.dueLocal)
            parts.append(String(localized: "repeats \(rule)", table: "Intents"))
        }
        if task.isOngoing { parts.append(String(localized: "ongoing", table: "Intents")) }
        if task.isPlanned(for: today) {
            parts.append(String(localized: "on today's plan", table: "Intents"))
        } else if let planned = task.plannedDayLocal, planned > today {
            let day = IntentText.day(planned, hasTime: false, today: today)
            parts.append(String(localized: "planned for \(day)", table: "Intents"))
        }
        return IntentText.joined(parts)
    }
}

/// "3 open today · 2,5 PH left · next: Pay the invoice", read out by Siri: today's plan as the
/// watch's Today ranks it.
struct WatchTodaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("What's Left Today", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Tells you how many tasks on today's plan are still open, the Power Hours left and what's next.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = try WatchIntentError.container()
        let today = DayBoundary.current.start(of: Date())
        let read = Self.readToday(in: container.mainContext, on: today)
        let active = read.active
        let page = read.page
        let result = read.ranked
        let open = page.filter { !$0.isDone }.count
        let earlier = active.filter { $0.isLeftOver(before: today) }.count

        // Numbers go in as finished text, so the keys are the iPhone's (all %@).
        var parts: [String] = []
        if open == 0 {
            parts.append(String(localized: "Nothing open on today's plan", table: "Intents"))
        } else {
            let count = open.formatted()
            parts.append(String(localized: "\(count) open today", table: "Intents"))
            if result.hours.open > 0 {
                let hours = PowerHours.spokenAmount(result.hours.open)
                parts.append(String(localized: "\(hours) left", table: "Intents"))
            }
            // Today's top line, the complication's "Up Next".
            if let next = result.rows.first(where: { !$0.task.trimmedTitle.isEmpty })?.task {
                let title = next.trimmedTitle
                parts.append(String(localized: "next: \(title)", table: "Intents"))
            }
        }
        // Left open on an earlier day's plan: said out loud, so nothing waits unnoticed.
        if earlier == 1 {
            parts.append(String(localized: "1 still open from an earlier day", table: "Intents"))
        } else if earlier > 1 {
            let count = earlier.formatted()
            parts.append(String(localized: "\(count) still open from earlier days", table: "Intents"))
        }
        let message = IntentText.joined(parts)
        return .result(dialog: "\(message)")
    }

    /// Today's page as the watch's Today has it: the tasks outside switched-off groups (open,
    /// or finished in the last two weeks), those on today's page, and the page ranked
    /// (`WatchPage.today`; its first row is the complication's "Up Next").
    @MainActor
    static func readToday(in context: ModelContext, on today: Date)
        -> (active: [TaskItem], page: [TaskItem], ranked: (rows: [WatchRow], hours: (open: Double, done: Double))) {
        // Open tasks and those finished in the last two weeks, as on Today.
        let since = DayBoundary.current.dayStart(byAdding: -14, to: today)
        let past = Date.distantPast
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
            },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        let tasks = (try? context.fetch(descriptor)) ?? []
        let groups = TaskStore(context: context).liveGroups()
        // What Today shows: tasks planned for today, outside switched-off groups.
        let active = tasks.activeOnly(groups)
        let page = active.filter { $0.isOnPage(of: today) }
        let ranked = WatchPage.today(page, sections: Dictionary(grouping: tasks, by: \.groupID), dayStart: today)
        return (active: active, page: page, ranked: ranked)
    }
}

/// "Start focus in Theo" on the wrist, or the Action button: the focus timer on the top task of
/// today's plan (the complication's "Up Next"); a paused timer goes on, a running one just
/// shows. Opens Theo on the timer. The timer is the watch's own (`WatchModel.focus`), and its
/// time is booked only in the watch's real store.
struct WatchStartFocusIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Start Focus", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Starts Theo's focus timer on the top task of today's plan, or opens the timer that's running.", table: "Intents"))
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = try WatchIntentError.container()
        guard let model = WatchModel.current else { throw WatchIntentError.notReady }
        model.refreshDay()
        // A timer that ran out while Theo was away is booked first.
        model.finishFocusIfOver()
        let already = model.focus.map { !$0.isPaused } ?? false
        if model.focus?.isPaused == true {
            model.resumeFocus()
        } else if model.focus == nil {
            let today = DayBoundary.current.start(of: Date())
            let rows = Self.rows(in: container.mainContext, today: today)
            guard let next = rows.first(where: { !$0.task.trimmedTitle.isEmpty })?.task ?? rows.first?.task else {
                throw WatchIntentError.nothingToFocus
            }
            model.startFocus(on: next)
        }
        if model.path != [.focus] { model.path = [.focus] }
        guard let session = model.focus else {
            let message = String(localized: "The focus timer isn't running.", table: "Intents")
            return .result(dialog: "\(message)")
        }
        let title = session.title
        let end = session.end.formatted(date: .omitted, time: .shortened)
        let message = already
            ? String(localized: "Already focusing on “\(title)” until \(end).", table: "Intents")
            : String(localized: "Focusing on “\(title)” until \(end).", table: "Intents")
        return .result(dialog: "\(message)")
    }

    /// Today's open rows, ranked as on the watch's Today.
    @MainActor
    private static func rows(in context: ModelContext, today: Date) -> [WatchRow] {
        WatchTodaySummaryIntent.readToday(in: context, on: today).ranked.rows
    }
}

/// "Stop focus in Theo": ends the watch's focus timer, books the time on its task and says the
/// day's total, as on iPhone. Runs without opening Theo.
struct WatchStopFocusIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Stop Focus", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Stops Theo's focus timer and books the time focused on its task.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        _ = try WatchIntentError.container()
        guard let model = WatchModel.current else { throw WatchIntentError.notReady }
        // A timer that ran out while Theo was away is booked (it isn't running any more).
        model.finishFocusIfOver()
        guard let session = model.focus else {
            let message = String(localized: "The focus timer isn't running.", table: "Intents")
            return .result(dialog: "\(message)")
        }
        let name = session.title
        // The timer's page closes by itself (`WatchFocusView`).
        model.stopFocus()
        // The time booked reaches the complications and iCloud before watchOS suspends Theo.
        WatchBackground.writer?.writeNow()
        WatchUploadHold.holdAfterSave()
        let hours = FocusLog.seconds(on: Date()) / (PowerHours.minutesPerPH * 60)
        let total = PowerHours.spokenAmount(hours)
        let message = String(localized: "Stopped focusing on “\(name)”. Today: \(total) focused.", table: "Intents")
        return .result(dialog: "\(message)")
    }
}

/// The phrases Siri understands on the watch, and what the Shortcuts app and the Action button
/// offer without any setup. Every phrase names the app. The same phrases as on iPhone.
struct WatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: WatchAddTaskIntent(),
            phrases: [
                "Add a task to \(.applicationName)",
                "New \(.applicationName) task",
                "Add to \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Add Task", table: "Intents"),
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: WatchTodaySummaryIntent(),
            phrases: [
                "What's left in \(.applicationName)",
                "\(.applicationName) today",
            ],
            shortTitle: LocalizedStringResource("What's Left Today", table: "Intents"),
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: WatchStartFocusIntent(),
            phrases: [
                "Start focus in \(.applicationName)",
                "Focus with \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Start Focus", table: "Intents"),
            systemImageName: "scope"
        )
        AppShortcut(
            intent: WatchStopFocusIntent(),
            phrases: [
                "Stop focus in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Stop Focus", table: "Intents"),
            systemImageName: "stop.circle"
        )
    }
}

/// What Siri says when a watch intent can't run.
enum WatchIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// The watch app hasn't opened its store (it does as it launches).
    case notReady
    /// The store fell back to memory: anything added would be gone after a restart.
    case storageUnavailable
    case nothingToAdd
    /// Start Focus with nothing open on today's plan.
    case nothingToFocus

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady:
            LocalizedStringResource("Open Theo on your watch once, then try again.", table: "Intents")
        case .storageUnavailable:
            LocalizedStringResource("Theo couldn't open your tasks on this watch, so nothing would be kept. Open Theo to see what's wrong.", table: "Intents")
        case .nothingToAdd:
            LocalizedStringResource("There's no task to add. Say it, for example “Call Anna tomorrow at 5”.", table: "Intents")
        case .nothingToFocus:
            LocalizedStringResource("Nothing open on today's plan to focus on.", table: "Intents")
        }
    }

    /// The watch's one container, or a friendly error. Never builds a second one.
    @MainActor
    static func container() throws -> ModelContainer {
        if Persistence.storeKind == .memory && !Persistence.isDemo { throw WatchIntentError.storageUnavailable }
        guard let container = WatchStore.container else { throw WatchIntentError.notReady }
        return container
    }
}
