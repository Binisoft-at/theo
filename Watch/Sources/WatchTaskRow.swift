import SwiftUI
import SwiftData
import WatchKit
import TheoCore

/// One task. Tap checks it off: the circle fills with a small bounce, then the line sinks away
/// after a short beat, like Notes. Swipe right for Done / Today or Tomorrow, swipe left for
/// Focus / Details / Delete. Today's first open step also answers Double Tap (`isUpNext`). A
/// check-off or a delete can be taken back for a few seconds (`WatchUndoRow`).
struct WatchTaskRow: View {
    let task: TaskItem
    var depth: Int = 0
    var showGroup: Bool = false
    /// Today's first open step (`DoubleTapTarget`): a Double Tap (finger and thumb, twice)
    /// checks it off.
    var isUpNext = false
    /// On a page that is itself one day's plan (Tomorrow), the planned day would only repeat it.
    var hidesPlannedDay = false
    /// Day sections (Upcoming): the heading names the day, so the line shows only a due time.
    var hidesDueDay = false

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context
    /// Ticked while a tap's short beat runs, before the task is really done.
    @State private var checkedPreview = false
    /// Bumped by every check-off (tap or swipe) for the haptic.
    @State private var checkCount = 0
    /// The check circle grows with the watch's text size, so it stays easy to hit.
    @ScaledMetric(relativeTo: .body) private var circle: CGFloat = 22

    private var store: TaskStore { TaskStore(context: context) }
    private var displayDone: Bool { task.isDone || checkedPreview }

