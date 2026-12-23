import AppIntents
import SwiftData
import SwiftUI
import TheoCore

#if os(iOS) || os(macOS)
// The cards Siri, Spotlight and the Shortcuts app show under an answer (while Siri speaks the
// short dialog). They're drawn outside the app's windows: no AppModel, accent or Theo's fonts,
// so they use the widgets' fixed colours (`WidgetTint`, `WidgetStyle`) and the rounded design,
// and they stay still (no timers, no animations). The only things to tap are the check circle
// on What's Left Today's card and Undo on Add Task's: like a widget's button, each runs an
// intent inside Theo, and the system then asks for the card again (`TodaySnippetIntent`,
// `AddedTaskSnippetIntent`).

/// "What's Left Today": the widget's ring with the open count, the next three tasks on the
/// plan and the Power Hours left, built from the widgets' own pieces (Widgets/Sources/Views).
struct TodaySnippetView: View {
    let page: WidgetSnapshot.Page
    /// A check circle in front of each task that checks it off (`TodayCheckButton`), as on the
    /// widget. Siri's and Shortcuts' card has it (`TodaySnippetIntent`).
    var interactive: Bool = false

    /// The open planned tasks in Today's order, at most three.
    private var planned: [WidgetSnapshot.Line] {
        Array(page.lines.filter { $0.isPlanned }.prefix(3))
    }

