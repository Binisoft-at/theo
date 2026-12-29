#if os(macOS)
import SwiftUI
import SwiftData
import AppKit
import Combine
import TheoCore

/// One line in the menu bar list: a task with its depth and the row style Today would use.
private struct MenuBarLine: Identifiable {
    let task: TaskItem
    let depth: Int
    let style: RowStyle

    var id: String { task.rowID }
}

/// A top-level task with the subtasks shown under it.
private struct MenuBarBlock: Identifiable {
    var lines: [MenuBarLine]

    var id: String { lines.first?.id ?? "" }
    var isDone: Bool { lines.first?.task.isDone ?? false }
}

/// Menu bar extra: capture a task from anywhere and tick off today's top items, in the same
/// order as Today.
struct MenuBarView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false }, sort: \TaskItem.sortOrder)
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var text = ""
    @FocusState private var focused: Bool
    /// Ticked off here while the panel is open: they stay, struck through, so a slip can be
    /// taken back with a second click. For an ongoing task it's the logged copy.
    @State private var ticked: [TaskItem] = []
    /// "Added to Work · due Friday", shown under the field for a moment (toasts only appear in
    /// the main window).
    @State private var confirmation: String?
    @State private var confirmationID = UUID()
    /// The line ↓ ↑ picked while the field is empty: Return ticks it off, ⇧Return shows it in
    /// Theo. The panel then works without the mouse.
    @State private var highlightID: String?
    @AppStorage(Prefs.buddyPresence) private var presenceRaw = BuddyPresence.standard.rawValue

    /// Top-level tasks listed before "+N more".
    private static let shownBlocks = 10

    var body: some View {
        // `!isDone` too: the query can lag a moment behind a tick, and a line must not show twice.
        // During a system Focus, only the groups it shows (as on Today).
        let today = openTasks.activeOnly(groups).focusFiltered(groups, ids: app.focusFilterShown)
            .filter { !$0.isDone && PageBuilder.isOnToday($0, dayStart: app.dayStart) }
        let tickedHere = ticked.filter { $0.modelContext != nil && !$0.isDeleted && $0.deletedAt == nil && $0.isDone }
        // Each group's whole list (open and finished), as the summary counts it: the rows then
        // leave out a task's own Power Hours where the header's "PH left" does.
        let nesting = PageBuilder.sections(containing: today + tickedHere)
        let all = blocks(today + tickedHere, nesting: nesting)
        let openBlocks = all.filter { !$0.isDone }
        // The lines ↓ ↑ walk through, in the order shown: the open ones listed before "+N more".
        let keyLines: [String] = openBlocks.prefix(Self.shownBlocks).flatMap { block in
            block.lines.filter { !$0.task.isDone }.map(\.id)
        }
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(DateText.pageTitle(app.dayStart))
                    .theoFont(.headline)
                // The numbers roll as tasks are ticked off here.
                summary(today, nesting: nesting)
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .rollingNumber(today.count)
            }

            if let session = app.focus {
                MenuBarFocusLine(session: session)
                    .transition(.opacity)
            }

            field(lines: keyLines)

            if all.isEmpty {
                emptyToday
            } else {
                list(open: openBlocks, done: all.filter(\.isDone))
            }

            Divider()
            HStack {
                Button("Open Theo") {
                    MainWindow.reopen()
                }
                Spacer()
                // A test note with a picture of the window that was in front.
                Button {
                    TestNotesWindow.addNote()
                } label: {
                    Label("Test Note", systemImage: "text.bubble")
                }
                .foregroundStyle(.secondary)
                .help("Add Test Note (⇧⌘K)")
                // The menu bar style, the Quick Add key and Open at Login are set there.
                Button("Settings…") {
                    // Theo to the front first: from the menu bar, Settings would otherwise open
                    // behind the app in front.
                    NSApp.activate()
                    openSettings()
                }
                .foregroundStyle(.secondary)
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .theoFont(.subheadline)
        }
        // The field and the lines without a font of their own follow Theo's text size too.
        .theoFont(.body)
        .padding(16)
        .frame(width: 340)
        .onAppear {
            // Theo may have slept overnight with its window closed.
            app.refreshDay()
            ticked = []
            confirmation = nil
            highlightID = nil
            focused = true
        }
        // Typing goes back to adding: Return adds what's typed, not the line picked.
        .onChange(of: text) { _, typed in
            if !typed.isEmpty { highlightID = nil }
        }
        .onDisappear {
            // Ticked lines stay struck through only until the panel closes.
            ticked = []
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            // The panel closes when it stops being the key window, and this view may stay alive
            // in between, so this clears them too (and the line picked with the arrow keys, so
            // Return in the empty field never ticks off one chosen last time).
            ticked = []
            highlightID = nil
        }
    }

    /// The capture field, with what the last add did underneath. `lines`: the open lines ↓ ↑
    /// walk through while it's empty.
    private func field(lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(.tint)
                    // Each task added gets a small bounce, like the bar at the bottom of the window.
                    .symbolEffect(.bounce, value: confirmationID)
                TextField("Quick entry — e.g. “Call Ana tomorrow 5pm !!”", text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    // With nothing typed, ↓ ↑ pick one of today's lines, Return ticks it off and
                    // ⇧Return shows it in Theo (plain Return: the Task menu has ⌘Return).
                    .onKeyPress(.downArrow) { step(by: 1, through: lines) }
                    .onKeyPress(.upArrow) { step(by: -1, through: lines) }
                    .onKeyPress(.return, phases: .down) { press in returnPressed(press, lines: lines) }
                    .onSubmit(add)
            }
            .padding(12)
            .glassEffect(.regular, in: .capsule)
            if let confirmation {
                // What was understood slides out from under the field.
                Label {
                    Text(confirmation)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Tint.done)
                }
                .theoFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 12)
                .transition(.asymmetric(insertion: .push(from: .top), removal: .opacity))
            }
        }
    }

    /// The first open blocks, "+N more", then what was ticked off here.
    private func list(open: [MenuBarBlock], done: [MenuBarBlock]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                // A task and its subtasks sit closer together than one task to the next.
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(open.prefix(Self.shownBlocks)) { block in
                        blockView(block)
                    }
                    if open.count > Self.shownBlocks {
                        Button {
                            // The day listed here, not a day the window was stepped to.
                            app.refreshDay()
                            app.stepToday(by: 0)
                            MainWindow.reopen()
                            app.go(.today)
                        } label: {
                            // Lined up with the titles (the lines' hover inset, the circle, the gap).
                            Text("+\(open.count - Self.shownBlocks) more · Open Theo")
                                .theoFont(.caption, weight: .medium)
                                .foregroundStyle(.tint)
                                .padding(.leading, 38)
                                .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                    if !done.isEmpty {
                        Divider()
                            .padding(.vertical, 4)
                            .padding(.horizontal, 6)
                        ForEach(done) { block in
                            blockView(block)
                        }
                    }
                }
            }
            // The lines' hover fill reaches a little past the column the header and field stand in.
            .padding(.horizontal, -6)
            .frame(maxHeight: 360)
            // The line picked with ↓ ↑ comes into sight.
            .onChange(of: highlightID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    /// Nothing on today's page: Theo, calm (Today's sun when he's hidden), and a quiet line.
    /// He looks happy only where a day's plan got done.
    private var emptyToday: some View {
        VStack(spacing: 6) {
            if (BuddyPresence(rawValue: presenceRaw) ?? .standard).showsFigure {
                TheoBuddy(mood: .neutral, detail: .avatar)
                    .frame(width: 28, height: 28)
            } else {
                Image(systemName: "sun.max.fill")
                    .theoFont(.title2)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Tint.today)
            }
            Text("Nothing open today")
                .theoFont(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Rows

    /// Today's tasks the way Today ranks them, cut into top-level blocks. `nesting`: each of
    /// their groups' whole list (`PageBuilder.sections(containing:)`), which says who is whose
    /// parent.
    private func blocks(_ tasks: [TaskItem], nesting: [UUID?: [TaskItem]]) -> [MenuBarBlock] {
        var options = PageBuilder.Options()
        options.rankDay = app.dayStart
        options.collapsedTasks = app.collapsedTaskIDs
        // Nest by the real parents, so a subtask planned without its parent stands on its own.
        // From the whole lists the summary reads anyway (no extra fetch on each redraw), so a
        // task whose steps with Power Hours are all finished leaves its own out, as Today does.
        options.fullSections = nesting
        var result: [MenuBarBlock] = []
        for row in PageBuilder.rankedRows(tasks, options: options) {
            guard case .task(let task, let depth, let style) = row else { continue }
            let line = MenuBarLine(task: task, depth: depth, style: style)
            if depth == 0 || result.isEmpty {
                result.append(MenuBarBlock(lines: [line]))
            } else {
                result[result.count - 1].lines.append(line)
            }
        }
        return result
    }

    private func blockView(_ block: MenuBarBlock) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(block.lines) { line in
                lineView(line)
                    .modifier(MenuLineHover(isHighlighted: highlightID == line.id))
                    .id(line.id)
            }
        }
    }

    private func lineView(_ line: MenuBarLine) -> some View {
        let task = line.task
        return HStack(alignment: .top, spacing: 8) {
            CheckCircle(done: task.isDone, priority: task.priority, size: line.depth > 0 ? 14 : 16) {
                tick(task)
            }
            VStack(alignment: .leading, spacing: 2) {
                Button {
                    show(task)
                } label: {
                    // The marks and the title in one font, so a subtask's marks are its size.
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        if task.priority != .normal {
                            Text(task.priority.marks)
                                .fontWeight(.heavy)
                                .foregroundStyle(task.isDone ? Color.secondary : task.priority.color)
                                .accessibilityLabel(task.priority.title + " priority")
                        }
                        Text(task.trimmedTitle.isEmpty ? "New Task" : task.trimmedTitle)
                            .strikethrough(task.isDone, color: .secondary)
                            .foregroundStyle(task.isDone ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                            .lineLimit(2)
                    }
                    .theoFont(line.depth > 0 ? .callout : .body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show in Theo")
                if let metaLine = meta(line) {
                    metaLine
                        .theoFont(.caption)
                        .lineLimit(1)
                }
            }
        }
        // Subtasks step in under their parent.
        .padding(.leading, CGFloat(line.depth) * 14)
    }

    /// Deadline (orange when it's today or has passed: calm, it's at the top anyway), Power
    /// Hours, ∞ and the group with its icon in the group's colour.
    private func meta(_ line: MenuBarLine) -> Text? {
        let task = line.task
        let today = app.dayStart
        var parts: [Text] = []
        if let due = task.dueLocal {
            let delta = DateText.dayDelta(due, today: today)
            let color: Color = task.isDone ? .secondary : (delta < 0 ? Tint.overdue : (delta == 0 ? Tint.today : .secondary))
            let label = DateText.due(due, hasTime: task.dueHasTime, today: today)
            parts.append(Text("\(Image(systemName: "calendar")) \(label)").foregroundStyle(color))
        }
        if task.isOngoing && !task.isDone {
            parts.append(Text("\(Image(systemName: "infinity"))").foregroundStyle(Tint.ongoing))
        }
        if !task.isDone {
            // Its own number while a subtask has Power Hours doesn't count, as in the totals.
            let hours = PowerHours.lineHours(blockOpen: line.style.blockEstimate, ownSetAside: line.style.ownEstimateSetAside, own: task.estimate)
            if hours > 0 {
                // A parent shows the total still open in it, like Today: "Σ 1,5 PH".
                let amount = (line.style.blockEstimate > 0 ? "Σ " : "") + PowerHours.format(hours)
                parts.append(Text("\(Image(systemName: "timer")) \(amount)").foregroundStyle(Color.secondary)
                    .accessibilityLabel(Text(PowerHours.spoken(amount))))
            }
        }
        if line.style.subtasksFolded {
            parts.append(Text("\(Image(systemName: "chevron.right")) \(line.style.subtaskCount) folded").foregroundStyle(Color.secondary))
        }
        if line.depth == 0, let group = task.group, group.deletedAt == nil {
            let icon = Text(Image(systemName: group.symbol)).foregroundStyle(group.color.color)
            parts.append(Text("\(icon) \(group.displayName)").foregroundStyle(Color.secondary))
        }
        guard var result = parts.first else { return nil }
        for part in parts.dropFirst() {
            result = Text("\(result)  \(part)")
        }
        return result
    }

    /// "7 open · 3,5 PH left · 1 overdue".
    private func summary(_ today: [TaskItem], nesting: [UUID?: [TaskItem]]) -> Text {
        var line = Text("\(today.count) open")
        let hours = PageBuilder.estimateTotals(today, fullSections: nesting).open
        if hours > 0 {
            let left: String = PowerHours.number(hours) + " PH left"
            line = Text("\(line) · \(Text(left).accessibilityLabel(Text(PowerHours.spoken(left))))")
        }
        let overdue = today.filter { task in
            task.dueLocal.map { DateText.dayDelta($0, today: app.dayStart) < 0 } ?? false
        }.count
        if overdue > 0 {
            let late = Text("\(overdue) overdue").foregroundStyle(Tint.overdue)
            line = Text("\(line) · \(late)")
        }
        return line
    }

    // MARK: - Actions

    /// The circle: ticks a task off (it stays here, struck through), or takes a tick back.
    private func tick(_ task: TaskItem) {
        if task.isDone {
            // Reopens it; for an ongoing task's logged copy, the log goes away again.
            Motion.animate(Motion.list) {
                app.toggle(task)
                ticked.removeAll { $0 === task }
            }
            return
        }
        Motion.animate(Motion.list) { app.toggle(task) }
        if task.isDone {
            ticked.append(task)
        } else if task.isOngoing, let log = latestLog(of: task) {
            // Ongoing tasks stay open; what got ticked is the copy logged for today.
            ticked.append(log)
        }
    }

    /// The task's newest finished copy (only its own copies are read, not the whole history).
    private func latestLog(of task: TaskItem) -> TaskItem? {
        app.store.logs(of: task.uuid)
            .max { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
    }

    /// ↓ (+1) or ↑ (-1) with the field empty: the next or previous of today's open lines. ↑ from
    /// the first one leaves the lines (the field alone again).
    private func step(by delta: Int, through lines: [String]) -> KeyPress.Result {
        guard text.isEmpty, !lines.isEmpty else { return .ignored }
        guard let current = highlightID, let index = lines.firstIndex(of: current) else {
            highlightID = delta > 0 ? lines.first : lines.last
            return .handled
        }
        let next = index + delta
        highlightID = next < 0 ? nil : lines[min(next, lines.count - 1)]
        return .handled
    }

    /// Return on the line picked with ↓ ↑: ticks it off (the pick moves on to the next open
    /// line), or with ⇧ shows it in Theo. Without a pick, or with text typed, Return adds.
    private func returnPressed(_ press: KeyPress, lines: [String]) -> KeyPress.Result {
        guard text.isEmpty, let id = highlightID,
              let task = openTasks.first(where: { $0.rowID == id }) else { return .ignored }
        if press.modifiers.contains(.shift) {
            show(task)
            return .handled
        }
        let index = lines.firstIndex(of: id)
        tick(task)
        // An ongoing task stays open (a logged copy was ticked), and so does the pick.
        if task.isDone, let index {
            let rest = lines.filter { $0 != id }
            highlightID = rest.isEmpty ? nil : rest[min(index, rest.count - 1)]
        }
        return .handled
    }

    /// A click on a title: Theo comes forward with the task selected and its details open.
    private func show(_ task: TaskItem) {
        // Theo may have slept overnight: reveal picks Today or the group page by the current day.
        app.refreshDay()
        let wasVisible = MainWindow.isVisible
        MainWindow.reopen()
        if wasVisible {
            app.reveal(task)
        } else {
            let model = app
            Task { @MainActor in
                // A reopened window builds its pages first; the page change must reach them.
                var waited = 0
                while !MainWindow.isVisible && waited < 30 {
                    try? await Task.sleep(for: .milliseconds(100))
                    waited += 1
                }
                try? await Task.sleep(for: .milliseconds(150))
                model.reveal(task)
            }
        }
    }

    private func add() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        app.refreshDay()
        let refs = groups.map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
        let entry = QuickParser.parse(raw, groups: refs, now: app.dayStart)
        guard !entry.title.isEmpty else { return }
        let placement = NewTaskPlacement(rawValue: UserDefaults.standard.string(forKey: Prefs.newTaskPlacement) ?? "") ?? .bottom
        // During a system Focus that shows only some groups, new lines go to its first group (as
        // on Today and Plan): Quick Entry's would leave the panel at once. "@Group" in the words
        // still wins.
        let focusHome: UUID? = FocusFilterState.shown(app.focusFilterShown, in: groups) == nil
            ? nil
            : FocusFilterState.chosenGroups(app.focusFilterIDs, in: groups.activeOnly).first?.uuid
        let task = Motion.animate(Motion.list) { app.store.addTask(entry, defaultGroupID: focusHome, placement: placement) }
        // A global capture field: on today's plan unless the deadline is on a later day (read
        // from the task, so a repeat's first date counts).
        let planned = entry.plannedDay == nil && (task.dueLocal.map { DateText.dayDelta($0, today: app.dayStart) <= 0 } ?? true)
        if planned { app.store.plan([task], for: app.dayStart) }
        text = ""
        confirm(task, planned: planned)
    }

    /// "Added to Work · due Friday · !!" (what was understood, read back from the task, as the
    /// composer says it) plus "· on today" when it went on today's plan, for three seconds.
    private func confirm(_ task: TaskItem, planned: Bool) {
        let group = task.group.flatMap { $0.deletedAt == nil ? $0 : nil }
        let understood = CaptureSummary.describe(
            groupName: group?.displayName ?? "Quick Entry",
            due: task.dueLocal,
            dueHasTime: task.dueHasTime,
            today: app.dayStart,
            priority: task.priority,
            estimate: task.estimate,
            defaultEstimate: app.store.traits(of: group).estimate ?? PowerHours.defaultForNewTasks,
            recurrence: task.recurrence,
            ongoing: task.isOngoing,
            witl: task.isWITL,
            plannedDay: task.plannedDayLocal
        )
        let message = "Added to " + understood + (planned ? " · on today" : "")
        let id = UUID()
        confirmationID = id
        Motion.animate(Motion.layout) { confirmation = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard confirmationID == id else { return }
            Motion.animate(Motion.layout) { confirmation = nil }
        }
    }
}

/// The running focus timer: focus or break, the time left rolling down, and what it's booked on.
/// A click on it opens the timer in Theo's window; the buttons on its right pause or resume it,
/// stop it, and end a break early, right here.
private struct MenuBarFocusLine: View {
    let session: FocusSession
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    var body: some View {
        let isRest = session.phase == .rest
        HStack(spacing: 2) {
            // Siblings, not one big button: a button inside another's label never gets the click.
            Button {
                MainWindow.reopen()
                app.showFocus = true
            } label: {
                // Still while paused: the time left doesn't change then.
                TimelineView(.periodic(from: .now, by: session.isPaused ? 3600 : 1)) { context in
                    summary(remaining: session.remaining(at: context.date))
                }
            }
            .buttonStyle(.plain)
            .help("Open the focus timer")
            if isRest {
                MenuBarFocusControl(title: "Skip Break", symbol: "forward.end.fill") {
                    app.skipBreak()
                }
                .transition(.opacity)
            }
            MenuBarFocusControl(title: session.isPaused ? "Resume" : "Pause",
                                symbol: session.isPaused ? "play.fill" : "pause.fill") {
                if session.isPaused {
                    app.resumeFocus()
                } else {
                    app.pauseFocus()
                }
            }
            MenuBarFocusControl(title: "Stop Focus", symbol: "stop.fill") {
                app.stopFocus()
            }
        }
        .theoFont(.subheadline)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.tint)
                .opacity(0.12)
        }
        // Green during a break, else the accent picked in Settings (named here: no tint at all
        // could fall back to the app's built-in yellow).
        .tint(isRest ? Color.green : (AccentChoice(rawValue: accentRaw) ?? .standard).color)
        .animation(Motion.resolved(Motion.tap), value: isRest)
    }

    private func summary(remaining: TimeInterval) -> some View {
        let isRest = session.phase == .rest
        let phase: String = session.isPaused ? "Paused" : (isRest ? "Break" : "Focus")
        let booked: String = session.taskID == nil ? "No task chosen" : session.title
        return HStack(spacing: 8) {
            Image(systemName: isRest ? "cup.and.saucer.fill" : "scope")
                .foregroundStyle(.tint)
                .frame(width: 18)
            Text(phase)
                .fontWeight(.semibold)
            Text(FocusView.clockText(remaining))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
            Text(booked)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .animation(Motion.resolved(Motion.tap), value: Int(remaining.rounded(.up)))
    }
}

/// A small round button on the focus line: the symbol in grey, darker under the pointer with a
/// soft circle behind it, its name as a tooltip.
private struct MenuBarFocusControl: View {
    let title: String
    let symbol: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isHovered ? Color.primary : Color.secondary)
                .frame(width: 26, height: 26)
                .background {
                    Circle()
                        .fill(Color.primary.opacity(isHovered ? 0.1 : 0))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .onHover { inside in
            Motion.animate(Motion.hover) { isHovered = inside }
        }
    }
}

/// A soft fill under a line while the pointer is over it (or it's picked with ↓ ↑), the way a
/// menu marks the item it's on, so the line reads as something to click.
private struct MenuLineHover: ViewModifier {
    /// Picked with the arrow keys.
    var isHighlighted = false
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.secondary.opacity(isHovered || isHighlighted ? 0.12 : 0))
            }
            .onHover { inside in
                Motion.animate(Motion.hover) { isHovered = inside }
            }
    }
}
#endif