    var body: some View {
        Button(action: tapCheck) {
            HStack(alignment: .top, spacing: 10) {
                // A subtask's circle is a little smaller, centred in the same column.
                WatchCheckCircle(done: displayDone, priority: task.priority, diameter: depth > 0 ? circle * 0.82 : circle)
                    .frame(width: circle, height: circle)
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                        .lineLimit(3)
                        .accessibilityLabel(spokenTitle)
                    WatchTaskMeta(task: task, today: model.dayStart, showGroup: showGroup, hidesPlannedDay: hidesPlannedDay,
                                  hidesDueDay: hidesDueDay)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(min(depth, 3)) * 12)
            .padding(.vertical, 2)
        }
        // One Double Tap per screen: on Today it's the first open step (the system highlights it).
        .handGestureShortcut(.primaryAction, isEnabled: isUpNext && !task.isDone)
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if task.isDone {
                Button {
                    Motion.animate { store.setDone([task], false) }
                } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward")
                }
                .tint(.gray)
            } else {
                Button {
                    // No preview tick here: the row may stay (an ongoing task, a group page),
                    // and a stuck tick would hide that the task is open. The haptic plays
                    // straight away: the row leaves before a view could play it.
                    WKInterfaceDevice.current().play(.success)
                    let record = Motion.animate { store.checkOff(task) }
                    model.noteChecked(record)
                } label: {
                    Label("Done", systemImage: "checkmark")
                }
                .tint(Tint.done)
                // A click straight away, as on a carry-over row: the line may leave the page
                // (with Undo at the top for a few seconds).
                if task.isPlanned(for: model.dayStart) {
                    Button {
                        WKInterfaceDevice.current().play(.click)
                        let record = Motion.animate { store.planRecording([task], for: DayBoundary.current.dayStart(byAdding: 1, to: model.dayStart)) }
                        model.notePlanned(record)
                    } label: {
                        Label("Tomorrow", systemImage: "moon.zzz.fill")
                    }
                    .tint(Tint.tomorrow)
                } else {
                    Button {
                        WKInterfaceDevice.current().play(.click)
                        let record = Motion.animate { store.planRecording([task], for: model.dayStart) }
                        model.notePlanned(record)
                    } label: {
                        Label("Today", systemImage: "sun.max.fill")
                    }
                    .tint(Tint.today)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            // The focus timer on this task, without going through the details (one already
            // running for it just opens).
            if !task.isDone {
                Button {
                    if model.focus?.taskID != task.uuid { model.startFocus(on: task) }
                    model.show(.focus)
                } label: {
                    Label("Focus", systemImage: "scope")
                }
                .tint(Tint.powerHours)
            }
            Button {
                model.show(.task(task))
            } label: {
                Label("Details", systemImage: "ellipsis")
            }
            .tint(.gray)
            // With subtasks the details page deletes it (it asks first and offers Undo). On its
            // own it goes at once, with Undo at the top of the page for a few seconds.
            Button(role: .destructive) {
                if store.layout(for: task.groupID).block(of: task).count > 1 {
                    model.show(.task(task))
                } else {
                    let gone = Motion.animate { store.delete([task]) }
                    model.noteDeleted(gone)
                    WKInterfaceDevice.current().play(.click)
                }
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .sensoryFeedback(.success, trigger: checkCount)
        .onChange(of: task.isDone) {
            checkedPreview = false
        }
        .accessibilityValue(task.isDone ? Text("Done") : Text("Open"))
        // Said without the gesture, as on the iPhone.
        .accessibilityHint(task.isDone ? Text("Marks it as not done") : Text("Marks it as done"))
    }

    /// What VoiceOver calls the line: its title, its priority (the marks, which VoiceOver
    /// skips) and whether it's a subtask.
    private var spokenTitle: String {
        let title = task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
        var spoken: String = (task.priority == .normal || displayDone) ? title : title + ", " + task.priority.title.lowercased() + " priority"
        if depth > 0 { spoken += ", subtask" }
        return spoken
    }

    private var titleText: Text {
        let title = task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
        let text: Text
        if task.priority != .normal, !displayDone {
            let marks: Text = Text(task.priority.marks).fontWeight(.heavy).foregroundStyle(task.priority.color)
            text = Text("\(marks) \(title)")
        } else {
            text = Text(title)
        }
        return text
            .strikethrough(displayDone)
            .foregroundStyle(displayDone ? Color.secondary : Color.primary)
    }

    private func tapCheck() {
        if task.isDone {
            Motion.animate { store.setDone([task], false) }
            return
        }
        guard !checkedPreview else { return }
        checkCount += 1
        // Saved with the time of the tap, also when Theo leaves the screen within the beat
        // (`WatchModel.commitPendingChecks` saves it then).
        model.beginPendingCheck(task, at: Date())
        // The circle fills and the title greys out at once; the line leaves a beat later.
        Motion.animate(Motion.tap) { checkedPreview = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            // Meanwhile it may have been saved as Theo left the screen, ticked off another way,
            // deleted, or synced away.
            guard let tappedAt = model.endPendingCheck(task), task.modelContext != nil, task.deletedAt == nil, !task.isDone else {
                checkedPreview = false
                return
            }
            let record = Motion.animate { store.checkOff(task, at: tappedAt) }
            checkedPreview = false
            model.noteChecked(record)
        }
    }
}

/// The round check, drawn like the iPhone's: a ring in the priority's colour (grey without one)
/// that fills with the accent and a white check once the task is done. The fill springs in with a small
/// bounce, and goes back quietly when the task is reopened.
struct WatchCheckCircle: View {
    let done: Bool
    let priority: Priority
    var diameter: CGFloat = 22

    /// Goes up each time the circle gets checked, for the burst of sparks.
    @State private var bursts = 0

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(priority == .normal ? Color.secondary : priority.color, lineWidth: 2)
                .opacity(done ? 0 : 1)
            Circle()
                .fill(.tint)
                .scaleEffect(done ? 1 : 0.4)
                .opacity(done ? 1 : 0)
            Image(systemName: "checkmark")
                .font(.system(size: diameter * 0.5, weight: .bold))
                .foregroundStyle(.white)
                .scaleEffect(done ? 1 : 0.4)
                .opacity(done ? 1 : 0)
        }
        .frame(width: diameter, height: diameter)
        .overlay { CompletionBurst(trigger: bursts) }
        .animation(Motion.resolved(done ? Motion.celebrate : Motion.tap), value: done)
        .onChange(of: done) { old, new in
            if new && !old { bursts += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// Deadline, a later plan day, "logged today" for an ongoing task, group and tags in one small
/// grey line. Colour only where it means something: the deadline (orange today or once it has
/// passed, blue later), a later plan day (indigo), a logged ongoing task (green) and the group's
/// icon.
struct WatchTaskMeta: View {
    let task: TaskItem
    let today: Date
    var showGroup: Bool = false
    /// Left open on an earlier day's plan: which day ("↪ Yesterday"), in Today's orange.
    var showsLeftOver: Bool = false
    /// On the task's own screen: the whole line, wrapped, instead of what fits on one line.
    var wraps: Bool = false
    /// On a page that is itself one day's plan (Tomorrow), the planned day would only repeat it.
    var hidesPlannedDay = false
    /// Day sections (Upcoming): the heading names the day of a deadline in the coming week, so
    /// only its time shows (nothing without one).
    var hidesDueDay = false

    var body: some View {
        // VoiceOver reads the line in words (`spoken`), not the names of its symbols. Whenever
        // the line shows, `spoken` has its parts (the same conditions).
        if wraps {
            if let full = line(group: true, tags: true) {
                styled(full)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(spoken))
            }
        } else if let full = line(group: true, tags: true) {
            // A part that doesn't fit is left out whole (tags first, then the group) instead of
            // ending the line in "Ho…" or "#…".
            ViewThatFits(in: .horizontal) {
                styled(full).lineLimit(1)
                if let noTags = line(group: true, tags: false) { styled(noTags).lineLimit(1) }
                if let bare = line(group: false, tags: false) { styled(bare).lineLimit(1) }
                styled(full).lineLimit(1)
            }
            .accessibilityLabel(Text(spoken))
        }
    }

    /// The whole line in words, in the order it shows its parts, as on the iPhone ("Due
    /// tomorrow, Planned for Fri, 8 Jan, In Work"): symbols inside a text read as their names
    /// ("Calendar, Tomorrow"), and a deadline would sound like a plan day.
    private var spoken: String {
        var parts: [String] = []
        if showsLeftOver, task.isLeftOver(before: today), let planned = task.plannedDay {
            parts.append("Left open on " + DateText.shortDay(planned))
        }
        if let due = task.dueLocal {
            let delta = DateText.dayDelta(due, today: today)
            if hidesDueDay && !task.isDone && (0...6).contains(delta) {
                if task.dueHasTime {
                    parts.append("Due at " + due.formatted(date: .omitted, time: .shortened))
                }
            } else if !task.isDone && delta < 0 {
                parts.append("Was due " + DateText.dueInline(due, hasTime: false, today: today))
            } else {
                parts.append("Due " + DateText.due(due, hasTime: task.dueHasTime, today: today))
            }
        }
        if !hidesPlannedDay, !task.isDone, let planned = task.plannedDay, planned > today {
            parts.append("Planned for " + DateText.shortDay(planned))
        }
        if task.isOngoing, let logged = task.lastDoneAt, logged >= today, logged < DayBoundary.current.end(ofDayStarting: today) {
            parts.append("Logged today")
        }
        if showGroup, let group = task.group, group.deletedAt == nil {
            parts.append("In " + group.displayName)
        }
        if !task.tags.isEmpty {
            parts.append("Tagged " + task.tags.joined(separator: ", "))
        }
        return parts.joined(separator: ", ")
    }

    private func styled(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(.secondary)
    }

    private func line(group showsGroup: Bool, tags showsTags: Bool) -> Text? {
        var parts: [Text] = []
        if showsLeftOver, task.isLeftOver(before: today), let planned = task.plannedDay {
            let day = DateText.due(planned, hasTime: false, today: today)
            parts.append(Text("\(Image(systemName: "arrow.uturn.forward")) \(day)").foregroundStyle(Tint.today))
        }
        if let due = task.dueLocal {
            let delta = DateText.dayDelta(due, today: today)
            if hidesDueDay && !task.isDone && (0...6).contains(delta) {
                if task.dueHasTime {
                    let time = due.formatted(date: .omitted, time: .shortened)
                    parts.append(Text("\(Image(systemName: "clock")) \(time)").foregroundStyle(delta == 0 ? Tint.today : Tint.deadline))
                }
            } else {
                parts.append(dueText(due))
            }
        }
        if !hidesPlannedDay, !task.isDone, let planned = task.plannedDay, planned > today {
            parts.append(Text("\(Image(systemName: "calendar.badge.checkmark")) \(DateText.shortDay(planned))").foregroundStyle(Tint.planned))
        }
        // An ongoing task stays open when it's checked off; this confirms it was logged.
        if task.isOngoing, let logged = task.lastDoneAt, logged >= today, logged < DayBoundary.current.end(ofDayStarting: today) {
            parts.append(Text("\(Image(systemName: "checkmark")) logged today").foregroundStyle(Tint.done))
        }
        if showGroup, showsGroup, let group = task.group, group.deletedAt == nil {
            // The group's colour goes on its icon; the name stays grey like the rest of the line.
            let icon: Text = Text(Image(systemName: group.symbol)).foregroundStyle(group.color.color)
            parts.append(Text("\(icon) \(group.displayName)"))
        }
        if showsTags, !task.tags.isEmpty {
            parts.append(Text(task.tags.map { "#" + $0 }.joined(separator: " ")))
        }
        guard var result = parts.first else { return nil }
        for part in parts.dropFirst() {
            result = Text("\(result)  \(part)")
        }
        return result
    }

    /// Calm even when it has passed (orange, as on iPhone): it's ranked at the top anyway.
    private func dueText(_ due: Date) -> Text {
        let delta = DateText.dayDelta(due, today: today)
        let color: Color
        if task.isDone {
            color = .secondary
        } else if delta < 0 {
            color = Tint.overdue
        } else if delta == 0 {
            color = Tint.today
        } else {
            color = Tint.deadline
        }
        let label = DateText.due(due, hasTime: task.dueHasTime, today: today)
        return Text("\(Image(systemName: "calendar")) \(label)").foregroundStyle(color)
    }
}

/// Adding a task on the watch, from the + button and from Siri: understands the same shortcuts
/// as the iPhone entry bar ("tomorrow 5pm", "morgen 9 Uhr", "!!", "#tag", "@group"), read on
/// the logical day.
@MainActor
enum WatchCapture {
    /// Adds the task `text` describes and says what was understood ("Work · due Fri · on
    /// today"); nil when there's nothing to add. `plansFor`: on Today and Tomorrow, the day new
    /// tasks are planned for (unless they're due on a later day, as on iPhone, Mac and with Siri).
    static func add(_ text: String, groupID: UUID?, plansFor: Date?, context: ModelContext) -> (task: TaskItem, details: String)? {
        let store = TaskStore(context: context)
        let today = DayBoundary.current.start(of: Date())
        let entry = QuickParser.parse(text, groups: groupRefs(store), now: today)
        guard !entry.title.isEmpty else { return nil }
        let placement = NewTaskPlacement(rawValue: UserDefaults.standard.string(forKey: Prefs.newTaskPlacement) ?? "") ?? .bottom
        let task: TaskItem = Motion.animate { () -> TaskItem in
            let task = store.addTask(entry, defaultGroupID: groupID, placement: placement)
            // "plan Monday" in the words put it on Monday's plan already.
            // On Tomorrow's +, a task due before tomorrow isn't planned after its own deadline.
            let dueBeforePlan = task.dueLocal.map { DateText.dayDelta($0, today: plansFor ?? today) < 0 } ?? false
            if let plansFor, entry.plannedDay == nil, CaptureSummary.plansToday(due: task.dueLocal, today: plansFor),
               DateText.dayDelta(plansFor, today: today) == 0 || !dueBeforePlan {
                store.plan([task], for: plansFor)
            }
            return task
        }
        let group = task.group.flatMap { $0.deletedAt == nil ? $0 : nil }
        var summary = CaptureSummary.describe(
            groupName: group?.displayName ?? String(localized: "Quick Entry"),
            due: task.dueLocal, dueHasTime: task.dueHasTime, today: today, priority: task.priority,
            estimate: task.estimate, defaultEstimate: store.traits(of: group).estimate ?? PowerHours.defaultForNewTasks,
            recurrence: task.recurrence, ongoing: task.isOngoing, plannedDay: task.plannedDayLocal)
        // Only today's plan: one for another day (Tomorrow's +) already says "planned tomorrow".
        if let plansFor, task.isPlanned(for: plansFor), DateText.dayDelta(plansFor, today: today) == 0 {
            summary += " · on today"
        }
        return (task, summary)
    }

    /// Adds the subtask `text` describes as the last one under `parent` (in its group, on its
    /// plan day, as on iPhone); nil when there's nothing to add.
    @discardableResult
    static func addSubtask(_ text: String, to parent: TaskItem, context: ModelContext) -> TaskItem? {
        let store = TaskStore(context: context)
        let entry = QuickParser.parse(text, groups: groupRefs(store), now: DayBoundary.current.start(of: Date()))
        guard !entry.title.isEmpty else { return nil }
        return Motion.animate { store.addSubtask(entry, to: parent) }
    }

    /// The groups "@Work" can name, in page order (each subgroup after its parent, equal places
    /// by ID), as on iPhone, so "@Admin" picks the same group of two that match equally well on
    /// every device.
    private static func groupRefs(_ store: TaskStore) -> [QuickParser.GroupRef] {
        GroupTree.ordered(store.liveGroups()).map { item in
            QuickParser.GroupRef(id: item.group.uuid, name: item.group.displayName, parentID: item.group.parentUUID)
        }
    }
}

/// Undo for what was just done with a tap or a swipe, as the page's first row for a few
/// seconds: a task deleted ("Deleted · Undo"), checked off ("Done · Undo", "Logged · Undo",
/// "Done with 2 subtasks · Undo") or moved to another day ("Planned for tomorrow · Undo"; pages
/// that keep those tasks in view leave these two out with `showsChecked`). One tap takes it back.
struct WatchUndoRow: View {
    /// Also offers to take back a check-off or a move to another day (not on a group page,
    /// where the task stays and a tap on it takes it back).
    var showsChecked = true

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context

    var body: some View {
        let deleted = model.undoableDeleted
        if let first = deleted.first {
            row(deleted.count > 1 ? "Deleted with \(Counted.text(deleted.count - 1, "subtask")) · Undo" : "Deleted · Undo", title: first) {
                TaskStore(context: context).restore(deleted)
                model.lastDeleted = []
            }
            .accessibilityLabel(Text("Undo: bring back \(Self.title(of: first))"))
        } else if showsChecked, let checked = model.undoableChecked {
            row(LocalizedStringKey(UndoText.checkedOff(openSteps: checked.openSteps, ongoing: checked.ongoing)), title: checked.task) {
                TaskStore(context: context).undo(checked)
                model.lastChecked = nil
            }
            .accessibilityLabel(checked.ongoing ? Text("Undo: take back the log of \(Self.title(of: checked.task))")
                                : Text("Undo: mark \(Self.title(of: checked.task)) as not done"))
        } else if showsChecked, let planned = model.undoablePlanned, let first = planned.tasks.first {
            let delta = planned.day.map { DateText.dayDelta($0, today: model.dayStart) }
            row(LocalizedStringKey(UndoText.planned(count: planned.tasks.count, dayDelta: delta)), title: first) {
                TaskStore(context: context).undo(planned)
                model.lastPlanned = nil
            }
            .accessibilityLabel(Text("Undo: move \(Self.title(of: first)) back"))
        }
    }

    private static func title(of task: TaskItem) -> String {
        task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle
    }

    private func row(_ heading: LocalizedStringKey, title task: TaskItem, undo: @escaping () -> Void) -> some View {
        Button {
            Motion.animate { undo() }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    Text(heading)
                    Text(Self.title(of: task))
                        .font(.footnote)
                        .lineLimit(1)
                }
            } icon: {
                Image(systemName: "arrow.uturn.backward")
            }
            .foregroundStyle(.secondary)
        }
        .transition(.opacity)
    }
}

/// The + in the top corner of Today, Tomorrow and a group page: dictate, scribble or type a
/// task. What was understood shows as the page's first row for a few seconds (`WatchAddedRow`).
struct WatchAddButton: View {
    let groupID: UUID?
    /// On Today and Tomorrow, new tasks are planned for that day.
    var plansFor: Date?

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context