    /// Of those, the ones whose steps go on below the third line: the steps mark instead of a
    /// check circle, as on the widget (`WidgetStyle.stepsCutOff`).
    private var stepsBelowCard: Set<UUID> {
        WidgetStyle.stepsCutOff(page.lines.filter { $0.isPlanned }, shown: planned.count)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            TodayCountRing(page: page, diameter: 52)
            VStack(alignment: .leading, spacing: 5) {
                if planned.isEmpty {
                    Text(emptyTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                } else {
                    ForEach(planned) { line in
                        // A subtask set in under its task, as the widget's lines are. No spacing:
                        // the check button's own target reaches up to the title.
                        HStack(spacing: 0) {
                            if interactive {
                                // No circle that would close steps the card doesn't show.
                                if stepsBelowCard.contains(line.id) || line.hidesSteps == true {
                                    TodayStepsMark(line: line)
                                } else {
                                    TodayCheckButton(line: line)
                                }
                            }
                            TodayTitleText(line: line, font: .subheadline.weight(.semibold), maxLines: 1)
                        }
                        .padding(.leading, CGFloat(min(line.depth, 2)) * 12)
                    }
                }
                if let footnoteText {
                    HStack(spacing: 3) {
                        if let footnoteSymbol {
                            Image(systemName: footnoteSymbol)
                                .imageScale(.small)
                                .accessibilityHidden(true)
                        }
                        Text(footnoteText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(footnoteColor)
                    .padding(.top, 1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fontDesign(.rounded)
        .padding(16)
        .background(WidgetBackdrop())
    }

    // The widget's texts (`WidgetStyle.emptyTitle`, `TodayFootnote`) are English, as the widgets
    // are; the card says them in the answers' language (App/Resources/Intents.xcstrings), German
    // under a German answer.

    /// Nothing planned is open: "All planned done", "3 waiting", ...
    private var emptyTitle: String {
        let waiting = page.waiting ?? 0
        let plannedDone = (page.plannedDone ?? page.done) > 0
        guard waiting > 0 else {
            return plannedDone
                ? String(localized: "All planned done", table: "Intents")
                : String(localized: "Nothing open on today's plan", table: "Intents")
        }
        let count = waiting.formatted()
        return plannedDone
            ? String(localized: "Planned done · \(count) waiting", table: "Intents")
            : String(localized: "\(count) waiting", table: "Intents")
    }

    /// "5 PH left", else "3 open today", else "4 done today"; nothing on an empty day.
    private var footnoteText: String? {
        if page.powerHoursLeft > 0 {
            let hours = WidgetStyle.powerHours(page.powerHoursLeft)
            return String(localized: "\(hours) left", table: "Intents")
        }
        if page.open > 0 {
            let count = page.open.formatted()
            return String(localized: "\(count) open today", table: "Intents")
        }
        guard page.done > 0 else { return nil }
        let count = page.done.formatted()
        return String(localized: "\(count) done today", table: "Intents")
    }

    /// Power Hours' timer, or done's check once nothing planned is open.
    private var footnoteSymbol: String? {
        if page.powerHoursLeft > 0 { return "timer" }
        return page.open == 0 && page.done > 0 ? "checkmark" : nil
    }

    private var footnoteColor: Color {
        if page.powerHoursLeft > 0 { return WidgetTint.powerHours }
        return page.open == 0 && page.done > 0 ? WidgetTint.done : .secondary
    }
}

/// What's Left Today's card as Siri, Spotlight and Shortcuts show it (`TodaySummaryIntent`):
/// built afresh each time the system asks, so after a task is checked off on it the card shows
/// the ones left. Runs inside Theo on its one model, like every intent.
struct TodaySnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Today's Tasks"
    /// Only for the card; Shortcuts and Siri have What's Left Today.
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let app = try theoModel()
        app.refreshDay()
        let store = app.store
        // What Today shows: during a system Focus only its groups (until Show All). From the
        // same window as the Today widget (open lines and the last 14 days), not the history.
        let page = WidgetSnapshot.build(tasks: store.recentTasks(), groups: store.liveGroups(), focus: app.focusFilterShown).today
        return .result(view: TodaySnippetView(page: page, interactive: true))
    }
}

/// One fact about a task just added, as a small coloured capsule: "Tomorrow 17:00", "Today's
/// plan", "0,5 PH".
struct SnippetChip: Identifiable {
    let text: String
    let symbol: String
    let tint: Color

    var id: String { symbol + "|" + text }
}

/// "Add Task": the new task with its group's symbol and colour, its title (priority marks in
/// front) and what Theo read from the words (deadline, plan, repeat, Power Hours). On Siri's and
/// Shortcuts' card, Undo under it moves a misheard task to Recently Deleted; the card then says
/// so, with the title struck through.
struct AddedTaskSnippet: View {
    let title: String
    /// 0 = none … 3 = "!!!".
    let priority: Int
    /// "Work › Clients", or "Quick Entry".
    let place: String
    /// The group's SF Symbol.
    let symbol: String
    /// The group's colour (grey for Quick Entry).
    let color: Color
    let chips: [SnippetChip]
    /// The task's ID for Undo (`UndoAddedTaskIntent`); nil: no Undo (the screenshots' gallery).
    var undoTaskID: String? = nil
    /// Undone: the task is in Recently Deleted.
    var removed: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background(color.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    // Looked up here, in Theo, as the answer above it is: German beside German.
                    Text(removed
                        ? String(localized: "Removed from \(place)", table: "Intents")
                        : String(localized: "Added to \(place)", table: "Intents"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        if priority > 0 {
                            Text(WidgetStyle.marks(priority))
                                .font(.headline.weight(.heavy))
                                .foregroundStyle(WidgetStyle.priorityColor(priority))
                        }
                        Text(title)
                            .strikethrough(removed)
                            .font(.headline)
                            .foregroundStyle(removed ? Color.secondary : Color.primary)
                            .lineLimit(3)
                    }
                    if !chips.isEmpty {
                        // One row when it fits (iPad, Mac), else two in the first row and the rest
                        // in a second, and only when even that's too wide one chip under the other.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) { chipViews(chips) }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) { chipViews(Array(chips.prefix(2))) }
                                if chips.count > 2 { HStack(spacing: 6) { chipViews(Array(chips.dropFirst(2))) } }
                            }
                            VStack(alignment: .leading, spacing: 4) { chipViews(chips) }
                        }
                        .padding(.top, 2)
                    }
                }
                .accessibilityElement(children: .combine)
                if !removed, let undoTaskID {
                    // Runs inside Theo; the system then asks for the card again.
                    Button(intent: UndoAddedTaskIntent(taskID: undoTaskID)) {
                        Label(String(localized: "Undo", table: "Intents"), systemImage: "arrow.uturn.backward")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fontDesign(.rounded)
        .padding(16)
        .background(WidgetBackdrop())
    }

    private func chipViews(_ items: [SnippetChip]) -> some View {
        ForEach(items) { chip in
            SnippetChipView(chip: chip)
        }
    }
}

/// Add Task's card as Siri and Shortcuts show it (`AddTaskIntent`, `AddTaskToGroupIntent`):
/// drawn afresh each time the system asks, so after its Undo it says the task was removed.
/// Runs inside Theo on its one model, like every intent.
struct AddedTaskSnippetIntent: SnippetIntent {
    static let title: LocalizedStringResource = "Added Task"
    /// Only for the card; Shortcuts and Siri have Add Task.
    static let isDiscoverable: Bool = false

    @Parameter(title: "Task ID")
    var taskID: String

    init() {}

    init(taskID: String) {
        self.taskID = taskID
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        let app = try theoModel()
        app.refreshDay()
        let store = app.store
        // Also once Undo has moved it to Recently Deleted (the card says so then).
        guard let id = UUID(uuidString: taskID), let task = store.task(id: id) else { throw TheoIntentError.taskGone }
        let card = AddTaskIntent.snippet(for: task, groups: store.liveGroups(), today: app.dayStart,
                                         undoTaskID: taskID, removed: task.deletedAt != nil)
        return .result(view: card)
    }
}

/// Undo on Add Task's card: the task just added goes to Recently Deleted (with any subtasks),
/// so a misheard one is gone at once; it can be restored from there.
struct UndoAddedTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo Added Task"
    static let openAppWhenRun: Bool = false
    /// Only for the card's button.
    static let isDiscoverable: Bool = false

    @Parameter(title: "Task ID")
    var taskID: String

    init() {}

    init(taskID: String) {
        self.taskID = taskID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let app = try theoModel()
        guard let id = UUID(uuidString: taskID), let task = app.store.task(id: id), task.deletedAt == nil else {
            return .result()
        }
        app.store.delete([task])
        app.reminders?.cancelSnooze(taskID: id)
        #if os(iOS)
        // As after adding: the deletion reaches iCloud and the reminders are rebuilt.
        IntentBackgroundHold.begin()
        #endif
        return .result()
    }
}

/// The cards drawn from the current tasks, the way Siri and Shortcuts show them under an
/// answer: Today's, and Add Task's for a task with a deadline. Shown instead of the app when
/// Theo starts with `-TheoSnippetGallery` (screenshots, with the demo data `-TheoDemo`).
/// Nothing is added or changed from here.
struct SnippetGallery: View {
    @Environment(AppModel.self) private var app

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoSnippetGallery")
    }

    var body: some View {
        let store = app.store
        let tasks = store.liveTasks()
        let groups = store.liveGroups()
        let snapshot = WidgetSnapshot.build(tasks: tasks, groups: groups)
        // A task like one Siri just added: open, in a group, with a deadline if there's one.
        let open = tasks.filter { !$0.isDone && $0.loggedFor == nil && !$0.trimmedTitle.isEmpty }
        let sample = open.first { $0.group != nil && $0.dueLocal != nil } ?? open.first
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SnippetGalleryCard(caption: "What's Left Today") {
                    // With its check circles, as Siri shows it (nothing is tapped here).
                    TodaySnippetView(page: snapshot.today, interactive: true)
                }
                if let sample {
                    SnippetGalleryCard(caption: "Add Task") {
                        AddTaskIntent.snippet(for: sample, groups: groups, today: app.dayStart)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color.gray.opacity(0.12).ignoresSafeArea())
    }
}

/// One card on its own platter, about as Siri and the Shortcuts app present it.
private struct SnippetGalleryCard<Content: View>: View {
    let caption: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(caption)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)
            content
                .background(.background)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        }
    }
}

private struct SnippetChipView: View {
    let chip: SnippetChip

    var body: some View {
        Label(chip.text, systemImage: chip.symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(chip.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(chip.tint.opacity(0.14), in: Capsule())
            .fixedSize()
    }
}
#endif
