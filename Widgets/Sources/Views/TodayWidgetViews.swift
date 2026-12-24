import AppIntents
import Foundation
import SwiftUI
import WidgetKit

#if os(iOS) || os(macOS)
/// The Home Screen / Mac desktop sizes (the widget's family without the Lock Screen ones, so
/// the app's widget gallery can draw them too).
enum TodayWidgetSize {
    /// `extraLarge`: iPad and the Mac desktop, today and tomorrow side by side.
    case small, medium, large, extraLarge

    /// The row counts the list tries, longest first: it shows the first that fits the widget's
    /// height at the user's text size (`TodayListView`). The small one names only the next task.
    var rowCounts: [Int] {
        switch self {
        case .small: [1]
        case .medium: [5, 4, 3, 2, 1]
        case .large: [11, 10, 9, 8, 6]
        case .extraLarge: [11, 9, 7, 5, 3]
        }
    }

    /// The big header with the ring and the day's date (`TodayLargeHeader`).
    var hasLargeHeader: Bool {
        self == .large || self == .extraLarge
    }
}

/// Today on the Home Screen or the Mac desktop: the count still to do, the Power Hours left and
/// the next tasks ranked like Today (in the evening, once today's plan is done, tomorrow's). The
/// round button in front of a task checks it off, a tap on the task opens it, anywhere else
/// opens Today (Plan when nothing is planned). The background comes from the widget
/// (`containerBackground`), so it's left out here.
struct TodayWidgetView: View {
    let page: WidgetSnapshot.Page?
    let size: TodayWidgetSize
    /// The moment the widget shows (its timeline entry's date): a task due at a set time comes
    /// up as "next" in the hour before it.
    var now: Date = Date()
    /// Tomorrow's page while `page` is today's (`TodayWidgetEntry.tomorrow`).
    var tomorrow: WidgetSnapshot.Page? = nil

    var body: some View {
        content
            .widgetURL(link)
    }

    @ViewBuilder
    private var content: some View {
        if let page {
            if size == .small {
                TodaySmallView(page: page, now: now, tomorrow: tomorrow)
            } else if size == .extraLarge {
                TodayExtraLargeView(page: page, tomorrow: tomorrow)
            } else {
                TodayListView(page: page, size: size, tomorrow: tomorrow)
            }
        } else {
            TodayNoSnapshotView()
        }
    }

    /// Where a tap outside the rows leads: Plan when there's nothing planned to see on Today;
    /// on the small widget, in the hour before a task due at a set time, that task (as on the
    /// watch).
    private var link: URL {
        guard let page else { return WidgetLinks.today }
        if WidgetStyle.needsPlanning(page) { return WidgetLinks.plan }
        if size == .small, let line = WidgetStyle.timedNext(page, at: now) { return WidgetLinks.task(line.id) }
        return WidgetLinks.today
    }
}

