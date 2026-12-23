import SwiftUI
import WidgetKit

// Built into the widget extensions (iPhone/iPad, Mac, watch) and into both apps (the widget
// gallery). The extensions only see the snapshot, not the app's model types, so the colours and
// texts the widgets need are spelled out here.

/// The links the widgets open; RootView hands them to `AppModel.openLink(_:)`.
enum WidgetLinks {
    /// The widgets' kinds: "Today" in every size and family, and the ones beside it.
    static let todayKind = "TheoToday"
    static let powerHoursKind = "TheoPowerHours"
    static let weekKind = "TheoWeek"
    // The "List" widget's kind is `WidgetLists.widgetKind` (the app reloads it by that name).
    static let today = URL(string: "theo://today")!
    /// The Plan page: where a widget with nothing planned leads, and the week widget.
    static let plan = URL(string: "theo://plan")!
    static let quickEntry = URL(string: "theo://quick-entry")!
    /// The Mac's floating Quick Add panel (elsewhere the same as `quickEntry`).
    static let quickAdd = URL(string: "theo://quick-add")!
    /// A day's page on Today, `theo://today?day=2026-12-24` (the This Week widget's columns); a
    /// day that's no longer ahead opens today.
    static func day(_ start: Date) -> URL {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: start)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return today }
        return URL(string: "theo://today?day=\(year)-\(month)-\(day)") ?? today
    }

    static func task(_ id: UUID) -> URL {
        URL(string: "theo://task/" + id.uuidString) ?? today
    }

    /// A group's page (Today when it's gone).
    static func group(_ id: UUID) -> URL {
        URL(string: "theo://group/" + id.uuidString) ?? today
    }

    /// Set by the app at launch (`WidgetBridge`): where an action that runs inside the app (the
    /// Control Center button) hands its link. Stays nil in the widget extensions.
    @MainActor static var handler: (@MainActor (URL) -> Void)?
}

/// The colours for what things mean, the same as the app's (`Tint` in Shared/Design, which the
/// extensions don't see): Today orange, planned and tomorrow indigo, deadlines blue, a passed
/// deadline a calm orange, Power Hours teal, done green, Off Plan grey.
enum WidgetTint {
    static let today: Color = .orange
    static let planned: Color = .indigo
    static let tomorrow: Color = .indigo
    static let deadline: Color = .blue
    static let overdue: Color = .orange
    static let powerHours: Color = .teal
    static let done: Color = .green
    static let offPlan: Color = .gray
    static let ongoing: Color = .teal
}

/// The Home Screen and desktop widget's ground: the system's own fill with a faint glow of the
/// accent chosen in Theo from the corner where the sun sits, like the wash on Today's card. The
/// system takes it away where it tints or clears widgets.
struct WidgetBackdrop: View {
    /// The user's accent (`WidgetStyle.accent`).
    var accent: Color = WidgetStyle.accent(nil)

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.fill.tertiary)
            RadialGradient(
                colors: [accent.opacity(0.2), accent.opacity(0)],
                center: .topTrailing,
                startRadius: 0,
                endRadius: 240
            )
        }
    }
}

/// The accent the widgets draw their ring, Power Hours bar and glow in. The widgets set it from
/// the snapshot (`TodayWidgetEntry.accent`), the app's widget gallery from Settings.
private struct TheoWidgetAccentKey: EnvironmentKey {
    static let defaultValue: Color = WidgetStyle.accent(nil)
}

extension EnvironmentValues {
    var theoWidgetAccent: Color {
        get { self[TheoWidgetAccentKey.self] }
        set { self[TheoWidgetAccentKey.self] = newValue }
    }

    /// Whether the widgets draw Theo's figure (`WidgetBuddy`): false when Theo is set to Quiet.
    /// The widgets set it from the snapshot (`WidgetStyle.showsBuddy`), the app's widget
    /// gallery from Settings.
    var theoWidgetShowsBuddy: Bool {
        get { self[TheoWidgetBuddyKey.self] }
        set { self[TheoWidgetBuddyKey.self] = newValue }
    }
}

private struct TheoWidgetBuddyKey: EnvironmentKey {
    static let defaultValue = true
}

