import SwiftUI
import SwiftData
import TheoCore
#if os(iOS)
import GameController
#endif

/// "Plan…" from any task (its menu, the quick actions, ⌥⌘K on the Mac): which day it's for,
/// picked with an eye on what each day holds already. Today, Tomorrow, Next Week and Off Plan
/// are one tap; the next two weeks show their planned Power Hours (a blue dot: something is
/// due); any later day is in the calendar. Subtasks come along, with Undo.
struct PlanForSheet: View {
    let batch: TaskBatch

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// What was finished in the last two weeks: "a usual day" reads the last seven days of it
    /// (and their groups from the store), not the whole history.
    @Query private var recentlyDone: [TaskItem]

    @State private var otherDay = Date()
    @State private var showsCalendar = false
    /// A day typed ("Friday", "2.1.", "in 3 days"): Return plans for it, no mouse needed. On the
    /// Mac, and on an iPad or iPhone with a keyboard attached.
    @State private var typedDay = ""
    @FocusState private var typing: Bool
    /// The field took the cursor once: the row scrolled back into view doesn't take it again.
    @State private var typingStarted = false
    #if os(iOS)
    /// A keyboard turned up after the sheet opened (right after launch it can take a moment).
    @State private var keyboardSeen = false
    #endif

    /// The typed day is offered: always on the Mac; on an iPad or iPhone only with a keyboard
    /// attached (⌥⌘K), so the on-screen keyboard never covers the days on its own.
    private var offersTypedDay: Bool {
        #if os(iOS)
        return keyboardSeen || GCKeyboard.coalesced != nil
        #else
        return true
        #endif
    }

