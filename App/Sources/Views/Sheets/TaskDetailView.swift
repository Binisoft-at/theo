import SwiftUI
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Full editor for one task. Each row's symbol sits in a column of its own, coloured by what it
/// means (the deadline blue, Power Hours and ongoing teal, the group brown); the rest is grey.
/// Under the title, the values changed most often are pills with a menu each; what's set less
/// often (ongoing, the ranking, the dates it was made and finished) is folded under More.
struct TaskDetailView: View {
    @Bindable var task: TaskItem
    /// Shown inside another view (the Mac's inspector) rather than as its own sheet.
    let embedded: Bool

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var newTag = ""
    @State private var newSubtask = ""
    /// The stand sheet, opened from here (a sheet of its own on top of the details).
    @State private var showsStand = false
    /// Return in the title goes on to the description (a title has no line breaks).
    @FocusState private var notesFocused: Bool
    @FocusState private var subtaskFieldFocused: Bool
    /// "Pick…" shows the day picker (it stays open while the task is planned for such a day).
    @State private var picksDay = false
    /// Counts the picks (plan, deadline, priority), for the iPhone's selection tick.
    @State private var pickTick = 0
    /// Ongoing, the ranking and the dates, folded away (open from the start for an ongoing task).
    @State private var showsMore: Bool
    /// A row the pills' "Date & Time…" or "Custom…" scroll to.
    @State private var scrollTarget: String? = nil
    /// The reminders start folded (open for the screenshot of a custom reminder, or for "More
    /// Reminders…").
    @State private var showsReminders = ProcessInfo.processInfo.arguments.contains("-TheoRemindersOpen")
    /// The accent chosen in Settings: the subtask ring takes a colour rather than the tint. The
    /// app's own defaults, also inside the tour (its practice page has a store of its own).
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    private var accent: Color { (AccentChoice(rawValue: accentRaw) ?? .standard).color }

    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var ringSize: CGFloat { 11 * textScale }
    #else
    @ScaledMetric(relativeTo: .footnote) private var ringSize: CGFloat = 12
    #endif

    init(task: TaskItem, embedded: Bool = false) {
        _task = Bindable(task)
        self.embedded = embedded
        // Nothing else is read from a task gone from the store (see `body`).
        _showsMore = State(initialValue: task.modelContext != nil && !task.isDeleted && task.isOngoing)
    }

    /// The title row's checkbox (22 pt with its 4 pt margins) and the gap after it, so the
    /// description lines up with the title.
    private static let titleInset: CGFloat = 40
    /// The deadline's switch, for the deadline pill's "Date & Time…" to scroll to.
    private static let deadlineID = "task-deadline"

    /// Subtasks in page order, with their depth below this task. An ongoing subtask's logs
    /// (older ones still sit in the block) aren't steps of their own. `groupTasks`: the lines
    /// of the task's group (see `GroupTasksReader`).
    private func subtasks(in groupTasks: [TaskItem]) -> [(task: TaskItem, depth: Int)] {
        let layout = SectionLayout(groupTasks)
        guard let index = layout.index(of: task) else { return [] }
        let end = layout.blockEnd(after: index)
        let base = layout.depths[index]
        return (index + 1..<end)
            .filter { layout.items[$0].loggedFor == nil }
            .map { (task: layout.items[$0], depth: layout.depths[$0] - base - 1) }
    }

