import SwiftUI
import SwiftData
import Charts
import UniformTypeIdentifiers
import TheoCore

/// A look back at one day (today while it's still going): the Power Hours done and on what,
/// how that compares with the days before, a quiet share of the day's tasks that got done, and
/// the finished tasks, which export as CSV. What's shown is set here (Show menu) or in Settings.
struct DayReviewView: View {
    let day: Date

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// The largest text sizes stack the figures and the split instead of squeezing them.
    @Environment(\.dynamicTypeSize) private var typeSize
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil })
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    @AppStorage(Prefs.reviewPowerHours) private var showPowerHours = true
    @AppStorage(Prefs.reviewBreakdown) private var showBreakdown = true
    @AppStorage(Prefs.reviewComparison) private var showComparison = true
    @AppStorage(Prefs.reviewShare) private var showShare = true
    @AppStorage(Prefs.reviewTasks) private var showTasks = true
    @AppStorage(Prefs.reviewCompareDays) private var compareDays = 7
    @State private var savingRange: ReviewExport.Range?
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.buddyPresence, store: UserDefaults.standard) private var presenceRaw = BuddyPresence.standard.rawValue

    private var accent: Color { (AccentChoice(rawValue: accentRaw) ?? .standard).color }
    private var showsBuddy: Bool { (BuddyPresence(rawValue: presenceRaw) ?? .standard).showsFigure }

    private var boundary: DayBoundary { DayBoundary.current }
    private var isToday: Bool { Calendar.current.isDate(day, inSameDayAs: app.dayStart) }

    var body: some View {
        let byDay = finishedByDay()
        let done = (byDay[day] ?? []).sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
        // The groups' lines once for the day and the days it's compared with.
        let starts = (1...max(1, compareDays)).map { boundary.dayStart(byAdding: -$0, to: day) }
        // The page already has every live line: grouped here instead of fetched again.
        let full = Dictionary(grouping: tasks, by: \.groupID)
        let split = PageBuilder.estimateSplits(done, fullSections: full).done
        let powerHours = split.total
        // The ring counts the day's plan as Today's does: the groups that are on (and, during a
        // Focus, the groups it shows), tasks finished without a plan left out of it.
        let shown = FocusFilterState.shown(app.focusFilterShown, in: groups)
        let plan = planProgress(open: stillOpen(done: done, shown: shown), done: done, shown: shown)
        let history = starts.map { start -> DayReview.Day in
            let items = byDay[start] ?? []
            let itemSplit = PageBuilder.estimateSplits(items, fullSections: full).done
            return DayReview.Day(start: start, powerHours: itemSplit.total, done: items.count, witl: itemSplit.witl)
        }
        let reviewed = DayReview.Day(start: day, powerHours: powerHours, done: done.count, witl: split.witl)

        List {
            Section {
                summary(powerHours: powerHours, split: split, done: done.count, plan: plan, history: history)
                    // Washed in the accent, like Today's summary card.
                    .listRowBackground(
                        LinearGradient(colors: [accent.opacity(0.18), accent.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            .background(Palette.card)
                    )
            }
            if isToday {
                tomorrowSection
            }
            if showComparison {
                Section {
                    comparisonChart(today: reviewed, history: history)
                } header: {
                    sectionTitle("Compared with the \(compareDays) days before")
                }
                .theoRows()
            }
            if showBreakdown && !done.isEmpty {
                Section {
                    breakdown(done)
                } header: {
                    sectionTitle("Worked On")
                }
                .theoRows()
            }
            if showTasks {
                Section {
                    if done.isEmpty {
                        Text(isToday ? "Nothing finished yet today." : "Nothing was finished that day.")
                            .theoFont(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    // By group, each with its Power Hours; finished subtasks under their task.
                    ForEach(closeGroups(done)) { group in
                        CloseGroupRow(group: group, showsPowerHours: showPowerHours)
                        ForEach(group.lines) { line in
                            FinishedRow(line: line)
                        }
                    }
                } header: {
                    sectionTitle("Finished · \(done.count)")
                }
                .theoRows()
                let stands = standsOfTheDay()
                if !stands.isEmpty {
                    Section {
                        ForEach(stands, id: \.entry.id) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    if let id = item.task.idLabel {
                                        Text(id)
                                            .theoFont(.caption2, weight: .medium)
                                            .monospacedDigit()
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text(item.task.trimmedTitle.isEmpty ? "Untitled" : item.task.trimmedTitle)
                                        .theoFont(.subheadline, weight: .semibold)
                                }
                                StandEntryView(entry: item.entry)
                            }
                        }
                    } header: {
                        sectionTitle("Stands · \(stands.count)")
                    }
                    .theoRows()
                }
            }
        }
        .theoGroupedBackground()
        .navigationTitle(isToday ? "Day Review" : DateText.pageTitle(day))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
                    #if os(iOS)
                    // Esc on an iPad's keyboard closes the review.
                    .keyboardShortcut(.cancelAction)
                    #endif
            }
            ToolbarItem(placement: .primaryAction) {
                exportMenu(byDay: byDay)
            }
            ToolbarItem(placement: .primaryAction) {
                showMenu
            }
        }
        .fileExporter(
            isPresented: Binding(get: { savingRange != nil }, set: { if !$0 { savingRange = nil } }),
            document: savingRange.map { CSVDocument(text: ReviewExport.csv(range: $0, day: day, byDay: byDay, groups: groups)) },
            contentType: .commaSeparatedText,
            defaultFilename: savingRange.map { ReviewExport.fileName(range: $0, day: day) }
        ) { result in
            savingRange = nil
            switch result {
            case .success:
                app.show("Saved")
            case .failure(let error):
                app.show("Couldn't save: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    /// The end of the day from here: what today's plan still has open moves to tomorrow (with
    /// Undo in the toast), and Plan opens on tomorrow.
    @ViewBuilder
    private var tomorrowSection: some View {
        let movable = movableToTomorrow()
        let tomorrow = boundary.dayStart(byAdding: 1, to: day)
        Section {
            if !movable.isEmpty {
                Button {
                    Motion.animate(Motion.list) { app.plan(movable, for: tomorrow) }
                } label: {
                    Label(movable.count == 1 ? "Move 1 Open Task to Tomorrow" : "Move \(movable.count) Open Tasks to Tomorrow",
                          systemImage: "moon.zzz.fill")
                }
            }
            Button {
                dismiss()
                app.openPlan(on: tomorrow)
            } label: {
                Label("Plan Tomorrow", systemImage: "sunrise")
            }
        }
        .theoRows()
    }

    // MARK: - Data

    /// What Today's ⋯ → Move Open Tasks to Tomorrow would move: planned for today and still
    /// open, in the groups that are on (and, during a Focus, the groups it shows).
    private func movableToTomorrow() -> [TaskItem] {
        let shown = FocusFilterState.shown(app.focusFilterShown, in: groups)
        return tasks.activeOnly(groups).focusFiltered(to: shown).filter { !$0.isDone && $0.isPlanned(for: day) }
    }

    /// Finished tasks by the (logical) day they were finished.
    private func finishedByDay() -> [Date: [TaskItem]] {
        var result: [Date: [TaskItem]] = [:]
        for task in tasks where task.isDone {
            guard let completed = task.completedAt else { continue }
            result[boundary.start(of: completed), default: []].append(task)
        }
        return result
    }

    /// What was on the day's page and isn't done (today: still open; earlier: left open then),
    /// in the groups that are on and, during a Focus, the groups it shows (`shown`).
    private func stillOpen(done: [TaskItem], shown: Set<UUID>?) -> [TaskItem] {
        let end = boundary.end(ofDayStarting: day)
        let finished = Set(done.map(\.uuid))
        return tasks.activeOnly(groups).focusFiltered(to: shown).filter { task in
            guard !finished.contains(task.uuid) else { return false }
            if isToday { return !task.isDone && PageBuilder.isOnToday(task, dayStart: day) }
            // Also what was carried over to a later day: it was on this day's plan.
            return task.wasPlanned(on: day) && (!task.isDone || (task.completedAt ?? .distantPast) >= end)
        }
    }

    /// The day's plan as its ring counts it: what was left open, what got done on the plan and
    /// what got done without one (out of the ring, as on Today), in the groups Today shows.
    private func planProgress(open: [TaskItem], done: [TaskItem], shown: Set<UUID>?) -> PlanProgress {
        var progress = PlanProgress()
        for _ in open { progress.add(isDone: false, wasPlanned: true) }
        for task in done.activeOnly(groups).focusFiltered(to: shown) {
            progress.add(isDone: true, wasPlanned: task.wasPlanned(on: day))
        }
        return progress
    }

    /// The stands noted during the day (where tasks were left), in the order they were noted.
    private func standsOfTheDay() -> [(task: TaskItem, entry: StandEntry)] {
        let end = boundary.end(ofDayStarting: day)
        return tasks.filter(\.hasStand)
            .flatMap { task in TaskStand.recorded(task.standEntries, from: day, to: end).map { (task: task, entry: $0) } }
            .sorted { $0.entry.at < $1.entry.at }
    }

    /// The day's finished tasks by group (most Power Hours first), each group's lines as
    /// `DayClose` lays them out: main tasks with their finished subtasks, and a main task that
    /// isn't finished shown (unchecked) above its finished subtasks.
    private func closeGroups(_ done: [TaskItem]) -> [CloseGroup] {
        let sections = PageBuilder.sections(containing: done)
        var result: [CloseGroup] = []
        for (key, finishedHere) in Dictionary(grouping: done, by: \.groupID) {
            let ids = Set(finishedHere.map(\.uuid))
            var full = sections[key] ?? finishedHere
            if !ids.isSubset(of: Set(full.map(\.uuid))) { full = finishedHere }
            full = full.inManualOrder()
            let finished = Set(full.indices.filter { ids.contains(full[$0].uuid) })
            let lines = DayClose.blocks(ordered: full, finished: finished).flatMap { $0 }.map { line in
                CloseLine(task: full[line.index], depth: line.depth, finished: line.finished, counts: line.counts)
            }
            let group = key.flatMap { id in groups.first { $0.uuid == id } }
            let split = PageBuilder.estimateSplits(finishedHere).done
            result.append(CloseGroup(
                id: key?.uuidString ?? "quick",
                title: group.map { GroupTree.path(of: $0, in: groups) } ?? String(localized: "Quick Entry"),
                symbol: group?.symbol ?? "tray.and.arrow.down.fill",
                color: group?.color.color ?? .secondary,
                powerHours: split.total,
                witl: split.witl,
                count: finishedHere.count,
                lines: lines
            ))
        }
        return result.sorted {
            if $0.powerHours != $1.powerHours { return $0.powerHours > $1.powerHours }
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.title < $1.title
        }
    }

    // MARK: - Sections

    /// A section's title, as on the other pages: a headline in the text colour.
    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .theoFont(.headline)
            .foregroundStyle(.primary)
            .textCase(nil)
            .modifier(RollingFigures(text: title))
    }

    private func summary(powerHours: Double, split: PowerHours.Split, done: Int, plan: PlanProgress, history: [DayReview.Day]) -> some View {
        // A usual day as Today's header counts it: the days that had work done (days off and
        // the days before Theo don't pull it down), and none until two of them.
        let average = DayReview.activeAverage(history)
        // The figure shown for it ("~1 PH"), which the "vs. a usual day" line compares with.
        let shownUsual = (average * 4).rounded() / 4
        let ratio = DayReview.ratio(powerHours, average: average)
        let rank = DayReview.rank(of: powerHours, among: history)
        return VStack(alignment: .leading, spacing: 12) {
            if showsBuddy {
                // Theo beside the figures while there's room for him (never over them); pleased
                // when something got done that day. The figures say what he means.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: Space.m) {
                        TheoBuddy(mood: done > 0 ? .happy : .neutral, detail: .avatar)
                            .frame(width: 56, height: 56)
                        figuresRow(powerHours: powerHours, done: done, plan: plan)
                    }
                    figuresRow(powerHours: powerHours, done: done, plan: plan)
                }
            } else {
                figuresRow(powerHours: powerHours, done: done, plan: plan)
            }
            if showPowerHours, split.witl > 0.0001 {
                splitLine(split)
            }
            if showComparison, showPowerHours, average > 0 {
                comparisonLine(delta: powerHours - (shownUsual > 0 ? shownUsual : average), average: average)
                if rank == 1, powerHours > 0, let ratio, ratio > 1.05 {
                    bestDayLine
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// The day's Power Hours and tasks done, and how much of the plan got done. At the largest
    /// text sizes one under the other, so the big figure stays whole on its line.
    private func figuresRow(powerHours: Double, done: Int, plan: PlanProgress) -> some View {
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.m))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        return layout {
            if showPowerHours {
                powerHoursFigure(powerHours)
            }
            tasksFigure(done)
            if !typeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            if showShare, plan.plannedDone + plan.open > 0 {
                shareRing(plan.share)
            }
        }
    }

    /// The day's Power Hours, big and rounded, with the unit smaller beside it.
    private func powerHoursFigure(_ powerHours: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(PowerHours.number(powerHours))
                    .theoFont(.largeTitle, weight: .bold, design: .rounded)
                    .rollingNumber(powerHours)
                    // One number on one line ("1,25", never "1,2" over "5").
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    // The figure gets the room first: the unit gives way before it does (at the
                    // largest sizes "1,25" shrank under a full-size "PH").
                    .layoutPriority(1)
                Text("PH")
                    .theoFont(.title2, weight: .semibold, design: .rounded)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            Text(isToday ? "worked so far" : "worked")
                .theoFont(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(PowerHours.spoken(PowerHours.format(powerHours) + (isToday ? " worked so far" : " worked")))
    }

    /// The day's Power Hours told apart: focus hours, and the ones done during tutoring (WITL).
    /// Only the icons carry their colours, so the comparison below stays the one coloured line.
    private func splitLine(_ split: PowerHours.Split) -> some View {
        // At the largest text sizes one under the other, each phrase whole.
        let layout: AnyLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 14))
        return layout {
            Label {
                Text(PowerHours.number(split.focus) + " PH focus")
            } icon: {
                Image(systemName: "scope")
                    .foregroundStyle(Tint.powerHours)
            }
            Label {
                Text(PowerHours.formatWITL(split.witl) + " · tutoring")
            } icon: {
                Image(systemName: "graduationcap.fill")
                    .foregroundStyle(Tint.witl)
            }
        }
        .foregroundStyle(Color.primary)
        .theoFont(.subheadline, weight: .semibold)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(PowerHours.spoken(PowerHours.number(split.focus) + " PH focus · " + PowerHours.formatWITL(split.witl)))
    }

    private func tasksFigure(_ done: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(done)")
                .theoFont(showPowerHours ? .title2 : .largeTitle, weight: .bold, design: .rounded)
                .rollingNumber(done)
            Text(done == 1 ? "task done" : "tasks done")
                .theoFont(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// The share ring's side: 44 points at the standard text size, growing with its figure so
    /// "100%" stays inside it at the largest sizes.
    @ScaledMetric(relativeTo: .caption2) private var shareRingSide: CGFloat = 44

    /// Quietly: how much of the day's plan got done.
    private func shareRing(_ share: Double) -> some View {
        VStack(spacing: 4) {
            ZStack {
                ProgressRing(progress: share)
                Text(share.formatted(.percent.precision(.fractionLength(0))))
                    .theoFont(.caption2, weight: .semibold, design: .rounded)
                    .rollingNumber(share)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(width: shareRingSide, height: shareRingSide)
            Text("of the plan")
                .theoFont(.caption2)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(Int((share * 100).rounded())) percent of the day's plan done")
    }

    /// The day against the average: green and pointing up when it's ahead, a calm grey when
    /// it's behind. The figure says it in one short line; what a usual day is follows below it,
    /// smaller and quieter, both aligned after the arrow.
    private func comparisonLine(delta: Double, average: Double) -> some View {
        let ahead = delta >= 0
        // A no-break space between the figure and "PH", as in the usual day below.
        let text = DayReview.signed(delta).replacingOccurrences(of: " ", with: "\u{00A0}") + " vs. a usual day"
        // The usual day as Today, Plan and the This Week widget say it (to the quarter), with a
        // no-break space so "PH" never wraps away from its number.
        let usual = "Usual day " + PowerHours.usualDay(average).replacingOccurrences(of: " ", with: "\u{00A0}") + ": the average of the days with work in the last \(compareDays) days"
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: ahead ? "arrow.up.right" : "arrow.down.right")
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .modifier(RollingFigures(text: text))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(PowerHours.spoken(text))
                // Plain grey, not a paler shade of the line's green.
                Text(usual)
                    .theoFont(.caption)
                    .foregroundStyle(Color.secondary)
                    .modifier(RollingFigures(text: usual))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(PowerHours.spoken(usual))
            }
        }
        .theoFont(.subheadline, weight: .medium)
        .foregroundStyle(ahead ? Tint.doneInk : Color.secondary)
        .accessibilityElement(children: .combine)
    }

    private var bestDayLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "star.fill")
                .foregroundStyle(.yellow)
                .accessibilityHidden(true)
            Text("Your best day in \(compareDays + 1) days")
        }
        .theoFont(.caption, weight: .semibold)
    }

    private func comparisonChart(today: DayReview.Day, history: [DayReview.Day]) -> some View {
        let days = (history.reversed() + [today])
        let average = DayReview.activeAverage(history)
        // A week gets short weekday names (Tue and Thu look different, unlike "T" and "T");
        // 14 or 30 days get a date on every 7th day.
        let isWeek = days.count <= 8
        let labelEvery = isWeek ? 1 : 7
        let labelFormat = isWeek
            ? Date.FormatStyle().weekday(.abbreviated)
            : Date.FormatStyle().day().month(.defaultDigits)
        // The day itself in the accent the user picked, the days before it quiet.
        let todayStyle = AnyShapeStyle(accent.gradient)
        let otherStyle = AnyShapeStyle(Color.secondary.opacity(0.3))
        // Tutoring hours (WITL) sit on top of each day's bar, in their own colour.
        let showsWITL = showPowerHours && days.contains { $0.witl > 0.0001 }
        let yName: String = showPowerHours ? "Power Hours" : "Tasks"
        // The week's last bar is the same weekday as its first: under today's it says "Today".
        let marksToday: Bool = isWeek && isToday
        let todayStart: Date = today.start
        return Chart {
            ForEach(days, id: \.start) { item in
                BarMark(
                    x: .value("Day", item.start, unit: .day),
                    y: .value(yName, showPowerHours ? (showsWITL ? item.powerHours - item.witl : item.powerHours) : Double(item.done))
                )
                .foregroundStyle(item.start == today.start ? todayStyle : otherStyle)
                .cornerRadius(6)
                .accessibilityLabel(Text(spokenDay(item.start, today: today)))
                .accessibilityValue(Text(spokenBar(item)))
                if showsWITL, item.witl > 0.0001 {
                    // Its figure is in the day's bar's value, for VoiceOver.
                    BarMark(
                        x: .value("Day", item.start, unit: .day),
                        y: .value(yName, item.witl)
                    )
                    .foregroundStyle(item.start == today.start ? AnyShapeStyle(Tint.witl.gradient) : AnyShapeStyle(Tint.witl.opacity(0.35)))
                    .cornerRadius(6)
                    .accessibilityHidden(true)
                }
            }
            if average > 0, showPowerHours {
                RuleMark(y: .value("Average", average))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .foregroundStyle(Color.secondary)
                    .annotation(position: .top, alignment: .leading) {
                        Text("usual day")
                            .theoFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: labelEvery)) { value in
                AxisValueLabel {
                    Text(value.as(Date.self).map { marksToday && Calendar.current.isDate($0, inSameDayAs: todayStart) ? "Today" : $0.formatted(labelFormat) } ?? "")
                }
            }
        }
        .chartYAxisLabel(showPowerHours ? "PH" : "tasks")
        // The axis labels stop growing where they would run into each other (VoiceOver still
        // reads every bar); at the largest sizes the chart gets taller instead.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(height: typeSize.isAccessibilitySize ? 220 : 140)
        .padding(.vertical, 6)
        .animation(Motion.resolved(Motion.layout), value: compareDays)
        .animation(Motion.resolved(Motion.layout), value: showPowerHours)
    }

    /// One bar of the comparison as VoiceOver says it: "2,5 Power Hours (0,5 Power Hours during
    /// tutoring), 4 done", or "4 done" while Power Hours are hidden.
    private func spokenBar(_ item: DayReview.Day) -> String {
        guard showPowerHours else { return "\(item.done) done" }
        var figures: String = PowerHours.format(item.powerHours)
        if item.witl > 0.0001 { figures += " (" + PowerHours.formatWITL(item.witl) + ")" }
        return PowerHours.spoken(figures) + ", \(item.done) done"
    }

    /// A bar's day for VoiceOver: "Today", or "Wednesday 16 December" in the device's language.
    private func spokenDay(_ start: Date, today: DayReview.Day) -> String {
        if isToday && start == today.start { return "Today" }
        return start.formatted(.dateTime.weekday(.wide).day().month())
    }

    /// Power Hours (and tasks) per top-level group.
    private func breakdown(_ done: [TaskItem]) -> some View {
        let full = PageBuilder.sections(containing: done)
        let rows = Sections.byTopGroup(done, groups: groups)
            .filter { !$0.tasks.isEmpty }
            .map { item -> GroupWork in
                let split = PageBuilder.estimateSplits(item.tasks, fullSections: full).done
                return GroupWork(id: item.key, title: item.title, color: item.color, symbol: item.symbol,
                                 powerHours: split.total, witl: split.witl, count: item.tasks.count)
            }
            .sorted { ($0.powerHours, $0.count) > ($1.powerHours, $1.count) }
        let most = max(rows.map(\.powerHours).max() ?? 0, 0.01)
        return ForEach(rows) { row in
            breakdownRow(row, most: most)
        }
    }

    /// One group's share of the day: its icon in its colour, its name in the text colour, the
    /// figures, and a bar in its colour on a faint track.
    private func breakdownRow(_ row: GroupWork, most: Double) -> some View {
        let witl = row.witl > 0.0001 ? " (" + PowerHours.formatWITL(row.witl) + ")" : ""
        let figures = (showPowerHours ? PowerHours.format(row.powerHours) + witl + " · " : "") + "\(row.count) done"
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label {
                    Text(row.title)
                } icon: {
                    Image(systemName: row.symbol)
                        .foregroundStyle(row.color)
                }
                .theoFont(.subheadline, weight: .semibold)
                Spacer()
                Text(figures)
                    .theoFont(.caption, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(PowerHours.spoken(figures))
            }
            if showPowerHours {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.secondary.opacity(0.12))
                        Capsule()
                            .fill(row.color.gradient)
                            .frame(width: max(6, geo.size.width * row.powerHours / most))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Menus

    private func exportMenu(byDay: [Date: [TaskItem]]) -> some View {
        Menu {
            Section("Share Finished Tasks as CSV") {
                ForEach(ReviewExport.Range.allCases) { range in
                    ShareLink(
                        item: CSVFile(name: ReviewExport.fileName(range: range, day: day)) {
                            ReviewExport.csv(range: range, day: day, byDay: byDay, groups: groups)
                        },
                        preview: SharePreview(ReviewExport.fileName(range: range, day: day))
                    ) {
                        Label(range.title, systemImage: range.symbol)
                    }
                }
            }
            Section("Save as File") {
                ForEach(ReviewExport.Range.allCases) { range in
                    Button {
                        savingRange = range
                    } label: {
                        Label(range.title + "…", systemImage: "square.and.arrow.down")
                    }
                }
            }
        } label: {
            Label("Export CSV", systemImage: "square.and.arrow.up")
        }
    }

    /// What the review shows. Sections that come or go slide into place.
    private var showMenu: some View {
        let motion: Animation = Motion.resolved(Motion.layout)
        return Menu {
            Toggle("Power Hours Worked", isOn: $showPowerHours.animation(motion))
            Toggle("Worked On", isOn: $showBreakdown.animation(motion))
            Toggle("Comparison", isOn: $showComparison.animation(motion))
            Toggle("Share of the Plan Done", isOn: $showShare.animation(motion))
            Toggle("Finished Tasks", isOn: $showTasks.animation(motion))
            Picker("Compare With", selection: $compareDays.animation(motion)) {
                ForEach([7, 14, 30], id: \.self) { days in
                    Text("\(days) days before").tag(days)
                }
            }
        } label: {
            Label("Show", systemImage: "slider.horizontal.3")
        }
    }
}