/// Small: the count still to do in a ring that fills as the day gets done, the next task and
/// the Power Hours left. Once nothing is open or waiting, Theo stands in the sun's place, as
/// tall as the ring: happy when the plan is all done, neutral with nothing planned. While a
/// deadline has passed, the overdue count stands there instead ("⚠ 1").
struct TodaySmallView: View {
    let page: WidgetSnapshot.Page
    var now: Date = Date()
    var tomorrow: WidgetSnapshot.Page? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .top) {
                TodayCountRing(page: page)
                Spacer(minLength: 4)
                if let mood = WidgetStyle.buddyMood(page) {
                    WidgetBuddy(mood: mood, side: 44) {
                        sun
                    }
                } else if page.overdue > 0 {
                    // A passed deadline in the sun's place, as medium and large say "1 overdue".
                    Label("\(page.overdue)", systemImage: "exclamationmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.semibold))
                        .fontDesign(.rounded)
                        .monospacedDigit()
                        .foregroundStyle(WidgetTint.overdue)
                        .widgetAccentable()
                        .invalidatableContent()
                        .accessibilityLabel("\(page.overdue) overdue")
                } else {
                    sun
                }
            }
            Spacer(minLength: 2)
            nextTask
            TodayFootnote(page: page, tomorrow: WidgetStyle.tomorrowToShow(page, tomorrow: tomorrow))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var sun: some View {
        TodaySunIcon()
            .font(.title3)
    }

    /// "Next" and the task Today ranks first, or, in the hour before a task due at a set time,
    /// that time and that task. A task with open steps listed under it names its first step
    /// instead, under the task's title: the ring checks off only that step, not the steps the
    /// widget doesn't show (`WidgetStyle.firstOpenStep`). One whose steps are folded on Today
    /// gets the steps mark instead of a ring (`Line.hidesSteps`).
    @ViewBuilder
    private var nextTask: some View {
        let timed = WidgetStyle.timedNext(page, at: now)
        if let shown = timed ?? WidgetStyle.next(page) {
            let line = WidgetStyle.firstOpenStep(of: shown, in: page.lines)
            if let due = timed?.due {
                Label(TodaySmallView.timeCaption(due, task: shown, step: line), systemImage: "clock")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(WidgetTint.today)
                    .lineLimit(1)
                    .accessibilityLabel(TodaySmallView.spokenTimeCaption(due, task: shown, step: line))
            } else if line.id == shown.id {
                Text("Next")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else {
                Text(shown.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            HStack(alignment: .top, spacing: 0) {
                if line.hidesSteps == true {
                    TodayStepsMark(line: line)
                } else {
                    TodayCheckButton(line: line, day: page.dayStart)
                }
                TodayTitleText(line: line, font: .subheadline.weight(.semibold), maxLines: 2)
            }
        } else {
            Text(WidgetStyle.emptyTitle(page))
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
        }
    }

    /// "16:00", or "16:00 · Call the dentist" when the line under it is one of that task's
    /// steps (the task's title would be gone otherwise).
    static func timeCaption(_ due: Date, task: WidgetSnapshot.Line, step: WidgetSnapshot.Line) -> String {
        let time = WidgetStyle.time(due)
        return step.id == task.id ? time : time + " · " + task.title
    }

    /// The caption as VoiceOver says it: "At 16:00", "At 16:00, Call the dentist".
    static func spokenTimeCaption(_ due: Date, task: WidgetSnapshot.Line, step: WidgetSnapshot.Line) -> String {
        let spoken = "At " + WidgetStyle.time(due)
        return step.id == task.id ? spoken : spoken + ", " + task.title
    }
}

/// Under the small widget's next task: "2,5 PH left" with Power Hours' timer, what got done,
/// or in the evening "Tomorrow: 4 planned".
struct TodayFootnote: View {
    let page: WidgetSnapshot.Page
    /// Tomorrow's page once today's plan is done (`WidgetStyle.tomorrowToShow`).
    var tomorrow: WidgetSnapshot.Page? = nil

    private var text: String {
        if let tomorrow { return "Tomorrow: \(tomorrow.open) planned" }
        if page.open == 0 { return WidgetStyle.emptyDetail(page) }
        if page.powerHoursLeft > 0 { return WidgetStyle.powerHours(page.powerHoursLeft) + " left" }
        return "\(page.open) to do"
    }

    /// Power Hours' timer, done's check or tomorrow's moon; the plain count and the empty hint go
    /// without.
    private var symbol: String? {
        if tomorrow != nil { return "moon.zzz.fill" }
        if page.open == 0 { return page.done > 0 ? "checkmark" : nil }
        return page.powerHoursLeft > 0 ? "timer" : nil
    }

    private var color: Color {
        if tomorrow != nil { return WidgetTint.tomorrow }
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
                .accessibilityLabel(WidgetStyle.spoken(text))
        }
        .font(.caption.weight(.semibold))
        .fontDesign(.rounded)
        .monospacedDigit()
        .foregroundStyle(color)
        // Dimmed while a check-off runs, until the widget has the new numbers.
        .invalidatableContent()
    }
}

/// Medium and large: a header, then the open planned tasks, then what Today's carry-over strip
/// offers (left open on an earlier day, or due without a plan) if there's room. Once nothing on
/// today's plan is left or waiting, tomorrow's planned tasks follow under "Tomorrow". As many
/// rows as the widget has room for at the user's text size: the longest list that fits.
struct TodayListView: View {
    let page: WidgetSnapshot.Page
    let size: TodayWidgetSize
    var tomorrow: WidgetSnapshot.Page? = nil

    var body: some View {
        // Spelled out: ViewThatFits takes its candidates one by one, not from a ForEach.
        ViewThatFits(in: .vertical) {
            column(limit: rows(0))
            column(limit: rows(1))
            column(limit: rows(2))
            column(limit: rows(3))
            column(limit: rows(4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The size's `index`th row count, longest first (the shortest once they run out).
    private func rows(_ index: Int) -> Int {
        let counts = size.rowCounts
        return counts[min(index, counts.count - 1)]
    }

    /// The widget with up to `limit` rows. No flexible frame or spacer inside: ViewThatFits
    /// compares the height each candidate needs.
    private func column(limit: Int) -> some View {
        let allPlanned = page.lines.filter { $0.isPlanned }
        let planned = Array(allPlanned.prefix(limit))
        // A last row whose steps didn't fit gets the steps mark, not a ring.
        let cut = WidgetStyle.stepsCutOff(allPlanned, shown: planned.count)
        // The empty message and a caption ("Not on today's plan", "Tomorrow") take a row each.
        let room = max(0, planned.isEmpty ? limit - 2 : limit - planned.count - 1)
        let unplanned = Array(page.lines.filter { !$0.isPlanned }.prefix(room))
        let later = planned.isEmpty ? WidgetStyle.tomorrowToShow(page, tomorrow: tomorrow) : nil
        let laterAll = (later?.lines ?? []).filter { $0.isPlanned }
        let laterLines = Array(laterAll.prefix(room))
        let laterCut = WidgetStyle.stepsCutOff(laterAll, shown: laterLines.count)
        // Tomorrow's planned tasks that didn't fit, as the extra-large widget's tomorrow column
        // counts them (subtasks folded on Today aren't lines that didn't fit).
        let laterMore = later.map { $0.open - laterLines.count - max(0, $0.folded ?? 0) } ?? 0
        return VStack(alignment: .leading, spacing: size.hasLargeHeader ? 7 : 5) {
            if size.hasLargeHeader {
                TodayLargeHeader(page: page)
            } else {
                TodayCompactHeader(page: page)
            }
            if planned.isEmpty {
                TodayEmptyMessage(page: page, buddySide: size.hasLargeHeader ? 48 : 36)
            }
            TodayLineList(lines: planned, day: page.dayStart, withHiddenSteps: cut)
            if !unplanned.isEmpty {
                Text("Not on today's plan")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TodayLineList(lines: unplanned, day: page.dayStart)
            }
            if let later, !laterLines.isEmpty {
                Label("Tomorrow", systemImage: "moon.zzz.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WidgetTint.tomorrow)
                // Under tomorrow's heading but worded from today: one due today says "Today",
                // one due tomorrow "Tomorrow" (or just its time).
                TodayLineList(lines: laterLines, day: later.dayStart, today: page.dayStart, withHiddenSteps: laterCut)
                // So 2 lines of 12 don't look like a light day.
                if laterMore > 0 {
                    Text("+\(laterMore) more planned")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .invalidatableContent()
                }
            }
            // On medium too, so four rows of twelve don't look like the whole plan.
            TodayMoreText(page: page, shown: planned.count)
        }
    }
}

/// Extra large (iPad, the Mac desktop): today as on the large widget on the left (the plan,
/// then what's waiting from earlier days), tomorrow's plan on the right.
struct TodayExtraLargeView: View {
    let page: WidgetSnapshot.Page
    /// Tomorrow's page while `page` is today's (`TodayWidgetEntry.tomorrow`).
    var tomorrow: WidgetSnapshot.Page? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Tomorrow has its own column here, so the left one never lists it.
            TodayListView(page: page, size: .extraLarge, tomorrow: nil)
            Divider()
            TodayTomorrowColumn(page: tomorrow, after: page)
        }
    }
}

/// The extra-large widget's right column: tomorrow's header and its planned tasks, as many as
/// fit, or how to plan it.
struct TodayTomorrowColumn: View {
    /// Tomorrow's page; nil once the widget shows the day after Theo last wrote (`after` is
    /// then already that day).
    let page: WidgetSnapshot.Page?
    /// The page the left column shows.
    let after: WidgetSnapshot.Page

    var body: some View {
        ViewThatFits(in: .vertical) {
            column(limit: 11)
            column(limit: 9)
            column(limit: 7)
            column(limit: 5)
            column(limit: 3)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func column(limit: Int) -> some View {
        let planned = (page?.lines ?? []).filter { $0.isPlanned }
        let shown = Array(planned.prefix(limit))
        return VStack(alignment: .leading, spacing: 7) {
            TodayTomorrowHeader(page: page, day: page?.dayStart ?? after.dayEnd)
            if let page, !shown.isEmpty {
                // Worded from today, as the left column is: one due tomorrow says "Tomorrow" (or
                // just its time), one due today "Today".
                TodayLineList(lines: shown, day: page.dayStart, today: after.dayStart,
                              withHiddenSteps: WidgetStyle.stepsCutOff(planned, shown: shown.count))
                // Subtasks folded on Today aren't lines that didn't fit.
                let more = page.open - shown.count - max(0, page.folded ?? 0)
                if more > 0 {
                    Text("+\(more) more planned")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .invalidatableContent()
                }
            } else {
                Link(destination: WidgetLinks.plan) {
                    HStack(spacing: 8) {
                        Image(systemName: "calendar.badge.plus")
                            .font(.title3)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(WidgetTint.planned)
                            .widgetAccentable()
                        VStack(alignment: .leading, spacing: 1) {
                            Text(page == nil ? "Open Theo to see it" : "Nothing planned yet")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.primary)
                            Text(page == nil ? "Tomorrow's plan shows here." : "Plan it in Theo.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                    }
                }
            }
        }
    }
}

/// Tomorrow's moon in a soft disc the size of today's ring, "Tomorrow" with its date, and
/// what's planned for it on the right.
struct TodayTomorrowHeader: View {
    let page: WidgetSnapshot.Page?
    /// Tomorrow's start, for the date.
    let day: Date

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(WidgetTint.tomorrow.opacity(0.15))
                Image(systemName: "moon.zzz.fill")
                    .font(.title3)
                    .foregroundStyle(WidgetTint.tomorrow)
                    .widgetAccentable()
            }
            .frame(width: 50, height: 50)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Tomorrow")
                    .font(.headline)
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            if let page, page.open > 0 {
                VStack(alignment: .trailing, spacing: 3) {
                    Text("\(page.open) planned")
                        .foregroundStyle(.secondary)
                    if page.powerHoursLeft > 0 {
                        Text(WidgetStyle.powerHours(page.powerHoursLeft))
                            .foregroundStyle(WidgetTint.powerHours)
                            .accessibilityLabel(WidgetStyle.spokenHours(page.powerHoursLeft))
                    }
                }
                .font(.caption2.weight(.semibold))
                .fontDesign(.rounded)
                .monospacedDigit()
                .lineLimit(1)
                .layoutPriority(1)
                .invalidatableContent()
            }
        }
    }
}

/// Rows with a check-off button in front; the rest of each row opens its task
/// (`theo://task/<id>`). A row checked off slides away to the left as the widget redraws.
struct TodayLineList: View {
    let lines: [WidgetSnapshot.Line]
    let day: Date
    /// The deadline or Power Hours at the end of each row; off where the widget is narrow.
    var showsDetail: Bool = true
    /// Today, when `day` is another day (the lines under "Tomorrow"): deadlines are worded from
    /// today then (`WidgetStyle.dueText(_:hasTime:day:today:)`).
    var today: Date? = nil
    /// Lines whose steps the widget leaves out: the small List widget's tasks, and a last row
    /// whose steps didn't fit below it (`WidgetStyle.stepsCutOff`). They get the steps mark
    /// instead of the check-off button, as do lines whose steps are folded on Today
    /// (`Line.hidesSteps`): checking one off would close steps nobody saw.
    var withHiddenSteps: Set<UUID> = []

    var body: some View {
        ForEach(lines) { line in
            // No spacing: the button's own target reaches up to the title (`TodayCheckButton`).
            HStack(spacing: 0) {
                if withHiddenSteps.contains(line.id) || line.hidesSteps == true {
                    TodayStepsMark(line: line)
                } else {
                    TodayCheckButton(line: line, day: today ?? day)
                }
                Link(destination: WidgetLinks.task(line.id)) {
                    TodayLineRow(line: line, day: day, showsDetail: showsDetail, today: today)
                }
            }
            .padding(.leading, CGFloat(min(line.depth, 2)) * 12)
            .transition(.opacity.combined(with: .move(edge: .leading)))
        }
    }
}

/// In the check-off button's place, in front of a task whose open steps the widget doesn't
/// show (`TodayLineList.withHiddenSteps`, `Line.hidesSteps`): no ring that would close them
/// unseen. A tap there opens the page behind the widget (Today, or the List widget's group),
/// where the steps are listed. As big as the ring, with the same 6-point gap to the title.
struct TodayStepsMark: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let line: WidgetSnapshot.Line

    var body: some View {
        Image(systemName: "list.bullet.circle")
            .font(.subheadline.weight(.medium))
            // Bright on one-colour surfaces, as the rings are (`TodayCheckButton`).
            .foregroundStyle(renderingMode == .vibrant ? Color.primary : WidgetStyle.groupColor(line.groupColor))
            .widgetAccentable()
            .frame(width: 16, height: 16)
            .padding(.trailing, 6)
            .padding(.vertical, 2)
            .accessibilityLabel("Has steps")
    }
}

/// The round button that checks a task off right in the widget: a ring in the group's colour
/// (the grey dashed one of Off Plan when it isn't on the plan). Theo checks it off in its store
/// (`CheckOffTaskFromWidgetIntent`) and the widget redraws without it. An ongoing task stays:
/// once it's logged on the widget's day, its ring is a green check (a tap logs it again).
///
/// The circle is 16 points; the target around it is 22 wide and as tall as a row, so a tap
/// just beside the circle checks the task off instead of opening it. The 6 points on its right
/// are the gap to the title: put it in a row with no spacing of its own.
struct TodayCheckButton: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let line: WidgetSnapshot.Line
    /// The start of the day the widget shows, for an ongoing task's log (`Line.loggedAt`).
    var day: Date? = nil

    var body: some View {
        Button(intent: CheckOffTaskFromWidgetIntent(taskID: line.id.uuidString)) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(ringColor)
                .widgetAccentable()
                .frame(width: 16, height: 16)
                .padding(.trailing, 6)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loggedToday ? Text("Logged today. Log \(line.title) again") : Text("Check off \(line.title)"))
    }

    /// An ongoing task already logged during the widget's day.
    private var loggedToday: Bool {
        guard line.isOngoing, let logged = line.loggedAt, let day else { return false }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        return logged >= day && logged < end
    }

    private var symbol: String {
        if loggedToday { return "checkmark.circle.fill" }
        return line.isPlanned ? "circle" : "circle.dashed"
    }

    /// One-colour surfaces (the Lock Screen, StandBy at night, the Mac desktop behind windows)
    /// draw colours by their brightness: a blue or indigo ring would fade there.
    private var ringColor: Color {
        if renderingMode == .vibrant { return line.isPlanned || loggedToday ? .primary : .secondary }
        if loggedToday { return WidgetTint.done }
        return line.isPlanned ? WidgetStyle.groupColor(line.groupColor) : WidgetTint.offPlan
    }
}

/// One task: priority marks, title, and its deadline (or Power Hours) at the end. The check-off
/// button in front of it (in the group's colour) is `TodayCheckButton`.
struct TodayLineRow: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    let line: WidgetSnapshot.Line
    let day: Date
    var showsDetail: Bool = true
    /// Today, when the row sits under another day's heading (see `TodayLineList.today`).
    var today: Date? = nil

    var body: some View {
        HStack(spacing: 6) {
            TodayTitleText(line: line, font: .subheadline, maxLines: 1)
            Spacer(minLength: 4)
            if showsDetail {
                trailing
            }
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if let due = line.due {
            let text = WidgetStyle.dueText(due, hasTime: line.dueHasTime, day: day, today: today)
            // A deadline that has passed says so in words, and where its orange is gone (tinted
            // and one-colour widgets, Differentiate Without Color) with the app's overdue symbol:
            // "Tue" can be last Tuesday or the next.
            let late = WidgetStyle.dayDelta(due, from: today ?? day) < 0
            let marksLate = late && (renderingMode != .fullColor || differentiateWithoutColor)
            let spoken: String = late ? "Was due " + text : "Due " + text
            let shown: Text = marksLate ? Text("\(Image(systemName: "clock.arrow.circlepath")) \(text)") : Text(text)
            shown
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(WidgetStyle.dueColor(due, day: day, today: today))
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel(spoken)
        } else if line.powerHours > 0 {
            // A parent's figure is the total still open in its block, marked as Today marks it.
            Text((line.sumsSteps == true ? "Σ " : "") + WidgetStyle.powerHours(line.powerHours))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(WidgetTint.powerHours)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel((line.sumsSteps == true ? "In all " : "") + WidgetStyle.spokenHours(line.powerHours))
        }
    }
}

/// A task's title with its priority marks in front and ∞ after an ongoing one.
struct TodayTitleText: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let line: WidgetSnapshot.Line
    let font: Font
    let maxLines: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if line.priority > 0 {
                Text(WidgetStyle.marks(line.priority))
                    .font(font.weight(.heavy))
                    // Bright on one-colour surfaces, where red and blue would come out dim.
                    .foregroundStyle(renderingMode == .vibrant ? Color.primary : WidgetStyle.priorityColor(line.priority))
                    .widgetAccentable()
                    // VoiceOver skips "!!!" at its usual punctuation level.
                    .accessibilityLabel(WidgetStyle.spokenPriority(line.priority))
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
                    .accessibilityLabel("Ongoing")
            }
        }
    }
}