    var body: some View {
        if task.modelContext == nil || task.isDeleted {
            // Gone from the store (deleted for good on another device, or a restored backup
            // replaced every task): nothing left to show or save, as on the watch. The Mac's
            // inspector stays; a sheet closes.
            ContentUnavailableView("Task Gone", systemImage: "questionmark.circle")
                .onAppear { if !embedded { dismiss() } }
        } else if embedded {
            form
                // Another task selected (or the column closed) with text still in a field.
                .onDisappear { commitTyped() }
                #if os(macOS)
                // Details… (⌘I): the cursor goes to the description, ready to type. A column
                // just rebuilt for the task reads the request as it appears.
                .onChange(of: app.wantsDetailsFocus, initial: true) { _, wants in
                    guard wants else { return }
                    app.wantsDetailsFocus = false
                    Task { @MainActor in notesFocused = true }
                }
                #endif
        } else {
            NavigationStack {
                form
                    // Theo's warm paper under white cards, like Plan For over the same page.
                    .theoGroupedBackground()
                    .navigationTitle("Details")
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                commitTyped()
                                task.touch()
                                app.store.save()
                                dismiss()
                            }
                            #if os(iOS)
                            // Esc on an iPad's keyboard closes the details, as Done does.
                            .keyboardShortcut(.cancelAction)
                            #endif
                        }
                    }
                    // Swiped away (or the Mac window closed) with text still in a field.
                    .onDisappear { commitTyped() }
            }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 560)
            #else
            .theoSheetDetents()
            .presentationDragIndicator(.visible)
            .theoSheetBackground()
            // On iPhone and iPad the sheet covers the page's toast, so the Undo of a change made
            // here (plan chips, check-offs) shows inside the sheet too. A modifier of its own, so
            // a toast coming and going redraws only itself, not the whole form.
            .sheetToast()
            #endif
        }
    }

    /// Every field of the task, editable in place.
    private var form: some View {
        ScrollViewReader { proxy in
            formContent
                .task {
                    // The screenshot of a custom reminder: the reminders in view.
                    guard ProcessInfo.processInfo.arguments.contains("-TheoRemindersOpen") else { return }
                    try? await Task.sleep(for: .milliseconds(600))
                    proxy.scrollTo(TaskPlanningSections.customReminderID, anchor: .center)
                }
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    Motion.animate(Motion.layout) { proxy.scrollTo(target, anchor: .center) }
                    scrollTarget = nil
                }
                // "More Reminders…" in the task's menu: the reminders unfold and come into view.
                // Read as the details appear (a sheet, a new inspector) and while they show (the
                // Mac's inspector already on the task).
                .onChange(of: app.wantsDetailsReminders, initial: true) { _, wants in
                    guard wants else { return }
                    app.wantsDetailsReminders = false
                    showsReminders = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(450))
                        scrollTarget = TaskPlanningSections.customReminderID
                    }
                }
        }
    }

    #if os(iOS)
    /// The sheet's rows on Theo's white cards (`theoRows`); in the Mac's inspector they stay as
    /// they are.
    private var rowCard: Color? { embedded ? nil : Palette.card }
    #endif

    private var formContent: some View {
        Form {
            Group {
                titleSection
                mailSection
                planSection
                proposalSection
                subtaskSection
                standSection
                // In the Mac's inspector the priority pill under the title is enough; the
                // sheets keep the full row.
                if !embedded { prioritySection }
                deadlineSection
                // Repeat & reminders, estimate and focus.
                TaskPlanningSections(task: task, embedded: embedded, showsReminders: $showsReminders)
                organizeSection
                moreSection
                deleteSection
            }
            #if os(iOS)
            .listRowBackground(rowCard)
            #endif
        }
        .formStyle(.grouped)
        // The Mac's rows follow Theo's text size (the inspector and the sheet).
        .theoBodyFont()
        .sheet(isPresented: $showsStand) {
            StandSheet(task: task)
                .theoStoredTextSize()
        }
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: pickTick)
        #endif
    }

    /// A task added from a mail opens that mail again (Gmail's message, else the webmail).
    @ViewBuilder private var mailSection: some View {
        // Stored as text in the task's extras.
        if let link = task.mailURL, let url = URL(string: String(describing: link)) {
            Section {
                Button {
                    #if os(iOS)
                    UIApplication.shared.open(url)
                    #elseif os(macOS)
                    NSWorkspace.shared.open(url)
                    #endif
                } label: {
                    Label("Open Email", systemImage: "envelope.open")
                }
                .tint(Tint.mailInk)
            }
        }
    }

    /// Where the task was left: the latest stand, and a new one (with all earlier ones) a tap away.
    @ViewBuilder private var standSection: some View {
        if showsStandSection {
            Section {
                if let latest = task.standEntries.last {
                    StandEntryView(entry: latest, prominent: true)
                }
                if !task.isDone {
                    Button {
                        showsStand = true
                    } label: {
                        Label(task.hasStand ? "New Stand, Earlier Ones…" : "Record Stand…", systemImage: "flag.checkered")
                    }
                    // The deeper amber in light mode: plain Notes Yellow on white is hard to read.
                    .tint((AccentChoice(rawValue: accentRaw) ?? .standard).ink)
                }
            } header: {
                SectionHeading("Stand", symbol: "flag.checkered", color: Tint.ongoing)
            } footer: {
                if !task.hasStand {
                    Text("Stopping before it's done? Note what you worked on and what's still open. With Power Hours done, the finished part is split off and checked off.")
                }
            }
        }
    }

    /// The Mac's inspector has Record Stand… in its row of actions (⌥⌘S), so there the section
    /// only shows once a stand is on record.
    private var showsStandSection: Bool {
        #if os(macOS)
        if embedded { return task.hasStand }
        #endif
        return !task.isDone || task.hasStand
    }

    /// The checkbox and the title, with the description lined up under the title (on iPhone;
    /// beside the task, as on the Mac, they start at the left).
    private var titleSection: some View {
        Section {
            HStack(alignment: .top, spacing: 10) {
                CheckCircle(done: task.isDone, priority: task.priority) {
                    Motion.animate(Motion.tap) { app.check(task) }
                }
                TextField("Title", text: $task.title, prompt: Text("Title"), axis: .vertical)
                    .theoFont(.title3, weight: .bold, design: .rounded)
                    .textFieldStyle(.plain)
                    .noteField()
                    #if os(macOS)
                    .modifier(ListFocusOnEscape(active: embedded))
                    #endif
                    .onChange(of: task.title) { _, title in
                        guard title.contains(where: \.isNewline) else { return }
                        task.title = title.components(separatedBy: .newlines).joined(separator: " ")
                            .trimmingCharacters(in: .whitespaces)
                        notesFocused = true
                    }
            }
            // One line until there's more to say: no empty lines held open under the title.
            TextField("Description", text: $task.notes, prompt: Text("Description"), axis: .vertical)
                .lineLimit(1...12)
                .noteField()
                .focused($notesFocused)
                #if os(macOS)
                .modifier(ListFocusOnEscape(active: embedded))
                #endif
                #if os(iOS)
                .padding(.leading, embedded ? 0 : Self.titleInset)
                #endif
            // Its IDs: the group's (SL-12) and Theo's own (T-57), selectable to copy.
            if !task.idLabels.isEmpty {
                Text(Array(NSOrderedSet(array: task.idLabels)).compactMap { $0 as? String }.joined(separator: " · "))
                    .theoFont(.caption, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    #if os(iOS)
                    .padding(.leading, embedded ? 0 : Self.titleInset)
                    #endif
                    .accessibilityLabel("ID " + task.idLabels.joined(separator: ", "))
            }
            glanceRow
        }
    }

    /// What the task's group would give it, when it already had values of its own. Purple, like
    /// the "Suggested" on its line.
    @ViewBuilder private var proposalSection: some View {
        if task.traitProposalGroupID != nil, let proposal = app.store.traitProposal(for: task) {
            Section {
                Text(proposal.traits.summary.joined(separator: " · "))
                    .theoFont(.subheadline)
                HStack(spacing: 8) {
                    Button("Apply") {
                        Motion.animate(Motion.list) { app.store.acceptProposal(task, proposal.traits) }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    Button("Keep Mine") {
                        Motion.animate(Motion.list) { app.store.dismissProposal(task) }
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.gray)
                }
            } header: {
                Label {
                    Text("\(proposal.group.displayName) suggests")
                } icon: {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(.purple)
                }
            } footer: {
                Text("This group gives its tasks these values. This task already had its own, so nothing was changed.")
            }
        }
    }

    /// When it was created, finished or first planned: smaller and quieter than the fields
    /// above, lined up with the rows' titles.
    @ViewBuilder private var recordRows: some View {
        LabeledContent {
            Text(task.createdAt.formatted(date: .abbreviated, time: .shortened))
        } label: {
            SheetRowLabel("Created")
        }
        .theoFont(.subheadline)
        .foregroundStyle(.secondary)
        if let completed = task.completedAt {
            LabeledContent {
                Text(completed.formatted(date: .abbreviated, time: .shortened))
            } label: {
                SheetRowLabel("Finished")
            }
            .theoFont(.subheadline)
            .foregroundStyle(.secondary)
        } else if task.plannedDay != nil, let since = task.plannedSince {
            // When its current run of plans began (carrying it over keeps the day).
            LabeledContent {
                Text(since.formatted(date: .abbreviated, time: .omitted))
            } label: {
                SheetRowLabel("Planned since")
            }
            .theoFont(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    private var deleteSection: some View {
        Section {
            Button(role: .destructive) {
                let target = task
                if !embedded { dismiss() }
                app.delete([target])
            } label: {
                Label("Delete Task", systemImage: "trash")
            }
        }
    }

    // MARK: - Plan

    /// Which plan chip is on.
    private enum PlanChoice {
        case off, today, tomorrow, nextWeek, other
    }

    private var todayKey: Date { Calendar.current.startOfDay(for: app.dayStart) }
    private var tomorrowKey: Date { DayBoundary.current.dayStart(byAdding: 1, to: app.dayStart) }
    private var nextWeekKey: Date { QuickDate.nextWeek.date(from: app.dayStart) }

    private var planChoice: PlanChoice {
        guard let planned = task.plannedDayLocal else { return .off }
        let calendar = Calendar.current
        if calendar.isDate(planned, inSameDayAs: todayKey) { return .today }
        if calendar.isDate(planned, inSameDayAs: tomorrowKey) { return .tomorrow }
        if calendar.isDate(planned, inSameDayAs: nextWeekKey) { return .nextWeek }
        return .other
    }

    /// The day it's on the plan for, one tap each, with the same colours as everywhere:
    /// orange Today, indigo for later days, grey Off Plan. Every change has Undo.
    private var planSection: some View {
        let choice = planChoice
        // On a Sunday next Monday is tomorrow: both chips are on then.
        let nextWeekOn = choice == .nextWeek
            || (choice == .tomorrow && Calendar.current.isDate(nextWeekKey, inSameDayAs: tomorrowKey))
        return Section {
            // The chips go on in a second line when the column is narrow, rather than being
            // cut off at its edge.
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ChipButton(title: "Today", symbol: "sun.max.fill", color: Tint.today, isOn: choice == .today) {
                    guard choice != .today else { return }
                    planChip { app.plan([task], for: app.dayStart) }
                }
                ChipButton(title: "Tomorrow", symbol: "moon.zzz.fill", color: Tint.tomorrow, isOn: choice == .tomorrow) {
                    guard choice != .tomorrow else { return }
                    planChip { app.deferToTomorrow([task]) }
                }
                ChipButton(title: QuickDate.nextWeek.title, symbol: QuickDate.nextWeek.symbol, color: Tint.planned, isOn: nextWeekOn) {
                    guard !nextWeekOn else { return }
                    planChip { app.plan([task], for: nextWeekKey) }
                }
                ChipButton(title: "Pick…", symbol: "calendar.badge.plus", color: Tint.planned, isOn: choice == .other) {
                    guard choice != .other else { return }
                    pickTick += 1
                    Motion.animate(Motion.list) { picksDay.toggle() }
                }
                ChipButton(title: "Off Plan", symbol: "calendar.badge.minus", color: Tint.offPlan, isOn: choice == .off) {
                    guard choice != .off else { return }
                    planChip { app.plan([task], for: nil) }
                }
            }
            .padding(.vertical, 2)
            if picksDay || choice == .other {
                // The next two weeks with what each holds already, then any day.
                PlanDayPicker(selected: task.plannedDayLocal) { day in
                    planChip { app.plan([task], for: day) }
                }
                .listRowInsets(EdgeInsets())
                .transition(.opacity)
                DatePicker("Plan for", selection: pickedDayBinding, in: min(task.plannedDayLocal ?? todayKey, todayKey)..., displayedComponents: [.date])
                    .transition(.opacity)
            }
        } header: {
            SectionHeading("Plan", symbol: "calendar", color: Tint.today)
        } footer: {
            if let age = planAge {
                Text(age)
            }
        }
    }

    /// A plan chip's change: the day picker folds away as the plan moves, with a tick.
    private func planChip(_ change: () -> Void) {
        pickTick += 1
        Motion.animate(Motion.list) {
            picksDay = false
            change()
        }
    }

    /// The day in the picker: the planned one, or today until a day is picked. Picking a day
    /// plans the task for it.
    private var pickedDayBinding: Binding<Date> {
        Binding(
            get: { task.plannedDayLocal ?? todayKey },
            set: { day in
                let key = Calendar.current.startOfDay(for: day)
                guard key != task.plannedDayLocal else { return }
                Motion.animate(Motion.list) { app.plan([task], for: key) }
            }
        )
    }

    /// "Planned since Mon (3 days)" once it's been on the plan for a day without being done.
    private var planAge: String? {
        guard task.plannedDay != nil, !task.isDone, let since = task.plannedSince else { return nil }
        return PlanAge.describe(since: since, today: app.dayStart)
    }

    // MARK: - Subtasks

    /// The subtasks, read from the task's own group only: the lines around it, not every
    /// task ever made, so typing in a row doesn't refetch the whole history.
    private var subtaskSection: some View {
        GroupTasksReader(groupID: task.groupID) { groupTasks in
            subtaskList(subtasks(in: groupTasks))
        }
    }

    private func subtaskList(_ items: [(task: TaskItem, depth: Int)]) -> some View {
        let done = items.filter { $0.task.isDone }.count
        return Section {
            ForEach(items, id: \.task.uuid) { item in
                SubtaskLine(task: item.task, depth: item.depth)
            }
            HStack(spacing: 10) {
                // As wide as a subtask's checkbox, so what's typed lines up with the titles.
                Image(systemName: "plus")
                    .foregroundStyle(.tint)
                    .frame(width: 28)
                TextField("Add subtask", text: $newSubtask, prompt: Text("Add subtask"))
                    .textFieldStyle(.plain)
                    .noteField()
                    .focused($subtaskFieldFocused)
                    .onSubmit(addSubtask)
                    #if os(iOS)
                    .submitLabel(.next)
                    #endif
            }
        } header: {
            subtaskHeader(done: done, total: items.count)
        }
    }

    /// "Subtasks", and once there are some, a ring and "2/5" like the line's own badge.
    private func subtaskHeader(done: Int, total: Int) -> some View {
        SectionHeading("Subtasks", symbol: "checklist", color: accent) {
            if total > 0 {
                MiniRing(fraction: Double(done) / Double(total), tint: accent, lineWidth: max(1.5, ringSize * 0.15))
                    .frame(width: ringSize, height: ringSize)
                Text("\(done)/\(total)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .rollingNumber(done * 1000 + total)
            }
        }
    }

    private func addSubtask() {
        let title = newSubtask.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            subtaskFieldFocused = false
            return
        }
        // Like the composer, minus the group: a subtask stays in its parent's group.
        let entry = QuickParser.parse(
            title,
            groups: [],
            options: [.priority, .tags, .dates, .estimate, .ongoing, .recurrence],
            now: app.dayStart
        )
        Motion.animate(Motion.list) { _ = app.store.addSubtask(entry, to: task) }
        newSubtask = ""
        subtaskFieldFocused = true
    }

    // MARK: - Priority and deadline

    private var prioritySection: some View {
        Section {
            Picker("Priority", selection: priorityBinding) {
                ForEach(Priority.allCases) { priority in
                    Text(priority == .normal ? "None" : priority.marks).tag(priority)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        } header: {
            SectionHeading("Priority", symbol: "exclamationmark.2", color: Tint.priority)
        }
    }

    /// Quick days, or a date (and a time) of its own. The calendar turns orange once the day
    /// has passed, like the line's "was due".
    private var deadlineSection: some View {
        Section {
            // Like the plan chips: a second line rather than cut off at the column's edge.
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(QuickDate.allCases) { quick in
                    let date = quick.date(from: app.dayStart)
                    ChipButton(title: quick.title, symbol: quick.symbol, color: Tint.deadline, isOn: isDue(on: date)) {
                        pickTick += 1
                        Motion.animate(Motion.list) { app.store.setDue([task], isDue(on: date) ? nil : date) }
                    }
                }
            }
            .padding(.vertical, 2)
            Toggle(isOn: hasDueBinding) {
                SheetRowLabel("Deadline", symbol: "calendar", color: isOverdue ? Tint.overdue : Tint.deadline)
            }
            .id(Self.deadlineID)
            if task.dueLocal != nil {
                DatePicker(selection: dueBinding, displayedComponents: task.dueHasTime ? [.date, .hourAndMinute] : [.date]) {
                    SheetRowLabel("Date")
                }
                Toggle(isOn: hasTimeBinding) {
                    SheetRowLabel("Time", symbol: "clock", color: Tint.deadline)
                }
            }
        } header: {
            SectionHeading("Deadline", symbol: "flag", color: isOverdue ? Tint.overdue : Tint.deadline)
        }
    }

    /// Still open, and due on a day that has passed.
    private var isOverdue: Bool {
        guard !task.isDone, let due = task.dueLocal else { return false }
        return DateText.dayDelta(due, today: app.dayStart) < 0
    }

    private func isDue(on date: Date) -> Bool {
        guard let due = task.dueLocal else { return false }
        return Calendar.current.isDate(due, inSameDayAs: date)
    }

    // MARK: - Ongoing and organize

    /// What's set less often, folded behind one row: whether the task is ongoing, its ranking
    /// (importance and its place on the matrix) and when it was made, finished or planned.
    private var moreSection: some View {
        Section {
            DisclosureGroup(isExpanded: $showsMore.animation(Motion.resolved(Motion.list))) {
                Toggle(isOn: ongoingBinding) {
                    SheetRowLabel("Ongoing", symbol: "infinity", color: Tint.ongoing)
                }
                if task.isOngoing, let last = task.lastDoneAt {
                    LabeledContent {
                        Text(last.formatted(date: .abbreviated, time: .shortened))
                    } label: {
                        SheetRowLabel("Last done")
                    }
                }
                TaskRankingRow(task: task)
                recordRows
            } label: {
                LabeledContent {
                    Text(moreSummary)
                        .lineLimit(1)
                } label: {
                    SheetRowLabel("More", symbol: "ellipsis.circle")
                }
            }
        } footer: {
            if showsMore {
                Text("Ongoing is for work that never ends, like checking the account or answering mail: checking it off logs it for the day (with its Power Hours) and the task stays. Give it a deadline and a repeat to have it come back on its own.")
            }
        }
    }

    /// What More holds, while it's folded: "Ongoing" for an ongoing task, otherwise its topics.
    private var moreSummary: String {
        task.isOngoing ? "Ongoing" : "Ongoing, Ranking, Dates"
    }

    private var organizeSection: some View {
        Section {
            Picker(selection: groupBinding) {
                Label("Quick Entry", systemImage: "tray.and.arrow.down").tag(UUID?.none)
                ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                    Label(GroupTree.path(of: item.group, in: groups), systemImage: item.group.symbol).tag(UUID?.some(item.group.uuid))
                }
            } label: {
                SheetRowLabel("Group", symbol: "folder", color: Tint.move)
            }
            tagsRow
        } header: {
            SectionHeading("Organize", symbol: "square.stack.3d.up", color: Tint.move)
        }
    }

    /// The task's tags (tap one to take it off) and a field for another, lined up with the
    /// "Tags" title.
    private var tagsRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            SheetRowLabel("Tags", symbol: "number")
            if !task.tags.isEmpty {
                Label {
                    FlowTags(tags: task.tags) { tag in removeTag(tag) }
                } icon: {
                    SheetRowIcon()
                }
                .transition(.opacity)
            }
            Label {
                TextField("Add tag", text: $newTag, prompt: Text("Add tag"))
                    .textFieldStyle(.plain)
                    .noteField()
                    .onSubmit(addTag)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
            } icon: {
                SheetRowIcon(action: "plus")
            }
        }
    }

    /// What's still typed in "Add subtask" or "Add tag" as the details close is added, not lost.
    private func commitTyped() {
        // Gone from the store (see `body`) or deleted (here, or on another device): nothing to
        // add it to; a step added now would stray into the list without its task.
        guard task.modelContext != nil, !task.isDeleted, task.deletedAt == nil else { return }
        if !newSubtask.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { addSubtask() }
        if !Tags.clean(newTag).isEmpty { addTag() }
    }

    private func addTag() {
        let tag = Tags.clean(newTag)
        guard !tag.isEmpty else { return }
        guard !task.tags.contains(tag) else {
            newTag = ""
            return
        }
        Motion.animate(Motion.tap) {
            task.tags = task.tags + [tag]
            task.touch()
        }
        newTag = ""
    }

    private func removeTag(_ tag: String) {
        Motion.animate(Motion.tap) {
            task.tags = task.tags.filter { $0 != tag }
            task.touch()
        }
    }

    // MARK: - Bindings

    private var priorityBinding: Binding<Priority> {
        Binding(
            get: { task.priority },
            set: { level in
                pickTick += 1
                Motion.animate(Motion.tap) { app.store.setPriority([task], level) }
            }
        )
    }

    private var hasDueBinding: Binding<Bool> {
        Binding(
            get: { task.dueLocal != nil },
            set: { on in
                // Like the quick buttons: off also ends a repeat (it has no day without a deadline).
                Motion.animate(Motion.list) {
                    app.store.setDue([task], on ? Calendar.current.startOfDay(for: app.dayStart) : nil)
                }
            }
        )
    }

    private var dueBinding: Binding<Date> {
        Binding(get: { task.dueLocal ?? Date() }, set: { date in
            // A day picked here is the new day a monthly repeat keeps, as with the quick buttons.
            if let old = task.dueLocal, !Calendar.current.isDate(old, inSameDayAs: date) { task.repeatAnchorDay = nil }
            task.dueDate = task.dueHasTime ? date : Calendar.current.startOfDay(for: date)
            task.touch()
        })
    }

    /// Switching the time on while the deadline still sits at midnight (already past today)
    /// picks one that can remind: the next full hour today, 9:00 on other days. Switching it
    /// off keeps the day. Saved at once, so the reminders follow.
    private var hasTimeBinding: Binding<Bool> {
        Binding(
            get: { task.dueHasTime },
            set: { on in
                guard on != task.dueHasTime else { return }
                Motion.animate(Motion.list) {
                    if on, let due = task.dueLocal {
                        let suggested = DeadlineTime.suggested(for: due, today: app.dayStart, now: Date())
                        if suggested != due { task.dueDate = suggested }
                    }
                    task.dueHasTime = on
                    task.touch()
                }
                app.store.save()
            }
        )
    }

    private var ongoingBinding: Binding<Bool> {
        Binding(
            get: { task.isOngoing },
            set: { on in
                Motion.animate(Motion.list) { app.store.setOngoing([task], on) }
            }
        )
    }

    private var groupBinding: Binding<UUID?> {
        Binding(
            get: { task.groupID },
            set: { newValue in moveToGroup(newValue) }
        )
    }

    /// Files the task (with its subtasks) under another group, or Quick Entry (nil).
    private func moveToGroup(_ groupID: UUID?) {
        guard groupID != task.groupID else { return }
        pickTick += 1
        Motion.animate(Motion.list) { app.store.move([task], toGroup: groupID) }
    }

    // MARK: - At a glance

    /// The values changed most often after planning, one tap each and all in view at the sheet's
    /// half height: the deadline, the Power Hours, the priority and the group. Each pill shows
    /// what's set and opens a menu; the sections below hold the rest.
    private var glanceRow: some View {
        // All four in view: a pill that doesn't fit goes on the next line instead of being cut
        // at the sheet's edge.
        FlowLayout(spacing: Space.s, lineSpacing: Space.s) {
            deadlineMenu
            estimateMenu
            priorityMenu
            groupMenu
        }
        .padding(.vertical, 2)
        #if os(iOS)
        .padding(.leading, embedded ? 0 : Self.titleInset)
        #endif
    }

    private var deadlineMenu: some View {
        let due = task.dueLocal
        let title = due.map { DateText.due($0, hasTime: task.dueHasTime, today: app.dayStart) } ?? "Deadline"
        return Menu {
            ForEach(QuickDate.allCases) { quick in
                let date = quick.date(from: app.dayStart)
                Button {
                    guard !isDue(on: date) else { return }
                    pickTick += 1
                    Motion.animate(Motion.list) { app.store.setDue([task], date) }
                } label: {
                    Label(quick.title, systemImage: isDue(on: date) ? "checkmark" : quick.symbol)
                }
            }
            Button {
                scrollTarget = Self.deadlineID
            } label: {
                Label("Date & Time…", systemImage: "calendar")
            }
            if due != nil {
                Divider()
                Button(role: .destructive) {
                    pickTick += 1
                    // With Undo when it ends a repeat.
                    app.removeDeadline([task])
                } label: {
                    Label("No Deadline", systemImage: "calendar.badge.minus")
                }
            }
        } label: {
            GlancePill(title: title, symbol: "calendar", color: isOverdue ? Tint.overdue : Tint.deadline, isSet: due != nil,
                       ink: isOverdue ? Tint.pillInk : Tint.deadlineInk)
        }
        .glanceMenu()
        .accessibilityLabel("Deadline")
        .accessibilityValue(due == nil ? "None" : title)
        // Voice Control: the words on the pill first ("Tomorrow"), then its name.
        .accessibilityInputLabels([Text(title), Text("Deadline")])
    }

    private var estimateMenu: some View {
        let value = task.estimate
        let witl = task.isWITL && value > 0
        let title = value > 0 ? PowerHours.format(value, witl: witl) : "No PH"
        return Menu {
            ForEach(PowerHours.presets, id: \.self) { preset in
                Button {
                    setEstimate(preset)
                } label: {
                    Label(PowerHours.format(preset), systemImage: preset == value ? "checkmark" : "timer")
                }
            }
            Button {
                scrollTarget = TaskPlanningSections.customEstimateID
            } label: {
                Label("Custom…", systemImage: "slider.horizontal.3")
            }
            if value > 0 {
                Divider()
                Button(role: .destructive) {
                    setEstimate(0)
                } label: {
                    Label("No Estimate", systemImage: "xmark.circle")
                }
            }
        } label: {
            GlancePill(title: title, symbol: witl ? "graduationcap.fill" : "timer",
                       color: witl ? Tint.witl : Tint.powerHours, isSet: value > 0,
                       ink: witl ? Tint.witlInk : Tint.ongoingInk)
        }
        .glanceMenu()
        .accessibilityLabel("Estimate in Power Hours")
        .accessibilityValue(value > 0 ? PowerHours.spoken(title) : "None")
        .accessibilityInputLabels([Text("Power Hours"), Text("Estimate")])
    }

    private func setEstimate(_ value: Double) {
        guard value != task.estimate else { return }
        pickTick += 1
        Motion.animate(Motion.tap) { app.store.setEstimate([task], value) }
    }

    private var priorityMenu: some View {
        let level = task.priority
        let title = level == .normal ? "Priority" : level.marks + " " + level.title
        return Menu {
            ForEach(Priority.allCases) { option in
                Button {
                    guard option != task.priority else { return }
                    pickTick += 1
                    Motion.animate(Motion.tap) { app.store.setPriority([task], option) }
                } label: {
                    Label(option.title, systemImage: option == level ? "checkmark" : option.symbol)
                }
            }
        } label: {
            // Once set, the marks say it, in the level's own colour as on its line and the
            // Priority page; the symbol and purple ("priority" in general) only while nothing is.
            GlancePill(title: title, symbol: level == .normal ? "exclamationmark" : nil,
                       color: level == .normal ? Tint.priority : level.color, isSet: level != .normal,
                       ink: level == .normal ? nil : level.ink)
        }
        .glanceMenu()
        .accessibilityLabel("Priority")
        .accessibilityValue(level.title)
        .accessibilityInputLabels([Text(level == .normal ? "Priority" : level.title), Text("Priority")])
    }

    private var groupMenu: some View {
        let currentID = task.groupID
        let current = groups.first { $0.uuid == currentID }
        let title = current?.displayName ?? "Quick Entry"
        return Menu {
            Button {
                moveToGroup(nil)
            } label: {
                Label("Quick Entry", systemImage: currentID == nil ? "checkmark" : "tray.and.arrow.down")
            }
            ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                Button {
                    moveToGroup(item.group.uuid)
                } label: {
                    Label(GroupTree.path(of: item.group, in: groups),
                          systemImage: item.group.uuid == currentID ? "checkmark" : item.group.symbol)
                }
            }
        } label: {
            // The group's own colour on its symbol and wash, its name in the text colour (as on a
            // task's line: yellow or mint words are too pale to read); Quick Entry stays grey.
            GlancePill(title: title, symbol: current?.symbol ?? "tray.and.arrow.down",
                       color: current?.color.color ?? Tint.move, isSet: current != nil,
                       ink: Color.primary)
        }
        .glanceMenu()
        .accessibilityLabel("Group")
        .accessibilityValue(title)
        .accessibilityInputLabels([Text(title), Text("Group")])
    }
}