/// One top-level group's share of the day.
private struct GroupWork: Identifiable {
    let id: String
    let title: String
    let color: Color
    let symbol: String
    let powerHours: Double
    /// The part done during tutoring (WITL).
    var witl: Double = 0
    let count: Int
}

/// A finished task: when, where (the group's icon in its colour, its name as quiet as the
/// time), and how many Power Hours.
/// One group of the day's finished work.
private struct CloseGroup: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let color: Color
    let powerHours: Double
    /// The part done during tutoring (WITL).
    let witl: Double
    let count: Int
    let lines: [CloseLine]
}

private struct CloseLine: Identifiable {
    let task: TaskItem
    let depth: Int
    /// false: the task of finished subtasks, itself still open (or finished another day).
    let finished: Bool
    /// Its Power Hours count in the day's total.
    let counts: Bool
    var id: UUID { task.uuid }
}

/// A group's heading in the finished list: its icon in its colour, its path, and what it got.
private struct CloseGroupRow: View {
    let group: CloseGroup
    let showsPowerHours: Bool

    var body: some View {
        let witl = group.witl > 0.0001 ? " (" + PowerHours.formatWITL(group.witl) + ")" : ""
        let figures = (showsPowerHours && group.powerHours > 0 ? PowerHours.format(group.powerHours) + witl + " · " : "") + "\(group.count) done"
        HStack {
            Label {
                Text(group.title)
            } icon: {
                Image(systemName: group.symbol)
                    .foregroundStyle(group.color)
            }
            .theoFont(.subheadline, weight: .semibold)
            .lineLimit(1)
            Spacer(minLength: 8)
            Text(figures)
                .theoFont(.caption, weight: .semibold)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel(PowerHours.spoken(figures))
        }
        .padding(.top, 6)
        .accessibilityElement(children: .combine)
    }
}

