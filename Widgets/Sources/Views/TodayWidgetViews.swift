import AppIntents
import SwiftUI
import WidgetKit

#if os(iOS) || os(macOS)
/// The Home Screen / Mac desktop sizes (the widget's family without the Lock Screen ones, so
/// the app's widget gallery can draw them too).
enum TodayWidgetSize {
    case small, medium, large

    /// Tasks listed (the small one names only the next task).
    var lineLimit: Int {
        switch self {
        case .small: 1
        case .medium: 4
        case .large: 8
        }
    }
}

/// Today on the Home Screen or the Mac desktop: the open count, the Power Hours left and the
/// next tasks ranked like Today. The round button in front of a task checks it off, a tap on
/// the task opens it, anywhere else opens Today. The background comes from the widget
/// (`containerBackground`), so it's left out here.
struct TodayWidgetView: View {
    let page: WidgetSnapshot.Page?
    let size: TodayWidgetSize

    var body: some View {
        content
            .widgetURL(WidgetLinks.today)
    }

    @ViewBuilder
    private var content: some View {
        if let page {
            if size == .small {
                TodaySmallView(page: page)
            } else {
                TodayListView(page: page, size: size)
            }
        } else {
            TodayNoSnapshotView()
        }
    }
}

/// Small: the open count in a ring that fills as the day gets done, the next task and the
/// Power Hours left.
struct TodaySmallView: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                TodayCountRing(page: page)
                Spacer(minLength: 4)
                TodaySunIcon()
                    .font(.title3)
            }
            Spacer(minLength: 2)
            nextTask
            TodayFootnote(page: page)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private var nextTask: some View {
        if let line = WidgetStyle.next(page) {
            Text("Next")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 5) {
                TodayCheckButton(line: line)
                TodayTitleText(line: line, font: .subheadline.weight(.semibold), maxLines: 2)
            }
        } else {
            Text(WidgetStyle.emptyTitle(page))
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
        }
    }
}

/// Under the small widget's next task: "2,5 PH left" with Power Hours' timer, or what got done.
struct TodayFootnote: View {
    let page: WidgetSnapshot.Page

    private var text: String {
        if page.open == 0 { return WidgetStyle.emptyDetail(page) }
        if page.powerHoursLeft > 0 { return WidgetStyle.powerHours(page.powerHoursLeft) + " left" }
        return "\(page.open) open"
    }

    /// Power Hours' timer or done's check; the plain count and the empty hint go without.
    private var symbol: String? {
        if page.open == 0 { return page.done > 0 ? "checkmark" : nil }
        return page.powerHoursLeft > 0 ? "timer" : nil
    }

    private var color: Color {
        if page.open == 0 { return page.done > 0 ? WidgetTint.done : .secondary }
        return page.powerHoursLeft > 0 ? WidgetTint.powerHours : .secondary
    }

    var body: some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
                    .accessibilityHidden(true)
            }
            Text(text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.caption.weight(.semibold))
        .fontDesign(.rounded)
        .monospacedDigit()
        .foregroundStyle(color)
    }
}

/// Medium and large: a header, then the open planned tasks, then what Today's carry-over strip
/// offers (left open on an earlier day, or due without a plan) if there's room.
struct TodayListView: View {
    let page: WidgetSnapshot.Page
    let size: TodayWidgetSize

