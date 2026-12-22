import AppIntents
import Foundation
import SwiftData
import TheoCore

// Siri, the Shortcuts app and the Action button on Apple Watch. The watch app has its own
// intents (the iPhone's don't run here): they use the one container the watch app opened at
// launch (`WatchStore`), never a second one, and never the demo data or a store held in memory.
// The German phrases are in Watch/Resources/AppShortcuts.xcstrings, under each shortcut's first
// phrase; a phrase changed here needs its entry there changed too.

/// Adds one task, understood like a line typed on the iPhone: "Call Anna tomorrow 5pm !! @Work".
/// On today's plan unless it's due on a later day, as everywhere else.
struct WatchAddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Task"
    static let description = IntentDescription("Adds a task to Theo. Understands !!, dates, #tags, @groups and PH.")
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Task", requestValueDialog: IntentDialog("What's the task?"))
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
        let title = added.task.trimmedTitle
        let message = "Added “\(title)” · \(added.details)"
        return .result(dialog: "\(message)")
    }
}

/// "3 open today · 2,5 PH left · next: Pay the invoice", read out by Siri: today's plan as the
/// watch's Today ranks it.
struct WatchTodaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "What's Left Today"
    static let description = IntentDescription("Tells you how many tasks on today's plan are still open, the Power Hours left and what's next.")
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = try WatchIntentError.container()
        let context = container.mainContext
        let today = DayBoundary.current.start(of: Date())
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
        let result = WatchPage.today(page, sections: Dictionary(grouping: tasks, by: \.groupID), dayStart: today)
        let open = page.filter { !$0.isDone }.count
        let earlier = active.filter { $0.isLeftOver(before: today) }.count

        var parts: [String] = []
        if open == 0 {
            parts.append("Nothing open on today's plan")
        } else {
            parts.append("\(open) open today")
            if result.hours.open > 0 { parts.append(PowerHours.format(result.hours.open) + " left") }
            // Today's top line, the complication's "Up Next".
            if let next = result.rows.first(where: { !$0.task.trimmedTitle.isEmpty })?.task {
                parts.append("next: \(next.trimmedTitle)")
            }
        }
        // Left open on an earlier day's plan: said out loud, so nothing waits unnoticed.
        if earlier > 0 {
            parts.append(earlier == 1 ? "1 still open from an earlier day" : "\(earlier) still open from earlier days")
        }
        let message = parts.joined(separator: " · ")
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
            shortTitle: "Add Task",
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: WatchTodaySummaryIntent(),
            phrases: [
                "What's left in \(.applicationName)",
                "\(.applicationName) today",
            ],
            shortTitle: "What's Left Today",
            systemImageName: "sun.max"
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

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: "Open Theo on your watch once, then try again."
        case .storageUnavailable: "Theo couldn't open your tasks on this watch, so nothing would be kept. Open Theo to see what's wrong."
        case .nothingToAdd: "There's no task to add. Say it, for example “Call Anna tomorrow at 5”."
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
