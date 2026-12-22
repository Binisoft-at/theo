import AppIntents
import SwiftData
import SwiftUI
import TheoCore

#if os(iOS) || os(macOS)
// The cards Siri, Spotlight and the Shortcuts app show under an answer (while Siri speaks the
// short dialog). They're drawn outside the app's windows: no AppModel, accent or Theo's fonts,
// so they use the widgets' fixed colours (`WidgetTint`, `WidgetStyle`) and the rounded design,
// and they stay still (no timers, no animations). The only thing to tap is the check circle on
// What's Left Today's card: like a widget's, it runs an intent inside Theo, and the system then
// asks for the card again (`TodaySnippetIntent`).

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

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            TodayCountRing(page: page, diameter: 52)
            VStack(alignment: .leading, spacing: 5) {
                if planned.isEmpty {
                    Text(WidgetStyle.emptyTitle(page))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                } else {
                    ForEach(planned) { line in
                        // A subtask set in under its task, as the widget's lines are. No spacing:
                        // the check button's own target reaches up to the title.
                        HStack(spacing: 0) {
                            if interactive {
                                TodayCheckButton(line: line)
                            }
                            TodayTitleText(line: line, font: .subheadline.weight(.semibold), maxLines: 1)
                        }
                        .padding(.leading, CGFloat(min(line.depth, 2)) * 12)
                    }
                }
                TodayFootnote(page: page)
                    .padding(.top, 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fontDesign(.rounded)
        .padding(16)
        .background(WidgetBackdrop())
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
        // What Today shows: during a system Focus only its groups (until Show All).
        let page = WidgetSnapshot.build(tasks: store.liveTasks(), groups: store.liveGroups(), focus: app.focusFilterShown).today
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
/// front) and what Theo read from the words (deadline, plan, repeat, Power Hours).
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

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .background(color.opacity(0.16), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                // Looked up here, in Theo, as the answer above it is: German beside German.
                Text(String(localized: "Added to \(place)", table: "Intents"))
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
                        .font(.headline)
                        .foregroundStyle(Color.primary)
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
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