/// Theo (`TheoBuddy`), small and still, where a widget's day is done or there's nothing to do:
/// it never moves here, and the text beside it says the same. `fallback` (the symbol the widget
/// had before) shows instead when Theo is set to Quiet (`theoWidgetShowsBuddy`) and where the
/// system tints the widget's content (a tinted figure would be a flat shape without its face).
struct WidgetBuddy<Fallback: View>: View {
    @Environment(\.theoWidgetShowsBuddy) private var showsBuddy
    @Environment(\.widgetRenderingMode) private var renderingMode
    let mood: TheoBuddy.Mood
    /// Width and height, in points.
    let side: CGFloat
    let fallback: Fallback

    init(mood: TheoBuddy.Mood, side: CGFloat, @ViewBuilder fallback: () -> Fallback) {
        self.mood = mood
        self.side = side
        self.fallback = fallback()
    }

    var body: some View {
        if showsBuddy && renderingMode != .accented {
            TheoBuddy(mood: mood, detail: .avatar)
                .frame(width: side, height: side)
        } else {
            fallback
        }
    }
}

enum WidgetStyle {
    /// The accent chosen in Settings by its raw value (`AccentChoice` in Shared/Model, which the
    /// extensions don't see; keep the two in step). nil, or a value this build doesn't know, is
    /// Theo Blue, the standard.
    static func accent(_ raw: String?) -> Color {
        switch raw ?? "theo" {
        case "notes": return Color(red: 0.89, green: 0.68, blue: 0.13)
        case "orange": return .orange
        case "blue": return .blue
        case "indigo": return .indigo
        case "green": return .green
        case "pink": return .pink
        case "graphite": return .gray
        default: return Color(red: 0x2D / 255, green: 0x6C / 255, blue: 0xD3 / 255)
        }
    }

    /// A group's colour by its `TheoColor` name; Quick Entry (no group) is grey.
    static func groupColor(_ name: String?) -> Color {
        guard let name else { return .gray }
        switch name {
        case "red": return .red
        case "orange": return .orange
        case "yellow": return .yellow
        case "green": return .green
        case "mint": return .mint
        case "teal": return .teal
        case "cyan": return .cyan
        case "indigo": return .indigo
        case "purple": return .purple
        case "pink": return .pink
        case "brown": return .brown
        case "graphite": return .gray
        default: return .blue
        }
    }

    /// "!", "!!" or "!!!", as on a row in Theo.
    static func marks(_ priority: Int) -> String {
        String(repeating: "!", count: min(max(priority, 0), 3))
    }

    /// The marks for VoiceOver, which skips "!!!": "High priority", "Medium priority" or
    /// "Low priority".
    static func spokenPriority(_ priority: Int) -> String {
        if priority >= 3 { return "High priority" }
        return priority == 2 ? "Medium priority" : "Low priority"
    }

    static func priorityColor(_ priority: Int) -> Color {
        switch priority {
        case 3: return .red
        case 2: return .orange
        default: return .blue
        }
    }

    /// "0,5" in the user's locale, without the unit.
    static func hours(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }

    /// "0,5 PH" in the user's locale.
    static func powerHours(_ value: Double) -> String {
        hours(value) + " PH"
    }

    /// "0,5 Power Hours", "1 Power Hour": a figure as VoiceOver should say it (it spells "PH").
    static func spokenHours(_ value: Double) -> String {
        let figure = hours(value)
        return figure + (figure == hours(1) ? " Power Hour" : " Power Hours")
    }

