import SwiftUI
import WidgetKit

#if os(iOS)
/// "Power Hours" on the Lock Screen of iPhone and iPad: how much of today's Power Hours is
/// done, as a ring, a bar or one line. It reads the same snapshot and timeline as "Today"
/// (`TodayWidgetProvider`), so the two can sit side by side.
struct PowerHoursWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.powerHoursKind, provider: TodayWidgetProvider()) { entry in
            PowerHoursWidgetEntryView(entry: entry)
                .widgetURL(WidgetLinks.today)
                .containerBackground(for: .widget) {
                    WidgetBackdrop(accent: WidgetStyle.accent(entry.accent))
                }
        }
        .configurationDisplayName("Power Hours")
        .description("How many of today's Power Hours are done.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct PowerHoursWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayWidgetEntry

    var body: some View {
        switch family {
        case .accessoryRectangular: PowerHoursRectangularView(page: entry.page)
        case .accessoryInline: PowerHoursInlineView(page: entry.page)
        default: PowerHoursCircularView(page: entry.page)
        }
    }
}
#endif
