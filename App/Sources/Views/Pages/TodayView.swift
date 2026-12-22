import SwiftUI
import SwiftData
import TheoCore

/// Which day the Today tab shows, against today.
enum PageDay: Equatable {
    case past, today, future

    init(_ dayStart: Date, today: Date) {
        self = dayStart < today ? .past : (dayStart > today ? .future : .today)
    }
}

/// The daily page: only what was planned for today, ranked by importance and urgency, with
/// finished tasks sinking to the bottom. Nothing lands here by itself; Plan picks the tasks, and
/// a strip under the header offers what earlier days left open and what's due without a plan.
/// ‹ and › in the header step to other days on the same page: a past day shows what got done
/// and what its plan left open, a coming day what's planned for it.
struct TodayView: View {
    let dayStart: Date

    @Environment(AppModel.self) private var app
    /// The open tasks and those finished in the last two weeks: the page, the carry-over strip,
    /// the last week (for "usually") and the sections that nest each line under its parent all
    /// come from this one fetch, which doesn't grow with the whole history.
    @Query private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    @AppStorage(Prefs.completedMode) private var completedRaw = CompletedMode.bottom.rawValue
    @AppStorage(Prefs.quickEntryCollapsed) private var quickCollapsed = false
    @AppStorage(Prefs.todayGrouping) private var groupingRaw = TodayGrouping.ranked.rawValue
    @State private var filter: TaskFilter = .all
    /// What a usual day gets done and what the day before got done, kept between renders: they
    /// change only when something is finished, so typing into a line doesn't recount a week.
    @State private var weekCache: WeekFigures?

