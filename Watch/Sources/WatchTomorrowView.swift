import SwiftUI
import SwiftData
import TheoCore

/// Tomorrow's plan for the evening check, ranked and nested exactly like Today (Upcoming sorts by
/// deadline, so a task planned for tomorrow but due next week would hide there). Swipe a task
/// right to do it today after all. + in the corner adds a task to tomorrow's plan.
struct WatchTomorrowView: View {
    @Environment(WatchModel.self) private var model
    /// Always On (wrist down): the glow steps back, as on Today.
    @Environment(\.isLuminanceReduced) private var dimmed
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    /// Open tasks and those finished in the last two weeks, as on Today: enough for the nesting,
    /// without the whole history.
    init() {
        let since = DayBoundary.current.dayStart(byAdding: -14, to: DayBoundary.current.start(of: Date()))
        let past = Date.distantPast
        _tasks = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sort: \TaskItem.sortOrder)
    }

    var body: some View {
        let day = DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart)
        let page = tasks.activeOnly(groups).filter { !$0.isDone && $0.isPlanned(for: day) }
        // Every live task by group, so each line nests under its real parent (as on Today).
        let sections = Dictionary(grouping: tasks, by: \.groupID)
        let result = WatchPage.today(page, sections: sections, dayStart: day)
        // Just added (with what was understood), checked off or deleted: a row at the top for a
        // few seconds.
        let added = model.lastAdded.flatMap { $0.modelContext != nil && $0.deletedAt == nil ? $0 : nil }
        let offersUndo = model.offersUndo
        List {
            if let added {
                Section {
                    WatchAddedRow(task: added)
                }
            }
            if offersUndo {
                Section {
                    WatchUndoRow()
                }
            }
            if !page.isEmpty {
                Section {
                    summary(count: page.count, hours: result.hours.open)
                }
                Section {
                    ForEach(result.rows) { row in
                        // Lines from all groups mix here: a task says which group it's from.
                        WatchTaskRow(task: row.task, depth: row.depth, showGroup: row.depth == 0, hidesPlannedDay: true)
                    }
                }
            }
        }
        // Sections close together: on a small watch the first task shows whole at first glance.
        .listSectionSpacing(.compact)
        .navigationTitle("Tomorrow")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                WatchAddButton(groupID: nil, plansFor: day)
            }
        }
        // Tomorrow's indigo from the top, the way Today glows in the accent.
        .containerBackground(
            LinearGradient(
                colors: [Tint.tomorrow.opacity(dimmed ? 0.1 : 0.35), .clear],
                startPoint: .top,
                endPoint: .center
            ),
            for: .navigation
        )
        .overlay {
            if page.isEmpty && added == nil && !offersUndo {
                ContentUnavailableView {
                    Label {
                        Text("Nothing Planned for Tomorrow")
                    } icon: {
                        Image(systemName: "moon.zzz")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(Tint.tomorrow)
                    }
                } description: {
                    Text("Tap + to add one, or swipe a task right and tap Tomorrow.")
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
    }

    /// "5 planned · 3,5 PH": how full tomorrow is, in one quiet line.
    private func summary(count: Int, hours: Double) -> some View {
        let planned = "\(count) planned"
        let text = hours > 0 ? planned + " · " + PowerHours.format(hours) : planned
        return Label {
            Text(text)
                .monospacedDigit()
        } icon: {
            Image(systemName: "moon.zzz.fill")
                .foregroundStyle(Tint.tomorrow)
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
    }
}