/// Medium: "☀ Today", the counts and "+" in one line.
struct TodayCompactHeader: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 5) {
            TodaySunIcon()
            Text("Today")
                .font(.headline)
            Spacer(minLength: 4)
            TodayCounts(page: page)
            // A little smaller than on large: the line stays as tall as "Today", so no row of
            // tasks has to go.
            TodayAddLink(diameter: 24)
                .padding(.leading, 3)
        }
    }
}

/// Medium and large: "+" opens Theo with the cursor in the new-task field; on the Mac it opens
/// the floating Quick Add panel instead, and Theo's window stays where it is. (The small widget
/// has no room for it; a tap there opens Today.)
struct TodayAddLink: View {
    @Environment(\.theoWidgetAccent) private var accent
    @Environment(\.self) private var environment
    var diameter: CGFloat = 26
    /// Where it leads instead: the List widget's "+" opens its group (`WidgetLinks.addTask`).
    var destination: URL? = nil

    private var url: URL {
        if let destination { return destination }
        #if os(macOS)
        return WidgetLinks.quickAdd
        #else
        return WidgetLinks.quickEntry
        #endif
    }

    var body: some View {
        Link(destination: url) {
            Image(systemName: "plus")
                .font(.system(size: diameter * 0.5, weight: .bold, design: .rounded))
                .foregroundStyle(symbolColor)
                .frame(width: diameter, height: diameter)
                .background {
                    // Only the disc takes the tint where the system tints widgets, so the "+"
                    // stays readable on it.
                    Circle()
                        .fill(accent)
                        .widgetAccentable()
                }
        }
        .accessibilityLabel("Add Task")
    }

