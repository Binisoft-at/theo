import SwiftUI
import WidgetKit

/// Theo's complications on the watch face and in the Smart Stack. They read the snapshot the
/// watch app writes into the App Group on the watch (`WidgetSnapshotWriter`, from the watch's
/// own copy of the tasks), so they work without the iPhone nearby. When the iPhone changes
/// something first, it also hands the watch its own snapshot (`PhoneWatchLink`), which the face
/// shows until iCloud has caught the watch up (`PhoneSnapshot`). While a focus timer started on
/// the watch runs, Today counts it down instead (`FocusOnFace`).
@main
struct TheoWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        TodayComplication()
        PowerHoursComplication()
    }
}

struct TodayComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.todayKind, provider: WatchTodayProvider()) { entry in
            TodayComplicationView(entry: entry)
                // Only the Smart Stack draws it (faces take it away): a soft wash of the accent,
                // so Theo's card stands out like Today's.
                .containerBackground(for: .widget) {
                    TodaySmartStackBackground(accent: WidgetStyle.accent(entry.accent))
                }
        }
        .configurationDisplayName("Today")
        .description("What's open on today's plan and what's next, or the focus timer while it runs.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

/// Today's timeline as everywhere (`TodayWidgetProvider`), with a focus timer started on the
/// watch laid over it (`FocusOnFace`): every moment until the timer ends counts it down and
/// matters most in the Smart Stack, and one more at its end brings the day back, also when Theo
/// isn't running then. A paused timer stays until Theo resumes or stops it (each reloads).
struct WatchTodayProvider: TimelineProvider {
    private let base = TodayWidgetProvider()

    func placeholder(in context: Context) -> TodayWidgetEntry {
        base.placeholder(in: context)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetEntry) -> Void) {
        base.getSnapshot(in: context) { entry in
            completion(WatchTodayProvider.overlay([entry], focus: FocusOnFace.load(), now: entry.date).first ?? entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.load()
        let day = TodayWidgetProvider.entries(for: snapshot, now: now)
        let entries = WatchTodayProvider.overlay(day, focus: FocusOnFace.load(), now: now)
        // Theo reloads this kind for every change and every timer change: the day's own
        // safety net (six hours here) is enough.
        completion(Timeline(entries: entries, policy: .after(TodayWidgetProvider.reloadDate(for: snapshot, now: now))))
    }

    /// `entries` (in time order, the first at `now`) with the timer laid over them.
    static func overlay(_ entries: [TodayWidgetEntry], focus: FocusOnFace?, now: Date) -> [TodayWidgetEntry] {
        guard let focus else { return entries }
        if focus.pausedRemaining != nil {
            return entries.map { $0.showing(focus, relevance: $0.relevance) }
        }
        // Ran out while Theo wasn't running: the day, until Theo books it and removes the file.
        guard focus.end > now else { return entries }
        let before = entries.filter { $0.date < focus.end }
        let after = entries.filter { $0.date >= focus.end }
        guard let last = before.last else { return entries }
        var result = before.map { entry in
            entry.showing(focus, relevance: TimelineEntryRelevance(score: 100, duration: focus.end.timeIntervalSince(entry.date)))
        }
        if after.first?.date != focus.end {
            result.append(TodayWidgetEntry(date: focus.end, page: last.page, tomorrow: last.tomorrow,
                                           accent: last.accent, relevance: last.relevance))
        }
        return result + after
    }
}

private extension TodayWidgetEntry {
    /// The same moment, counting `focus` down.
    func showing(_ focus: FocusOnFace, relevance: TimelineEntryRelevance?) -> TodayWidgetEntry {
        var copy = self
        copy.focus = focus
        copy.relevance = relevance
        return copy
    }
}

struct TodayComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodayWidgetEntry

    var body: some View {
        Group {
            if let focus = entry.focus {
                WatchFocusFaceView(focus: focus)
            } else {
                switch family {
                case .accessoryRectangular: TodayRectangularView(page: entry.page, tomorrow: entry.tomorrow, now: entry.date)
                case .accessoryInline: TodayInlineView(page: entry.page)
                case .accessoryCorner: TodayCornerView(page: entry.page, now: entry.date)
                default: TodayCircularView(page: entry.page)
                }
            }
        }
        .widgetURL(link)
    }

    /// Where a tap goes: the timer while one runs; the task the rectangle or the corner names
    /// in the hour before its time ("At 16:00"), to its details; Today otherwise.
    private var link: URL {
        if entry.focus != nil { return WatchFocusFaceView.link }
        if family == .accessoryRectangular || family == .accessoryCorner, let page = entry.page,
           let line = WidgetStyle.timedNext(page, at: entry.date) {
            return WidgetLinks.task(line.id)
        }
        return WidgetLinks.today
    }
}

/// A focus timer running on the watch, on the face and in the Smart Stack: the time left,
/// counted down by the system (right in Always On, without a reload), as a ring that empties
/// in a circle, along a corner and above the clock, and with the task in a rectangle. Paused,
/// the time left stands still. The title is hidden while the watch hides complication data.
struct WatchFocusFaceView: View {
    /// Where a tap goes: the timer (`TheoLink.focus`, read by `WatchRootView`).
    static let link = URL(string: "theo://focus")!

    @Environment(\.widgetFamily) private var family
    let focus: FocusOnFace

    /// The whole session, so the ring's full circle is all of it (five more minutes included).
    private var span: ClosedRange<Date> {
        focus.end.addingTimeInterval(-max(0, focus.total))...focus.end
    }

    /// "12:30" counting down, or "Paused · 12:30".
    private var time: Text {
        if let left = focus.pausedRemaining {
            return Text("Paused · " + Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
        }
        return Text(timerInterval: span, countsDown: true)
    }

    private var symbol: String {
        focus.pausedRemaining == nil ? "timer" : "pause.fill"
    }

    /// For VoiceOver, where the ring and the corner only draw the time: "Focus, ends 16:30",
    /// or "Focus paused, 12:30 left".
    private var spokenFocus: String {
        if let left = focus.pausedRemaining {
            return "Focus paused, " + Duration.seconds(left).formatted(.time(pattern: .minuteSecond)) + " left"
        }
        return "Focus, ends " + focus.end.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        switch family {
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Label("Focus", systemImage: "timer")
                    .font(.headline)
                    .widgetAccentable()
                time
                    .font(.body)
                    .monospacedDigit()
                    .lineLimit(1)
                Text(focus.title)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .privacySensitive()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryInline:
            Label {
                time
            } icon: {
                Image(systemName: "timer")
            }
        case .accessoryCorner:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .widgetAccentable()
            }
            .widgetLabel {
                time
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenFocus)
        default:
            circular
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(spokenFocus)
        }
    }

    /// The ring empties as the time runs (the system draws it); paused, it stands still.
    @ViewBuilder
    private var circular: some View {
        if let left = focus.pausedRemaining {
            Gauge(value: focus.total > 0 ? min(1, max(0, left / focus.total)) : 0) {
                Image(systemName: "timer")
            } currentValueLabel: {
                Image(systemName: "pause.fill")
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
        } else {
            ZStack {
                ProgressView(timerInterval: span, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .progressViewStyle(.circular)
                .widgetAccentable()
                Image(systemName: "timer")
                    .font(.title3.weight(.semibold))
            }
        }
    }
}

/// "Power Hours": how much of today's Power Hours is done, as a ring, a bar, one line or a
/// curved gauge in a corner. Same snapshot and timeline as "Today", to sit beside it on a face;
/// in the Smart Stack it leaves the busy moments to Today (`WatchPowerHoursProvider`).
struct PowerHoursComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetLinks.powerHoursKind, provider: WatchPowerHoursProvider()) { entry in
            PowerHoursComplicationView(entry: entry)
                .widgetURL(WidgetLinks.today)
                .containerBackground(for: .widget) {
                    TodaySmartStackBackground(accent: WidgetStyle.accent(entry.accent))
                }
        }
        .configurationDisplayName("Power Hours")
        .description("How many of today's Power Hours are done.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

/// Today's timeline (`TodayWidgetProvider`) for the Power Hours card, which matters less in the
/// Smart Stack: only Today names the task coming up ("At 16:00") or the morning's first, so the
/// card's scores stop at `scoreCap` and the stack brings up Today at those moments.
struct WatchPowerHoursProvider: TimelineProvider {
    private let base = TodayWidgetProvider()
    /// The most the card ever matters (Today: 80 before a timed task, 50 in the morning).
    static let scoreCap: Float = 20

    func placeholder(in context: Context) -> TodayWidgetEntry {
        base.placeholder(in: context)
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetEntry) -> Void) {
        base.getSnapshot(in: context, completion: completion)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetEntry>) -> Void) {
        base.getTimeline(in: context) { timeline in
            let entries = timeline.entries.map { entry -> TodayWidgetEntry in
                var copy = entry
                copy.relevance = entry.relevance.map {
                    TimelineEntryRelevance(score: min($0.score, WatchPowerHoursProvider.scoreCap), duration: $0.duration)
                }
                return copy
            }
            completion(Timeline(entries: entries, policy: timeline.policy))
        }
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
        // Short words: the curved label holds about a dozen characters.
        if page.open == 0 { return WidgetStyle.cornerEmpty(page) }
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
                .accessibilityLabel(WidgetStyle.spoken(label))
        }
    }
}
