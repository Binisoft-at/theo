import SwiftUI
import SwiftData
import WatchKit
import TheoCore

/// Everything you'd want to change from the wrist: done and Today or Tomorrow in the bottom bar
/// (always in reach; Double Tap checks it off), its subtasks (add one, check one off), a focus
/// timer, the title (to fix what dictation got wrong), the plan day, Power Hours, priority,
/// position, deadline, group, delete.
struct WatchTaskDetailView: View {
    let task: TaskItem

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    /// Bumped when the task is checked off here, for the haptic.
    @State private var doneCount = 0
    /// Bumped by every plan or deadline pick, for the haptic.
    @State private var pickCount = 0
    /// On screen: checking it off here goes back to the list a moment later, not after the
    /// page has already been left.
    @State private var isShown = false
    /// Asks first when the task has subtasks (they go with it).
    @State private var confirmsDelete = false
    /// Just deleted (with its subtasks): the page offers Undo instead of closing.
    @State private var deleted: [TaskItem] = []
    /// How many subtasks the confirmation names (counted when Delete is tapped, not on every
    /// redraw: it reads the whole group).
    @State private var pendingSubtasks = 0

    private var store: TaskStore { TaskStore(context: context) }
    private var isPlannedToday: Bool { task.isPlanned(for: model.dayStart) }
    private var tomorrow: Date { DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart) }
    /// The focus timer runs for this task.
    private var isFocusing: Bool { model.focus?.taskID == task.uuid }

    var body: some View {
        if task.modelContext == nil || task.isDeleted {
            // Gone from the store (a restored backup replaced every task): back to the list.
            ContentUnavailableView("Task gone", systemImage: "questionmark.circle")
                .onAppear { dismiss() }
        } else if deleted.isEmpty {
            details
        } else {
            deletedNote
        }
    }

    private var subtaskCount: Int { max(0, store.layout(for: task.groupID).block(of: task).count - 1) }

    /// After Delete: what went, with Undo (it's in Recently Deleted on iPhone and Mac anyway).
    private var deletedNote: some View {
        List {
            Section {
                Label {
                    Text(deleted.count > 1 ? "Deleted with \(Counted.text(deleted.count - 1, "subtask"))" : "Deleted")
                } icon: {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                Button {
                    Motion.animate { store.restore(deleted) }
                    deleted = []
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                Button("Done") { dismiss() }
            }
        }
        .navigationTitle("Task")
    }

    private func deleteNow() {
        deleted = store.delete([task])
    }

    private var details: some View {
        List {
            Section {
                header
                    .listRowBackground(Color.clear)
            }

            WatchSubtaskList(task: task)

            if !task.isDone {
                Section {
                    // A focus timer for this task; its time is booked on the task. Already
                    // running for it: back to the timer, without starting over.
                    Button {
                        if !isFocusing { model.startFocus(on: task) }
                        model.show(.focus)
                    } label: {
                        Label {
                            Text(isFocusing ? "Focus Timer" : "Focus")
                        } icon: {
                            Image(systemName: "scope")
                                .foregroundStyle(Tint.powerHours)
                        }
                    }
                    Button {
                        Motion.animate { store.moveToEdge(task, top: true) }
                    } label: {
                        Label("Move to Top", systemImage: "arrow.up.to.line")
                    }
                    // The title as it is, to fix a word dictation got wrong (dictate, scribble
                    // or type).
                    TextField("Title", text: editableTitle)
                }

                Section("Plan") {
                    ForEach([QuickDate.today, .tomorrow, .nextWeek]) { quick in
                        planButton(quick)
                    }
                    if task.plannedDay != nil {
                        Button {
                            pickCount += 1
                            Motion.animate(Motion.tap) { store.plan([task], for: nil) }
                        } label: {
                            Label {
                                Text("Off Plan")
                            } icon: {
                                Image(systemName: "calendar.badge.minus")
                                    .foregroundStyle(Tint.offPlan)
                            }
                        }
                    }
                }
            }

            Section("Power Hours") {
                Picker("Estimate", selection: estimate) {
                    ForEach(estimateChoices, id: \.self) { value in
                        let figure: String = value > 0 ? PowerHours.format(value, witl: task.isWITL) : String(localized: "None")
                        Text(figure)
                            .accessibilityLabel(PowerHours.spoken(figure))
                            .tag(value)
                    }
                }
            }

            Section("Priority") {
                Picker("Priority", selection: priority) {
                    ForEach(Priority.allCases.reversed()) { level in
                        Label {
                            Text(level.title)
                        } icon: {
                            Image(systemName: level.symbol)
                                .foregroundStyle(level.color)
                        }
                        .tag(level)
                    }
                }
            }

            Section("Deadline") {
                ForEach([QuickDate.today, .tomorrow, .nextWeek]) { quick in
                    deadlineButton(quick)
                }
                if task.dueLocal != nil {
                    Button {
                        pickCount += 1
                        Motion.animate(Motion.tap) { store.setDue([task], nil) }
                    } label: {
                        Label("No Deadline", systemImage: "xmark.circle")
                    }
                }
            }

            Section("Group") {
                Picker("Group", selection: groupID) {
                    Label {
                        Text("Quick Entry")
                    } icon: {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .foregroundStyle(.secondary)
                    }
                    .tag(UUID?.none)
                    // Page order, a subgroup with its path ("Work › Clients"), so two subgroups
                    // of the same name can be told apart (as on iPhone).
                    ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                        Label {
                            Text(GroupTree.path(of: item.group, in: groups))
                        } icon: {
                            Image(systemName: item.group.symbol)
                                .foregroundStyle(item.group.color.color)
                        }
                        .tag(Optional(item.group.uuid))
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    let count = subtaskCount
                    if count > 0 {
                        pendingSubtasks = count
                        confirmsDelete = true
                    } else {
                        deleteNow()
                    }
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .confirmationDialog("Delete it with its \(Counted.text(pendingSubtasks, "subtask"))?", isPresented: $confirmsDelete) {
                    Button("Delete All", role: .destructive) { deleteNow() }
                }
            }
        }
        .navigationTitle("Task")
        .toolbar {
            // The two things done most from the wrist, always in reach without scrolling.
            ToolbarItemGroup(placement: .bottomBar) {
                doneButton
                Spacer()
                if !task.isDone {
                    planToggle
                }
            }
        }
        .sensoryFeedback(.success, trigger: doneCount)
        .sensoryFeedback(.selection, trigger: pickCount)
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
        // Handoff: the iPhone offers this task in its App Switcher, and opens its details.
        .modifier(WatchTaskHandoff(taskID: task.uuid,
                                   title: task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle))
    }

    /// The title with its priority marks (struck through once done), the notes, then the
    /// details line.
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            titleText
            if !task.notes.isEmpty {
                Text(task.notes)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            WatchTaskMeta(task: task, today: model.dayStart, showGroup: true, wraps: true)
        }
    }

    private var titleText: Text {
        let title = task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
        let text: Text
        if task.priority != .normal, !task.isDone {
            let marks: Text = Text(task.priority.marks).fontWeight(.heavy).foregroundStyle(task.priority.color)
            text = Text("\(marks) \(title)")
        } else {
            text = Text(title)
        }
        return text
            .font(.headline)
            .strikethrough(task.isDone)
            .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
    }

    /// Checks it off (a success tap on the wrist) or brings it back; Double Tap does the same.
    /// Checked off, the page goes back to the list a moment later, where Today offers Undo.
    /// The bar fills the button with its tint; the glyph stays dark on the green.
    private var doneButton: some View {
        Button {
            toggleDone()
        } label: {
            Image(systemName: task.isDone ? "arrow.uturn.backward" : "checkmark")
                .fontWeight(.semibold)
                .foregroundStyle(task.isDone ? Color.white : Color.black)
                .contentTransition(.symbolEffect(.replace))
        }
        .tint(task.isDone ? Color.gray : Tint.done)
        .handGestureShortcut(.primaryAction)
        .accessibilityLabel(task.isDone ? Text("Mark as Not Done") : Text("Mark as Done"))
    }

    private func toggleDone() {
        let finishing = !task.isDone
        guard finishing else {
            Motion.animate { store.setDone([task], false) }
            return
        }
        doneCount += 1
        let record = Motion.animate { store.checkOff(task) }
        model.noteChecked(record)
        // An ongoing task logs a finished copy and stays open: then the page stays too.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard isShown, task.modelContext != nil, task.isDone else { return }
            dismiss()
        }
    }

    /// Today's sun (orange) or Tomorrow's moon (indigo); the symbol morphs as it changes.
    private var planToggle: some View {
        Button {
            pickCount += 1
            Motion.animate(Motion.tap) {
                store.plan([task], for: isPlannedToday ? tomorrow : model.dayStart)
            }
        } label: {
            Image(systemName: isPlannedToday ? "moon.zzz.fill" : "sun.max.fill")
                .fontWeight(.semibold)
                // Dark on the orange, light on the indigo.
                .foregroundStyle(isPlannedToday ? Color.white : Color.black)
                .contentTransition(.symbolEffect(.replace))
        }
        .tint(isPlannedToday ? Tint.tomorrow : Tint.today)
        .accessibilityLabel(isPlannedToday ? Text("Plan for Tomorrow") : Text("Plan for Today"))
    }

    /// One plan day (today, tomorrow, next Monday); the one it's planned for gets a check.
    private func planButton(_ quick: QuickDate) -> some View {
        let date = quick.date(from: model.dayStart)
        return Button {
            pickCount += 1
            Motion.animate(Motion.tap) { store.plan([task], for: date) }
        } label: {
            HStack {
                Label {
                    Text(quick.title)
                } icon: {
                    Image(systemName: planSymbol(quick))
                        .foregroundStyle(quick == .today ? Tint.today : Tint.planned)
                }
                Spacer()
                if isPlanned(on: date) {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    /// The plan's own symbols, as on the swipe actions: Today's sun, Tomorrow's moon.
    private func planSymbol(_ quick: QuickDate) -> String {
        switch quick {
        case .today: return "sun.max.fill"
        case .tomorrow: return "moon.zzz.fill"
        default: return "calendar.badge.clock"
        }
    }

    /// One quick deadline, its symbol in the deadline blue; the chosen one gets a check.
    private func deadlineButton(_ quick: QuickDate) -> some View {
        let date = quick.date(from: model.dayStart)
        return Button {
            pickCount += 1
            Motion.animate(Motion.tap) { store.setDue([task], date) }
        } label: {
            HStack {
                Label {
                    Text(quick.title)
                } icon: {
                    Image(systemName: quick.symbol)
                        .foregroundStyle(Tint.deadline)
                }
                Spacer()
                if isDue(on: date) {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
    }

    /// The quick picks, and the task's own estimate when it isn't one of them.
    private var estimateChoices: [Double] {
        let current = task.estimate
        if PowerHours.presets.contains(where: { abs($0 - current) < 0.0001 }) { return PowerHours.presets }
        return (PowerHours.presets + [current]).sorted()
    }

    private var estimate: Binding<Double> {
        Binding(get: {
            let current = task.estimate
            return PowerHours.presets.first { abs($0 - current) < 0.0001 } ?? current
        }, set: { value in
            store.setEstimate([task], value)
        })
    }

    private var priority: Binding<Priority> {
        Binding(get: { task.priority }, set: { store.setPriority([task], $0) })
    }

    /// The title, saved as soon as the input is done; an empty one keeps what was there.
    private var editableTitle: Binding<String> {
        Binding(get: { task.title }, set: { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed != task.title else { return }
            task.title = trimmed
            task.touch()
            store.save()
            model.renameFocus(taskID: task.uuid, to: trimmed)
            pickCount += 1
        })
    }

    private var groupID: Binding<UUID?> {
        Binding(get: { task.groupID }, set: { store.move([task], toGroup: $0) })
    }

    private func isPlanned(on date: Date) -> Bool {
        guard let planned = task.plannedDayLocal else { return false }
        return Calendar.current.isDate(planned, inSameDayAs: date)
    }

    private func isDue(on date: Date) -> Bool {
        guard let due = task.dueLocal else { return false }
        return Calendar.current.isDate(due, inSameDayAs: date)
    }
}

/// A task's subtasks in its details: the open ones and those finished today (a tap takes one
/// back), nested as on the group's page, each a task row (tap checks it off, swipe for more).
/// While the task is open, Add Subtask follows (dictate, scribble or type; "!!", "#tag" and a
/// deadline work as for any new task). Its own query of the group, so a subtask added or checked
/// off here shows at once: open tasks and those finished in the last two weeks, as on the
/// group's page (the nesting needs no older history, and a group's whole past would be read
/// again on every check-off).
private struct WatchSubtaskList: View {
    let task: TaskItem

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context
    @Query private var tasks: [TaskItem]
    /// Quick Entry also holds the lines a deleted group left behind (as `TaskStore.sectionTasks`).
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt != nil })
    private var goneGroups: [TaskGroup]
    /// The start of the two weeks the list reaches back.
    private let since: Date

    init(task: TaskItem) {
        self.task = task
        let since = DayBoundary.current.dayStart(byAdding: -14, to: DayBoundary.current.start(of: Date()))
        let past = Date.distantPast
        self.since = since
        // A task whose group was deleted counts as Quick Entry's (`groupID` is nil).
        if let groupID = task.groupID {
            _tasks = Query(filter: #Predicate<TaskItem> { item in
                item.deletedAt == nil && item.group?.uuid == groupID
                    && (item.isDone == false || (item.completedAt ?? past) >= since)
            }, sort: \TaskItem.sortOrder)
        } else {
            _tasks = Query(filter: #Predicate<TaskItem> { item in
                item.deletedAt == nil && item.group == nil
                    && (item.isDone == false || (item.completedAt ?? past) >= since)
            }, sort: \TaskItem.sortOrder)
        }
    }

    var body: some View {
        // The group's stored order and nesting, as `TaskStore.layout(for:)` has it.
        let layout = SectionLayout(sectionTasks)
        let base = layout.depth(of: task)
        // Open, or finished today (an ongoing task's logged copies stay out, as on iPhone).
        let lines = layout.block(of: task).dropFirst().filter { line in
            line.loggedFor == nil && (!line.isDone || (line.completedAt ?? .distantPast) >= model.dayStart)
        }
        // A subtask deleted with a swipe here: back with one tap for a few seconds (a check-off
        // stays in the list, struck through, and a tap takes it back).
        if !model.undoableDeleted.isEmpty {
            Section {
                WatchUndoRow(showsChecked: false)
            }
        }
        if lines.isEmpty {
            if !task.isDone {
                Section {
                    addLink
                }
            }
        } else {
            Section {
                ForEach(lines, id: \.uuid) { line in
                    WatchTaskRow(task: line, depth: max(0, layout.depth(of: line) - base - 1))
                }
                if !task.isDone {
                    addLink
                }
            } header: {
                // Centred, between the bottom bar's Done and Tomorrow buttons, which covered
                // it in the left corner.
                Text("Subtasks")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    private var sectionTasks: [TaskItem] {
        guard task.groupID == nil else { return tasks }
        let leftBehind = goneGroups.flatMap { group in
            (group.tasks ?? []).filter { line in
                line.deletedAt == nil && (!line.isDone || (line.completedAt ?? .distantPast) >= since)
            }
        }
        return tasks + leftBehind
    }

    private var addLink: some View {
        TextFieldLink(prompt: Text("New subtask")) {
            Label("Add Subtask", systemImage: "text.badge.plus")
        } onSubmit: { text in
            // A success tap, as for a task added with +.
            if WatchCapture.addSubtask(text, to: task, context: context) != nil {
                WKInterfaceDevice.current().play(.success)
            }
        }
    }
}

/// Handoff from the wrist to the iPhone (same Apple Account, Handoff on in the iPhone's
/// settings): while a task's details are open on the watch, the iPhone offers Theo in its App
/// Switcher, and Theo opens there with that task's details (`HandoffActivities`, through
/// `AppModel.openLink`). The activity is the iPhone app's own task type (`TheoActivityPrefix` in
/// the watch's Info.plist names the iPhone app, whose bundle ID differs from the watch's).
private struct WatchTaskHandoff: ViewModifier {
    /// The key the iPhone reads the task from, as in App/Sources/Application/Handoff.swift.
    private static let taskKey = "task"

    let taskID: UUID
    let title: String

    func body(content: Content) -> some View {
        // Plain values only: the closure runs often, and never holds on to the task itself.
        let id = taskID.uuidString
        let name = title
        let key = Self.taskKey
        return content.userActivity(AppIdentifiers.taskActivity) { activity in
            activity.title = name
            activity.userInfo = [key: id]
            activity.requiredUserInfoKeys = [key]
            activity.isEligibleForHandoff = true
        }
    }
}
