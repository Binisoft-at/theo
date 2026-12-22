import SwiftUI
import WidgetKit

/// Theo's complications on the watch face and in the Smart Stack. They read the snapshot the
/// watch app writes into the App Group on the watch (`WidgetSnapshotWriter`, from the watch's
/// own copy of the tasks), so they work without the iPhone nearby. When the iPhone changes
/// something first, it also hands the watch its own snapshot (`PhoneWatchLink`), which the face
/// shows until iCloud has caught the watch up (`PhoneSnapshot`).
@main
struct TheoWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayComplication()
        PowerHoursComplication()
    }
}

struct TodayComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.todayKind, provider: TodayWidgetProvider()) { entry in
            TodayComplicationView(entry: entry)
                .widgetURL(WidgetLinks.today)
                // Only the Smart Stack draws it (faces take it away): a soft wash of the accent,
                // so Theo's card stands out like Today's.
                .containerBackground(for: .widget) {
                    TodaySmartStackBackground(accent: WidgetStyle.accent(entry.accent))
                }
        }
        .configurationDisplayName("Today")
        .description("What's open on today's plan and what's next.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct TodayComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayWidgetEntry

    var body: some View {
        switch family {
        case .accessoryRectangular: TodayRectangularView(page: entry.page, now: entry.date)
        case .accessoryInline: TodayInlineView(page: entry.page)
        case .accessoryCorner: TodayCornerView(page: entry.page, now: entry.date)
        default: TodayCircularView(page: entry.page)
        }
    }
}

/// "Power Hours": how much of today's Power Hours is done, as a ring, a bar, one line or a
/// curved gauge in a corner. Same snapshot and timeline as "Today", to sit beside it on a face.
struct PowerHoursComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.powerHoursKind, provider: TodayWidgetProvider()) { entry in
            PowerHoursComplicationView(entry: entry)
                .widgetURL(WidgetLinks.today)
                .containerBackground(for: .widget) {
                    TodaySmartStackBackground(accent: WidgetStyle.accent(entry.accent))
                }
        }
        .configurationDisplayName("Power Hours")
        .description("How much of today's Power Hours is done.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct PowerHoursComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayWidgetEntry

    var body: some View {
        switch family {
        case .accessoryRectangular: PowerHoursRectangularView(page: entry.page)
        case .accessoryInline: PowerHoursInlineView(page: entry.page)
        case .accessoryCorner: PowerHoursCornerView(page: entry.page)
        default: PowerHoursCircularView(page: entry.page)
        }
    }
}

/// The Smart Stack card's ground: the accent, fading from the top corner.
struct TodaySmartStackBackground: View {
    let accent: Color

    var body: some View {
        LinearGradient(
            colors: [accent.opacity(0.45), accent.opacity(0.15)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

/// A watch face corner: the count still to do, with the Power Hours left curving along the
/// edge, or in the hour before a task due at a set time, that time ("At 16:00"; no title, the
/// corner is short and always visible).
struct TodayCornerView: View {
    let page: WidgetSnapshot.Page?
    /// The moment shown (the timeline entry's date).
    var now: Date = Date()

    private var count: String {
        guard let page else { return "–" }
        return "\(page.open)"
    }

    private var label: String {
        guard let page else { return "Open Theo" }
        if let due = WidgetStyle.timedNext(page, at: now)?.due { return "At " + WidgetStyle.time(due) }
        if page.open == 0 { return WidgetStyle.emptyTitle(page) }
        if page.powerHoursLeft > 0 { return WidgetStyle.powerHours(page.powerHoursLeft) + " left" }
        return "to do today"
    }

    var body: some View {
        ZStack {
            AccessoryWidgetBackground()
            Text(count)
                .font(.title3.weight(.bold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .widgetAccentable()
        }
        .widgetLabel {
            Text(label)
        }
    }
}