/// A finished task (with its ID, time and the Power Hours it counts with), indented under its
/// task; a task shown only for its finished subtasks has an empty circle and quiet text.
private struct FinishedRow: View {
    let line: CloseLine

    private var task: TaskItem { line.task }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: line.finished ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(line.finished ? AnyShapeStyle(Tint.done) : AnyShapeStyle(HierarchicalShapeStyle.tertiary))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if let id = task.idLabel {
                        Text(id)
                            .theoFont(.caption2, weight: .medium)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                    Text(task.trimmedTitle.isEmpty ? "Untitled" : task.trimmedTitle)
                        .theoBodyFont()
                        .foregroundStyle(line.finished ? Color.primary : Color.secondary)
                }
                if line.finished, let completed = task.completedAt {
                    Text(completed.formatted(date: .omitted, time: .shortened))
                        .monospacedDigit()
                        .theoFont(.caption)
                        .foregroundStyle(.secondary)
                } else if !line.finished {
                    Text(task.isDone ? "Task, finished another day" : "Task, still open")
                        .theoFont(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
            if line.counts && task.estimate > 0 {
                // Quiet figures: "PH" or "WITL" says which kind they are.
                Text(PowerHours.format(task.estimate, witl: task.isWITL))
                    .theoFont(.caption, weight: .semibold, design: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(PowerHours.spoken(PowerHours.format(task.estimate, witl: task.isWITL)))
            }
        }
        .padding(.leading, CGFloat(line.depth) * 22)
    }
}

/// The finished tasks of a stretch of days as spreadsheet text.
enum ReviewExport {
    enum Range: String, CaseIterable, Identifiable {
        case day, week, month, all