/// One of the details' pills: a value in its colour on a soft capsule of the same colour (grey
/// and quiet while nothing is set), with the small chevron of a menu.
private struct GlancePill: View {
    let title: String
    let symbol: String?
    let color: Color
    let isSet: Bool
    /// The title's colour once set, when `color` is too pale for words: most of them (a passed
    /// deadline's orange, the Power Hours' teal, priority's levels, a group's name).
    var ink: Color? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
                    .foregroundStyle(color)
            }
            Text(title)
                .lineLimit(1)
                .foregroundStyle(isSet ? AnyShapeStyle(ink ?? color) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                .contentTransition(.numericText())
            Image(systemName: "chevron.down")
                .imageScale(.small)
                .foregroundStyle(.tertiary)
        }
        .theoFont(.subheadline, weight: .semibold)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background {
            Capsule(style: .continuous)
                .fill(isSet ? AnyShapeStyle(color.opacity(0.14)) : AnyShapeStyle(Color.secondary.opacity(0.09)))
        }
        .contentShape(Capsule())
        .animation(Motion.resolved(Motion.tap), value: title)
    }
}

private extension View {
    /// A pill that opens its menu on a tap, without the menu's own arrow or the row turning
    /// into one big button.
    func glanceMenu() -> some View {
        menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
    }
}

