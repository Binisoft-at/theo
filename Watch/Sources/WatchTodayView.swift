import SwiftUI
import SwiftData
import WatchKit
import TheoCore

/// Today's page, in the order of the iPhone's Today and the complication: one ranked list
/// across groups, subtasks under their task. Tap a task to check it off (or Double Tap for the
/// first open step); finished tasks collect under "Done Today". What earlier days left open (or
/// what's due without a plan) waits below, one tap from today's plan. + in the corner adds a task.
struct WatchTodayView: View {
    @Environment(WatchModel.self) private var model
    // Always On (wrist down) is read only by the glow (`WatchPageGlow`) and the sync line, not
    // here: every raise and lowering of the wrist would rank the whole day again.
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @AppStorage("watch.showDoneToday") private var showDone = false
    /// Bumped each time a waiting task is put on today's plan, for the haptic (its row leaves).
    @State private var plannedCount = 0
    /// The wait for iCloud's first delivery ran out ("Nothing Planned" shows again).
    @State private var firstSyncExpired = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.standard.rawValue
    /// Theo on the all-done note, unless he's set to Quiet (synced from the iPhone and the Mac).
    @AppStorage(Prefs.buddyPresence) private var presenceRaw = BuddyPresence.standard.rawValue

    /// Open tasks and those finished in the last two weeks (as on iPhone): today's page, what's
    /// left from earlier and the nesting all come from these, not from the whole history.
    init() {
        let since = DayBoundary.current.dayStart(byAdding: -14, to: DayBoundary.current.start(of: Date()))
        let past = Date.distantPast
        _tasks = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sort: \TaskItem.sortOrder)
    }

    var body: some View {
        let active = tasks.activeOnly(groups)
        let page = active.filter { $0.isOnPage(of: model.dayStart) }
        // Every live task by group, so each line nests under its real parent (as on iPhone).
        let sections = Dictionary(grouping: tasks, by: \.groupID)
        let today = WatchPage.today(page, sections: sections, dayStart: model.dayStart)
        let rows = today.rows
        // Double Tap goes to the first open step, not the task above it (`DoubleTapTarget`).
        let doubleTapID = DoubleTapTarget.index(depths: rows.map(\.depth)).map { rows[$0].id }
        let done = WatchPage.completed(page)
        // The ring counts the day's plan; something finished without a plan doesn't fill it. A
        // finished step moved on with its open task was on the plan all the same.
        let plannedDone = done.filter { $0.wasPlanned(on: model.dayStart) }.count
        let total = page.count - done.count + plannedDone
        let hours = today.hours
        let caption = dayCaption
        // The header only when it has something to say.
        let hasHours = hours.open > 0 || hours.done > 0
        let showsProgress = total > 0 || caption != nil || hasHours
        let carry = CarryOver.compute(open: active.filter { !$0.isDone }, dayStart: model.dayStart, sections: sections)
        let waiting = carry.leftOver + carry.dueUnplanned
        // Just added, checked off or deleted: a row at the top for a few seconds.
        let added = model.lastAdded.flatMap { $0.modelContext != nil && $0.deletedAt == nil ? $0 : nil }
        let offersUndo = model.offersUndo
        // All done: tomorrow's plan one tap away (counted only then, as the face does it).
        let tomorrowPlanned = rows.isEmpty && !page.isEmpty ? plannedTomorrow(in: active) : 0
        List {
            Section {
                if showsProgress {
                    WatchProgressRow(
                        caption: caption,
                        done: plannedDone,
                        total: total,
                        powerHoursLeft: hours.open,
                        powerHoursDone: hours.done
                    )
                }
                if let focus = model.focus {
                    WatchFocusRow(session: focus)
                }
                if let added {
                    WatchAddedRow(task: added)
                }
                if offersUndo {
                    WatchUndoRow()
                }
            }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        // Lines from all groups mix here: a task says which group it's from (its
                        // subtasks don't repeat it). The first open step answers Double Tap.
                        WatchTaskRow(task: row.task, depth: row.depth, showGroup: row.depth == 0,
                                     isUpNext: row.id == doubleTapID)
                    }
                }
            }
            if rows.isEmpty && !page.isEmpty {
                allDone(waiting: waiting.count)
                if tomorrowPlanned > 0 {
                    tomorrowLink(count: tomorrowPlanned)
                }
            }
            if page.isEmpty && !waiting.isEmpty {
                nothingPlanned
            }
            if !waiting.isEmpty {
                WatchCarryOverSection(leftOver: carry.leftOver, due: carry.dueUnplanned) {
                    plannedCount += 1
                }
            }
            if !done.isEmpty {
                WatchDoneSection(tasks: done, isExpanded: $showDone)
            }
            // Draws nothing in Always On (it reads that itself).
            Section {
                WatchSyncNote()
            }
        }
        // Sections close together: on a small watch the first task shows whole at first glance.
        .listSectionSpacing(.compact)
        .navigationTitle("Today")
        .toolbar {
            // Lists sits in the other corner (`WatchRootView`).
            ToolbarItem(placement: .topBarTrailing) {
                WatchAddButton(groupID: nil, plansFor: model.dayStart)
            }
        }
        // A glow of the accent from the top, like Apple's own watch apps; faint in Always On.
        .modifier(WatchPageGlow(color: (AccentChoice(rawValue: accentRaw) ?? .standard).color))
        .sensoryFeedback(.selection, trigger: plannedCount)
        .onAppear {
            // Screenshots: a timer that has run for a while on the first task.
            if model.opensFocus, let first = rows.first?.task {
                model.opensFocus = false
                model.startFocus(on: first, startedAt: Date().addingTimeInterval(-12 * 60))
                model.show(.focus)
                return
            }
            guard model.opensFirstTask, let first = rows.first?.task else { return }
            model.opensFirstTask = false
            model.show(.task(first))
        }
        .overlay {
            if page.isEmpty && waiting.isEmpty && added == nil && model.focus == nil && !offersUndo {
                if !firstSyncExpired && WatchSyncState.shared.waitsForFirstSync(hasTasks: !tasks.isEmpty) {
                    firstSyncWait
                } else {
                    nothingPlannedOverlay
                }
            }
        }
        .task(id: WatchSyncState.shared.firstSyncDeadline) {
            firstSyncExpired = false
            let left = WatchSyncState.shared.firstSyncDeadline.timeIntervalSinceNow
            guard left > 0 else {
                firstSyncExpired = true
                return
            }
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled { firstSyncExpired = true }
        }
    }

    /// Nothing on today's plan and nothing left from earlier.
    private var nothingPlannedOverlay: some View {
        ContentUnavailableView {
            Label {
                Text("Nothing Planned")
            } icon: {
                WatchEmptyBuddy(symbol: "calendar.badge.plus", color: Tint.planned)
            }
        } description: {
            Text("Plan your day on iPhone or Mac, or tap + to add a task.")
        }
        .allowsHitTesting(false)
        .padding(.top, 20)
        .transition(.opacity)
    }

    /// A new watch (or another iCloud account) before iCloud's first delivery: the tasks are on
    /// their way, rather than "Nothing Planned", which would read as if they were gone.
    private var firstSyncWait: some View {
        ContentUnavailableView {
            Label {
                Text("Loading from iCloud")
            } icon: {
                Image(systemName: "icloud.and.arrow.down")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
                    .symbolEffect(.pulse, isActive: !reduceMotion)
            }
        } description: {
            Text("Your tasks arrive in a moment.")
        }
        .allowsHitTesting(false)
        .padding(.top, 20)
        .transition(.opacity)
    }

    /// The day only when it isn't the calendar's (after midnight, before "New day starts at"):
    /// otherwise the clock already says it, and the tasks get the room.
    private var dayCaption: String? {
        if Calendar.current.isDate(model.dayStart, inSameDayAs: Date()) { return nil }
        return model.dayStart.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Everything on today's plan is checked off: a quiet note, not a button, under Theo (happy,
    /// still: no movement on the watch). Never "all done" while earlier days left something
    /// open or something is due.
    private func allDone(waiting: Int) -> some View {
        VStack(spacing: 6) {
            if (BuddyPresence(rawValue: presenceRaw) ?? .standard).showsFigure {
                TheoBuddy(mood: .happy, detail: .avatar)
                    .frame(width: 44, height: 44)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tint)
            }
            Text(waiting > 0 ? "Planned done · \(waiting) left from earlier or due." : "All done for today.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }

    /// How many open tasks are on tomorrow's plan, as Tomorrow's page lists them.
    private func plannedTomorrow(in active: [TaskItem]) -> Int {
        let day = DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart)
        return active.filter { !$0.isDone && $0.isPlanned(for: day) }.count
    }

    /// Under the all-done note: the evening check, one tap away (as the complication shows
    /// "Tomorrow · 3 planned" then).
    private func tomorrowLink(count: Int) -> some View {
        NavigationLink(value: WatchRoute.tomorrow) {
            Label {
                // Two lines on purpose, so "2 planned" never wraps away from "Tomorrow".
                VStack(alignment: .leading, spacing: 0) {
                    Text("Tomorrow")
                    Text("\(count) planned")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "moon.zzz.fill")
                    .foregroundStyle(Tint.tomorrow)
            }
        }
    }

    /// Nothing on today's plan yet, but earlier days left something (listed below).
    private var nothingPlanned: some View {
        Label {
            Text("Nothing planned yet.")
                .foregroundStyle(.secondary)
        } icon: {
            Image(systemName: "calendar.badge.plus")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(Tint.planned)
        }
        .listRowBackground(Color.clear)
    }
}

/// A watch page's glow of `color` from the top, like Apple's own watch apps; faint in Always On.
/// A modifier of its own, so the wrist going down or up redraws only the background, not the
/// page's list (Today ranks the whole day for it). The screenshots can force Always On
/// (`WatchModel.forcesAlwaysOn`).
struct WatchPageGlow: ViewModifier {
    let color: Color
    var strength = 0.45
    var dimmedStrength = 0.12
    @Environment(\.isLuminanceReduced) private var systemDimmed

    func body(content: Content) -> some View {
        let dimmed = systemDimmed || WatchModel.forcesAlwaysOn
        return content.containerBackground(
            LinearGradient(
                colors: [color.opacity(dimmed ? dimmedStrength : strength), .clear],
                startPoint: .top,
                endPoint: .center
            ),
            for: .navigation
        )
    }
}

/// Theo (still, neutral) in place of the symbol on a watch page's empty state: Today or
/// Tomorrow with nothing planned, an empty group or list. Always the small figure and never
/// moving; the texts beside it say what it means. Not for errors. With Theo set to Quiet (the
/// setting comes over from the iPhone and the Mac through iCloud), the page's own symbol.
struct WatchEmptyBuddy: View {
    var symbol: String = "tray"
    var color: Color = .secondary
    @AppStorage(Prefs.buddyPresence) private var presenceRaw = BuddyPresence.standard.rawValue

    var body: some View {
        if (BuddyPresence(rawValue: presenceRaw) ?? .standard).showsFigure {
            TheoBuddy(mood: .neutral, detail: .avatar)
                .frame(width: 40, height: 40)
        } else {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(color)
        }
    }
}

/// How current the page is: a save that failed here, that it doesn't sync, what keeps going
/// wrong with iCloud (signed out, the account, changes that don't go up), iCloud bringing
/// changes right now, or when it last did. One line; VoiceOver reads the whole story. Follows
/// along while Today is on screen (`WatchSyncState`). A view of its own, so iCloud's comings and
/// goings redraw only this line, not the whole of Today (its ranking and nesting). Nothing in
/// Always On, which it reads itself for the same reason.
private struct WatchSyncNote: View {
    @Environment(\.isLuminanceReduced) private var systemDimmed

    var body: some View {
        if !Persistence.isDemo && !(systemDimmed || WatchModel.forcesAlwaysOn) {
            let sync = WatchSyncState.shared
            let state = sync.state
            Group {
                if let saveError = sync.saveError {
                    Label("Couldn't save", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel(Text("Couldn't save on this watch: \(saveError)"))
                } else if Persistence.storeKind != .cloud {
                    Label("Not syncing: iCloud isn't available on this watch.", systemImage: "exclamationmark.icloud")
                        .foregroundStyle(.orange)
                } else if let problem = state.shortProblem {
                    Label(problem, systemImage: state.symbolName)
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel(Text(Self.problemDetail(state).map { problem + ". " + $0 } ?? problem))
                } else if sync.hasUnsentChanges {
                    // What was done on the wrist hasn't reached iCloud (offline, or on its way).
                    Label("Waiting to sync", systemImage: "icloud.and.arrow.up")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .accessibilityLabel(Text("Changes made on this watch haven't reached iCloud yet. They go as soon as the watch is online."))
                } else if sync.importing {
                    Label("Updating…", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(.secondary)
                } else if let last = sync.lastSync {
                    Text("Synced \(last.formatted(date: Calendar.current.isDateInToday(last) ? .omitted : .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.footnote)
            .listRowBackground(Color.clear)
        }
    }

    /// What VoiceOver adds to a sync problem: the whole message, or what to do.
    private static func problemDetail(_ state: SyncState) -> String? {
        switch state {
        case .uploadsFailing(let message), .failing(let message): return message
        case .accountNeedsAttention: return SyncDiagnosis.accountAttentionMessage
        case .signedOut: return "Sign in to iCloud on your iPhone to sync Theo on this watch."
        default: return nil
        }
    }
}

/// What earlier days left open and what's due by today without a plan (the iPhone's carry-over
/// strip, the complication's lines after the plan), below today's list. The first three (the
/// most pressing, as CarryOver ranks them) show; the rest fold away under "N More". With two or
/// more of a kind, one tap puts them all on today's plan, as on iPhone ("Bring Over 4", "Add 2
/// Due by Today"), with one Undo for the whole move.
struct WatchCarryOverSection: View {
    /// Left open on an earlier day's plan.
    let leftOver: [TaskItem]
    /// Due by today without a plan.
    let due: [TaskItem]
    /// Something was put on today's plan.
    var onPlan: () -> Void = {}

    /// Shown before the rest fold away.
    private static let visible = 3
    @AppStorage("watch.showAllWaiting") private var showAll = false
    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context

    var body: some View {
        let tasks = leftOver + due
        let shown = showAll ? tasks : Array(tasks.prefix(Self.visible))
        Section {
            ForEach(shown, id: \.uuid) { task in
                WatchCarryOverRow(task: task, onPlan: onPlan)
            }
            if tasks.count > Self.visible {
                Button {
                    Motion.animate { showAll.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Text(showAll ? "Show Less" : "\(tasks.count - Self.visible) More")
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        // Turns to point down while the rest is open.
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(showAll ? 90 : 0))
                    }
                }
            }
            if leftOver.count >= 2 {
                planAllButton(leftOver, title: "Bring Over \(leftOver.count)", symbol: "arrow.uturn.forward", color: Tint.today)
            }
            if due.count >= 2 {
                planAllButton(due, title: "Add \(due.count) Due by Today", symbol: "calendar", color: Tint.overdue)
            }
        } header: {
            WatchSectionHeader(title: String(localized: "Left from Earlier") + " · \(tasks.count)",
                               symbol: "arrow.uturn.forward", color: Tint.today)
        }
    }

    /// Puts all of `list` (with their subtasks) on today's plan in one tap; Undo at the top of
    /// Today takes the whole move back.
    private func planAllButton(_ list: [TaskItem], title: LocalizedStringKey, symbol: String, color: Color) -> some View {
        Button {
            onPlan()
            let record = Motion.animate { TaskStore(context: context).planRecording(list, for: model.dayStart) }
            model.notePlanned(record)
        } label: {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(color)
            }
        }
    }
}

/// A waiting task: the sun in the check's place says one tap puts it (with its subtasks) on
/// today's plan, and it moves up into today's list. As tall as a task row. Swipe right for
/// Done or Tomorrow, left for Focus or Details.
struct WatchCarryOverRow: View {
    let task: TaskItem
    var onPlan: () -> Void = {}

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context
    /// The circle grows with the watch's text size, like a task row's check.
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 22
    private var store: TaskStore { TaskStore(context: context) }

    var body: some View {
        Button {
            onPlan()
            let record = Motion.animate { store.planRecording([task], for: model.dayStart) }
            model.notePlanned(record)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                // Today's sun on Today's orange, as on the swipe action and in the details.
                Image(systemName: "sun.max")
                    .font(.system(size: circle * 0.55, weight: .semibold))
                    .foregroundStyle(Tint.today)
                    .frame(width: circle, height: circle)
                    .overlay(Circle().strokeBorder(Tint.today, lineWidth: 2))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                        .lineLimit(3)
                        .accessibilityLabel(spokenTitle)
                    WatchTaskMeta(task: task, today: model.dayStart, showGroup: true, showsLeftOver: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                // Straight away: the row leaves before a view could play it.
                WKInterfaceDevice.current().play(.success)
                let record = Motion.animate { store.checkOff(task) }
                model.noteChecked(record)
            } label: {
                Label("Done", systemImage: "checkmark")
            }
            .tint(Tint.done)
            // Not today after all: on to tomorrow's plan, out of this list.
            Button {
                WKInterfaceDevice.current().play(.click)
                let record = Motion.animate { store.planRecording([task], for: DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart)) }
                model.notePlanned(record)
            } label: {
                Label("Tomorrow", systemImage: "moon.zzz.fill")
            }
            .tint(Tint.tomorrow)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // The focus timer on this task, as on a task row.
            Button {
                if model.focus?.taskID != task.uuid { model.startFocus(on: task) }
                model.show(.focus)
            } label: {
                Label("Focus", systemImage: "scope")
            }
            .tint(Tint.powerHours)
            Button {
                model.show(.task(task))
            } label: {
                Label("Details", systemImage: "ellipsis")
            }
            .tint(.gray)
        }
        .accessibilityHint(Text("Plans it for today"))
    }

    private var titleText: Text {
        let title = task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
        guard task.priority != .normal else { return Text(title) }
        let marks: Text = Text(task.priority.marks).fontWeight(.heavy).foregroundStyle(task.priority.color)
        return Text("\(marks) \(title)")
    }

    /// The title for VoiceOver, its marks said as words (VoiceOver skips "!!!").
    private var spokenTitle: String {
        let title = task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
        guard task.priority != .normal else { return title }
        return title + ", " + task.priority.title.lowercased() + " priority"
    }
}

/// "3 of 8 done" beside a ring that fills as tasks get done, like the iPhone's Today header (top
/// of Today and of project pages), with the Power Hours still open under it. With nothing on the
/// page, just the caption (if any).
struct WatchProgressRow: View {
    /// A small grey line above the count (the day, a project's deadline); nil leaves it out.
    let caption: String?
    let done: Int
    let total: Int
    /// Power Hours still open on the page, and finished on it (shown once nothing is left).
    var powerHoursLeft: Double = 0
    var powerHoursDone: Double = 0

    /// The ring grows with the watch's text size, beside the count it belongs to.
    @ScaledMetric(relativeTo: .headline) private var ring: CGFloat = 30

    /// "2,5 PH left", or "1,5 PH done" once nothing is left.
    private var hoursText: String? {
        if powerHoursLeft > 0 { return PowerHours.number(powerHoursLeft) + " PH left" }
        if powerHoursDone > 0 { return PowerHours.number(powerHoursDone) + " PH done" }
        return nil
    }

    var body: some View {
        HStack(spacing: 10) {
            if total > 0 {
                WatchProgressRing(progress: Double(done) / Double(total))
                    .frame(width: ring, height: ring)
            }
            VStack(alignment: .leading, spacing: 1) {
                if let caption {
                    Text(caption)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if total > 0 {
                    Text("\(done) of \(total) done")
                        .font(.headline)
                        .rollingNumber(done)
                }
                if let hoursText {
                    Text("\(Image(systemName: "timer")) \(hoursText)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .accessibilityLabel(PowerHours.spoken(hoursText))
                }
            }
            Spacer(minLength: 0)
        }
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
    }
}

/// Progress as a ring in the accent, like the iPhone's: it fills in as tasks get done, and a
/// check springs into the middle once everything is.
struct WatchProgressRing: View {
    let progress: Double

    private var isComplete: Bool { progress >= 1 }

    var body: some View {
        ZStack {
            Circle()
                .stroke(TintShapeStyle.tint.opacity(0.22), lineWidth: 5)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(TintShapeStyle.tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if isComplete {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.tint)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        // Half the line width, so the ring's outer edge meets the frame.
        .padding(2.5)
        .animation(Motion.resolved(Motion.layout), value: progress)
        .animation(Motion.resolved(Motion.celebrate), value: isComplete)
        .accessibilityHidden(true)
    }
}

/// Finished tasks, collapsed by default. Tap one to bring it back.
struct WatchDoneSection: View {
    let tasks: [TaskItem]
    @Binding var isExpanded: Bool

    var body: some View {
        Section {
            Button {
                Motion.animate { isExpanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Label {
                        Text("Done Today")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.tint)
                    }
                    Spacer(minLength: 4)
                    Text("\(tasks.count)")
                        .fontDesign(.rounded)
                        .foregroundStyle(.secondary)
                        .rollingNumber(tasks.count)
                    // Turns to point down while the list is open.
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
            }
            if isExpanded {
                ForEach(tasks, id: \.uuid) { task in
                    WatchTaskRow(task: task, showGroup: true)
                }
            }
        }
    }
}
