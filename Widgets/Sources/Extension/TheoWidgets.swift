import SwiftUI
import WidgetKit

/// Theo's widgets on iPhone, iPad and the Mac. They read the snapshot Theo writes into the
/// shared App Group (`WidgetSnapshot`). The task store isn't shared with the extension: a task
/// checked off in a widget is checked off by Theo itself (`CheckOffTaskFromWidgetIntent`).
@main
struct TheoWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        // Control Center (and on the Mac the menu bar too).
        AddToTheoControl()
        #if os(iOS)
        // Focus: Control Center's Focus Timer switch and the Lock Screen / Dynamic Island timer.
        StartFocusControl()
        FocusLiveActivity()
        PowerHoursWidget()
        #endif
        ListWidget()
        WeekWidget()
    }
}

/// "Today": small, medium, large and (iPad, Mac) extra large on the Home Screen and the Mac
/// desktop, and on iPhone and iPad also circular, rectangular and inline on the Lock Screen.
struct TodayWidget: Widget {
    // One body per platform, each a single expression (no #if inside the body).
    #if os(iOS)
    var body: some WidgetConfiguration {
        // A Mac with Theo has its own "Today" widget: the iPhone's isn't offered there as well
        // (two alike, and the copy's button would run on the phone).
        configuration
            .disfavoredLocations([.iPhoneWidgetsOnMac], for: [.systemSmall, .systemMedium, .systemLarge])
    }
    #else
    var body: some WidgetConfiguration {
        configuration
    }
    #endif

    private var configuration: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.todayKind, provider: TodayWidgetProvider()) { entry in
            TodayWidgetEntryView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetBackdrop(accent: WidgetStyle.accent(entry.accent))
                }
                // The ring and the Power Hours bar in the accent chosen in Theo.
                .environment(\.theoWidgetAccent, WidgetStyle.accent(entry.accent))
                // Theo on an empty or all-done day, unless it's set to Quiet in Theo.
                .environment(\.theoWidgetShowsBuddy, WidgetStyle.showsBuddy(entry.buddy))
        }
        .configurationDisplayName("Today")
        .description("What's open on today's plan, the Power Hours left and what's next.")
        .supportedFamilies(TodayWidget.families)
    }

    /// Extra large shows today and tomorrow side by side: on iPad (iPhone doesn't offer it)
    /// and the Mac desktop.
    private static var families: [WidgetFamily] {
        #if os(iOS)
        return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline]
        #else
        return [.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge]
        #endif
    }
}

struct TodayWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayWidgetEntry

    var body: some View {
        #if os(iOS)
        if TodayWidgetEntryView.isAccessory(family) {
            accessory
                .widgetURL(accessoryLink)
        } else {
            system
        }
        #else
        system
        #endif
    }

    private var system: some View {
        TodayWidgetView(page: entry.page, size: TodayWidgetEntryView.size(for: family), now: entry.date, tomorrow: entry.tomorrow)
    }

    private static func size(for family: WidgetFamily) -> TodayWidgetSize {
        switch family {
        case .systemMedium: return .medium
        case .systemLarge: return .large
        case .systemExtraLarge: return .extraLarge
        default: return .small
        }
    }

    #if os(iOS)
    private static func isAccessory(_ family: WidgetFamily) -> Bool {
        family == .accessoryCircular || family == .accessoryRectangular || family == .accessoryInline
    }

    @ViewBuilder
    private var accessory: some View {
        switch family {
        case .accessoryCircular: TodayCircularView(page: entry.page)
        case .accessoryRectangular: TodayRectangularView(page: entry.page, tomorrow: entry.tomorrow, now: entry.date)
        default: TodayInlineView(page: entry.page)
        }
    }

    /// Where a tap on the Lock Screen leads: the rectangular one, in the hour before a task due
    /// at a set time, opens that task (as on the watch); otherwise Today.
    private var accessoryLink: URL {
        if family == .accessoryRectangular, let page = entry.page, let line = WidgetStyle.timedNext(page, at: entry.date) {
            return WidgetLinks.task(line.id)
        }
        return WidgetLinks.today
    }
    #endif
}

/// "Add to Theo". iPhone and iPad: Control Center, the Lock Screen's controls and the Action
/// button open Theo with the cursor in the new-task field. Mac (macOS 26): Control Center and
/// the menu bar open the floating Quick Add panel, also when Theo isn't running.
struct AddToTheoControl: ControlWidget {
    // One body per platform, each a single expression (no #if inside the body).
    #if os(macOS)
    var body: some ControlWidgetConfiguration {
        configuration
            .description("Opens Quick Add to type a new task, wherever you are.")
    }
    #else
    var body: some ControlWidgetConfiguration {
        configuration
            .description("Opens Theo with the cursor in the new-task field.")
    }
    #endif

    private var configuration: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TheoAddTask") {
            ControlWidgetButton(action: AddToTheoIntent()) {
                Label("Add to Theo", systemImage: "plus.circle.fill")
            }
        }
        .displayName("Add to Theo")
    }
}
