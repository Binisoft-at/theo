import SwiftUI
import WidgetKit

#if os(iOS) || os(watchOS)
// Lock Screen (iPhone, iPad) and watch face. These families draw in one colour on the Lock
// Screen and tinted faces, so they rely on shape and text, not on colour.

/// The count still to do in a ring that fills as the day gets done; a check once everything
/// planned is done.
struct TodayCircularView: View {
    let page: WidgetSnapshot.Page?

    var body: some View {
        if let page {
            Gauge(value: WidgetStyle.progress(page)) {
                Image(systemName: "sun.max.fill")
            } currentValueLabel: {
                if page.open == 0 && (page.plannedDone ?? page.done) > 0 {
                    Image(systemName: "checkmark")
                        .fontWeight(.bold)
                } else {
                    Text("\(page.open)")
                        .fontDesign(.rounded)
                        .contentTransition(.numericText(value: Double(page.open)))
                }
            }
            .gaugeStyle(.accessoryCircularCapacity)
            .widgetAccentable()
            .accessibilityLabel(WidgetStyle.spokenSummary(page))
        } else {
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: "sun.max.fill")
                    .font(.title3)
            }
            .accessibilityLabel(WidgetStyle.noSnapshotText)
        }
    }
}

/// "☀ 3 to do · 2,5 PH left" and the next task underneath (in the hour before a task due at a
/// set time, that one), with its time when it has one today. On the iPhone's Lock Screen the
/// round button in front checks it off; the watch lists the next two, one line each, and hides
/// their titles when the watch hides complication data (locked, or wrist down). In the evening,
/// once today's plan is done, both name tomorrow's plan and its first task, as the iPhone's
/// other widgets list tomorrow then.
struct TodayRectangularView: View {
    let page: WidgetSnapshot.Page?
    /// Tomorrow's page while `page` is today's (`TodayWidgetEntry.tomorrow`).
    var tomorrow: WidgetSnapshot.Page? = nil
    /// The moment shown (the timeline entry's date).
    var now: Date = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(WidgetStyle.summary(page), systemImage: "sun.max.fill")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .widgetAccentable()
                .accessibilityLabel(WidgetStyle.spokenSummary(page))
            tasks
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var tasks: some View {
        if let page, let line = WidgetStyle.next(page, at: now) {
            #if os(iOS)
            checkLine(line, page: page)
            #else
            VStack(alignment: .leading, spacing: 0) {
                TodayWatchTaskLine(line: line, day: page.dayStart)
                ForEach(Array(WidgetStyle.nextLines(page, at: now, count: 2).dropFirst())) { other in
                    TodayWatchTaskLine(line: other, day: page.dayStart)
                }
            }
            .font(.body)
            #endif
        } else {
            // Three lines in all: the headline ("All planned done"), tomorrow's count, its first task.
            if let page, let later = WidgetStyle.tomorrowToShow(page, tomorrow: tomorrow), let first = WidgetStyle.next(later) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Image(systemName: "moon.zzz.fill")) Tomorrow · \(later.open) planned")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    #if os(watchOS)
                    TodayWatchTaskLine(line: first, day: later.dayStart)
                    #else
                    Text(TodayRectangularView.text(first, day: later.dayStart))
                        .lineLimit(1)
                    #endif
                }
                .font(.body)
            } else {
                emptyText
            }
        }
    }

    #if os(iOS)
    /// The next task with the round button in front. A task with open steps listed under it
    /// names its first step after it ("!!! Finish the report › Write the summary"), and the
    /// button checks off only that step, not the steps the Lock Screen doesn't show
    /// (`WidgetStyle.firstOpenStep`). One whose steps are folded on Today gets the steps mark
    /// instead of the button (`Line.hidesSteps`).
    private func checkLine(_ line: WidgetSnapshot.Line, page: WidgetSnapshot.Page) -> some View {
        let step = WidgetStyle.firstOpenStep(of: line, in: page.lines)
        return HStack(alignment: .top, spacing: 0) {
            if step.hidesSteps == true {
                TodayStepsMark(line: step)
            } else {
                TodayCheckButton(line: step, day: page.dayStart)
            }
            Text(TodayRectangularView.text(line, step: step, day: page.dayStart))
                .font(.body)
                .lineLimit(2)
        }
    }
    #endif

    /// Nothing planned is open: what's done or waiting, or how to start.
    private var emptyText: some View {
        Text(page.map { WidgetStyle.emptyDetail($0) } ?? WidgetStyle.noSnapshotText)
            .font(.body)
            .lineLimit(2)
            .accessibilityLabel(WidgetStyle.spoken(page.map { WidgetStyle.emptyDetail($0) } ?? WidgetStyle.noSnapshotText))
    }

    /// "!! Call the plumber · 16:00".
    static func text(_ line: WidgetSnapshot.Line, day: Date) -> String {
        let title = WidgetStyle.titleWithMarks(line)
        guard let time = WidgetStyle.timeOnDay(line, day: day) else { return title }
        return title + " · " + time
    }

    /// "!!! Finish the report › Write the summary · 16:00": a task and the step under it that its
    /// button checks off (just the task when that's the task itself).
    static func text(_ line: WidgetSnapshot.Line, step: WidgetSnapshot.Line, day: Date) -> String {
        guard step.id != line.id else { return text(line, day: day) }
        let title = WidgetStyle.titleWithMarks(line) + " › " + step.title
        guard let time = WidgetStyle.timeOnDay(line, day: day) else { return title }
        return title + " · " + time
    }
}

#if os(watchOS)
/// One task on the watch's rectangular complication: a small circle (watch complications
/// aren't buttons), the title on one line and its time today, which stays whole when a long
/// title is cut short. The title is hidden while the watch hides complication data.
struct TodayWatchTaskLine: View {
    let line: WidgetSnapshot.Line
    let day: Date

    var body: some View {
        HStack(spacing: 4) {
            // A step (the task above it is its parent) gets the step arrow, as the iPhone
            // indents it: two circles would read as two separate tasks.
            Image(systemName: line.depth > 0 ? "arrow.turn.down.right" : (line.isPlanned ? "circle" : "circle.dashed"))
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(WidgetStyle.titleWithMarks(line))
                .lineLimit(1)
                .accessibilityLabel(line.depth > 0 ? "Step, " + WidgetStyle.titleWithMarks(line) : WidgetStyle.titleWithMarks(line))
                .privacySensitive()
            if let time = WidgetStyle.timeOnDay(line, day: day) {
                Text(time)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}
#endif

/// One line above the clock: "3 to do · 2,5 PH left", or "3 to do" where that doesn't fit.
struct TodayInlineView: View {
    let page: WidgetSnapshot.Page?

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Label(WidgetStyle.summary(page), systemImage: "sun.max.fill")
            Label(WidgetStyle.shortSummary(page), systemImage: "sun.max.fill")
        }
        .accessibilityLabel(WidgetStyle.spokenSummary(page))
    }
}
#endif
