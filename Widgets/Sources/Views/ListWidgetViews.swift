import SwiftUI
import WidgetKit

#if os(iOS) || os(macOS)
/// What the "List" widget has to show.
enum ListWidgetState: Equatable {
    /// The group chosen in Edit Widget, as Theo last wrote it.
    case list(WidgetLists.Item)
    /// No group chosen yet.
    case unchosen
    /// The group chosen isn't in Theo's lists any more (deleted, or not on this device yet).
    case missing
    /// Theo hasn't written its lists yet (not opened since the update).
    case noData
}

/// One group on the Home Screen or the Mac desktop: its symbol, name and open count, then its
/// open tasks as its page lists them, as many as fit. The round button in front of a task
/// checks it off, a tap on the task opens it, anywhere else opens the group. The background
/// comes from the widget (`containerBackground`), so it's left out here.
struct ListWidgetView: View {
    let state: ListWidgetState
    let size: TodayWidgetSize
    /// The day "Today" and "Tomorrow" by deadlines are read against: the start of Theo's day
    /// the widget shows (`ListWidgetEntry.day`), else the moment shown.
    var now: Date = Date()

    var body: some View {
        content
            .widgetURL(link)
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .list(let list):
            ListWidgetContent(list: list, size: size, day: now)
        case .unchosen:
            ListWidgetMessage(symbol: "list.bullet", title: "Choose a list", detail: ListWidgetView.chooseHint)
        case .missing:
            ListWidgetMessage(symbol: "questionmark.circle", title: "List not found", detail: "It may have been deleted. " + ListWidgetView.chooseHint)
        case .noData:
            ListWidgetMessage(symbol: "list.bullet", title: "Theo", detail: "Open Theo to see your lists here.")
        }
    }

    /// The group's page; Today while there's no group to open.
    private var link: URL {
        if case .list(let list) = state { return WidgetLinks.group(list.id) }
        return WidgetLinks.today
    }

    #if os(macOS)
    static let chooseHint = "Right-click the widget and choose Edit."
    #else
    static let chooseHint = "Touch and hold the widget, then Edit Widget."
    #endif
}

/// The group's header and its open tasks: the longest list that fits the widget's height at
/// the user's text size.
struct ListWidgetContent: View {
    let list: WidgetLists.Item
    let size: TodayWidgetSize
    /// The day the deadlines are read against.
    let day: Date

    var body: some View {
        // Spelled out: ViewThatFits takes its candidates one by one, not from a ForEach.
        ViewThatFits(in: .vertical) {
            column(limit: rows(0))
            column(limit: rows(1))
            column(limit: rows(2))
            column(limit: rows(3))
            column(limit: rows(4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The row counts tried, longest first.
    private var rowCounts: [Int] {
        switch size {
        case .small: return [4, 3, 2, 1]
        case .medium: return [5, 4, 3, 2, 1]
        case .large, .extraLarge: return [11, 10, 9, 8, 6]
        }
    }

    private func rows(_ index: Int) -> Int {
        let counts = rowCounts
        return counts[min(index, counts.count - 1)]
    }

    /// The widget with up to `limit` rows. No flexible frame or spacer inside: ViewThatFits
    /// compares the height each candidate needs.
    private func column(limit: Int) -> some View {
        // Small: only the tasks themselves, so its few rows aren't spent on one task's subtasks.
        let source = size == .small ? list.lines.filter { $0.depth == 0 } : list.lines
        let lines = Array(source.prefix(limit))
        // Subtasks the small widget leaves out aren't tasks that didn't fit.
        let more = max(0, list.open - lines.count - (list.lines.count - source.count))
        // Their tasks get a steps mark instead of a ring there: checking one off would close
        // steps the widget doesn't show. Likewise, on the larger sizes, a last row whose steps
        // didn't fit below it.
        let stepped: Set<UUID> = size == .small ? WidgetStyle.withSteps(list.lines) : WidgetStyle.stepsCutOff(list.lines, shown: lines.count)
        return VStack(alignment: .leading, spacing: size == .small ? 4 : (size == .medium ? 5 : 7)) {
            // "+" where the header has room for it, as on the Today widget.
            ListWidgetHeader(list: list, compact: size == .small, showsAdd: size != .small)
            if lines.isEmpty {
                ListWidgetAllDone(name: list.name, buddySide: size == .large || size == .extraLarge ? 44 : 36)
            } else {
                // Narrow: titles only, without the deadline at the end.
                TodayLineList(lines: lines, day: day, showsDetail: size != .small, withHiddenSteps: stepped)
            }
            if more > 0 {
                Text("+\(more) more")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .invalidatableContent()
            }
        }
    }
}

/// The group's symbol in its colour, its name and how many tasks are open; on medium and large
/// "+", which opens the group's page with the cursor in its field.
struct ListWidgetHeader: View {
    let list: WidgetLists.Item
    /// The small widget: a smaller name.
    var compact: Bool = false
    /// The "+" at the end (not on the small widget, which has no room for it).
    var showsAdd: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: list.symbol ?? "list.bullet")
                .foregroundStyle(WidgetStyle.groupColor(list.color))
                .widgetAccentable()
                .accessibilityHidden(true)
            Text(list.name)
                .font(compact ? .subheadline.weight(.semibold) : .headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Text("\(list.open)")
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel(list.open == 1 ? "1 open" : "\(list.open) open")
                // Dimmed while a check-off runs, until the widget has the new count.
                .invalidatableContent()
            if showsAdd {
                TodayAddLink(diameter: 22, destination: WidgetLinks.addTask(toGroup: list.id))
                    .padding(.leading, 3)
            }
        }
        .font(.headline)
    }
}

/// Nothing open in the group, with Theo (neutral: nothing says something was just done)
/// in the check's place unless Theo is set to Quiet (`WidgetBuddy`).
struct ListWidgetAllDone: View {
    let name: String
    /// Theo's size, in points: 36 on small and medium, a little more on large.
    var buddySide: CGFloat = 36

    var body: some View {
        HStack(spacing: 8) {
            WidgetBuddy(mood: .neutral, side: buddySide) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(WidgetTint.done)
                    .widgetAccentable()
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("All done")
                    .font(.subheadline.weight(.semibold))
                Text("Nothing open in \(name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
    }
}

/// No group to show: what to do about it.
struct ListWidgetMessage: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(WidgetTint.planned)
                .widgetAccentable()
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(title)
                .font(.headline)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .minimumScaleFactor(0.85)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

extension WidgetLinks {
    /// The List widget's "+": the new-task field on that group's page
    /// (`theo://quick-entry?group=<id>`; `AppModel.openLink` reads the group). A Theo that
    /// doesn't know the query opens the field on the page in front.
    static func addTask(toGroup id: UUID) -> URL {
        URL(string: "theo://quick-entry?" + addGroupQuery + "=" + id.uuidString) ?? quickEntry
    }

    /// The group such a link names; nil for any other link.
    static func groupToAdd(_ url: URL) -> UUID? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let value = items.first(where: { $0.name == addGroupQuery })?.value else { return nil }
        return UUID(uuidString: value)
    }

    private static let addGroupQuery = "group"
}
#endif
