import SwiftUI
import SwiftData
import WatchKit
import TheoCore

/// Today's page, in the order of the iPhone's Today and the complication: one ranked list
/// across groups, subtasks under their task. Tap a task to check it off; finished tasks collect
/// under "Done Today". What earlier days left open (or what's due without a plan) waits below,
/// one tap from today's plan.
struct WatchTodayView: View {
    @Environment(WatchModel.self) private var model
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @AppStorage("watch.showDoneToday") private var showDone = false
    /// Bumped each time a waiting task is put on today's plan, for the haptic (its row leaves).
    @State private var plannedCount = 0
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.notes.rawValue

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
        let done = WatchPage.completed(page)
        // The ring counts the day's plan; something finished without a plan doesn't fill it.
        let plannedDone = done.filter { $0.isPlanned(for: model.dayStart) }.count
        let hours = today.hours
        let carry = CarryOver.compute(open: active.filter { !$0.isDone }, dayStart: model.dayStart, sections: sections)
        let waiting = carry.leftOver + carry.dueUnplanned
        List {
            Section {
                WatchProgressRow(
                    caption: model.dayStart.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)),
                    done: plannedDone,
                    total: page.count - done.count + plannedDone,
                    powerHoursLeft: hours.open,
                    powerHoursDone: hours.done
                )
                WatchAddTaskRow(groupID: nil, plansFor: model.dayStart)
            }
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { row in
                        // Lines from all groups mix here: a task says which group it's from (its
                        // subtasks don't repeat it).
                        WatchTaskRow(task: row.task, depth: row.depth, showGroup: row.depth == 0)
                    }
                }
            }
            if rows.isEmpty && !page.isEmpty {
                allDone(waiting: waiting.count)
            }
            if page.isEmpty && !waiting.isEmpty {
                nothingPlanned
            }
            if !waiting.isEmpty {
                WatchCarryOverSection(tasks: waiting) {
                    plannedCount += 1
                }
            }
            if !done.isEmpty {
                WatchDoneSection(tasks: done, isExpanded: $showDone)
            }
            Section {
                syncNote
            }
        }
        .navigationTitle("Today")
        // A glow of the accent from the top, like Apple's own watch apps.
        .containerBackground(
            LinearGradient(
                colors: [(AccentChoice(rawValue: accentRaw) ?? .notes).color.opacity(0.45), .clear],
                startPoint: .top,
                endPoint: .center
            ),
            for: .navigation
        )
        .sensoryFeedback(.selection, trigger: plannedCount)
        .onAppear {
            guard model.opensFirstTask, let first = rows.first?.task else { return }
            model.opensFirstTask = false
            model.show(.task(first))
        }
        .overlay {
            if page.isEmpty && waiting.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text("Nothing Planned")
                    } icon: {
                        Image(systemName: "calendar.badge.plus")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Tint.planned)
                    }
                } description: {
                    Text("Plan your day on iPhone or Mac, or add a task above.")
                }
                .allowsHitTesting(false)
                .padding(.top, 60)
                .transition(.opacity)
            }
        }
    }

    /// How current the page is: iCloud bringing changes right now, when it last did, or that
    /// it doesn't sync. Follows along while Today is on screen (`WatchSyncState`).
    @ViewBuilder private var syncNote: some View {
        if !Persistence.isDemo {
            let sync = WatchSyncState.shared
            Group {
                if Persistence.storeKind != .cloud {
                    Label("Not syncing: iCloud isn't available on this watch.", systemImage: "exclamationmark.icloud")
                        .foregroundStyle(.orange)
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

    /// Everything on today's plan is checked off: a quiet note, not a button. Never "all done"
    /// while earlier days left something open or something is due.
    private func allDone(waiting: Int) -> some View {
        Label {
            Text(waiting > 0 ? "Planned done · \(waiting) left from earlier or due." : "All done for today.")
                .foregroundStyle(.secondary)
        } icon: {
            Image(systemName: "checkmark.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
        }
        .listRowBackground(Color.clear)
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

/// What earlier days left open and what's due by today without a plan (the iPhone's carry-over
/// strip, the complication's lines after the plan), below today's list.
struct WatchCarryOverSection: View {
    let tasks: [TaskItem]
    /// A task was put on today's plan.
    var onPlan: () -> Void = {}

    var body: some View {
        Section {
            ForEach(tasks, id: \.uuid) { task in
                WatchCarryOverRow(task: task, onPlan: onPlan)
            }
        } header: {
            WatchSectionHeader(title: String(localized: "Left from Earlier"), symbol: "arrow.uturn.forward", color: Tint.today)
        }
    }
}

/// A waiting task with its one-tap "Today": the tap puts it (with its subtasks) on today's plan,
/// and it moves up into today's list. Swipe right for Done, left for Details.
struct WatchCarryOverRow: View {
    let task: TaskItem
    var onPlan: () -> Void = {}

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context
    private var store: TaskStore { TaskStore(context: context) }

    var body: some View {
        Button {
            onPlan()
            Motion.animate { store.plan([task], for: model.dayStart) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                        .lineLimit(3)
                    WatchTaskMeta(task: task, today: model.dayStart, showGroup: true, showsLeftOver: true)
                }
                todayButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button {
                // Straight away: the row leaves before a view could play it.
                WKInterfaceDevice.current().play(.success)
                Motion.animate { store.setDone([task], true) }
            } label: {
                Label("Done", systemImage: "checkmark")
            }
            .tint(Tint.done)
            // Not today after all: on to tomorrow's plan, out of this list.
            Button {
                WKInterfaceDevice.current().play(.click)
                Motion.animate { store.plan([task], for: DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart)) }
            } label: {
                Label("Tomorrow", systemImage: "moon.zzz.fill")
            }
            .tint(Tint.tomorrow)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button {
                model.show(.task(task))
            } label: {
                Label("Details", systemImage: "ellipsis")
            }
            .tint(.gray)
        }
        .accessibilityHint(Text("Double-tap to plan it for today"))
    }

    private var titleText: Text {
        let title = task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
        guard task.priority != .normal else { return Text(title) }
        let marks: Text = Text(task.priority.marks).fontWeight(.heavy).foregroundStyle(task.priority.color)
        return Text("\(marks) \(title)")
    }

    /// Today's sun on Today's orange, as on the swipe action and in the details.
    private var todayButton: some View {
        Label("Today", systemImage: "sun.max.fill")
            .labelStyle(.titleAndIcon)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Tint.today.gradient, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// "3 of 8 done" beside a ring that fills as tasks get done, like the iPhone's Today header (top
/// of Today and of project pages), with the Power Hours still open under it. With nothing on the
/// page, just the caption.
struct WatchProgressRow: View {
    let caption: String
    let done: Int
    let total: Int
    /// Power Hours still open on the page, and finished on it (shown once nothing is left).
    var powerHoursLeft: Double = 0
    var powerHoursDone: Double = 0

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
                    .frame(width: 34, height: 34)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
