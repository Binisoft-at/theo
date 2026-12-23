import SwiftUI
import WidgetKit

#if os(iOS) || os(macOS)
/// "This Week" on the Home Screen or the Mac desktop: today and the six days after it, each a
/// bar of the Power Hours planned for it, against a dashed line at a usual day (Plan's "A usual
/// day"). A day that's clearly more than usual is orange, as on Plan. A tap on a day's column
/// opens that day on Today, anywhere else Plan. The background comes from the widget
/// (`containerBackground`), so it's left out here.
struct WeekWidgetView: View {
    /// Days the widget shows.
    static let dayCount = 7

    /// The days to show, today first; nil before Theo has written them.
    let days: [WidgetSnapshot.WeekDay]?
    /// A usual day's Power Hours (0: not enough history yet).
    let usual: Double

    var body: some View {
        content
            .widgetURL(WidgetLinks.plan)
    }

    @ViewBuilder
    private var content: some View {
        if let days, !days.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                WeekWidgetHeader(usual: usual, days: days)
                WeekWidgetChart(days: days, usual: usual)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: "calendar")
                    .font(.title2)
                    .foregroundStyle(WidgetTint.planned)
                    .widgetAccentable()
                    .accessibilityHidden(true)
                Spacer(minLength: 0)
                Text("This Week")
                    .font(.headline)
                Text("Open Theo to see your week here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

/// "📅 This Week" and, on the right, "A usual day ~1,5 PH" (or what the week holds while
/// there's no usual day yet).
struct WeekWidgetHeader: View {
    let usual: Double
    let days: [WidgetSnapshot.WeekDay]

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "calendar")
                .foregroundStyle(WidgetTint.planned)
                .widgetAccentable()
                .accessibilityHidden(true)
            Text("This Week")
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(note)
                .font(.caption.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .invalidatableContent()
                .accessibilityLabel(WidgetStyle.spoken(note))
        }
    }

    private var note: String {
        if usual > 0 { return "A usual day ~" + WidgetStyle.powerHours(WeekWidgetChart.typical(usual)) }
        let total = days.reduce(0) { $0 + $1.powerHours }
        return total > 0 ? WidgetStyle.powerHours(total) + " planned" : "Nothing planned yet"
    }
}

/// Seven columns: a bar of the day's planned Power Hours (at least a stub), the weekday under
/// it ("Today" for today, on the accent) and the day's figure: its Power Hours, or its task
/// count when they have no estimates, as on Plan's day strip. The dashed line is a usual day.
struct WeekWidgetChart: View {
    @Environment(\.theoWidgetAccent) private var accent
    /// On tinted and clear Home Screens every bar takes the one tint, so orange can't mark a
    /// fuller day there: the usual days' bars step back instead and its figure is bold.
    @Environment(\.widgetRenderingMode) private var renderingMode
    let days: [WidgetSnapshot.WeekDay]
    let usual: Double

    /// A usual day rounded to a quarter of an hour, as Plan shows it.
    static func typical(_ usual: Double) -> Double {
        let quarter = (usual * 4).rounded() / 4
        return quarter > 0 ? quarter : usual
    }

    /// What the full height stands for: a little over a usual day, or the fullest day.
    private var scale: Double {
        let fullest = days.map(\.powerHours).max() ?? 0
        return max(usual * 1.5, fullest, 1)
    }

    var body: some View {
        VStack(spacing: 4) {
            bars
                .frame(maxHeight: .infinity)
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    label(day, isToday: index == 0)
                        .frame(maxWidth: .infinity)
                }
            }
            // The columns' links over them say the same.
            .accessibilityHidden(true)
        }
        // Each column opens its day on Today, so an orange day is one tap away.
        .overlay {
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    // A drawn shape, not Color.clear: a link with nothing drawn may lose its tap in
                    // the archived widget, and the tap would fall through to Plan.
                    Link(destination: WidgetLinks.day(day.dayStart)) {
                        Rectangle()
                            .fill(Color.white.opacity(0.001))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(index == 0 ? "Today" : day.dayStart.formatted(.dateTime.weekday(.wide)))
                    .accessibilityValue(spoken(day))
                }
            }
        }
    }

    /// The bars, bottom-aligned, with the usual day's dashed line across them.
    private var bars: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                        Capsule()
                            .fill(color(day))
                            .frame(width: 12, height: barHeight(day, in: height))
                            .opacity(renderingMode == .accented && !day.isOver && day.powerHours > 0 ? 0.4 : 1)
                            .widgetAccentable()
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                if usual > 0 {
                    let y = height - height * CGFloat(min(1, usual / scale))
                    Path { path in
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                    .stroke(Color.secondary.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func barHeight(_ day: WidgetSnapshot.WeekDay, in height: CGFloat) -> CGFloat {
        guard day.powerHours > 0 else { return 4 }
        return max(6, height * CGFloat(min(1, day.powerHours / scale)))
    }

    /// Orange when clearly more than a usual day (as on Plan), else Power Hours' teal; a day
    /// with nothing planned keeps a faint stub.
    private func color(_ day: WidgetSnapshot.WeekDay) -> Color {
        if day.powerHours <= 0 { return Color.secondary.opacity(0.25) }
        return day.isOver ? Color.orange : WidgetTint.powerHours
    }

    private func label(_ day: WidgetSnapshot.WeekDay, isToday: Bool) -> some View {
        VStack(spacing: 1) {
            Text(isToday ? "Today" : day.dayStart.formatted(.dateTime.weekday(.abbreviated)))
                .font(.caption2.weight(isToday ? .bold : .semibold))
                .foregroundStyle(isToday ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, isToday ? 4 : 0)
                .background {
                    if isToday {
                        Capsule()
                            .fill(accent.opacity(0.3))
                    }
                }
            Text(figure(day))
                .font(.caption2)
                .fontWeight(renderingMode == .accented && day.isOver ? Font.Weight.bold : nil)
                .fontDesign(.rounded)
                .monospacedDigit()
                .foregroundStyle(day.isOver ? Color.orange : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .invalidatableContent()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isToday ? "Today" : day.dayStart.formatted(.dateTime.weekday(.wide)))
        .accessibilityValue(spoken(day))
    }

    /// "2,5" (Power Hours), "3" (tasks without estimates), or a blank keeping the row's height.
    private func figure(_ day: WidgetSnapshot.WeekDay) -> String {
        if day.powerHours > 0 { return WidgetStyle.hours(day.powerHours) }
        return day.open > 0 ? "\(day.open)" : " "
    }

    private func spoken(_ day: WidgetSnapshot.WeekDay) -> String {
        let tasks = day.open == 1 ? "1 task" : "\(day.open) tasks"
        var text = tasks + ", " + WidgetStyle.spokenHours(day.powerHours)
        if day.isOver { text += ", more than a usual day" }
        return text
    }
}
#endif