    /// Figures as VoiceOver should say them: "3 to do · 2,5 PH left" reads "3 to do, 2,5 Power
    /// Hours left", "~1 PH" "about 1 Power Hour". The widgets' copy of `PowerHours.spoken`
    /// (TheoCore, which the extensions don't link): only the whole word PH is the unit. For
    /// figures only, never for titles.
    static func spoken(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"(?<![\d.,])1 PH\b"#, with: "1 Power Hour", options: .regularExpression)
        result = result.replacingOccurrences(of: #"\bPH\b"#, with: "Power Hours", options: .regularExpression)
        return result.replacingOccurrences(of: " · ", with: ", ")
            .replacingOccurrences(of: "~", with: "about ")
    }

    /// `summary` as VoiceOver says it: "3 to do, 2,5 Power Hours left".
    static func spokenSummary(_ page: WidgetSnapshot.Page?) -> String {
        spoken(summary(page))
    }

    /// "3,5 PH left · 0,75 PH done", as under Today's figures: the unit on both, as the large
    /// Today widget counts tasks right beside it ("12 to do").
    static func hoursLeftAndDone(_ page: WidgetSnapshot.Page) -> String {
        powerHours(page.powerHoursLeft) + " left · " + powerHours(page.powerHoursDone) + " done"
    }

    /// "2,75 PH left · 1,25 done", "3 PH done" once nothing is left, "No Power Hours planned",
    /// or "Open Theo" before Theo has written anything. The Power Hours widgets count nothing
    /// else, so the done figure goes without its unit there (their faces are narrow).
    static func powerHoursSummary(_ page: WidgetSnapshot.Page?) -> String {
        guard let page else { return "Open Theo" }
        let left = page.powerHoursLeft
        let done = page.powerHoursDone
        if left <= 0 && done <= 0 { return "No Power Hours planned" }
        if left <= 0 { return powerHours(done) + " done" }
        return powerHours(left) + " left · " + hours(done) + " done"
    }

    /// `powerHoursSummary` for a line with less room (a small face): "2,75 PH left" without
    /// what's done, "No PH planned".
    static func shortPowerHours(_ page: WidgetSnapshot.Page?) -> String {
        guard let page else { return powerHoursSummary(page) }
        if page.powerHoursLeft <= 0 && page.powerHoursDone <= 0 { return "No PH planned" }
        guard page.powerHoursLeft > 0 else { return powerHoursSummary(page) }
        return powerHours(page.powerHoursLeft) + " left"
    }

    /// "16:00" or "4:00 PM".
    static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    /// The line's time when it's due at a set time on the page's day ("16:00"); nil otherwise.
    static func timeOnDay(_ line: WidgetSnapshot.Line, day: Date) -> String? {
        guard line.dueHasTime, let due = line.due, dayDelta(due, from: day) == 0 else { return nil }
        return time(due)
    }

    /// "!! Call the plumber": the title with its priority marks in front.
    static func titleWithMarks(_ line: WidgetSnapshot.Line) -> String {
        let prefix = marks(line.priority)
        return prefix.isEmpty ? line.title : prefix + " " + line.title
    }

    /// Calendar days from the page's day to `date` (negative: before it).
    static func dayDelta(_ date: Date, from day: Date) -> Int {
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: day)
        let to = calendar.startOfDay(for: date)
        return calendar.dateComponents([.day], from: from, to: to).day ?? 0
    }

    /// "16:00" (today with a time), "Today", "Tomorrow", "Fri", "12 Nov".
    static func dueText(_ due: Date, hasTime: Bool, day: Date) -> String {
        switch dayDelta(due, from: day) {
        case 0: return hasTime ? due.formatted(date: .omitted, time: .shortened) : "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        case -6 ... -2, 2...6: return due.formatted(.dateTime.weekday(.abbreviated))
        default: return due.formatted(.dateTime.day().month(.abbreviated))
        }
    }

    /// Today orange, later the deadline blue; one that has passed stays calm (orange, as in the
    /// app), it's ranked at the top anyway.
    static func dueColor(_ due: Date, day: Date) -> Color {
        let delta = dayDelta(due, from: day)
        if delta < 0 { return WidgetTint.overdue }
        return delta == 0 ? WidgetTint.today : WidgetTint.deadline
    }

    /// A line listed under another day's heading (`day`, e.g. Tomorrow) while it's still `today`:
    /// worded from today; one due at a set time on the heading's own day shows just its time.
    static func dueText(_ due: Date, hasTime: Bool, day: Date, today: Date?) -> String {
        guard let today, dayDelta(day, from: today) != 0 else { return dueText(due, hasTime: hasTime, day: day) }
        if hasTime && dayDelta(due, from: day) == 0 { return due.formatted(date: .omitted, time: .shortened) }
        return dueText(due, hasTime: hasTime, day: today)
    }

    /// The colour for such a line: from today too (orange for one due today, blue for later).
    static func dueColor(_ due: Date, day: Date, today: Date?) -> Color {
        dueColor(due, day: today ?? day)
    }