    /// The "+" on the accent disc: near-black on a bright accent (Notes Yellow), white on the
    /// others, by the same rule as Theo's own buttons on a fill (`onFillForeground` in the app,
    /// which the widget extensions don't see).
    private var symbolColor: Color {
        let fill = accent.resolve(in: environment)
        func linear(_ component: Float) -> Double {
            let value = min(max(Double(component), 0), 1)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(fill.red) + 0.7152 * linear(fill.green) + 0.0722 * linear(fill.blue)
        return luminance > 0.45 ? Color.black.opacity(0.85) : Color.white
    }
}

/// "3 to do  2,5 PH  1 overdue" (still to do, Power Hours left, overdue); "⚠ 1" for the
/// overdue ones only when the words don't fit.
struct TodayCounts: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 7) {
            Text("\(page.open) to do")
                .foregroundStyle(.secondary)
            if page.powerHoursLeft > 0 {
                Text(WidgetStyle.powerHours(page.powerHoursLeft))
                    .foregroundStyle(WidgetTint.powerHours)
                    .accessibilityLabel(WidgetStyle.spokenHours(page.powerHoursLeft) + " left")
            }
            if page.overdue > 0 {
                ViewThatFits(in: .horizontal) {
                    Text("\(page.overdue) overdue")
                    Label("\(page.overdue)", systemImage: "exclamationmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                }
                .foregroundStyle(WidgetTint.overdue)
                .accessibilityLabel("\(page.overdue) overdue")
            }
        }
        .font(.caption.weight(.semibold))
        .fontDesign(.rounded)
        .monospacedDigit()
        .lineLimit(1)
        // Dimmed while a check-off runs, until the widget has the new numbers.
        .invalidatableContent()
    }
}