    var body: some View {
        let limit = size.lineLimit
        let planned = Array(page.lines.filter { $0.isPlanned }.prefix(limit))
        // The empty message and the "Not on today's plan" caption take a line each.
        let room = planned.isEmpty ? limit - 2 : limit - planned.count - 1
        let unplanned: [WidgetSnapshot.Line] = room > 0 ? Array(page.lines.filter { !$0.isPlanned }.prefix(room)) : []
        VStack(alignment: .leading, spacing: size == .large ? 7 : 5) {
            if size == .large {
                TodayLargeHeader(page: page)
            } else {
                TodayCompactHeader(page: page)
            }
            if planned.isEmpty {
                TodayEmptyMessage(page: page)
            }
            TodayLineList(lines: planned, day: page.dayStart)
            if !unplanned.isEmpty {
                Text("Not on today's plan")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TodayLineList(lines: unplanned, day: page.dayStart)
            }
            Spacer(minLength: 0)
            if size == .large {
                TodayMoreText(page: page, shown: planned.count)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Rows with a check-off button in front; the rest of each row opens its task
/// (`theo://task/<id>`).
struct TodayLineList: View {
    let lines: [WidgetSnapshot.Line]
    let day: Date

    var body: some View {
        ForEach(lines) { line in
            HStack(spacing: 6) {
                TodayCheckButton(line: line)
                Link(destination: WidgetLinks.task(line.id)) {
                    TodayLineRow(line: line, day: day)
                }
            }
            .padding(.leading, CGFloat(min(line.depth, 2)) * 12)
        }
    }
}

/// The round button that checks a task off right in the widget: a ring in the group's colour
/// (the grey dashed one of Off Plan when it isn't on the plan). Theo checks it off in its store
/// (`CheckOffTaskFromWidgetIntent`) and the widget redraws without it.
struct TodayCheckButton: View {
    let line: WidgetSnapshot.Line

    var body: some View {
        Button(intent: CheckOffTaskFromWidgetIntent(taskID: line.id.uuidString)) {
            Image(systemName: line.isPlanned ? "circle" : "circle.dashed")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(line.isPlanned ? WidgetStyle.groupColor(line.groupColor) : WidgetTint.offPlan)
                .widgetAccentable()
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Check off \(line.title)")
    }
}

/// One task: priority marks, title, and its deadline (or Power Hours) at the end. The check-off
/// button in front of it (in the group's colour) is `TodayCheckButton`.
struct TodayLineRow: View {
    let line: WidgetSnapshot.Line
    let day: Date

    var body: some View {
        HStack(spacing: 6) {
            TodayTitleText(line: line, font: .subheadline, maxLines: 1)
            Spacer(minLength: 4)
            trailing
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let due = line.due {
            Text(WidgetStyle.dueText(due, hasTime: line.dueHasTime, day: day))
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(WidgetStyle.dueColor(due, day: day))
                .lineLimit(1)
                .fixedSize()
        } else if line.powerHours > 0 {
            Text(WidgetStyle.powerHours(line.powerHours))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(WidgetTint.powerHours)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

/// A task's title with its priority marks in front and ∞ after an ongoing one.
struct TodayTitleText: View {
    let line: WidgetSnapshot.Line
    let font: Font
    let maxLines: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if line.priority > 0 {
                Text(WidgetStyle.marks(line.priority))
                    .font(font.weight(.heavy))
                    .foregroundStyle(WidgetStyle.priorityColor(line.priority))
                    .widgetAccentable()
            }
            // The label colour on purpose: inside a Link, `.primary` is the link's tint, and the
            // titles took the app's accent in the widget gallery.
            Text(line.title)
                .font(font)
                .foregroundStyle(Color.primary)
                .lineLimit(maxLines)
            if line.isOngoing {
                Image(systemName: "infinity")
                    .font(.caption2)
                    .foregroundStyle(WidgetTint.ongoing)
            }
        }
    }
}

/// Medium: "☀ Today" and the counts in one line.
struct TodayCompactHeader: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 5) {
            TodaySunIcon()
            Text("Today")
                .font(.headline)
            Spacer(minLength: 4)
            TodayCounts(page: page)
        }
    }
}

/// "3 open  2,5 PH  ⚠ 1" (open, Power Hours left, overdue).
struct TodayCounts: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 7) {
            Text("\(page.open) open")
                .foregroundStyle(.secondary)
            if page.powerHoursLeft > 0 {
                Text(WidgetStyle.powerHours(page.powerHoursLeft))
                    .foregroundStyle(WidgetTint.powerHours)
            }
            if page.overdue > 0 {
                Label("\(page.overdue)", systemImage: "exclamationmark.circle.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(WidgetTint.overdue)
                    .accessibilityLabel("\(page.overdue) overdue")
            }
        }
        .font(.caption.weight(.semibold))
        .fontDesign(.rounded)
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// Large: the ring with the day's date, and the numbers on the right.
struct TodayLargeHeader: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 12) {
            TodayCountRing(page: page, diameter: 50)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    TodaySunIcon()
                    Text("Today")
                        .font(.headline)
                }
                Text(page.dayStart.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            TodayLargeNumbers(page: page)
        }
    }
}

struct TodayLargeNumbers: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if page.powerHoursLeft > 0 {
                Text(WidgetStyle.powerHours(page.powerHoursLeft) + " left")
                    .foregroundStyle(WidgetTint.powerHours)
            }
            if page.done > 0 {
                Text("\(page.done) done")
                    .foregroundStyle(WidgetTint.done)
            }
            if page.overdue > 0 {
                Text("\(page.overdue) overdue")
                    .foregroundStyle(WidgetTint.overdue)
            }
        }
        .font(.caption.weight(.semibold))
        .fontDesign(.rounded)
        .monospacedDigit()
        .lineLimit(1)
    }
}

/// Large: how many planned tasks didn't fit. Subtasks under parents folded on Today aren't
/// lines that didn't fit: they're named on their own ("+3 more on today's plan · 2 subtasks
/// folded").
struct TodayMoreText: View {
    let page: WidgetSnapshot.Page
    let shown: Int

    var body: some View {
        let folded = max(0, page.folded ?? 0)
        let more = page.open - shown - folded
        if more > 0 || folded > 0 {
            Text(TodayMoreText.text(more: more, folded: folded))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    static func text(more: Int, folded: Int) -> String {
        let foldedText = folded == 1 ? "1 subtask folded" : "\(folded) subtasks folded"
        guard more > 0 else { return foldedText }
        let moreText = "+\(more) more on today's plan"
        return folded > 0 ? moreText + " · " + foldedText : moreText
    }
}

/// "All planned done" (green) or "Nothing planned" (indigo, the planning colour).
struct TodayEmptyMessage: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: page.done > 0 ? "checkmark.circle.fill" : "calendar.badge.plus")
                .font(.title3)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(page.done > 0 ? WidgetTint.done : WidgetTint.planned)
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(WidgetStyle.emptyTitle(page))
                    .font(.subheadline.weight(.semibold))
                Text(WidgetStyle.emptyDetail(page))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
        }
    }
}

/// Nothing written yet, or only for a day that's over.
struct TodayNoSnapshotView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TodaySunIcon()
                .font(.title2)
            Spacer(minLength: 0)
            Text("Theo")
                .font(.headline)
            Text(WidgetStyle.noSnapshotText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// The open count inside a green ring that fills as tasks get done.
struct TodayCountRing: View {
    let page: WidgetSnapshot.Page
    var diameter: CGFloat = 44

    var body: some View {
        let progress = CGFloat(WidgetStyle.progress(page))
        ZStack {
            Circle()
                .stroke(WidgetTint.done.opacity(0.2), lineWidth: 5.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(colors: [WidgetTint.done.opacity(0.7), WidgetTint.done], center: .center, startAngle: .zero, endAngle: .degrees(360 * Double(max(progress, 0.001)))),
                    style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            Text("\(page.open)")
                .font(.system(size: diameter * 0.42, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(page.open)))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
        }
        .padding(2.5)
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(page.open) open, \(page.done) done")
    }
}
#endif
