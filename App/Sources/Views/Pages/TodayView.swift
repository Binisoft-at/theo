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
    @Environment(\.dynamicTypeSize) private var typeSize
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
    @State private var weekCache: WeekFigures? = nil

    init(dayStart: Date) {
        self.dayStart = dayStart
        // A later day's usual day is read from the weeks before today, as on Plan.
        let boundary = DayBoundary.current
        let anchor = min(dayStart, boundary.start(of: Date()))
        let since = boundary.dayStart(byAdding: -14, to: anchor)
        let past = Date.distantPast
        _tasks = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sort: \TaskItem.sortOrder)
    }

    private var completed: CompletedMode { CompletedMode(rawValue: completedRaw) ?? .bottom }
    private var grouping: TodayGrouping { TodayGrouping(rawValue: groupingRaw) ?? .ranked }

    /// `sections`: every live task by group, so a subtask planned without its parent stands on
    /// its own instead of under whatever line comes before it. `focus`: the groups a system Focus
    /// shows (nil: all of them).
    private func rows(for visible: [TaskItem], sections: [UUID?: [TaskItem]], focus: Set<UUID>?) -> [ListRow] {
        let filtered = visible.filter { filter.matches($0, today: dayStart) }
        var options = PageBuilder.Options(completed: completed, style: RowStyle(showGroup: true), collapsedTasks: app.collapsedTaskIDs, rankDay: dayStart)
        options.fullSections = sections
        switch grouping {
        case .ranked:
            return PageBuilder.rankedRows(filtered, options: options)
        case .groups:
            options.style = RowStyle()
            // During a Focus only its groups' headings, without Quick Entry.
            let headings = focus.map { shown in groups.activeOnly.filter { shown.contains($0.uuid) } } ?? groups.activeOnly
            if filter != .all {
                options.showEmptyPlaceholders = false
                let rows = PageBuilder.page(tasks: filtered, groups: headings, includeQuickEntry: focus == nil,
                                            quickEntryCollapsed: false, options: options)
                return Self.droppingEmptySections(rows)
            }
            return PageBuilder.page(tasks: filtered, groups: headings, includeQuickEntry: focus == nil,
                                    quickEntryCollapsed: quickCollapsed, options: options)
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

    /// Finished in the seven days before `anchor`, by the (logical) day they were finished.
    private func finishedLastWeek(before anchor: Date) -> [Date: [TaskItem]] {
        let boundary = DayBoundary.current
        let weekStart = boundary.dayStart(byAdding: -7, to: anchor)
        var result: [Date: [TaskItem]] = [:]
        for task in tasks where task.isDone {
            guard let finishedAt = task.completedAt, finishedAt >= weekStart, finishedAt < anchor else { continue }
            result[boundary.start(of: finishedAt), default: []].append(task)
        }
        return result
    }

    /// Where "a usual day" is read up to: the page's day, or today for a day still ahead (so the
    /// days ahead compare with the same usual day as Plan and the widget, not with a week that
    /// holds today's half-done day, and a day a week or more ahead still has one).
    private var usualAnchor: Date { min(dayStart, app.dayStart) }

    /// What the week's figures are read from: the page's day and the finished lines the query
    /// holds (how many, the latest, their Power Hours). Cheap to take on every render.
    private struct DoneSignature: Hashable {
        var day: Date
        /// Where the usual day is read up to (`usualAnchor`): a new day recounts it.
        var anchor = Date.distantPast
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
        var signature = DoneSignature(day: dayStart, anchor: usualAnchor)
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
        let anchor = signature.anchor
        let lastWeek = finishedLastWeek(before: anchor)
        // What a usual day gets done, the way the Day Review counts a day (the page's own
        // sections hold those lines: no second fetch).
        let usual = DayReview.activeAverage(lastWeek.map {
            DayReview.Day(start: $0.key, powerHours: PageBuilder.estimateTotals($0.value, fullSections: sections).done,
                          done: $0.value.count)
        })
        let dayBefore = DayBoundary.current.dayStart(byAdding: -1, to: dayStart)
        let doneDayBefore: [TaskItem]
        if anchor == dayStart {
            doneDayBefore = lastWeek[dayBefore] ?? []
        } else {
            // A day ahead: its day before isn't in that week (tomorrow's is today).
            doneDayBefore = tasks.filter { task in
                guard task.isDone, let finishedAt = task.completedAt else { return false }
                return finishedAt >= dayBefore && finishedAt < dayStart
            }
        }
        return WeekFigures(signature: signature, usual: usual, doneDayBefore: doneDayBefore)
    }

    var body: some View {
        let kind = PageDay(dayStart, today: app.dayStart)
        // The groups a system Focus shows (Work, say), until "Show All" (nil: every group).
        let focus = FocusFilterState.shown(app.focusFilterShown, in: groups)
        let active = tasks.activeOnly(groups).focusFiltered(to: focus)
        // Planned for the day, leaving out groups that are switched off (and, during a Focus,
        // the groups it doesn't show); a past day also keeps what its plan left open (carried
        // over since).
        let visible = active.filter {
            kind == .past ? $0.isOnPastPage(of: dayStart) : PageBuilder.isOnToday($0, dayStart: dayStart)
        }
        // New lines typed here during a Focus go to its first group (Quick Entry's would leave
        // the page at once).
        let focusHome = focus == nil ? nil : FocusFilterState.chosenGroups(app.focusFilterIDs, in: groups.activeOnly).first?.uuid
        let sections = Dictionary(grouping: tasks, by: \.groupID)
        let rows = self.rows(for: visible, sections: sections, focus: focus)
        let open = visible.filter { !$0.isDone }.count
        // The ring and "all done" count the day's plan; tasks finished without a plan show apart.
        // On the plan at any point counts: a finished step that moved on with its open task (Move
        // Open Tasks to Tomorrow) was done on this day's plan.
        let done = visible.filter { $0.isDone && $0.wasPlanned(on: dayStart) }.count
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
        TaskListView(rows: rows, allowsReorder: kind != .past && grouping.allowsReorder && filter == .all, defaultGroupID: focusHome,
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
                tags: chipTags,
                // Also while "Show All" has set it aside, so it can be taken back.
                focusGroups: FocusFilterState.shown(app.focusFilterIDs, in: groups) == nil ? nil
                    : FocusFilterState.label(app.focusFilterIDs, in: groups),
                focusLifted: app.focusFilterLifted
            )
            if showsPlanPrompt {
                PlanPrompt(
                    dayStart: dayStart,
                    kind: kind,
                    carry: carry,
                    doneYesterday: week.doneDayBefore,
                    storeIsEmpty: tasks.isEmpty
                )
            }
        }
        .theoPageBackground()
        .onChange(of: signature, initial: true) {
            if weekCache?.signature != week.signature { weekCache = week }
        }
        .navigationTitle(DateText.pageName(dayStart, today: app.dayStart))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .toolbar {
            #if os(iOS)
            // While selecting, Select's own items have the bar: beside the Focus Timer and the
            // page's ⋯, at large text sizes iOS folded its Done into a second ⋯.
            if !app.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    focusButton
                }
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
            // Away while selecting too (the Mac doesn't select this way).
            if !app.isSelecting {
                ToolbarItem(placement: .primaryAction) {
                    pageMenu(rows: rows, visible: visible)
                }
            }
        }
        .composerBar {
            // A day gone by takes no new plans.
            if !app.isSelecting && kind != .past {
                QuickEntryBar(defaultGroupID: focusHome, placeholder: entryPlaceholder, plansFor: dayStart)
                    .stepsAsideWhileEditing()
            }
        }
    }

    /// "Add a task for today", "… for tomorrow", "… for Tue, 15 Dec".
    private var entryPlaceholder: String {
        // Large text: the short prompt, whole on the field's line instead of "Add a task for to…".
        if typeSize.isAccessibilitySize { return "Add a task" }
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
            // "Focus Timer": not Apple's Focus, which Theo also follows.
            Label("Focus Timer", systemImage: "scope")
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
                Label("Finished Tasks", systemImage: "checkmark.circle")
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
                    Label(dayStart == app.dayStart ? "Move Open Tasks to Tomorrow" : "Move Open Tasks to Next Day", systemImage: "moon.zzz.fill")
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
            // On the Mac these live in the menu bar (File, Help), so the ⋯ menu keeps to the page.
            #if os(iOS)
            Button {
                app.groupEditor = .new
            } label: {
                Label("New Group…", systemImage: "folder.badge.plus")
            }
            #endif
            Divider()
            #if os(iOS)
            if !app.isSandbox {
                Button {
                    app.showSettings = true
                } label: {
                    Label("Settings…", systemImage: "gearshape")
                }
                Button {
                    app.startTour()
                } label: {
                    Label("Take the Tour", systemImage: "graduationcap")
                }
            }
            #endif
            #if os(macOS)
            // The system's share menu, made only when chosen (see `MacShare`).
            Button {
                MacShare.text(TextExport.markdown(title: DateText.pageTitle(dayStart), rows: rows))
            } label: {
                Label("Share as Text", systemImage: "square.and.arrow.up")
            }
            #else
            ShareLink(item: LazyShareText { TextExport.markdown(title: DateText.pageTitle(dayStart), rows: rows) },
                      preview: SharePreview(DateText.pageTitle(dayStart))) {
                Label("Share as Text", systemImage: "square.and.arrow.up")
            }
            #endif
            #if os(iOS)
            Button {
                app.showImport = true
            } label: {
                Label("Import from Notes…", systemImage: "square.and.arrow.down")
            }
            #endif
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

/// Today's header, read as one compact unit: the date over the day's count with its ring beside
/// them, the day's Power Hours on one line; then the filters and what's waiting (left open from
/// earlier, due, appointments to name), so the first task still starts in the top half.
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
    /// Nothing is planned and the plan prompt below speaks for the day: the card shows just the
    /// date (and what got done anyway), no ring and no "fresh day".
    var isBlank = false
    /// The filter chips (an empty page has nothing to filter).
    var showsFilters = true
    @Binding var filter: TaskFilter
    let tags: [String]
    /// "Work": the groups a system Focus shows, named in a note under the card with "Show All";
    /// nil while no Focus filters Theo.
    var focusGroups: String? = nil
    /// "Show All" was tapped: the note offers "Back to Focus" instead.
    var focusLifted = false

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The start of the day the carry-over strip was hidden on (seconds since 1970), per device.
    @AppStorage("today.carryDismissedDay") private var carryDismissedDay: Double = 0
    /// The tour's practice page hides it without touching the real setting.
    @State private var carryHiddenHere = false
    /// Goes up each time the last task planned for the day gets done: Theo raises his check
    /// once (the ring bounces once while he's hidden).
    @State private var dayCompletions = 0
    /// The pointer is over the ring (Mac, iPad): a faint disc shows it's a button.
    @State private var hoversRing = false
    /// The calendar to jump to any day is open.
    @State private var picksDay = false
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.buddyPresence, store: UserDefaults.standard) private var presenceRaw = BuddyPresence.standard.rawValue
    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var ringSide: CGFloat { 58 * textScale }
    private var ringLine: CGFloat { 7 }
    private var ringFigureStyle: Font.TextStyle { .title3 }
    private var ringCheckStyle: Font.TextStyle { .title2 }
    private var cardPadding: EdgeInsets { EdgeInsets(top: Space.l, leading: Space.l, bottom: Space.l, trailing: Space.l) }
    #else
    /// A compact ring that grows with the text.
    @ScaledMetric(relativeTo: .title) private var ringSide: CGFloat = 46
    private var ringLine: CGFloat { 5 }
    private var ringFigureStyle: Font.TextStyle { .subheadline }
    private var ringCheckStyle: Font.TextStyle { .title3 }
    /// Snug above and below, so the card takes little of the screen's height.
    private var cardPadding: EdgeInsets { EdgeInsets(top: Space.m, leading: Space.l, bottom: Space.m, trailing: Space.l) }
    #endif

    /// The meter keeps at least this much room beside the words.
    private static let meterMinWidth: CGFloat = 56

    private var total: Int { open + done }

    private var progress: Double { total == 0 ? 0 : Double(done) / Double(total) }

    /// Everything planned for the day is done.
    private var dayComplete: Bool { total > 0 && open == 0 }

    /// The plan is all done and Theo is shown (Settings): he holds up his check in the ring's
    /// place. Quiet keeps the ring with its check.
    private var showsBuddy: Bool {
        // The tour's practice page leaves him out: the tour card beside it shows Theo already.
        dayComplete && !app.isSandbox && (BuddyPresence(rawValue: presenceRaw) ?? .standard).showsFigure
    }

    /// The small words beside (or under) the big figures, which say how many are left; the ring
    /// says how many of the plan are done, so it isn't said again. nil: nothing more to say.
    private var summary: String? {
        if total == 0 {
            // The plan prompt below says nothing is planned; here only what got done anyway.
            if isBlank { return extraDone > 0 ? "\(extraDone) done so far" : nil }
            // A day gone by with work done off the plan (the big figure counts it).
            return "Nothing was planned"
        }
        let extra = extraDone > 0 ? " · \(extraDone) more done" : ""
        if open == 0 {
            if kind == .past { return "All planned done" + extra }
            // Never "all done" while earlier days left something open or something is due.
            if !carry.leftOver.isEmpty { return "All planned done · \(carry.leftOver.count) left from earlier" }
            if !carry.dueUnplanned.isEmpty { return "All planned done · \(carry.dueUnplanned.count) due by today" }
            return "Enjoy your day" + extra
        }
        return extraDone > 0 ? "+\(extraDone) done beyond the plan" : nil
    }

    /// A day gone by, or one whose plan is done, doesn't warn: a day gone beyond usual and
    /// finished is an achievement, not a plan to trim.
    private var isOverplanned: Bool {
        kind != .past && !dayComplete && DayReview.isOverplanned(planned: openEstimate + doneEstimate, average: usual)
    }

    /// "3,5 PH left · 0,75 PH done" (the unit on both: the line above counts tasks); tutoring
    /// hours in brackets: "1,5 PH done (0,5 WITL)". A day ahead says what's planned ("1,25 PH
    /// planned"), and "done" only once something is.
    private var estimateText: String {
        let word: String
        switch kind {
        case .past: word = "open"
        case .today: word = "left"
        case .future: word = "planned"
        }
        // No-break spaces between each number and its unit: a wrapped line never leaves "PH"
        // alone under its number.
        var text = PowerHours.formatUnbroken(openEstimate) + " " + word
        if openWITL > 0.0001 { text += " (" + PowerHours.formatUnbroken(openWITL, witl: true) + ")" }
        if kind != .future || doneEstimate > 0.0001 {
            text += " · " + PowerHours.formatUnbroken(doneEstimate) + " done"
            if doneWITL > 0.0001 { text += " (" + PowerHours.formatUnbroken(doneWITL, witl: true) + ")" }
        }
        return text
    }

    /// "usual day ~3 PH", or "above usual ~3 PH" for a plan clearly bigger; nil until there's
    /// enough history to tell.
    private var usualText: String? {
        guard usual > 0 else { return nil }
        let amount = PowerHours.usualDay(usual).replacingOccurrences(of: " ", with: "\u{00A0}")
        return isOverplanned ? "above usual \(amount)" : "usual day \(amount)"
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
        VStack(alignment: .leading, spacing: Space.s) {
            summaryCard
            if let focusGroups {
                FocusFilterNote(groups: focusGroups, lifted: focusLifted) {
                    app.liftFocusFilter(!focusLifted)
                }
                .transition(.scale(scale: 0.96, anchor: .topLeading).combined(with: .opacity))
            }
            if showsFilters {
                filterChips
                    .transition(.opacity)
            }
            if showsCarryOver || pendingAppointments > 0 {
                TodayInbox(date: date, carry: showsCarryOver ? carry : CarryOver.Result(), appointments: pendingAppointments) {
                    hideCarryOver()
                }
                .transition(.scale(scale: 0.96, anchor: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.resolved(Motion.list), value: app.calendar.pending.isEmpty)
        // The screenshots' log: the header's width, to hold against the list's ("list width").
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            ShotLog.note("today header width \(Int(width))")
        }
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
    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            topRow
            if openEstimate > 0 || doneEstimate > 0 {
                powerLine
                    .transition(.opacity)
            }
            if let session = app.focus {
                FocusPill(session: session)
                    .transition(.scale(scale: 0.92, anchor: .leading).combined(with: .opacity))
            }
        }
        .padding(cardPadding)
        .theoCard(padding: 0, tint: accent)
        .animation(Motion.resolved(Motion.layout), value: app.focus != nil)
        // A sideways swipe on the card steps a day, as the arrows do.
        .simultaneousGesture(DragGesture(minimumDistance: 30).onEnded { value in
            let across = value.translation.width
            guard !app.isSandbox, abs(across) > 60, abs(across) > 2 * abs(value.translation.height) else { return }
            step(across < 0 ? 1 : -1)
        })
    }

    /// The date over the day's count, with the ring beside them. At the largest text sizes the
    /// ring stays away: the count already says it ("12 to do", and VoiceOver reads done of
    /// planned with it), and the first tasks get the room. Day Review is in the ⋯ menu.
    private var topRow: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.m))
        return layout {
            VStack(alignment: .leading, spacing: Space.xxs) {
                dayLine
                headline
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if total > 0 && !typeSize.isAccessibilitySize {
                ring
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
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
                    todayPill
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
            .foregroundStyle(ink)
            .lineLimit(1)
    }

    /// ‹ or ›: the day before or after. The chevron keeps its small frame; its touch area is a
    /// full 44 points around it.
    private func stepButton(_ days: Int) -> some View {
        Button {
            step(days)
        } label: {
            Image(systemName: days < 0 ? "chevron.left" : "chevron.right")
                .theoFont(.caption, weight: .bold)
                .foregroundStyle(ink)
                .frame(width: 26, height: 22)
                .padding(.horizontal, 9)
                .padding(.vertical, 11)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, -9)
        .padding(.vertical, -11)
        // Above the date where their touch areas meet: a tap just beside a chevron steps.
        .zIndex(1)
        .accessibilityLabel(days < 0 ? "Day before" : "Day after")
        .help(days < 0 ? "Day before" : "Day after")
    }

    /// Back to today, from another day. A small pill with a 44-point touch area.
    private var todayPill: some View {
        Button {
            step(0)
        } label: {
            Text("Today")
                .theoFont(.caption, weight: .semibold)
                .foregroundStyle(ink)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(accent.opacity(0.16)))
                .padding(.vertical, 11)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -11)
        .padding(.leading, 4)
        // Above the › beside it, whose wider touch area reaches into the pill: a tap on the
        // pill itself always leads back to today.
        .zIndex(2)
        .transition(.scale(scale: 0.8).combined(with: .opacity))
        .help("Back to today")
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

    /// How much is left in big rounded figures ("12 to do"), with the summary as a small caption
    /// beside it while it fits and under it otherwise. A blank day shows only the caption.
    @ViewBuilder
    private var headline: some View {
        if isBlank {
            if let summary {
                caption(summary, wraps: true)
            }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    figure
                    if let summary {
                        caption(summary, wraps: false)
                    }
                }
                VStack(alignment: .leading, spacing: 0) {
                    figure
                    if let summary {
                        caption(summary, wraps: true)
                    }
                }
            }
        }
    }

    /// The summary in small quiet words, on one line or wrapping.
    private func caption(_ text: String, wraps: Bool) -> some View {
        Text(text)
            .theoFont(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(wraps ? nil : 1)
            .fixedSize(horizontal: false, vertical: wraps)
            .modifier(RollingFigures(text: text))
    }

    /// "12 to do", or a word when nothing is left.
    @ViewBuilder
    private var figure: some View {
        if total == 0 {
            Text("\(extraDone) done")
                .theoFont(.title, weight: .bold, design: .rounded)
                .lineLimit(1)
        } else if open == 0 {
            Text("All done")
                .theoFont(.title, weight: .bold, design: .rounded)
                .lineLimit(1)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(open)")
                    .theoFont(.title, weight: .bold, design: .rounded)
                    .rollingNumber(open)
                Text(kind == .past ? "left open" : "to do")
                    .theoFont(.headline, design: .rounded)
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            // Large text has no ring: the count carries what it would say.
            .accessibilityValue(ringValue)
        }
    }

    /// "3 of 13 done" for VoiceOver on the count while the ring is away (large text).
    private var ringValue: String {
        typeSize.isAccessibilitySize ? "\(done) of \(total) done" : ""
    }

    private var accentChoice: AccentChoice { AccentChoice(rawValue: accentRaw) ?? .standard }

    /// The accent chosen in Settings, for the card's wash.
    private var accent: Color { accentChoice.color }

    /// The accent for the card's words (the date, ‹ ›, "Today"): deep enough to read on the
    /// light card, the accent itself in dark mode.
    private var ink: Color { accentChoice.ink }

    /// The day's progress, done over planned, with "done/planned" in the middle (a check once
    /// it's all done); a tap opens the day review. When the last planned task gets done, Theo
    /// takes the ring's place and raises his check once; with Theo hidden (Quiet), the ring
    /// closes and bounces once.
    private var ring: some View {
        let lift: CGFloat = reduceMotion || showsBuddy ? 1 : 1.1
        let figures = "\(done)/\(total)"
        return Button {
            app.reviewDay = DayRef(start: date)
        } label: {
            ZStack {
                if showsBuddy {
                    // A little larger than the ring, in the ring's place (the card's padding
                    // takes the rest), so the card doesn't change height.
                    TheoBuddy(mood: .happy, detail: .avatar, cheer: dayCompletions)
                        .frame(width: ringSide * 1.15, height: ringSide * 1.15)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    ProgressRing(progress: progress, lineWidth: ringLine)
                    if dayComplete {
                        Image(systemName: "checkmark")
                            .theoFont(ringCheckStyle, weight: .bold, design: .rounded)
                            .foregroundStyle(.tint)
                            .transition(.scale(scale: 0.5).combined(with: .opacity))
                    } else {
                        Text(figures)
                            .theoFont(ringFigureStyle, weight: .bold, design: .rounded)
                            .modifier(RollingFigures(text: figures))
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                            .padding(.horizontal, ringLine + 1)
                    }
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
        .accessibilityLabel("Day Review")
        .accessibilityValue("\(done) of \(total) done")
        .accessibilityHint("Shows what got done today")
        .help("Day Review")
    }

    /// Power Hours still open and done, against a usual day: the meter and its words on one line
    /// where they fit, else the meter across with the figures and a usual day on one line under
    /// it, else (narrow, or large text) the meter across with the words wrapping under it. A plan
    /// clearly bigger than a usual day turns orange and opens Plan.
    @ViewBuilder
    private var powerLine: some View {
        let meter = PowerMeter(done: doneEstimate, open: openEstimate, usual: usual, warns: isOverplanned)
            // The words say the same.
            .accessibilityHidden(true)
        // The figures are never cut to "…": beside the meter they keep their whole width (and
        // the next layout is taken when they don't fit); under it they wrap.
        let figures = HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "timer")
                .imageScale(.small)
                .accessibilityHidden(true)
            Text(estimateText)
                .modifier(RollingFigures(text: estimateText))
        }
        // Large text: a usual day's figure gives way to the tasks; a plan above usual still
        // warns (and opens Plan).
        let shownUsual = (isOverplanned || !typeSize.isAccessibilitySize) ? usualText : nil
        let usualLabel = shownUsual.map { text in
            Text(text)
                .modifier(RollingFigures(text: text))
        }
        let line = ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: Space.s) {
                meter
                    .frame(minWidth: Self.meterMinWidth, maxWidth: .infinity)
                figures
                    .fixedSize()
                usualLabel
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 6) {
                meter
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    figures
                        .fixedSize()
                    Spacer(minLength: Space.s)
                    usualLabel
                        .fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                meter
                figures
                    .fixedSize(horizontal: false, vertical: true)
                usualLabel
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .theoFont(.caption, weight: .medium)
        .accessibilityElement(children: .combine)
        // "Power Hours", not "P H" spelled out.
        .accessibilityLabel(PowerHours.spoken([estimateText, usualText].compactMap { $0 }.joined(separator: ", ")))
        if isOverplanned {
            Button {
                app.openPlan(on: date)
            } label: {
                line.foregroundStyle(Tint.todayInk)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Plan")
        } else {
            line.foregroundStyle(.secondary)
        }
    }

    /// The filters, in a row that scrolls from one edge of the screen to the other while its
    /// first chip lines up with the text above. "All" stays quiet: colour shows only once a
    /// real filter is on.
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChipButton(title: "All", isOn: filter == .all, emphasized: false) { select(.all) }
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
/// or the appointments) and has its one-tap action, a tinted capsule, in one column on the
/// right. Two or more fold under one "8 things waiting" line; opened, they stay open for the
/// rest of the day. × hides the carry-over until tomorrow.
struct TodayInbox: View {
    let date: Date
    let carry: CarryOver.Result
    let appointments: Int
    let onHide: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hoversHide = false
    /// The start of the day the folded rows were opened on (seconds since 1970), per device:
    /// they stay open for the rest of that day.
    @AppStorage("today.inboxOpenedDay") private var openedDay: Double = 0
    /// The column of the rows' icons, grown with the text.
    @ScaledMetric(relativeTo: .subheadline) private var iconColumn: CGFloat = 24

    /// The screenshots can show the rows opened ("-TheoInboxOpen").
    private static let opensForScreenshots = ProcessInfo.processInfo.arguments.contains("-TheoInboxOpen")

    private struct Item: Identifiable {
        let id: String
        let symbol: String
        let color: Color
        /// The action's words: `color`, deep enough to read on its pale capsule.
        let ink: Color
        /// How many tasks or appointments it stands for.
        let count: Int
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
                id: "left", symbol: "arrow.uturn.forward", color: Tint.today, ink: Tint.todayInk, count: leftOver.count,
                text: "\(leftOver.count) unfinished from earlier", action: "Bring Over", hint: "Opens Plan", isCarry: true,
                open: { app.openPlan(on: date) }, perform: { app.plan(leftOver, for: date) }
            ))
        }
        let due = carry.dueUnplanned
        if !due.isEmpty {
            result.append(Item(
                id: "due", symbol: "calendar.badge.exclamationmark", color: Tint.overdue, ink: Tint.todayInk, count: due.count,
                text: "\(due.count) due by today", action: "Add", hint: "Opens Plan", isCarry: true,
                open: { app.openPlan(on: date) }, perform: { app.plan(due, for: date) }
            ))
        }
        if appointments > 0 {
            result.append(Item(
                id: "appointments", symbol: "calendar.badge.clock", color: Tint.planned, ink: Tint.planned, count: appointments,
                text: appointments == 1 ? "1 appointment to name" : "\(appointments) appointments to name",
                action: "Answer", hint: "Shows the appointments", isCarry: false,
                open: { app.showCalendar = true }, perform: { app.showCalendar = true }
            ))
        }
        return result
    }

    /// The rows are shown: one alone always, several once opened today.
    private func isOpen(folds: Bool) -> Bool {
        !folds || openedDay == date.timeIntervalSince1970 || Self.opensForScreenshots
    }

    var body: some View {
        let items = self.items
        let hidable = items.contains { $0.isCarry }
        let folds = items.count >= 2
        let open = isOpen(folds: folds)
        VStack(spacing: 0) {
            if folds {
                foldRow(items, open: open)
            }
            if open {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 || folds {
                        divider
                    }
                    row(item, showsHide: index == 0 && item.isCarry, keepsHideColumn: hidable)
                }
            }
        }
        .theoCard(padding: 0)
        .animation(Motion.resolved(Motion.list), value: items.map(\.id))
    }

    private var divider: some View {
        Rectangle()
            .fill(Palette.hairline)
            .frame(height: 1)
            .padding(.leading, 14 + iconColumn + 10)
    }

    /// "8 things waiting", the rows' icons in their colours with how many each holds, and a
    /// chevron that opens them. At the largest text sizes the counts go under the words, so
    /// neither the words wrap nor the counts lose their digits.
    private func foldRow(_ items: [Item], open: Bool) -> some View {
        let count = items.reduce(0) { $0 + $1.count }
        let text = count == 1 ? "1 thing waiting" : "\(count) things waiting"
        let title = Text(text)
            .theoFont(.subheadline, weight: .medium)
            .foregroundStyle(Color.primary)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .modifier(RollingFigures(text: text))
        // At the largest sizes the counts wrap where they don't fit beside one another (each
        // icon stays with its digit): held on one line they made the whole header wider than
        // the screen, the summary card's edges and its ‹ cut off.
        let countsLayout = typeSize.isAccessibilitySize
            ? AnyLayout(FlowLayout(spacing: 6, lineSpacing: 2))
            : AnyLayout(HStackLayout(spacing: 6))
        let counts = countsLayout {
            ForEach(items) { item in
                HStack(spacing: 2) {
                    Image(systemName: item.symbol)
                        .symbolRenderingMode(.hierarchical)
                    Text("\(item.count)")
                        .monospacedDigit()
                }
                // The deeper ink: system orange, blue and teal are too faint on the warm canvas.
                .foregroundStyle(item.ink)
            }
        }
        .theoFont(.caption, weight: .semibold)
        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        .accessibilityHidden(true)
        return Button {
            Motion.animate(Motion.layout) {
                openedDay = open ? 0 : date.timeIntervalSince1970
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "tray.full")
                    .theoFont(.subheadline, weight: .semibold)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: iconColumn)
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        title
                        counts
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    title
                        .frame(maxWidth: .infinity, alignment: .leading)
                    counts
                }
                Image(systemName: "chevron.down")
                    .theoFont(.caption, weight: .bold)
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(open ? 180 : 0))
                    .accessibilityHidden(true)
            }
            .padding(.leading, 14)
            // The chevron sits over the × of the rows it opens.
            .padding(.trailing, 19)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text + ": " + items.map(\.text).joined(separator: ", "))
        .accessibilityValue(open ? "Shown" : "Folded")
        .accessibilityHint(open ? "Folds them away" : "Shows them")
    }

    /// Icon and words on the left (a tap opens where to pick by hand), the action on the right;
    /// at the largest text sizes the action goes under the words instead of shrinking them.
    @ViewBuilder
    private func row(_ item: Item, showsHide: Bool, keepsHideColumn: Bool) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(alignment: .top, spacing: Space.m) {
                    itemLabel(item)
                    if showsHide {
                        hideButton
                    }
                }
                actionButton(item)
                    .padding(.leading, iconColumn + 10)
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 7)
        } else {
            HStack(spacing: Space.m) {
                itemLabel(item)
                actionButton(item)
                if showsHide {
                    hideButton
                } else if keepsHideColumn {
                    // The actions stay in one column under the first row's.
                    Color.clear.frame(width: 28, height: 1)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .padding(.vertical, 7)
        }
    }

    private func itemLabel(_ item: Item) -> some View {
        let stacks = typeSize.isAccessibilitySize
        return Button(action: item.open) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: item.symbol)
                    .theoFont(.subheadline, weight: .semibold)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(item.color)
                    .frame(width: iconColumn)
                Text(item.text)
                    .theoFont(.subheadline, weight: .medium)
                    .foregroundStyle(Color.primary)
                    .lineLimit(stacks ? nil : 1)
                    .minimumScaleFactor(stacks ? 1 : 0.85)
                    .fixedSize(horizontal: false, vertical: stacks)
                    .modifier(RollingFigures(text: item.text))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(item.hint)
    }

    /// The row's one-tap action: its words in the row's colour on a pale capsule of it, so the
    /// card has no block of saturated colour.
    private func actionButton(_ item: Item) -> some View {
        Button {
            Motion.animate(Motion.list) { item.perform() }
        } label: {
            Text(item.action)
                .theoFont(.subheadline, weight: .semibold)
                .foregroundStyle(item.ink)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule(style: .continuous).fill(item.color.opacity(0.15)))
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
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

/// A day with nothing planned: it says so by the day's name, and offers to plan it or to bring
/// over what's left from earlier days. A past one just says it was empty. On a new device
/// before iCloud's first delivery, it says the tasks are on their way instead.
struct PlanPrompt: View {
    let dayStart: Date
    var kind: PageDay = .today
    /// What earlier days left open and what's due without a plan (see `CarryOver`).
    var carry = CarryOver.Result()
    /// Finished yesterday, for the link to its review.
    var doneYesterday: [TaskItem] = []
    /// The page has no task at all to read (open or recently finished): before iCloud's first
    /// delivery that means the tasks haven't arrived yet, not that nothing is planned.
    var storeIsEmpty = false

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage(Prefs.buddyPresence, store: UserDefaults.standard) private var presenceRaw = BuddyPresence.standard.rawValue
    /// The wait for the first delivery ran out (a delivery that never comes doesn't keep the
    /// page waiting; the sync line still says what's going on).
    @State private var firstSyncExpired = false

    var body: some View {
        let waits = storeIsEmpty && !firstSyncExpired && app.sync.waitsForFirstSync(hasTasks: false)
        Group {
            if waits {
                FirstSyncWaitPrompt(kind: kind)
                    .transition(.opacity)
            } else {
                planContent
                    .transition(.opacity)
            }
        }
        .animation(Motion.resolved(Motion.layout), value: waits)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .listRowSeparator(.hidden)
        .task(id: app.sync.firstSyncDeadline) {
            firstSyncExpired = false
            let left = app.sync.firstSyncDeadline.timeIntervalSinceNow
            guard left > 0 else {
                firstSyncExpired = true
                return
            }
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled { firstSyncExpired = true }
        }
    }

    /// Nothing planned: the day's name, Plan, and what earlier days left.
    private var planContent: some View {
        let leftOver = carry.leftOver
        let due = carry.dueUnplanned
        return VStack(spacing: 12) {
            figure
            Text(title)
                .theoFont(.title3, weight: .bold, design: .rounded)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if kind != .past {
                // Heading, one sentence, the action: the bar below is the quickest way in.
                Text("Type a task below, or pick some in Plan.")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
                    .fixedSize(horizontal: false, vertical: true)
                actions(leftOver: leftOver, due: due)
            }
            if !doneYesterday.isEmpty {
                let dayBefore = DayBoundary.current.dayStart(byAdding: -1, to: dayStart)
                Button {
                    app.reviewDay = DayRef(start: dayBefore)
                } label: {
                    Label(dayBeforeText(dayBefore), systemImage: "chart.bar.xaxis")
                        .theoFont(.footnote, weight: .medium)
                        .modifier(AccentInkForeground())
                }
                .buttonStyle(.borderless)
                .padding(.top, 4)
            }
        }
    }

    /// Theo above the words, on today and the days to come while he's shown (Settings); a
    /// day gone by, and Quiet, keep the sun.
    @ViewBuilder
    private var figure: some View {
        let presence = BuddyPresence(rawValue: presenceRaw) ?? .standard
        if kind != .past && presence.showsFigure {
            // Smaller at the largest text sizes, so Plan stays in view.
            let side: CGFloat = typeSize.isAccessibilitySize ? 56 : presence.emptyPageSize
            TheoBuddy(mood: .neutral, detail: .full)
                .frame(width: side, height: side)
                .padding(.vertical, Space.xs)
        } else {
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
            .accessibilityHidden(true)
        }
    }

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

    /// "Nothing planned for today", "… for Thursday"; a day gone by: "Nothing planned or done
    /// yesterday", "… on Monday".
    private var title: String {
        let delta = DateText.dayDelta(dayStart, today: app.dayStart)
        switch kind {
        case .today: return "Nothing planned for today"
        case .future: return "Nothing planned for " + dayName(delta)
        case .past: return delta == -1 ? "Nothing planned or done yesterday" : "Nothing planned or done on " + dayName(delta)
        }
    }

    /// "tomorrow", "yesterday", the weekday within a week ("Thursday"), else "Tue, 15 Dec".
    private func dayName(_ delta: Int) -> String {
        switch delta {
        case 1: return "tomorrow"
        case -1: return "yesterday"
        case -6...6: return dayStart.formatted(.dateTime.weekday(.wide))
        default: return DateText.shortDay(dayStart)
        }
    }

    /// Plan, and on today what earlier days left open and what's due.
    private func actions(leftOver: [TaskItem], due: [TaskItem]) -> some View {
        VStack(spacing: 8) {
            Button {
                // Plan opens on the day on screen, not on today.
                app.openPlan(on: dayStart)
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

/// A new device (or another iCloud account) before iCloud's first delivery: a calm note that the
/// tasks are on their way, in the plan prompt's place and shape, instead of "Nothing planned",
/// which would read as if they were gone. A task can be added meanwhile (not on a past day).
struct FirstSyncWaitPrompt: View {
    var kind: PageDay = .today

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle().fill(.tint.opacity(0.1))
                Circle()
                    .strokeBorder(.tint.opacity(0.16), lineWidth: 1)
                    .padding(-10)
                Image(systemName: "icloud.and.arrow.down")
                    .font(.system(size: 32, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .symbolEffect(.pulse, isActive: !reduceMotion)
            }
            .frame(width: 84, height: 84)
            .padding(.vertical, Space.s)
            .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Bringing your tasks from iCloud…")
                    .theoFont(.title3, weight: .bold, design: .rounded)
                Text(detail)
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Space.l)
            .accessibilityElement(children: .combine)
        }
    }

    private var detail: String {
        if kind == .past { return "This takes a moment on a new device." }
        return "This takes a moment on a new device. You can add a task below meanwhile."
    }
}

/// Search across everything, including finished tasks: open matches first, ranked within their
/// group, then the finished ones, folded away until asked for (shown right away when nothing
/// open matches). An ongoing task's logs stay out; the task itself is the match.
struct SearchResultsView: View {
    let query: String
    /// "Show N Finished": kept by the page around it, so a tab switch doesn't fold them away.
    @Binding var showsFinished: Bool

    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        // The names of the groups a group sits in count too ("work expense" finds Work › Admin).
        let paths = PageBuilder.groupNamePaths(groups)
        // The line being typed in is searched as it was called when typing began, so it stays
        // among the results until it's left.
        let editing = app.editingTaskID
        let editingTitle = app.editingTaskTitle
        // The cheap text match first: reading `loggedFor` decodes the task's extras.
        let matches = tasks.filter { task in
            let title: String? = task.uuid == editing ? editingTitle : nil
            return PageBuilder.matches(task, search: query, groupPaths: paths, title: title) && task.loggedFor == nil
        }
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
        // A finished match says when it was finished.
        return PageBuilder.labeled(sections, options: PageBuilder.Options(completed: .bottom, style: RowStyle(showsDoneDay: true), rankDay: app.dayStart))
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
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    func body(content: Content) -> some View {
        content.foregroundStyle((AccentChoice(rawValue: accentRaw) ?? .standard).color.onFillForeground(in: environment))
    }
}

/// Words in the accent on a light page (a link, a date line): the chosen accent's ink
/// (`AccentChoice.ink`), a deeper shade of Notes Yellow in light mode that reads on white, the
/// accent itself in dark mode. Fills, rings and checks keep the bright accent.
struct AccentInkForeground: ViewModifier {
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    func body(content: Content) -> some View {
        content.foregroundStyle((AccentChoice(rawValue: accentRaw) ?? .standard).ink)
    }
}

/// Under Today's card while a system Focus shows only some groups (Settings → Focus → Add Filter
/// → Theo): "Focus: Work · Show All" on one quiet line of glass. A tap shows every group again
/// until the Focus changes; the Focus itself stays on. Plan shows it too.
struct FocusFilterNote: View {
    /// "Work", "Work, Errands", "Work +2".
    let groups: String
    /// "Show All" was tapped: every group shows, and the note offers the Focus's filter back.
    var lifted = false
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: lifted ? "moon" : "moon.fill")
                    .theoFont(.caption, weight: .semibold)
                    .foregroundStyle(lifted ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(Tint.planned))
                    .accessibilityHidden(true)
                Text(lifted ? "All groups" : "Focus: " + groups)
                    .theoFont(.subheadline, weight: .medium)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("·")
                    .theoFont(.subheadline)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Text(lifted ? "Back to " + groups : "Show All")
                    .theoFont(.subheadline, weight: .semibold)
                    .modifier(AccentInkForeground())
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassEffect(.regular.interactive(), in: .capsule)
            // A full 44 points to tap, without taking more of the page's height.
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -6)
        .accessibilityHint(lifted ? "Shows only the Focus's groups again" : "Shows every group until the Focus changes")
        .help(lifted ? "Show only the Focus's groups again" : "Show every group until the Focus changes")
    }
}

/// How far a row of chips reaches past the list's side margin, so it scrolls from one edge of
/// the screen to the other (the Mac's list has narrower margins).
#if os(macOS)
private let edgeBleed: CGFloat = 8
#else
private let edgeBleed: CGFloat = 16
#endif