/// Large: the ring with the day's date, the Power Hours on the right and "+" at the end.
struct TodayLargeHeader: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        HStack(spacing: 12) {
            TodayCountRing(page: page, diameter: 50)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    TodaySunIcon()
                    // Whole, never broken into "To-" and "day" by the numbers beside it.
                    Text("Today")
                        .font(.headline)
                        .lineLimit(1)
                        .fixedSize()
                }
                // "Tue, Dec 22" where it fits, else "Dec 22": never cut to "Tue, Dec…" by the
                // Power Hours beside it.
                ViewThatFits(in: .horizontal) {
                    Text(page.dayStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                    Text(page.dayStart.formatted(.dateTime.day().month(.abbreviated)))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            TodayLargeNumbers(page: page)
                .layoutPriority(1)
            TodayAddLink()
        }
    }
}

/// Large, on the right: the day's Power Hours as one bar in the accent with what's left and
/// done under it, as on Today ("3,5 PH left · 0,75 PH done"), and the overdue tasks if there
/// are any.
struct TodayLargeNumbers: View {
    @Environment(\.theoWidgetAccent) private var accent
    let page: WidgetSnapshot.Page

    private var plannedHours: Double { page.powerHoursLeft + page.powerHoursDone }

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            if plannedHours > 0 {
                ProgressView(value: min(page.powerHoursDone, plannedHours), total: plannedHours)
                    .progressViewStyle(.linear)
                    .tint(accent)
                    .frame(width: 96)
                    .accessibilityHidden(true)
                HStack(spacing: 3) {
                    Image(systemName: "timer")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    // Whole words, never "1,25 PH d…": the shorter forms where the full one
                    // doesn't fit. VoiceOver always says the full line.
                    ViewThatFits(in: .horizontal) {
                        Text(WidgetStyle.hoursLeftAndDone(page))
                        Text(WidgetStyle.powerHoursSummary(page))
                        Text(WidgetStyle.shortPowerHours(page))
                    }
                    .accessibilityLabel(WidgetStyle.spoken(WidgetStyle.hoursLeftAndDone(page)))
                }
                .foregroundStyle(.secondary)
            }
            if page.overdue > 0 {
                Text("\(page.overdue) overdue")
                    .foregroundStyle(WidgetTint.overdue)
            }
        }
        .font(.caption2.weight(.semibold))
        .fontDesign(.rounded)
        .monospacedDigit()
        .lineLimit(1)
        // Dimmed while a check-off runs, until the widget has the new numbers.
        .invalidatableContent()
    }
}