    /// "3 to do · 2,5 PH left", "All planned done", "Nothing planned".
    static func summary(_ page: WidgetSnapshot.Page?) -> String {
        guard let page else { return "Open Theo" }
        guard page.open > 0 else { return emptyTitle(page) }
        guard page.powerHoursLeft > 0 else { return "\(page.open) to do" }
        return "\(page.open) to do · " + powerHours(page.powerHoursLeft) + " left"
    }

    /// `summary` for a line with less room (a small face): "12 to do" without the Power Hours,
    /// and the corner's short words once nothing planned is open (`cornerEmpty`).
    static func shortSummary(_ page: WidgetSnapshot.Page?) -> String {
        guard let page else { return summary(page) }
        guard page.open > 0 else { return cornerEmpty(page) }
        return "\(page.open) to do"
    }

    /// How much of the day's plan is done (0...1); tasks finished without a plan don't fill it.
    static func progress(_ page: WidgetSnapshot.Page) -> Double {
        let done = page.plannedDone ?? page.done
        let total = page.open + done
        return total == 0 ? 0 : Double(done) / Double(total)
    }

    /// The open planned task Today ranks first.
    static func next(_ page: WidgetSnapshot.Page) -> WidgetSnapshot.Line? {
        page.lines.first { $0.isPlanned }
    }

    /// The first open step under `line` as `lines` list it (its first subtask, that one's first,
    /// and so on), or `line` itself when nothing is listed under it: what a widget that names
    /// one task checks off. Checking off a task closes every open step under it, steps the
    /// widget never showed included. The same rule as the watch's Double Tap
    /// (`DoubleTapTarget`, which the extensions don't link).
    static func firstOpenStep(of line: WidgetSnapshot.Line, in lines: [WidgetSnapshot.Line]) -> WidgetSnapshot.Line {
        guard var index = lines.firstIndex(where: { $0.id == line.id }) else { return line }
        while index + 1 < lines.count, lines[index + 1].depth > lines[index].depth,
              lines[index + 1].isPlanned == line.isPlanned {
            index += 1
        }
        return lines[index]
    }

    /// The lines with steps listed right under them (the next line is deeper).
    static func withSteps(_ lines: [WidgetSnapshot.Line]) -> Set<UUID> {
        var ids = Set<UUID>()
        for index in lines.indices.dropLast() where lines[index + 1].depth > lines[index].depth {
            ids.insert(lines[index].id)
        }
        return ids
    }

    /// The lines a widget shows (the first `shown` of `all`) whose steps go on below the last
    /// row that fits: the lines the first one left out sits under (its task, that one's task,
    /// and so on). Their ring would close a step nobody saw. Not an ongoing task: its ring only
    /// logs it and leaves its steps open.
    static func stepsCutOff(_ all: [WidgetSnapshot.Line], shown: Int) -> Set<UUID> {
        guard shown > 0, shown < all.count else { return [] }
        var ids = Set<UUID>()
        var depth = all[shown].depth
        for index in stride(from: shown - 1, through: 0, by: -1) where all[index].depth < depth {
            if !all[index].isOngoing { ids.insert(all[index].id) }
            depth = all[index].depth
        }
        return ids
    }

    /// What's next at `date`: a task due at a set time that's coming up (`timedNext`), wherever
    /// it's ranked, otherwise the one Today ranks first.
    static func next(_ page: WidgetSnapshot.Page, at date: Date) -> WidgetSnapshot.Line? {
        timedNext(page, at: date) ?? next(page)
    }

    /// A task due at a set time comes up as "next" this long before its time...
    static let timedLead: TimeInterval = 3600
    /// ...and stays until this long after it.
    static let timedGrace: TimeInterval = 900

    /// Whether `date` lies in the hour before `due` or the quarter of an hour after it.
    static func isNear(_ due: Date, at date: Date) -> Bool {
        date >= due.addingTimeInterval(-timedLead) && date < due.addingTimeInterval(timedGrace)
    }