    init(dayStart: Date) {
        self.dayStart = dayStart
        let since = DayBoundary.current.dayStart(byAdding: -14, to: dayStart)
        let past = Date.distantPast
        _tasks = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sort: \TaskItem.sortOrder)
    }

    private var completed: CompletedMode { CompletedMode(rawValue: completedRaw) ?? .bottom }
    private var grouping: TodayGrouping { TodayGrouping(rawValue: groupingRaw) ?? .ranked }

    /// `sections`: every live task by group, so a subtask planned without its parent stands on
    /// its own instead of under whatever line comes before it.
    private func rows(for visible: [TaskItem], sections: [UUID?: [TaskItem]]) -> [ListRow] {
        let filtered = visible.filter { filter.matches($0, today: dayStart) }
        var options = PageBuilder.Options(completed: completed, style: RowStyle(showGroup: true), collapsedTasks: app.collapsedTaskIDs, rankDay: dayStart)
        options.fullSections = sections
        switch grouping {
        case .ranked:
            return PageBuilder.rankedRows(filtered, options: options)
        case .groups:
            options.style = RowStyle()
            if filter != .all {
                options.showEmptyPlaceholders = false
                let rows = PageBuilder.page(tasks: filtered, groups: groups.activeOnly, quickEntryCollapsed: false, options: options)
                return Self.droppingEmptySections(rows)
            }
            return PageBuilder.page(tasks: filtered, groups: groups.activeOnly, quickEntryCollapsed: quickCollapsed, options: options)
        case .topGroups:
            return PageBuilder.rankedSections(Sections.byTopGroup(filtered, groups: groups.activeOnly), options: options)
        case .deadline:
            return PageBuilder.labeled(Sections.byDeadline(filtered, groups: groups, today: dayStart, includeNone: true), options: options)
        case .priority:
            return PageBuilder.labeled(Sections.byPriority(filtered, groups: groups, includeNone: true), options: options)
        case .tags:
            return PageBuilder.labeled(Sections.byTag(filtered), options: options)
        case .size:
            return PageBuilder.labeled(Sections.bySize(filtered), options: options)
        }
    }

    /// Finished in the seven days before today, by the (logical) day they were finished.
    private func finishedLastWeek() -> [Date: [TaskItem]] {
        let boundary = DayBoundary.current
        let weekStart = boundary.dayStart(byAdding: -7, to: dayStart)
        var result: [Date: [TaskItem]] = [:]
        for task in tasks where task.isDone {
            guard let finishedAt = task.completedAt, finishedAt >= weekStart, finishedAt < dayStart else { continue }
            result[boundary.start(of: finishedAt), default: []].append(task)
        }
        return result
    }

    /// What the week's figures are read from: the page's day and the finished lines the query
    /// holds (how many, the latest, their Power Hours). Cheap to take on every render.
    private struct DoneSignature: Hashable {
        var day: Date
        var count = 0
        var latest = Date.distantPast
        var estimates = 0.0
    }

    /// The figures that only move when something is finished (or unfinished).
    private struct WeekFigures {
        let signature: DoneSignature
        /// Power Hours a usual day gets done (0 until there's enough history to tell).
        let usual: Double
        /// Finished on the day before the page's, for the empty page's link to its review.
        let doneDayBefore: [TaskItem]
    }

    private func doneSignature() -> DoneSignature {
        var signature = DoneSignature(day: dayStart)
        for task in tasks where task.isDone {
            signature.count += 1
            signature.estimates += task.estimate
            if let finishedAt = task.completedAt, finishedAt > signature.latest { signature.latest = finishedAt }
        }
        return signature
    }

    /// The kept figures while they're current, else counted afresh (`body` then keeps them).
    private func weekFigures(_ signature: DoneSignature, sections: [UUID?: [TaskItem]]) -> WeekFigures {
        if let weekCache, weekCache.signature == signature { return weekCache }
        let lastWeek = finishedLastWeek()
        // What a usual day gets done, the way the Day Review counts a day (the page's own
        // sections hold those lines: no second fetch).
        let usual = DayReview.activeAverage(lastWeek.map {
            DayReview.Day(start: $0.key, powerHours: PageBuilder.estimateTotals($0.value, fullSections: sections).done,
                          done: $0.value.count)
        })
        let dayBefore = DayBoundary.current.dayStart(byAdding: -1, to: dayStart)
        return WeekFigures(signature: signature, usual: usual, doneDayBefore: lastWeek[dayBefore] ?? [])
    }

    var body: some View {
        let kind = PageDay(dayStart, today: app.dayStart)
        let active = tasks.activeOnly(groups)
        // Planned for the day, leaving out groups that are switched off; a past day also keeps
        // what its plan left open (carried over since).
        let visible = active.filter {
            kind == .past ? $0.isOnPastPage(of: dayStart) : PageBuilder.isOnToday($0, dayStart: dayStart)
        }
        let sections = Dictionary(grouping: tasks, by: \.groupID)
        let rows = self.rows(for: visible, sections: sections)
        let open = visible.filter { !$0.isDone }.count
        // The ring and "all done" count the day's plan; tasks finished without a plan show apart.
        let done = visible.filter {
            $0.isDone && (kind == .past ? $0.wasPlanned(on: dayStart) : $0.isPlanned(for: dayStart))
        }.count
        let extraDone = visible.count - open - done
        // The day's Power Hours left and done in one pass, with their tutoring (WITL) part.
        let splits = PageBuilder.estimateSplits(visible, fullSections: sections)
        // What earlier days left open is offered on today only.
        let carry = kind == .today
            ? CarryOver.compute(open: active.filter { !$0.isDone }, dayStart: dayStart, sections: sections)
            : CarryOver.Result()
        // Filter chips for the tags still open, in an order that counts the whole day (open and
        // done), so ticking a task off doesn't shuffle the chips under the finger.
        let openTags = Set(visible.filter { !$0.isDone }.flatMap { $0.tags })
        let chipTags = Sections.tags(in: visible).filter(openTags.contains)
        let signature = doneSignature()
        let week = weekFigures(signature, sections: sections)
        // Nothing on the day's plan: the prompt to plan it says so, and the header steps back.
        let showsPlanPrompt = open + done == 0 && (kind != .past || visible.isEmpty)

        // A past day shows what happened: no new lines planned into it, no reordering.
        TaskListView(rows: rows, allowsReorder: kind != .past && grouping.allowsReorder && filter == .all,
                     plansFor: kind == .past ? nil : dayStart, rankOnly: grouping == .ranked, newLines: filter) {
            TodayHeader(
                date: dayStart,
                kind: kind,
                open: open,
                done: done,
                extraDone: extraDone,
                openEstimate: splits.open.total,
                doneEstimate: splits.done.total,
                openWITL: splits.open.witl,
                doneWITL: splits.done.witl,
                usual: week.usual,
                carry: carry,
                offersCarryOver: kind == .today && open + done > 0,
                isBlank: showsPlanPrompt,
                // An empty page has nothing to filter (a filter that's on stays to be turned off).
                showsFilters: !visible.isEmpty || filter != .all,
                filter: $filter,
                tags: chipTags
            )
            if showsPlanPrompt {
                PlanPrompt(
                    dayStart: dayStart,
                    kind: kind,
                    carry: carry,
                    doneYesterday: week.doneDayBefore
                )
            }
        }
        .onChange(of: signature, initial: true) {
            if weekCache?.signature != week.signature { weekCache = week }
        }
        .navigationTitle(DateText.pageName(dayStart, today: app.dayStart))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .primaryAction) {
                focusButton
            }
            if !app.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        app.isSelecting = true
                    } label: {
                        Label("Select", systemImage: "checklist")
                    }
                }
            }
            #else
            ToolbarItem(placement: .primaryAction) {
                focusButton
                    .help("Focus Timer (⇧⌘F)")
            }
            #endif
            ToolbarItem(placement: .primaryAction) {
                pageMenu(rows: rows, visible: visible)
            }
        }
        .safeAreaInset(edge: .bottom) {
            // A day gone by takes no new plans.
            if !app.isSelecting && kind != .past {
                QuickEntryBar(defaultGroupID: nil, placeholder: entryPlaceholder, plansFor: dayStart)
            }
        }
    }

    /// "Add a task for today", "… for tomorrow", "… for Tue, 15 Dec".
    private var entryPlaceholder: String {
        switch DateText.dayDelta(dayStart, today: app.dayStart) {
        case 0: return "Add a task for today"
        case 1: return "Add a task for tomorrow"
        default: return "Add a task for " + DateText.shortDay(dayStart)
        }
    }

    /// Opens the focus timer (the running one, if there is one).
    private var focusButton: some View {
        Button {
            app.showFocus = true
        } label: {
            Label("Focus", systemImage: "scope")
        }
    }

    private func pageMenu(rows: [ListRow], visible: [TaskItem]) -> some View {
        let parents = Self.parents(in: rows)
        return Menu {
            Picker(selection: $groupingRaw) {
                ForEach(TodayGrouping.allCases) { grouping in
                    Label(grouping.title, systemImage: grouping.symbol).tag(grouping.rawValue)
                }
            } label: {
                Label("Group By", systemImage: "rectangle.3.group")
            }
            .pickerStyle(.menu)

            Picker(selection: $completedRaw) {
                ForEach(CompletedMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            } label: {
                Label("Completed Tasks", systemImage: "checkmark.circle")
            }
            .pickerStyle(.menu)

            Divider()
            // The end of a day in one tap: whatever its plan still has open moves to the next
            // day (with Undo in the toast).
            let leftOpen = visible.filter { !$0.isDone && $0.isPlanned(for: dayStart) }
            if PageDay(dayStart, today: app.dayStart) != .past, !leftOpen.isEmpty {
                Button {
                    Motion.animate(Motion.list) {
                        app.plan(leftOpen, for: DayBoundary.current.dayStart(byAdding: 1, to: dayStart))
                    }
                } label: {
                    Label(dayStart == app.dayStart ? "Move Open to Tomorrow" : "Move Open to Next Day", systemImage: "moon.zzz.fill")
                }
            }
            // Only where there's something to fold: group headings, or parents with subtasks.
            if grouping == .groups || !parents.isEmpty {
                Button {
                    setAllCollapsed(false, parents: parents, visible: visible)
                } label: {
                    Label("Expand All", systemImage: "chevron.down.2")
                }
                Button {
                    setAllCollapsed(true, parents: parents, visible: visible)
                } label: {
                    Label("Collapse All", systemImage: "chevron.up.2")
                }
            }
            Button {
                app.reviewDay = DayRef(start: dayStart)
            } label: {
                Label("Day Review", systemImage: "chart.bar.xaxis")
            }
            Button {
                app.standOverview = StandScope(groupID: nil)
            } label: {
                Label("Stand Overview", systemImage: "flag.checkered")
            }
            if !app.isSandbox {
                Button {
                    app.showCalendar = true
                } label: {
                    Label("Calendar Appointments…", systemImage: "calendar.badge.clock")
                }
            }
            Button {
                app.groupEditor = .new
            } label: {
                Label("New Group…", systemImage: "folder.badge.plus")
            }
            Divider()
            if !app.isSandbox {
                #if os(iOS)
                Button {
                    app.showSettings = true
                } label: {
                    Label("Settings…", systemImage: "gearshape")
                }
                #endif
                Button {
                    app.startTour()
                } label: {
                    Label("Take the Tour", systemImage: "graduationcap")
                }
            }
            ShareLink(item: LazyShareText { TextExport.markdown(title: DateText.pageTitle(dayStart), rows: rows) },
                      preview: SharePreview(DateText.pageTitle(dayStart))) {
                Label("Share as Text", systemImage: "square.and.arrow.up")
            }
            Button {
                app.showImport = true
            } label: {
                Label("Import from Notes…", systemImage: "square.and.arrow.down")
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    /// Lines on the page that have subtasks, folded or not.
    private static func parents(in rows: [ListRow]) -> [TaskItem] {
        rows.compactMap { row -> TaskItem? in
            guard case .task(let task, _, let style) = row, style.subtaskCount > 0 else { return nil }
            return task
        }
    }

    /// Groups & Subgroups folds its group headings (synced, as on the group pages). The other
    /// layouts have no headings that fold, so there it folds the parents' subtasks, on this
    /// device only.
    private func setAllCollapsed(_ collapsed: Bool, parents: [TaskItem], visible: [TaskItem]) {
        Motion.animate(Motion.list) {
            if grouping == .groups {
                quickCollapsed = collapsed
                for group in groups where group.isCollapsed != collapsed {
                    app.store.setCollapsed(group, collapsed)
                }
            } else if collapsed {
                for task in parents where !app.collapsedTaskIDs.contains(task.uuid) {
                    app.toggleSubtasks(task)
                }
            } else {
                // Also parents folded inside a folded parent, which aren't rows yet.
                for task in visible where app.collapsedTaskIDs.contains(task.uuid) {
                    app.toggleSubtasks(task)
                }
            }
        }
    }

    /// When a filter is active, headings without matching tasks are hidden.
    static func droppingEmptySections(_ rows: [ListRow]) -> [ListRow] {
        var result: [ListRow] = []
        var pendingHeader: ListRow?
        for row in rows {
            switch row {
            case .header:
                pendingHeader = row
            case .task:
                if let header = pendingHeader {
                    result.append(header)
                    pendingHeader = nil
                }
                result.append(row)
            case .placeholder:
                break
            }
        }
        return result
    }
}

/// Today's header, read as one unit: the ring with the day's count, the date, how many are open
/// and done, and the Power Hours; then the filters and, in the morning, the carry-over strip.
struct TodayHeader: View {
    let date: Date
    /// Today, or a day before or after it (the arrows step there).
    var kind: PageDay = .today
    let open: Int
    /// Planned for the day and done.
    let done: Int
    /// Done today without being planned for it (a routine, a task checked off elsewhere).
    var extraDone: Int = 0
    var openEstimate: Double = 0
    var doneEstimate: Double = 0
    /// The parts of them done during tutoring (WITL), named on their own.
    var openWITL: Double = 0
    var doneWITL: Double = 0
    /// Power Hours a usual day gets done (0 until there's enough history to tell).
    var usual: Double = 0
    var carry = CarryOver.Result()
    /// Shows the carry-over strip (an empty page has the plan prompt's buttons instead).
    var offersCarryOver = false
    @Binding var filter: TaskFilter
    let tags: [String]

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The start of the day the carry-over strip was hidden on (seconds since 1970), per device.
    @AppStorage("today.carryDismissedDay") private var carryDismissedDay: Double = 0
    /// The tour's practice page hides it without touching the real setting.
    @State private var carryHiddenHere = false
    /// Goes up each time the last task planned for the day gets done: the ring bounces once.
    @State private var dayCompletions = 0
    /// The pointer is over the ring (Mac, iPad): a faint disc shows it's a button.
    @State private var hoversRing = false
    /// The calendar to jump to any day is open.
    @State private var picksDay = false
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.notes.rawValue
    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var ringSide: CGFloat { 58 * textScale }
    #else
    @ScaledMetric(relativeTo: .title) private var ringSide: CGFloat = 60
    #endif

    private var total: Int { open + done }

    private var progress: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// Everything planned for the day is done.
    private var dayComplete: Bool { total > 0 && open == 0 }

    /// The line under the big figures (which say how many are left; the ring says how many of
    /// the plan are done, so it isn't said again). nil: nothing more to say.
    private var summary: String? {
        if total == 0 {
            let nothing = kind == .past ? "Nothing was planned" : "Nothing planned yet"
            return extraDone > 0 ? nothing + " · \(extraDone) done" : nothing + "."
        }
        let extra = extraDone > 0 ? " · \(extraDone) more done" : ""
        if open == 0 {
            if kind == .past { return "All planned done" + extra }
            // Never "all done" while earlier days left something open or something is due.
            if !carry.leftOver.isEmpty { return "All planned done · \(carry.leftOver.count) left from earlier" }
            if !carry.dueUnplanned.isEmpty { return "All planned done · \(carry.dueUnplanned.count) due by today" }
            return "Enjoy your day ✨" + extra
        }
        return extraDone > 0 ? "+\(extraDone) done beyond the plan" : nil
    }

    /// A day gone by can't be planned anew, so it doesn't warn.
    private var isOverplanned: Bool {
        kind != .past && DayReview.isOverplanned(planned: openEstimate + doneEstimate, average: usual)
    }

    /// "3,5 PH left · 0,75 done"; tutoring hours in brackets: "1,5 done (0,5 WITL)".
    private var estimateText: String {
        var text = "\(PowerHours.number(openEstimate)) PH " + (kind == .past ? "open" : "left")
        if openWITL > 0.0001 { text += " (" + PowerHours.formatWITL(openWITL) + ")" }
        text += " · \(PowerHours.number(doneEstimate)) done"
        if doneWITL > 0.0001 { text += " (" + PowerHours.formatWITL(doneWITL) + ")" }
        return text
    }

    /// "usual day ~3 PH", or "more than usual (~3 PH)" for a plan clearly bigger; nil until
    /// there's enough history to tell.
    private var usualText: String? {
        guard usual > 0 else { return nil }
        // A usual day to the nearest quarter (a very small one as it is).
        let quarter = (usual * 4).rounded() / 4
        let amount = "~" + PowerHours.format(quarter > 0 ? quarter : usual)
        return isOverplanned ? "more than usual (\(amount))" : "usual day \(amount)"
    }

    /// Finished appointments from the calendar nobody answered yet (Settings → Calendar).
    private var pendingAppointments: Int {
        !app.isSandbox && kind == .today ? app.calendar.pending.count : 0
    }

    private var showsCarryOver: Bool {
        guard offersCarryOver, !carry.isEmpty else { return false }
        if app.isSandbox { return !carryHiddenHere }
        return carryDismissedDay != date.timeIntervalSince1970
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            summaryCard
            filterChips
            if showsCarryOver || pendingAppointments > 0 {
                TodayInbox(date: date, carry: showsCarryOver ? carry : CarryOver.Result(), appointments: pendingAppointments) {
                    hideCarryOver()
                }
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.resolved(Motion.list), value: app.calendar.pending.isEmpty)
        .padding(.vertical, Space.xs)
        // Only the day being finished bounces, not one stepped to that's already done.
        .onChange(of: DayCompletion(date: date, complete: dayComplete)) { before, now in
            if now.complete && !before.complete && now.date == before.date { dayCompletions += 1 }
        }
    }

    private struct DayCompletion: Equatable {
        let date: Date
        let complete: Bool
    }

    /// The day at a glance, on a card washed in the accent: the date, how much is left in big
    /// rounded figures, the ring, and the day's Power Hours as one bar against a usual day.
    /// Confetti when the last planned task gets done.
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .center, spacing: Space.l) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    dayLine
                    headline
                    if let summary {
                        Text(summary)
                            .theoFont(.subheadline)
                            .foregroundStyle(.secondary)
                            .modifier(RollingFigures(text: summary))
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                }
                Spacer(minLength: 0)
                ring
            }
            if openEstimate > 0 || doneEstimate > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    PowerMeter(done: doneEstimate, open: openEstimate, usual: usual, warns: isOverplanned)
                    estimateLine
                }
                .transition(.opacity)
            }
            if let session = app.focus {
                FocusPill(session: session)
                    .transition(.scale(scale: 0.92, anchor: .leading).combined(with: .opacity))
            }
        }
        .theoCard(tint: accent)
        .overlay { ConfettiBurst(trigger: dayCompletions) }
        .animation(Motion.resolved(Motion.layout), value: app.focus != nil)
        // A sideways swipe on the card steps a day, as the arrows do.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            let across = value.translation.width
            guard !app.isSandbox, abs(across) > 60, abs(across) > 2 * abs(value.translation.height) else { return }
            step(across < 0 ? 1 : -1)
        })
    }

    // MARK: - Other days

    /// The date between ‹ and ›, which step to the day before and after; a tap on the date
    /// picks any day, and "Today" leads back. The tour's practice page shows just the date.
    @ViewBuilder
    private var dayLine: some View {
        // The whole date while it fits; beside the "Today" pill a long one ("Wednesday,
        // December 16") shortens to "Wed, Dec 16" instead of ending in "…".
        let title = ViewThatFits(in: .horizontal) {
            dayLineText(DateText.pageTitle(date))
            dayLineText(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .minimumScaleFactor(0.75)
        }
        if app.isSandbox {
            title
        } else {
            HStack(spacing: 2) {
                stepButton(-1)
                Button {
                    picksDay = true
                } label: {
                    title
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows another day")
                .help("Show another day")
                .popover(isPresented: $picksDay) {
                    dayPicker
                }
                stepButton(1)
                if kind != .today {
                    Button {
                        step(0)
                    } label: {
                        Text("Today")
                            .theoFont(.caption, weight: .semibold)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .padding(.leading, 4)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                    .help("Back to today")
                }
            }
            .padding(.leading, -6)
            .sensoryFeedback(.selection, trigger: date)
        }
    }

    private func dayLineText(_ text: String) -> some View {
        Text(text)
            .theoFont(.caption, weight: .bold)
            .textCase(.uppercase)
            .tracking(0.8)
            .foregroundStyle(.tint)
            .lineLimit(1)
    }

    /// ‹ or ›: the day before or after.
    private func stepButton(_ days: Int) -> some View {
        Button {
            step(days)
        } label: {
            Image(systemName: days < 0 ? "chevron.left" : "chevron.right")
                .theoFont(.caption, weight: .bold)
                .foregroundStyle(.tint)
                .frame(width: 26, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(days < 0 ? "Day before" : "Day after")
        .help(days < 0 ? "Day before" : "Day after")
    }

    /// Any day, on a month calendar.
    private var dayPicker: some View {
        DatePicker("Day", selection: Binding(get: { date }, set: { picked in
            picksDay = false
            Motion.animate(Motion.list) { app.showOnToday(picked) }
        }), displayedComponents: .date)
        .datePickerStyle(.graphical)
        .labelsHidden()
        .frame(minWidth: 300)
        .padding()
        .presentationCompactAdaptation(.popover)
    }

    /// Steps the page `days` away (0: back to today).
    private func step(_ days: Int) {
        Motion.animate(Motion.list) { app.stepToday(by: days) }
    }

    /// How much is left, in big rounded figures: "3 to do", or a word when there's nothing.
    @ViewBuilder
    private var headline: some View {
        if total == 0 {
            Text(kind == .past ? (extraDone > 0 ? "\(extraDone) done" : "A quiet day") : "A fresh day")
                .theoFont(.title, weight: .bold, design: .rounded)
        } else if open == 0 {
            Text("All done")
                .theoFont(.title, weight: .bold, design: .rounded)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(open)")
                    .theoFont(.largeTitle, weight: .bold, design: .rounded)
                    .rollingNumber(open)
                Text(kind == .past ? "left open" : "to do")
                    .theoFont(.title3, weight: .semibold, design: .rounded)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The accent chosen in Settings, for the card's wash.
    private var accent: Color { (AccentChoice(rawValue: accentRaw) ?? .notes).color }

    /// The day's progress, done over planned, with the count in the middle (a check once it's
    /// all done); a tap opens the day review. When the last planned task gets done, the ring
    /// closes and bounces once.
    private var ring: some View {
        let lift: CGFloat = reduceMotion ? 1 : 1.1
        return Button {
            app.reviewDay = DayRef(start: date)
        } label: {
            ZStack {
                ProgressRing(progress: progress, lineWidth: 7)
                if dayComplete {
                    Image(systemName: "checkmark")
                        .theoFont(.title2, weight: .bold, design: .rounded)
                        .foregroundStyle(.tint)
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                } else {
                    VStack(spacing: 0) {
                        Text("\(done)")
                            .theoFont(.title3, weight: .bold, design: .rounded)
                            .rollingNumber(done)
                        if total > 0 {
                            Text("of \(total)")
                                .theoFont(.caption2, weight: .medium, design: .rounded)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 8)
                }
            }
            .frame(width: ringSide, height: ringSide)
            .background {
                Circle().fill(Color.secondary.opacity(hoversRing ? 0.1 : 0))
            }
            .animation(Motion.hover, value: hoversRing)
            .animation(Motion.resolved(Motion.celebrate), value: dayComplete)
            .phaseAnimator([false, true], trigger: dayCompletions) { content, raised in
                content.scaleEffect(raised ? lift : 1)
            } animation: { _ in
                Motion.celebrate
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoversRing = inside
        }
        .accessibilityLabel("Day review")
        .accessibilityValue("\(done) of \(total) done")
        .accessibilityHint("Shows what got done today")
        .help("Day Review")
    }

    /// Power Hours still open and done today, against a usual day. The timer sits right before
    /// its words, and a long line wraps under the words, not under the icon. A plan clearly
    /// bigger than a usual day turns orange and opens Plan.
    /// What's left and done on the left, a usual day on the right, under the meter's two ends;
    /// on one line when it fits, the usual day under it otherwise (never a ragged wrap).
    @ViewBuilder
    private var estimateLine: some View {
        let figures = HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "timer")
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(estimateText)
                .lineLimit(1)
                .modifier(RollingFigures(text: estimateText))
        }
        let usualLabel = usualText.map { text in
            Text(text)
                .lineLimit(1)
                .modifier(RollingFigures(text: text))
        }
        let line = ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                figures
                Spacer(minLength: Space.s)
                usualLabel
            }
            VStack(alignment: .leading, spacing: Space.xxs) {
                figures
                usualLabel
            }
        }
        .theoFont(.caption, weight: .medium)
        .accessibilityElement(children: .combine)
        if isOverplanned {
            Button {
                app.go(.plan)
            } label: {
                line.foregroundStyle(Tint.today)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Plan")
        } else {
            line.foregroundStyle(.secondary)
        }
    }

    /// The filters, in a row that scrolls from one edge of the screen to the other while its
    /// first chip lines up with the text above.
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChipButton(title: "All", isOn: filter == .all) { select(.all) }
                ChipButton(title: "Priority", symbol: "exclamationmark", color: Tint.priority, isOn: filter == .priority) {
                    toggle(.priority)
                }
                ChipButton(title: "Due", symbol: "calendar", color: Tint.overdue, isOn: filter == .due) {
                    toggle(.due)
                }
                ForEach(tags, id: \.self) { tag in
                    ChipButton(title: "#" + tag, color: TheoColor.forTag(tag).color, isOn: filter == .tag(tag)) {
                        toggle(.tag(tag))
                    }
                }
            }
            .padding(.vertical, 2)
            .padding(.horizontal, edgeBleed)
        }
        .scrollClipDisabled()
        .padding(.horizontal, -edgeBleed)
        .sensoryFeedback(.selection, trigger: filter)
    }

    /// The chip lights up and the list settles on the new set in one movement.
    private func select(_ value: TaskFilter) {
        Motion.animate(Motion.tap) { filter = value }
    }

    private func toggle(_ value: TaskFilter) {
        select(filter == value ? .all : value)
    }

    private func hideCarryOver() {
        Motion.animate(Motion.layout) {
            if app.isSandbox {
                carryHiddenHere = true
            } else {
                carryDismissedDay = date.timeIntervalSince1970
            }
        }
    }
}

/// Under Today's chips, on one card: what earlier days left open, what's due without a plan,
/// and finished appointments nobody named yet. Each row says what it is (its words open Plan,
/// or the appointments) and has its one-tap action in one column on the right, so it reads as a
/// short list instead of a stack of banners. × hides the carry-over until tomorrow.
struct TodayInbox: View {
    let date: Date
    let carry: CarryOver.Result
    let appointments: Int
    let onHide: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.self) private var environment
    @State private var hoversHide = false

    private struct Item: Identifiable {
        let id: String
        let symbol: String
        let color: Color
        let text: String
        let action: String
        let hint: String
        /// Part of the carry-over, which × hides until tomorrow.
        let isCarry: Bool
        let open: () -> Void
        let perform: () -> Void
    }

    private var items: [Item] {
        var result: [Item] = []
        let leftOver = carry.leftOver
        if !leftOver.isEmpty {
            result.append(Item(
                id: "left", symbol: "arrow.uturn.forward", color: Tint.today,
                text: "\(leftOver.count) unfinished from earlier", action: "Bring Over", hint: "Opens Plan", isCarry: true,
                open: { app.go(.plan) }, perform: { app.plan(leftOver, for: date) }
            ))
        }
        let due = carry.dueUnplanned
        if !due.isEmpty {
            result.append(Item(
                id: "due", symbol: "calendar.badge.exclamationmark", color: Tint.overdue,
                text: "\(due.count) due by today", action: "Add", hint: "Opens Plan", isCarry: true,
                open: { app.go(.plan) }, perform: { app.plan(due, for: date) }
            ))
        }
        if appointments > 0 {
            result.append(Item(
                id: "appointments", symbol: "calendar.badge.clock", color: Tint.planned,
                text: appointments == 1 ? "1 appointment to name" : "\(appointments) appointments to name",
                action: "Answer", hint: "Shows the appointments", isCarry: false,
                open: { app.showCalendar = true }, perform: { app.showCalendar = true }
            ))
        }
        return result
    }

    var body: some View {
        let items = self.items
        let hidable = items.contains { $0.isCarry }
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Palette.hairline)
                        .frame(height: 1)
                        .padding(.leading, 48)
                }
                row(item, showsHide: index == 0 && item.isCarry, keepsHideColumn: hidable)
            }
        }
        .theoCard(padding: 0)
        .animation(Motion.resolved(Motion.list), value: items.map(\.id))
    }

    /// Icon and words on the left (a tap opens where to pick by hand), the action on the right.
    private func row(_ item: Item, showsHide: Bool, keepsHideColumn: Bool) -> some View {
        HStack(spacing: Space.m) {
            Button(action: item.open) {
                HStack(spacing: 10) {
                    Image(systemName: item.symbol)
                        .theoFont(.subheadline, weight: .semibold)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(item.color)
                        .frame(width: 24)
                    Text(item.text)
                        .theoFont(.subheadline, weight: .medium)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .modifier(RollingFigures(text: item.text))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(item.hint)
            Button {
                Motion.animate(Motion.list) { item.perform() }
            } label: {
                Text(item.action)
                    .theoFont(.subheadline, weight: .semibold)
                    .foregroundStyle(item.color.onFillForeground(in: environment))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Capsule(style: .continuous).fill(item.color.gradient))
                    .contentShape(Capsule())
            }
            .buttonStyle(.pressable)
            if showsHide {
                hideButton
            } else if keepsHideColumn {
                // The actions stay in one column under the first row's.
                Color.clear.frame(width: 28, height: 1)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
    }

    /// × in a small round well. Its touch area is a full 44 points although it takes no more
    /// room than the circle.
    private var hideButton: some View {
        Button(action: onHide) {
            Image(systemName: "xmark")
                .theoFont(.caption2, weight: .bold)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background {
                    Circle().fill(Color.secondary.opacity(hoversHide ? 0.2 : 0.12))
                }
                .animation(Motion.hover, value: hoversHide)
                .padding(8)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(-8)
        .onHover { inside in
            hoversHide = inside
        }
        .accessibilityLabel("Hide until tomorrow")
        .help("Hide what's left from earlier until tomorrow")
    }
}

/// Today with nothing planned: start planning, or bring over what's left from earlier days. A
/// coming day offers Plan; a past one just says it was empty.
struct PlanPrompt: View {
    let dayStart: Date
    var kind: PageDay = .today
    /// What earlier days left open and what's due without a plan (see `CarryOver`).
    var carry = CarryOver.Result()
    /// Finished yesterday, for the link to its review.
    var doneYesterday: [TaskItem] = []

    @Environment(AppModel.self) private var app

    var body: some View {
        let leftOver = carry.leftOver
        let due = carry.dueUnplanned
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.tint.opacity(0.1))
                Circle()
                    .strokeBorder(.tint.opacity(0.16), lineWidth: 1)
                    .padding(-10)
                Image(systemName: "sun.horizon.fill")
                    .font(.system(size: 34, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
            }
            .frame(width: 84, height: 84)
            .padding(.vertical, Space.s)
            VStack(spacing: 6) {
                Text(title)
                    .theoFont(.title3, weight: .bold, design: .rounded)
                Text(message)
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if kind != .past {
                actions(leftOver: leftOver, due: due)
            }
            if !doneYesterday.isEmpty {
                let dayBefore = DayBoundary.current.dayStart(byAdding: -1, to: dayStart)
                Button {
                    app.reviewDay = DayRef(start: dayBefore)
                } label: {
                    Label(dayBeforeText(dayBefore), systemImage: "chart.bar.xaxis")
                        .theoFont(.footnote, weight: .medium)
                }
                .buttonStyle(.borderless)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .listRowSeparator(.hidden)
    }

    private var dayName: String { DateText.pageName(dayStart, today: app.dayStart) }

    /// "Yesterday: 4 done · 3,5 PH (1 WITL) · Review".
    private func dayBeforeText(_ dayBefore: Date) -> String {
        let split = PageBuilder.estimateSplits(doneYesterday).done
        var text: String = DateText.pageName(dayBefore, today: app.dayStart)
        text += ": \(doneYesterday.count) done"
        if split.total > 0 {
            text += " · " + PowerHours.format(split.total)
            if split.witl > 0.0001 { text += " (" + PowerHours.formatWITL(split.witl) + ")" }
        }
        return text + " · Review"
    }

    private var title: String {
        switch kind {
        case .today: return "Pick what today is for"
        case .future: return "Nothing planned for " + (dayName == "Tomorrow" ? "tomorrow" : dayName) + " yet"
        case .past: return "Nothing planned or done"
        }
    }

    private var message: String {
        switch kind {
        case .today: return "Today only shows the tasks you plan for it. Choose them in Plan, or add one below."
        case .future: return "This day shows the tasks you plan for it. Choose them in Plan, or add one below."
        case .past: return "This day had no tasks on its plan, and none were finished on it."
        }
    }

    /// Plan, and on today what earlier days left open and what's due.
    private func actions(leftOver: [TaskItem], due: [TaskItem]) -> some View {
        VStack(spacing: 8) {
            Button {
                app.go(.plan)
            } label: {
                Label(kind == .today ? "Plan Today" : "Open Plan", systemImage: "calendar.badge.plus")
                    .theoFont(.body, weight: .semibold)
                    .modifier(OnAccentForeground())
                    .frame(minWidth: 160)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            if !leftOver.isEmpty {
                Button {
                    Motion.animate(Motion.list) { app.plan(leftOver, for: dayStart) }
                } label: {
                    Label(leftOver.count == 1 ? "Bring Over 1 Unfinished Task" : "Bring Over \(leftOver.count) Unfinished Tasks",
                          systemImage: "arrow.uturn.forward")
                        .theoFont(.subheadline, weight: .medium)
                }
                .buttonStyle(.bordered)
                .tint(Tint.today)
            }
            if !due.isEmpty {
                Button {
                    Motion.animate(Motion.list) { app.plan(due, for: dayStart) }
                } label: {
                    Label(due.count == 1 ? "Add 1 Task Due Today" : "Add \(due.count) Tasks Due by Today", systemImage: "calendar")
                        .theoFont(.subheadline, weight: .medium)
                }
                .buttonStyle(.bordered)
                .tint(Tint.overdue)
            }
        }
        .buttonBorderShape(.capsule)
        .padding(.top, 4)
    }
}

/// Search across everything, including finished tasks: open matches first, ranked within their
/// group, then the finished ones, folded away until asked for (shown right away when nothing
/// open matches). An ongoing task's logs stay out; the task itself is the match.
struct SearchResultsView: View {
    let query: String

    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var showsFinished = false

    var body: some View {
        // The cheap text match first: reading `loggedFor` decodes the task's extras.
        let matches = tasks.filter { PageBuilder.matches($0, search: query) && $0.loggedFor == nil }
        let open = matches.filter { !$0.isDone }
        let finished = matches.filter(\.isDone)
        if matches.isEmpty {
            ContentUnavailableView.search(text: query)
        } else {
            TaskListView(rows: rows(open: open, finished: finished), allowsReorder: false) {
                summary(open: open.count, finished: finished.count)
            }
        }
    }

    private func rows(open: [TaskItem], finished: [TaskItem]) -> [ListRow] {
        var sections = Sections.byGroup(open, groups: groups)
        if showsFinished || open.isEmpty {
            sections.append((key: "finished", title: "Finished", symbol: "checkmark.circle", color: Tint.done, tasks: finished))
        }
        return PageBuilder.labeled(sections, options: PageBuilder.Options(completed: .bottom, rankDay: app.dayStart))
    }

    /// "3 open" and the switch for the finished matches. The count rolls as the search narrows.
    private func summary(open: Int, finished: Int) -> some View {
        let openText: String = open == 0 ? "Nothing open matches" : (open == 1 ? "1 open" : "\(open) open")
        let toggleText: String = showsFinished ? "Hide Finished" : "Show \(finished) Finished"
        let finishedText: String = finished == 1 ? "1 finished" : "\(finished) finished"
        return HStack(spacing: 8) {
            Text(openText)
                .modifier(RollingFigures(text: openText))
            Spacer(minLength: 8)
            if finished > 0 && open > 0 {
                Button(toggleText) {
                    Motion.animate(Motion.list) { showsFinished.toggle() }
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.tint)
            } else if finished > 0 {
                Text(finishedText)
                    .modifier(RollingFigures(text: finishedText))
            }
        }
        .theoFont(.subheadline)
        .foregroundStyle(.secondary)
    }
}

/// A line of text with numbers in it: its digits keep their width, and when the line changes
/// the figures roll to their new values instead of jumping (a short cross-fade under Reduce
/// Motion). For a number standing on its own, `rollingNumber` does the same. Used by the
/// pages (Today, History, the day review).
struct RollingFigures: ViewModifier {
    let text: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .monospacedDigit()
            .contentTransition(.numericText())
            .animation(reduceMotion ? Motion.reduced : Motion.tap, value: text)
    }
}

/// The words of a button filled with the accent (`.borderedProminent`): dark on Notes Yellow,
/// where white wouldn't read, white on the other accents, the way the chips do it. A modifier
/// of its own, so only the button's words follow the environment, not the whole page.
struct OnAccentForeground: ViewModifier {
    @Environment(\.self) private var environment
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.notes.rawValue

    func body(content: Content) -> some View {
        content.foregroundStyle((AccentChoice(rawValue: accentRaw) ?? .notes).color.onFillForeground(in: environment))
    }
}

/// How far a row of chips reaches past the list's side margin, so it scrolls from one edge of
/// the screen to the other (the Mac's list has narrower margins).
#if os(macOS)
private let edgeBleed: CGFloat = 8
#else
private let edgeBleed: CGFloat = 16
#endif