/// Medium and large: how many planned tasks didn't fit. Subtasks under parents folded on
/// Today aren't lines that didn't fit: they're named on their own ("+3 more on today's plan ·
/// 2 subtasks folded").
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
                .invalidatableContent()
        }
    }

    static func text(more: Int, folded: Int) -> String {
        let foldedText = folded == 1 ? "1 subtask folded" : "\(folded) subtasks folded"
        guard more > 0 else { return foldedText }
        let moreText = "+\(more) more on today's plan"
        return folded > 0 ? moreText + " · " + foldedText : moreText
    }
}

/// "All planned done" (green) or "Nothing planned" (indigo, the planning colour). With nothing
/// planned, a tap on the widget opens Plan (`TodayWidgetView`). Once nothing waits either,
/// Theo stands in the symbol's place (`WidgetStyle.buddyMood`).
struct TodayEmptyMessage: View {
    let page: WidgetSnapshot.Page
    /// Theo's size, in points: 36 on medium, a little more on large.
    var buddySide: CGFloat = 36

    /// Something on the day's plan got done (the same test as the title's).
    private var plannedDone: Bool { (page.plannedDone ?? page.done) > 0 }

    var body: some View {
        HStack(spacing: 8) {
            if let mood = WidgetStyle.buddyMood(page) {
                WidgetBuddy(mood: mood, side: buddySide) {
                    symbol
                }
            } else {
                symbol
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(WidgetStyle.emptyTitle(page))
                    .font(.subheadline.weight(.semibold))
                Text(WidgetStyle.emptyDetail(page))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(WidgetStyle.spoken(WidgetStyle.emptyDetail(page)))
            }
            .lineLimit(1)
        }
    }

