import AppIntents
import SwiftUI
import WidgetKit

// The "List" widget (iPhone, iPad, Mac): one group's open tasks, the group chosen in Edit
// Widget. The groups come from the file Theo writes into the App Group (`WidgetLists`): the
// extension never opens the task store. Only the extension knows these types, so the app's
// Shortcuts don't offer a second kind of group.

/// A group as Edit Widget offers it.
struct WidgetListEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "List")
    static let defaultQuery = WidgetListQuery()

    let id: UUID
    let name: String
    /// "Work › Clients" for a subgroup; the name for a top-level group.
    let path: String
    let symbol: String

    init(_ item: WidgetLists.Item) {
        id = item.id
        name = item.name
        path = item.path
        symbol = item.symbol ?? "list.bullet"
    }

    var displayRepresentation: DisplayRepresentation {
        if path == name {
            return DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
        }
        return DisplayRepresentation(title: "\(name)", subtitle: "\(path)", image: .init(systemName: symbol))
    }
}

/// The groups from Theo's last list file, in the sidebar's order.
struct WidgetListQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [WidgetListEntity] {
        let lists = WidgetLists.load()
        return identifiers.compactMap { id -> WidgetListEntity? in
            guard let item = lists?.list(id: id) else { return nil }
            return WidgetListEntity(item)
        }
    }

    func suggestedEntities() async throws -> [WidgetListEntity] {
        (WidgetLists.load()?.lists ?? []).map { WidgetListEntity($0) }
    }

    /// A new widget starts with the first group (the user picks another in Edit Widget).
    func defaultResult() async -> WidgetListEntity? {
        WidgetLists.load()?.lists.first.map { WidgetListEntity($0) }
    }
}

/// Edit Widget: which group the widget shows.
struct ListWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "List"
    static let description = IntentDescription("Choose the group the widget shows.")

    @Parameter(title: "List")
    var list: WidgetListEntity?

    init() {}
}

/// One moment of the "List" widget.
struct ListWidgetEntry: TimelineEntry {
    let date: Date
    let state: ListWidgetState
    /// The accent chosen in Theo (nil is Theo Blue, the standard).
    var accent: String? = nil
    /// The buddy setting in Theo (`WidgetLists.buddy`): "quiet" leaves the figure out.
    var buddy: String? = nil
    /// The start of Theo's day the deadlines are read against ("New day starts at", 4:00 by
    /// default), as on Today and the Today widget; nil: the entry's date.
    var day: Date? = nil
}

/// Reads the group from Theo's list file: an entry for now and one for when Theo's next day
/// starts, when "Today" and "Tomorrow" by the deadlines move on. Theo's day comes from Today's
/// snapshot, so between midnight and the day's start a deadline reads as it does on Today.
/// Theo reloads the widget whenever it writes the file.
struct ListWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ListWidgetEntry {
        ListWidgetEntry(date: Date(), state: .list(ListWidgetSamples.list()))
    }

    func snapshot(for configuration: ListWidgetIntent, in context: Context) async -> ListWidgetEntry {
        var entry = ListWidgetProvider.entry(for: configuration, at: Date())
        entry.day = WidgetSnapshot.load()?.page(at: entry.date)?.dayStart
        // The system's widget gallery shows a sample group until Theo has written its own.
        if context.isPreview, case .list = entry.state {
            return entry
        }
        if context.isPreview {
            return ListWidgetEntry(date: entry.date, state: .list(ListWidgetSamples.list()), accent: entry.accent, buddy: entry.buddy)
        }
        return entry
    }

    func timeline(for configuration: ListWidgetIntent, in context: Context) async -> Timeline<ListWidgetEntry> {
        let now = Date()
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(86_400)
        let current = WidgetSnapshot.load()?.page(at: now)
        var entry = ListWidgetProvider.entry(for: configuration, at: now)
        entry.day = current?.dayStart
        // The next entry when Theo's next day begins (a page's end is the next one's start);
        // at midnight before Theo has written a snapshot.
        let next = current.map { $0.dayEnd > now ? $0.dayEnd : midnight } ?? midnight
        var later = ListWidgetEntry(date: next, state: entry.state, accent: entry.accent, buddy: entry.buddy)
        later.day = current == nil ? nil : next
        return Timeline(entries: [entry, later], policy: .atEnd)
    }

    static func entry(for configuration: ListWidgetIntent, at date: Date) -> ListWidgetEntry {
        guard let lists = WidgetLists.load() else { return ListWidgetEntry(date: date, state: .noData) }
        guard let chosen = configuration.list else {
            return ListWidgetEntry(date: date, state: .unchosen, accent: lists.accent, buddy: lists.buddy)
        }
        guard let item = lists.list(id: chosen.id) else {
            return ListWidgetEntry(date: date, state: .missing, accent: lists.accent, buddy: lists.buddy)
        }
        return ListWidgetEntry(date: date, state: .list(item), accent: lists.accent, buddy: lists.buddy)
    }
}

/// "List": small, medium and large on the Home Screen and the Mac desktop.
struct ListWidget: Widget {
    // One body per platform, each a single expression (no #if inside the body).
    #if os(iOS)
    var body: some WidgetConfiguration {
        // A Mac with Theo has its own "List" widget: the iPhone's isn't offered there as well.
        configuration
            .disfavoredLocations([.iPhoneWidgetsOnMac], for: [.systemSmall, .systemMedium, .systemLarge])
    }
    #else
    var body: some WidgetConfiguration {
        configuration
    }
    #endif

    private var configuration: some WidgetConfiguration {
        AppIntentConfiguration(kind: WidgetLists.widgetKind, intent: ListWidgetIntent.self, provider: ListWidgetProvider()) { entry in
            ListWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetBackdrop(accent: WidgetStyle.accent(entry.accent))
                }
                .environment(\.theoWidgetAccent, WidgetStyle.accent(entry.accent))
                // Theo beside an empty list, unless it's set to Quiet in Theo.
                .environment(\.theoWidgetShowsBuddy, WidgetStyle.showsBuddy(entry.buddy))
        }
        .configurationDisplayName("List")
        .description("The open tasks of one of your groups. Check them off right here.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct ListWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ListWidgetEntry

    var body: some View {
        ListWidgetView(state: entry.state, size: ListWidgetEntryView.size(for: family), now: entry.day ?? entry.date)
    }

    private static func size(for family: WidgetFamily) -> TodayWidgetSize {
        switch family {
        case .systemMedium: return .medium
        case .systemLarge: return .large
        default: return .small
        }
    }
}

/// A made-up group for the placeholder and the system's widget gallery.
enum ListWidgetSamples {
    static func list() -> WidgetLists.Item {
        let lines = [
            line("Fix the bike light", priority: 1, hours: 0.25),
            line("Order printer ink", priority: 0, hours: 0.1),
            line("Book a chimney sweep", priority: 0, hours: 0.25),
            line("Sort the winter clothes", priority: 0, hours: 0.5),
        ]
        return WidgetLists.Item(id: UUID(), name: "Home", path: "Home", color: "orange", symbol: "house.fill", open: lines.count, lines: lines)
    }

    private static func line(_ title: String, priority: Int, hours: Double) -> WidgetSnapshot.Line {
        WidgetSnapshot.Line(
            id: UUID(),
            title: title,
            due: nil,
            dueHasTime: false,
            priority: priority,
            groupName: "Home",
            groupColor: "orange",
            groupSymbol: "house.fill",
            powerHours: hours,
            isOngoing: false,
            isPlanned: true,
            depth: 0
        )
    }
}