/// The live tasks of one group, or of Quick Entry, for the details' subtask list: fetched for
/// that group alone instead of every task ever made, so typing in a row (with the Mac's details
/// column beside it) doesn't refetch and filter the whole history. When the task moves to
/// another group, the details pass the new id and the query follows it.
private struct GroupTasksReader<Content: View>: View {
    private let groupID: UUID?
    private let content: ([TaskItem]) -> Content
    @Query private var tasks: [TaskItem]
    /// Quick Entry also holds the lines a deleted group left behind (as `TaskStore.sectionTasks`).
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt != nil })
    private var goneGroups: [TaskGroup]

    init(groupID: UUID?, @ViewBuilder content: @escaping ([TaskItem]) -> Content) {
        self.groupID = groupID
        self.content = content
        if let groupID {
            _tasks = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group?.uuid == groupID },
                           sort: \TaskItem.sortOrder)
        } else {
            _tasks = Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group == nil },
                           sort: \TaskItem.sortOrder)
        }
    }

    var body: some View {
        content(sectionTasks)
    }

    private var sectionTasks: [TaskItem] {
        guard groupID == nil else { return tasks }
        let leftBehind = goneGroups.flatMap { ($0.tasks ?? []).filter { $0.deletedAt == nil } }
        guard !leftBehind.isEmpty else { return tasks }
        // In stored order, as the page lists them: the blocks (a task and its subtasks) depend on it.
        return (tasks + leftBehind).sorted { $0.sortOrder < $1.sortOrder }
    }
}

