import SwiftUI
import WidgetKit

/// One moment of the "This Week" widget.
struct WeekWidgetEntry: TimelineEntry {
    let date: Date
    /// Seven days from the entry's day on; nil before Theo has written them (or once the
    /// snapshot is for a day that's over).
    let days: [WidgetSnapshot.WeekDay]?
    var usual: Double = 0
    /// The accent chosen in Theo (nil is Theo Blue, the standard).
    var accent: String? = nil
}

/// Reads the days ahead from Theo's snapshot (`WidgetSnapshot.week`): an entry for now and one
/// for when the next logical day starts, so the week moves on by a day even when Theo doesn't
/// run then. Theo reloads the widgets whenever it writes.
struct WeekWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> WeekWidgetEntry {
        WeekWidgetProvider.sample(at: Date())
    }

    func getSnapshot(in context: Context, completion: @escaping (WeekWidgetEntry) -> Void) {
        let now = Date()
        var entry = WeekWidgetProvider.entries(for: WidgetSnapshot.load(), now: now).first
            ?? WeekWidgetEntry(date: now, days: nil)
        // The system's widget gallery shows a sample week until Theo has written its own.
        if entry.days == nil && context.isPreview {
            entry = WeekWidgetProvider.sample(at: now)
        }
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WeekWidgetEntry>) -> Void) {
        let now = Date()
        let entries = WeekWidgetProvider.entries(for: WidgetSnapshot.load(), now: now)
        // Its entries already reach the next day; Theo reloads it whenever it writes.
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(3 * 3600))))
    }

    static func entries(for snapshot: WidgetSnapshot?, now: Date) -> [WeekWidgetEntry] {
        guard let snapshot, let week = snapshot.week else { return [WeekWidgetEntry(date: now, days: nil)] }
        let dates = [now] + [snapshot.today.dayEnd].filter { $0 > now }
        return dates.map { date in
            // The days from the entry's own day on (the snapshot's first day may be over).
            let days = snapshot.page(at: date).map { page in
                Array(week.filter { $0.dayStart >= page.dayStart }.prefix(WeekWidgetView.dayCount))
            }
            return WeekWidgetEntry(date: date, days: days, usual: snapshot.usualPowerHours ?? 0, accent: snapshot.accent)
        }
    }

    /// A made-up week for the placeholder and the system's widget gallery.
    static func sample(at now: Date) -> WeekWidgetEntry {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let hours: [Double] = [3.5, 2, 5, 1.5, 2.5, 0, 0.5]
        let days = hours.indices.map { offset -> WidgetSnapshot.WeekDay in
            let value = hours[offset]
            return WidgetSnapshot.WeekDay(
                dayStart: calendar.date(byAdding: .day, value: offset, to: start) ?? start,
                open: value > 0 ? Int(value * 2) : 0,
                powerHours: value,
                isOver: value > 3.9
            )
        }
        return WeekWidgetEntry(date: now, days: days, usual: 3)
    }
}

/// "This Week": medium on the Home Screen and the Mac desktop.
struct WeekWidget: Widget {
    // One body per platform, each a single expression (no #if inside the body).
    #if os(iOS)
    var body: some WidgetConfiguration {
        // A Mac with Theo has its own "This Week" widget: the iPhone's isn't offered there too.
        configuration
            .disfavoredLocations([.iPhoneWidgetsOnMac], for: [.systemMedium])
    }
    #else
    var body: some WidgetConfiguration {
        configuration
    }
    #endif

    private var configuration: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.weekKind, provider: WeekWidgetProvider()) { entry in
            WeekWidgetView(days: entry.days, usual: entry.usual)
                .containerBackground(for: .widget) {
                    WidgetBackdrop(accent: WidgetStyle.accent(entry.accent))
                }
                .environment(\.theoWidgetAccent, WidgetStyle.accent(entry.accent))
        }
        .configurationDisplayName("This Week")
        .description("The Power Hours planned for each of the next seven days, next to a usual day.")
        .supportedFamilies([.systemMedium])
    }
}
