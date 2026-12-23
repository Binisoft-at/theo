import SwiftUI
import WidgetKit

#if os(iOS) || os(watchOS)
// "Power Hours" on the Lock Screen (iPhone, iPad) and the watch face: how much of the day's
// Power Hours is done, next to "Today", which counts tasks. These families draw in one colour
// on the Lock Screen and tinted faces, so the gauge and the figures carry it, not colour.

/// The day's Power Hours for a gauge: what's done and what's left of the plan. nil without a
/// snapshot, or when the day has no Power Hours at all.
struct PowerHoursFigures: Equatable {
    let left: Double
    let done: Double

    init?(_ page: WidgetSnapshot.Page?) {
        guard let page else { return nil }
        let left = max(0, page.powerHoursLeft)
        let done = max(0, page.powerHoursDone)
        guard left + done > 0 else { return nil }
        self.left = left
        self.done = done
    }

    /// Done and left together: what the day holds.
    var total: Double { left + done }

    /// The gauge's range, never empty.
    var range: ClosedRange<Double> { 0...max(total, 0.25) }

    /// "1,25 of 4 Power Hours done, 2,75 left", for VoiceOver.
    var spoken: String {
        WidgetStyle.hours(done) + " of " + WidgetStyle.spokenHours(total) + " done, " + WidgetStyle.hours(left) + " left"
    }
}

/// A ring that fills as the day's Power Hours get done, with the hours left in the middle.
struct PowerHoursCircularView: View {
    let page: WidgetSnapshot.Page?

    var body: some View {
        if let figures = PowerHoursFigures(page) {
            Gauge(value: figures.done, in: figures.range) {
                Image(systemName: "timer")
            } currentValueLabel: {
                Text(WidgetStyle.hours(figures.left))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: figures.left))
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Power Hours")
            .accessibilityValue(figures.spoken)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "timer")
                    .font(.title3)
                    .widgetAccentable()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WidgetStyle.powerHoursSummary(page))
        }
    }
}

/// "⏲ Power Hours", a bar of what's done, and "2,75 PH left · 1,25 done" under it.
struct PowerHoursRectangularView: View {
    let page: WidgetSnapshot.Page?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Power Hours", systemImage: "timer")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .widgetAccentable()
            if let figures = PowerHoursFigures(page) {
                Gauge(value: figures.done, in: figures.range) {
                    Text("Power Hours done")
                }
                .gaugeStyle(.accessoryLinearCapacity)
                .labelsHidden()
                .widgetAccentable()
                .accessibilityHidden(true)
                Text(WidgetStyle.powerHoursSummary(page))
                    .font(.body)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .accessibilityLabel(figures.spoken)
            } else {
                Text(WidgetStyle.powerHoursSummary(page))
                    .font(.body)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One line above the clock: "2,75 PH left · 1,25 done", or "2,75 PH left" where that doesn't
/// fit.
struct PowerHoursInlineView: View {
    let page: WidgetSnapshot.Page?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Label(WidgetStyle.powerHoursSummary(page), systemImage: "timer")
            Label(WidgetStyle.shortPowerHours(page), systemImage: "timer")
        }
        .accessibilityLabel(WidgetStyle.spoken(WidgetStyle.powerHoursSummary(page)))
    }
}

#if os(watchOS)
/// A watch face corner: the hours left in the corner, and what's done of the day's Power Hours
/// as a gauge curving along the edge (from 0 to the day's total).
struct PowerHoursCornerView: View {
    let page: WidgetSnapshot.Page?

    var body: some View {
        if let figures = PowerHoursFigures(page) {
            ZStack {
                AccessoryWidgetBackground()
                Text(WidgetStyle.hours(figures.left))
                    .font(.title3.weight(.bold))
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .widgetAccentable()
            }
            .widgetLabel {
                Gauge(value: figures.done, in: figures.range) {
                    Text("PH")
                } currentValueLabel: {
                    Text(WidgetStyle.hours(figures.done))
                } minimumValueLabel: {
                    Text("0")
                } maximumValueLabel: {
                    Text(WidgetStyle.hours(figures.total))
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Power Hours")
            .accessibilityValue(figures.spoken)
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "timer")
                    .font(.title3)
                    .widgetAccentable()
            }
            .widgetLabel {
                Text(page == nil ? "Open Theo" : "No PH planned")
                    .accessibilityLabel(Text(page == nil ? "Open Theo" : "No Power Hours planned"))
            }
        }
    }
}
#endif
#endif