/// One subtask inside the details sheet: check it off or rename it in place.
struct SubtaskLine: View {
    @Bindable var task: TaskItem
    let depth: Int

    @Environment(AppModel.self) private var app
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 10) {
            CheckCircle(done: task.isDone, priority: task.priority, size: 20) {
                Motion.animate(Motion.tap) { app.check(task) }
            }
            TextField("Subtask", text: $task.title, prompt: Text("Subtask"), axis: .vertical)
                .textFieldStyle(.plain)
                .noteField()
                .strikethrough(task.isDone, color: .secondary)
                .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
                .animation(Motion.resolved(Motion.tap), value: task.isDone)
                .focused($editing)
                .onChange(of: task.title) { _, title in
                    // Return ends the line instead of breaking it.
                    if title.contains(where: \.isNewline) {
                        task.title = title.components(separatedBy: .newlines).joined(separator: " ")
                            .trimmingCharacters(in: .whitespaces)
                        editing = false
                    }
                    task.touch()
                }
        }
        .padding(.leading, CGFloat(depth) * 22)
        // Its own details (deadline, plan, description …), and Delete without a swipe on the Mac.
        .contextMenu {
            Button {
                app.showDetails(task)
            } label: {
                Label("Details…", systemImage: "info.circle")
            }
            Button(role: .destructive) {
                Motion.animate(Motion.list) { app.delete([task]) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions {
            Button(role: .destructive) {
                Motion.animate(Motion.list) { app.delete([task]) }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }
}

/// The task's tags as chips in their colours; tapping one takes it off.
struct FlowTags: View {
    let tags: [String]
    let onRemove: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tags, id: \.self) { tag in
                    RemovableTagChip(tag: tag) { onRemove(tag) }
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }
}

/// One of the task's tags, in its colour, with the × that takes it off. Under the Mac's pointer
/// its fill deepens a little.
private struct RemovableTagChip: View {
    let tag: String
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        let color = TheoColor.forTag(tag).color
        Button(action: onRemove) {
            HStack(spacing: 4) {
                Text("#" + tag)
                Image(systemName: "xmark.circle.fill")
                    .imageScale(.small)
                    .opacity(hovering ? 0.9 : 0.6)
            }
            .theoFont(.subheadline, weight: .medium)
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(color.opacity(hovering ? 0.2 : 0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(Motion.hover, value: hovering)
        .help("Remove #" + tag)
        .accessibilityHint("Removes the tag")
    }
}

/// The symbol at the start of a row in the details and the sheets. It sits in a column of its
/// own, so the titles beside it line up, in the colour of what it means (`Tint`); neutral rows
/// keep it grey. Without a symbol the column stays empty, for a row that belongs to the one
/// above. A symbol that changes morphs into the new one.
struct SheetRowIcon: View {
    private let symbol: String?
    private let style: AnyShapeStyle

    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var width: CGFloat { 21 * textScale }
    #else
    @ScaledMetric(relativeTo: .body) private var width: CGFloat = 28
    #endif

    /// An empty column.
    init() {
        symbol = nil
        style = AnyShapeStyle(HierarchicalShapeStyle.secondary)
    }

    /// `color`: what the row means (`Tint`); nil keeps a neutral row grey.
    init(_ symbol: String, color: Color? = nil) {
        self.symbol = symbol
        style = color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(HierarchicalShapeStyle.secondary)
    }

    /// In the accent, like the title beside it: a row that does something (add, start).
    init(action symbol: String) {
        self.symbol = symbol
        style = AnyShapeStyle(TintShapeStyle.tint)
    }

    var body: some View {
        Image(systemName: symbol ?? "circle")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(style)
            .contentTransition(.symbolEffect(.replace))
            .opacity(symbol == nil ? 0 : 1)
            .frame(width: width)
            .accessibilityHidden(true)
    }
}

/// A row's title after its `SheetRowIcon`.
struct SheetRowLabel: View {
    private let title: String
    private let icon: SheetRowIcon

    /// No symbol of its own: the title still lines up with the others.
    init(_ title: String) {
        self.title = title
        icon = SheetRowIcon()
    }

    /// `color`: what the row means (`Tint`); nil keeps a neutral row grey.
    init(_ title: String, symbol: String, color: Color? = nil) {
        self.title = title
        icon = SheetRowIcon(symbol, color: color)
    }

    /// A row that does something: the symbol in the accent, like the title.
    init(_ title: String, action symbol: String) {
        self.title = title
        icon = SheetRowIcon(action: symbol)
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            icon
        }
    }
}

extension View {
    /// A Mac grouped form puts a text field's title in front of it and its text at the
    /// trailing edge, like a setting ("Title … Finish Q4 roadmap draft"). The task's own
    /// lines read as notes instead: text from the leading edge, the placeholder saying what
    /// goes there.
    @ViewBuilder
    func noteField() -> some View {
        #if os(macOS)
        labelsHidden()
            .multilineTextAlignment(.leading)
        #else
        self
        #endif
    }
}

#if os(macOS)
/// Esc in the title or description of the Mac's details column hands the keyboard back to the
/// list beside it (`AppModel.wantsListFocus`), as Esc in a line does, so ↑ ↓, Space and Return
/// work at once. In a sheet (`active` false) Esc is left alone.
private struct ListFocusOnEscape: ViewModifier {
    let active: Bool
    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .onKeyPress(.escape) {
                guard active else { return .ignored }
                app.wantsListFocus = true
                return .handled
            }
            // The field's editor can take Esc as "cancel" before the key press sees it.
            .onExitCommand(perform: active ? { app.wantsListFocus = true } : nil)
    }
}
#endif