        var id: String { rawValue }

        var title: String {
            switch self {
            case .day: "This Day"
            case .week: "Last 7 Days"
            case .month: "Last 30 Days"
            case .all: "Everything"
            }
        }

        var symbol: String {
            switch self {
            case .day: "sun.max"
            case .week: "calendar"
            case .month: "calendar.badge.clock"
            case .all: "tray.full"
            }
        }

        /// How many days back from (and including) the reviewed day; nil = all.
        var days: Int? {
            switch self {
            case .day: 1
            case .week: 7
            case .month: 30
            case .all: nil
            }
        }
    }

    static func fileName(range: Range, day: Date) -> String {
        let stamp = dayFormatter.string(from: day)
        return switch range {
        case .day: "Theo finished \(stamp).csv"
        case .week: "Theo finished 7 days to \(stamp).csv"
        case .month: "Theo finished 30 days to \(stamp).csv"
        case .all: "Theo finished tasks.csv"
        }
    }

    static func csv(range: Range, day: Date, byDay: [Date: [TaskItem]], groups: [TaskGroup], locale: Locale = .current) -> String {
        let boundary = DayBoundary.current
        let first = range.days.map { boundary.dayStart(byAdding: -($0 - 1), to: day) }
        let days = byDay.keys.filter { start in start <= day && first.map { start >= $0 } ?? true }.sorted()
        let format = CSV.Format.for(locale)
        var rows: [[String]] = []
        for start in days {
            let tasks = (byDay[start] ?? []).sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
            for task in tasks {
                rows.append([
                    dayFormatter.string(from: start),
                    task.completedAt.map { timeFormatter.string(from: $0) } ?? "",
                    task.trimmedTitle,
                    task.group.flatMap { $0.deletedAt == nil ? GroupTree.path(of: $0, in: groups) : nil } ?? "Quick Entry",
                    CSV.number(task.estimate, format: format),
                    task.isWITL ? CSV.number(task.estimate, format: format) : "",
                    CSV.number((task.focusSeconds / 60).rounded(), format: format),
                    "\(task.importanceLevel)",
                    task.dueLocal.map { dayFormatter.string(from: $0) } ?? "",
                    task.tags.map { "#" + $0 }.joined(separator: " "),
                ])
            }
        }
        let header = ["Day", "Finished", "Task", "Group", "Power Hours", "Of It WITL", "Focus Minutes", "Importance", "Deadline", "Tags"]
        // The byte order mark makes Excel read umlauts right; Numbers doesn't mind it.
        return "\u{FEFF}" + CSV.document(header: header, rows: rows, format: format)
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()
}

/// A CSV file to share.
/// The text is only made when it's shared: building all four files (one of them every task
/// ever finished) on every redraw made the review slow to open and to change.
struct CSVFile: Transferable {
    let name: String
    let make: @MainActor @Sendable () -> String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            let text = await MainActor.run { file.make() }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.name)
            try Data(text.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

/// A CSV file to save.
struct CSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