    var body: some View {
        TextFieldLink(prompt: Text("New task")) {
            // The toolbar fills this button with the tint, like Lists; keep the glyph readable on it.
            Image(systemName: "plus")
                .fontWeight(.semibold)
                .foregroundStyle(.black)
        } onSubmit: { text in
            add(text)
        }
        .accessibilityLabel("Add Task")
    }

    private func add(_ text: String) {
        guard let added = WatchCapture.add(text, groupID: groupID, plansFor: plansFor, context: context) else { return }
        WKInterfaceDevice.current().play(.success)
        Motion.animate { model.noteAdded(added.task, summary: "Added: " + added.details) }
    }
}

/// The task just added: what was understood, with Off Plan (when it went on a plan) and Undo.
/// Leaves by itself after a few seconds.
struct WatchAddedRow: View {
    let task: TaskItem

    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.lastAddedText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            // Each its own button (in a list row, plain buttons would all fire on one tap).
            HStack {
                if task.plannedDay != nil {
                    Button("Off Plan") {
                        Motion.animate {
                            TaskStore(context: context).plan([task], for: nil)
                            model.lastAdded = nil
                        }
                    }
                    .buttonStyle(.bordered)
                }
                Button("Undo", role: .destructive) {
                    Motion.animate {
                        TaskStore(context: context).purge([task])
                        model.lastAdded = nil
                    }
                }
                .buttonStyle(.bordered)
            }
            .font(.footnote)
        }
        .transition(.opacity)
    }
}