    /// The task due at a set time that's coming up at `date` (the earliest, if there are
    /// several), planned or not: in the hour before its time and the quarter of an hour after.
    static func timedNext(_ page: WidgetSnapshot.Page, at date: Date) -> WidgetSnapshot.Line? {
        var best: (line: WidgetSnapshot.Line, due: Date)?
        for line in page.lines where line.dueHasTime {
            guard let due = line.due, isNear(due, at: date) else { continue }
            if let earlier = best, earlier.due <= due { continue }
            best = (line, due)
        }
        return best?.line
    }

    /// Up to `count` tasks to name, the next one (`next(_:at:)`) first, then the planned ones in
    /// Today's order.
    static func nextLines(_ page: WidgetSnapshot.Page, at date: Date, count: Int) -> [WidgetSnapshot.Line] {
        var lines: [WidgetSnapshot.Line] = []
        if let first = next(page, at: date) { lines.append(first) }
        for line in page.lines where line.isPlanned && lines.count < count {
            if !lines.contains(where: { $0.id == line.id }) { lines.append(line) }
        }
        return Array(lines.prefix(count))
    }

    /// Nothing on the day's plan, open or done, and nothing waiting: the widget leads to Plan.
    static func needsPlanning(_ page: WidgetSnapshot.Page) -> Bool {
        page.open == 0 && (page.plannedDone ?? page.done) == 0 && (page.waiting ?? 0) == 0
    }

    /// Tomorrow's page, once nothing on today's plan is left or waiting and tomorrow has
    /// planned tasks (the evening); nil otherwise.
    static func tomorrowToShow(_ page: WidgetSnapshot.Page, tomorrow: WidgetSnapshot.Page?) -> WidgetSnapshot.Page? {
        guard let tomorrow, page.open == 0, (page.waiting ?? 0) == 0,
              tomorrow.lines.contains(where: { $0.isPlanned }) else { return nil }
        return tomorrow
    }

    /// When nothing planned is open. Never "all done" while earlier days left something open or
    /// something is due.
    static func emptyTitle(_ page: WidgetSnapshot.Page) -> String {
        let waiting = page.waiting ?? 0
        guard (page.plannedDone ?? page.done) > 0 else { return waiting > 0 ? "\(waiting) waiting" : "Nothing planned" }
        return waiting > 0 ? "Planned done · \(waiting) waiting" : "All planned done"
    }

    /// `emptyTitle` for a watch face corner, whose curved label holds about a dozen characters:
    /// "3 waiting", "All done" or "Nothing planned". Never "all done" while something waits.
    static func cornerEmpty(_ page: WidgetSnapshot.Page) -> String {
        let waiting = page.waiting ?? 0
        if waiting > 0 { return "\(waiting) waiting" }
        return (page.plannedDone ?? page.done) > 0 ? "All done" : "Nothing planned"
    }

    static func emptyDetail(_ page: WidgetSnapshot.Page) -> String {
        if let waiting = page.waiting, waiting > 0 {
            return waiting == 1 ? "1 left from earlier or due" : "\(waiting) left from earlier or due"
        }
        guard page.done > 0 else { return "Plan your day in Theo." }
        let hours = page.powerHoursDone > 0 ? " · " + powerHours(page.powerHoursDone) : ""
        return "\(page.done) done today" + hours
    }

    /// No snapshot yet (Theo not opened since installing), or only one for a day that's over.
    static let noSnapshotText = "Open Theo to see your day here."

    /// Whether the widgets draw Theo's figure, by the buddy setting's raw value
    /// (`WidgetSnapshot.buddy`; `BuddyPresence` in Shared/Model, which the extensions don't
    /// see): everything but "quiet" does.
    static func showsBuddy(_ raw: String?) -> Bool {
        raw != "quiet"
    }

    /// Theo's face where nothing on the day's plan is open and nothing waits: happy once the
    /// plan is all done, neutral with nothing planned. nil while something is open or waiting
    /// (the widget lists it, and the figure stays away).
    static func buddyMood(_ page: WidgetSnapshot.Page) -> TheoBuddy.Mood? {
        guard page.open == 0, (page.waiting ?? 0) == 0 else { return nil }
        return (page.plannedDone ?? page.done) > 0 ? .happy : .neutral
    }
}

/// Today's sun, in Today's orange.
struct TodaySunIcon: View {
    var body: some View {
        Image(systemName: "sun.max.fill")
            .foregroundStyle(WidgetTint.today)
            .widgetAccentable()
    }
}