    init(batch: TaskBatch) {
        self.batch = batch
        // From the start of Theo's day, so the window stays the same while the sheet is open.
        let boundary = DayBoundary.current
        let since = boundary.dayStart(byAdding: -14, to: boundary.start(of: Date()))
        let past = Date.distantPast
        _recentlyDone = Query(filter: #Predicate<TaskItem> { task in
            task.deletedAt == nil && task.isDone == true && (task.completedAt ?? past) >= since
        })
    }

    private var tasks: [TaskItem] { batch.tasks.filter { !$0.isDone && $0.deletedAt == nil } }

    /// The day every one of them is planned for (nil: none, or different days).
    private var commonDay: Date? {
        let days = Set(tasks.map(\.plannedDayLocal))
        guard days.count == 1, let day = days.first else { return nil }
        return day
    }

    var body: some View {
        let usual = PlanView.usualDay(recentlyDone, today: app.dayStart)
        // What planning adds to a day it isn't on yet. Tasks on different days: 0, so no day
        // counts its own tasks twice.
        let adding: Double = commonDay != nil || tasks.allSatisfy({ $0.plannedDay == nil })
            ? PowerHours.total(blockLines, where: { !$0.isDone }) : 0
        return NavigationStack {
            Form {
                Section {
                    header
                }
                .theoRows()
                if offersTypedDay {
                    Section {
                        typedDayField
                    }
                    .theoRows()
                }
                Section {
                    quickRow
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                }
                .theoRows()
                Section {
                    PlanDayPicker(selected: commonDay, usual: usual, adding: adding, finished: recentlyDone) { day in
                        pick(day)
                    }
                    .listRowInsets(EdgeInsets())
                } header: {
                    SectionHeading("Next Two Weeks", symbol: "calendar", color: Tint.planned)
                } footer: {
                    Text(loadFooter(usual: usual, adding: adding))
                }
                .theoRows()
                Section {
                    DisclosureGroup("Another Day", isExpanded: $showsCalendar) {
                        DatePicker("Day", selection: $otherDay, in: app.dayStart..., displayedComponents: [.date])
                            .datePickerStyle(.graphical)
                        Button {
                            pick(Calendar.current.startOfDay(for: otherDay))
                        } label: {
                            Label("Plan for " + otherDay.formatted(.dateTime.weekday(.wide).day().month()), systemImage: "calendar.badge.plus")
                        }
                    }
                }
                .theoRows()
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
            #if os(iOS)
            // A keyboard attached right after launch can take a moment to be seen.
            .task {
                guard GCKeyboard.coalesced == nil else { return }
                for _ in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    if GCKeyboard.coalesced != nil {
                        keyboardSeen = true
                        return
                    }
                }
            }
            #endif
            .navigationTitle("Plan")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        #if os(iOS)
                        // Esc on an iPad's keyboard closes it, as on the Mac.
                        .keyboardShortcut(.cancelAction)
                        #endif
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .theoSheetBackground()
        #else
        .frame(minWidth: 460, idealWidth: 520, minHeight: 520, idealHeight: 620)
        #endif
    }

    /// The task (or how many), its subtasks that come along, and where it's planned now.
    private var header: some View {
        let lines = blockLines
        let subtasks = lines.count - tasks.count
        let hours = PowerHours.total(lines, where: { !$0.isDone })
        var detail: [String] = []
        if subtasks > 0 { detail.append(subtasks == 1 ? "with 1 subtask" : "with \(subtasks) subtasks") }
        if hours > 0 { detail.append(PowerHours.format(hours)) }
        if let day = commonDay { detail.append("planned for " + DateText.due(day, hasTime: false, today: app.dayStart)) }
        return VStack(alignment: .leading, spacing: 3) {
            Text(tasks.count == 1 ? (tasks[0].trimmedTitle.isEmpty ? "New Task" : tasks[0].trimmedTitle) : "\(tasks.count) tasks")
                .theoFont(.headline)
            if !detail.isEmpty {
                Text(detail.joined(separator: " · "))
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The day the typed text names, from today on (nil: none yet).
    private var typedPick: Date? {
        TypedDay.day(in: typedDay, today: app.dayStart)
    }

    /// Type a day, Return: the keyboard way through the sheet (Tab doesn't reach the tiles
    /// without Full Keyboard Access). Under it, the day Return plans for. (Shown on iPhone and
    /// iPad only with a keyboard attached: `offersTypedDay`.)
    private var typedDayField: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Day", text: $typedDay, prompt: Text("Type a day: Friday, 2.1., in 3 days"))
                .textFieldStyle(.plain)
                .noteField()
                #if os(iOS)
                // A short weekday ("fr", "di") stays as typed: no autocorrection to "für" or
                // "die" when Return is pressed.
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .focused($typing)
                .onSubmit {
                    if let day = typedPick { pick(day) }
                }
            if let day = typedPick {
                Text("Return plans for " + day.formatted(.dateTime.weekday(.wide).day().month()))
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            // Screenshots: a day typed in already ("-TheoPlanForText fri").
            let args = ProcessInfo.processInfo.arguments
            if Persistence.isDemo, typedDay.isEmpty, let index = args.firstIndex(of: "-TheoPlanForText"), index + 1 < args.count {
                typedDay = args[index + 1]
            }
            guard !typingStarted else { return }
            typingStarted = true
            Task { @MainActor in typing = true }
        }
    }

    /// The tasks with every open line below them (what planning takes along).
    private var blockLines: [TaskItem] {
        var seen = Set<ObjectIdentifier>()
        var result: [TaskItem] = []
        var layouts: [UUID?: SectionLayout] = [:]
        for task in tasks {
            let layout = layouts[task.groupID] ?? app.store.layout(for: task.groupID)
            layouts[task.groupID] = layout
            for line in layout.block(of: task) where line.loggedFor == nil && !seen.contains(ObjectIdentifier(line)) {
                seen.insert(ObjectIdentifier(line))
                result.append(line)
            }
        }
        return result
    }

    private var quickRow: some View {
        let today = app.dayStart
        let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: today)
        let nextWeek = QuickDate.nextWeek.date(from: today)
        return HStack(spacing: 8) {
            PlanQuickTile(title: "Today", symbol: "sun.max.fill", color: Tint.today, isOn: isCommon(today)) {
                pick(today)
            }
            PlanQuickTile(title: "Tomorrow", symbol: "moon.zzz.fill", color: Tint.tomorrow, isOn: isCommon(tomorrow)) {
                pick(tomorrow)
            }
            PlanQuickTile(title: QuickDate.nextWeek.title, symbol: QuickDate.nextWeek.symbol, color: Tint.planned, isOn: isCommon(nextWeek)) {
                pick(nextWeek)
            }
            PlanQuickTile(title: "Off Plan", symbol: "calendar.badge.minus", color: Tint.offPlan,
                          isOn: tasks.allSatisfy { $0.plannedDay == nil }) {
                pick(nil)
            }
        }
    }

    private func isCommon(_ day: Date) -> Bool {
        guard let commonDay else { return false }
        return Calendar.current.isDate(commonDay, inSameDayAs: day)
    }

    /// "A usual day of yours: ~4 PH": what the figures are measured against, and what their
    /// orange means.
    private func loadFooter(usual: Double, adding: Double) -> String {
        let base = "Each day shows the Power Hours planned for it already; a blue dot means something is due."
        guard usual > 0 else { return base }
        let counted = adding > 0 ? (tasks.count == 1 ? " with this task" : " with these tasks") : ""
        return base + " A usual day of yours: " + PowerHours.usualDay(usual) + "; orange: clearly more than that" + counted + "."
    }

    private func pick(_ day: Date?) {
        let picked = tasks
        guard !picked.isEmpty else { return dismiss() }
        Motion.animate(Motion.list) { app.plan(picked, for: day) }
        dismiss()
    }
}

/// One of the sheet's big one-tap days: its symbol on a round tile, its name below; the day
/// it's planned for now is filled.
private struct PlanQuickTile: View {
    let title: String
    let symbol: String
    let color: Color
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(isOn ? Color.white : color)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(isOn ? AnyShapeStyle(color.gradient) : AnyShapeStyle(color.opacity(0.14))))
                Text(title)
                    .theoFont(.caption, weight: .medium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The next two weeks as Plan's day strip: each day with the Power Hours planned for it and a
/// dot when something is due, to pick the day to plan for (the Plan… sheet, a task's details).
struct PlanDayPicker: View {
    /// The day it's planned for now (filled), nil for none.
    let selected: Date?
    /// A usual day's Power Hours (0: not known): a day clearly above it shows in orange.
    var usual: Double = 0
    /// Power Hours being planned: they count on every day but the one they're on.
    var adding: Double = 0
    /// Lines finished lately (today's among them): Today counts what's done with its plan, as on
    /// Plan's strip. Empty: Today counts its plan alone.
    var finished: [TaskItem] = []
    let onPick: (Date) -> Void

    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false }, sort: \TaskItem.sortOrder)
    private var open: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    var body: some View {
        // The same days and figures as Plan's strip, with the Focus filter too.
        let doneToday: [TaskItem] = finished.filter { $0.isOnPage(of: app.dayStart) }.activeOnly(groups)
            .focusFiltered(groups, ids: app.focusFilterShown)
        let doneHours: Double = doneToday.isEmpty ? 0 : PageBuilder.estimateTotals(doneToday).done
        return DayStrip(selected: selected ?? .distantPast,
                        tasks: open.activeOnly(groups).focusFiltered(groups, ids: app.focusFilterShown),
                        onSelect: onPick, usual: usual, doneToday: doneHours, adding: adding)
    }
}