    private var symbol: some View {
        Image(systemName: plannedDone ? "checkmark.circle.fill" : "calendar.badge.plus")
            .font(.title3)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(plannedDone ? WidgetTint.done : WidgetTint.planned)
            .widgetAccentable()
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

/// The count still to do inside a ring in the accent that fills as the day's plan gets done,
/// like the ring on Today; a check once everything planned is done.
struct TodayCountRing: View {
    @Environment(\.theoWidgetAccent) private var accent
    let page: WidgetSnapshot.Page
    var diameter: CGFloat = 44

    var body: some View {
        let progress = CGFloat(WidgetStyle.progress(page))
        // What the ring fills with: done on the day's plan, as on Today ("1 of 13 done").
        let planDone = page.plannedDone ?? page.done
        ZStack {
            Circle()
                .stroke(accent.opacity(0.2), lineWidth: 5.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(colors: [accent.opacity(0.7), accent], center: .center, startAngle: .zero, endAngle: .degrees(360 * Double(max(progress, 0.001)))),
                    style: StrokeStyle(lineWidth: 5.5, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .widgetAccentable()
            if page.open == 0 && (page.plannedDone ?? page.done) > 0 {
                Image(systemName: "checkmark")
                    .font(.system(size: diameter * 0.4, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .widgetAccentable()
            } else {
                Text("\(page.open)")
                    .font(.system(size: diameter * 0.42, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(page.open)))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
        }
        .padding(2.5)
        .frame(width: diameter, height: diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(page.open) to do, \(planDone) of \(page.open + planDone) done")
        // Dimmed while a check-off runs, until the widget has the new numbers.
        .invalidatableContent()
    }
}
#endif
