import SwiftUI
import TheoCore

/// One task line. Shows plain text until tapped, then turns into an inline editor
/// (Return creates the next line, just like a checklist in Notes).
struct TaskRowView: View {
    let task: TaskItem
    let depth: Int
    let style: RowStyle
    let today: Date
    let isEditing: Bool
    var focus: FocusState<String?>.Binding
    var onToggle: () -> Void
    var onBeginEdit: () -> Void
    /// Called with the text that followed a line break (empty string = plain Return).
    var onSplit: ([String]) -> Void
    var onInfo: () -> Void
    /// Tab / Shift-Tab on a hardware keyboard.
    var onIndent: (Int) -> Void = { _ in }
    /// ⌫ in an empty line: the line goes and editing moves to the one above (as in Notes).
    var onDeleteEmpty: () -> Void = {}
    /// ↑ / ↓ while typing: on to the line above or below.
    var onMoveFocus: (Int) -> Void = { _ in }
    /// Folds or unfolds this line's subtasks.
    var onToggleSubtasks: () -> Void = {}
    /// Move Up / Move Down as the line's actions for VoiceOver, Switch Control and Voice
    /// Control (nil: the line can't be moved here).
    var onMove: ((TaskStore.Direction) -> Void)? = nil
    /// Text pasted into this line while it was empty, as the line splits it (its title, then the
    /// lines after the break): true when it was what ⌘X cut on the Mac and those lines came back
    /// themselves, so the line stays empty.
    var onPasteCut: ((String, [String]) -> Bool)? = nil

    @AppStorage(Prefs.showAge) private var showAge = true
    @AppStorage(Prefs.showNotesPreview) private var showNotesPreview = true
    @State private var checkedPreview = false
    @Environment(\.detailZoom) private var detailZoom
    /// `.increased` on a selected Mac line (the accent highlight): colours step back to white,
    /// as the text does.
    @Environment(\.backgroundProminence) private var prominence
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(AppModel.self) private var app
    /// The check circle's side as Dynamic Type sizes the text (22 points at the standard size).
    @ScaledMetric(relativeTo: .body) private var scaledCheck: CGFloat = 22

    private var displayDone: Bool { task.isDone || checkedPreview }

    /// A line with subtasks reads like a small group: bolder, with a ring for its progress.
    private var isParent: Bool { style.subtaskCount > 0 }

    private var onHighlight: Bool { prominence == .increased }

    /// The full-size circle's side here (a subtask's own circle is a little smaller).
    private var checkSide: CGFloat { Self.cappedCheckSide(scaledCheck) }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            checkCircle

            VStack(alignment: .leading, spacing: 2) {
                titleLine
                if isEditing {
                    // The description, right under the title while the line is being edited.
                    TextField("Description", text: notesBinding, axis: .vertical)
                        .transition(.opacity)
                        .textFieldStyle(.plain)
                        .theoFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1...8)
                        .focused(focus, equals: Self.notesFocusID(task))
                        #if os(macOS)
                        .onKeyPress(.escape) {
                            endEditing()
                            return .handled
                        }
                        .onExitCommand { endEditing() }
                        #else
                        // Esc on an iPad's keyboard: done typing in the line.
                        .onKeyPress(.escape) {
                            focus.wrappedValue = nil
                            return .handled
                        }
                        #endif
                } else if showNotesPreview, let preview = task.notesPreview {
                    Text(preview)
                        .theoFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                TaskMetaLine(task: task, style: style, today: today, showAge: showAge, editsEstimate: true)
                    #if os(iOS)
                    // The small line opens the details in one tap (the title above still edits).
                    // Its own menus (a passed deadline, the Power Hours, Suggested) keep their taps,
                    // so the line takes the row's width: one that shows only "0,25 PH" still has
                    // room beside it for the details.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // The iPad's pointer: the line lights up as what a click opens.
                    .hoverEffect(.highlight)
                    .onTapGesture { if !isEditing && !app.isSelecting { onInfo() } }
                    #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            #if os(iOS)
            .onTapGesture { if !isEditing { onBeginEdit() } }
            #endif

            // STAND: where the task was left, one tap away when coming back to it.
            if task.hasStand && !task.isDone {
                Button {
                    app.standTask = task
                } label: {
                    Text("STAND")
                        .theoFont(.caption2, weight: .bold)
                        .tracking(0.5)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(onHighlight ? Color.white.opacity(0.22) : Color.orange.opacity(0.16)))
                        .foregroundStyle(onHighlight ? Color.white : Tint.pillInk)
                        #if os(iOS)
                        // A full 44-point touch area around the small chip (the layout keeps
                        // the chip's own size): a near miss opens the stand, not the line.
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.borderless)
                #if os(iOS)
                .padding(.vertical, -12)
                #endif
                .accessibilityLabel("Stand")
                .accessibilityHint("Shows what was worked on and what's still open")
                .help("Stand: what was worked on and what's still open")
            }
            if style.subtaskCount > 0 {
                SubtaskBadge(done: style.subtasksDone, total: style.subtaskCount, folded: style.subtasksFolded, action: onToggleSubtasks)
            }

            if isEditing {
                Button(action: onInfo) {
                    Image(systemName: "info.circle")
                        .theoFont(.title3)
                        .foregroundStyle(.tint)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Details")
            }
        }
        // Subtasks step in by one circle's width per level: the hierarchy shows in the indent alone.
        .padding(.leading, Self.indent(depth: depth, checkSide: checkSide))
        // The row has no insets of its own (see TaskListView), so its edges are the divider lines.
        .padding(.vertical, depth > 0 ? 5 : 7)
        // The divider starts where the text does and runs to the end, the same span the
        // insert line uses.
        .alignmentGuide(.listRowSeparatorLeading) { _ in Self.textLeading(depth: depth, checkSide: checkSide) }
        .alignmentGuide(.listRowSeparatorTrailing) { d in d.width }
        .opacity(task.isDone && !isEditing ? 0.75 : 1)
        .animation(Motion.resolved(Motion.tap), value: displayDone)
        // VoiceOver: the line is one element (its title, then what its small line says) with
        // its actions in the rotor, instead of a stop for every circle, pill and tag. While
        // it's being typed in, its fields are reached one by one.
        .accessibilityElement(children: isEditing ? .contain : .ignore)
        .accessibilityLabel(isEditing ? "" : spokenTitle)
        .accessibilityValue(isEditing || !voiceOver ? "" : spokenFacts)
        #if os(iOS)
        // A double-tap edits the line, as a tap on its title does (a finished one shows its
        // details), and while selecting it picks the line. Its own action, not a tap at the
        // row's middle, where the small line (which opens the details) can sit at large sizes.
        .accessibilityHint(spokenHint)
        .accessibilityAction {
            if app.isSelecting {
                if app.selectedRowIDs.contains(task.rowID) {
                    app.selectedRowIDs.remove(task.rowID)
                } else {
                    app.selectedRowIDs.insert(task.rowID)
                }
            } else if !isEditing {
                onBeginEdit()
            }
        }
        // Where a tap is made for it anyway: the title's first line.
        .accessibilityActivationPoint(UnitPoint(x: 0.5, y: 0.25))
        #endif
        // On iPhone and iPad, Stand, Today / Tomorrow, Deadline, Subtask and Delete come from the
        // list's swipe actions, which VoiceOver offers as well.
        .accessibilityActions {
            if !isEditing {
                Button(displayDone ? "Mark as not done" : "Mark as done") { tapCheck() }
                #if os(macOS)
                if !task.isDone {
                    Button("Edit") { onBeginEdit() }
                }
                #endif
                Button("Details") { onInfo() }
                // The small line's Power Hours menu, one step at a time (the Mac menu's names);
                // none on a parent's block total, as the line has no menu there, or on its own
                // number while that's set aside (the line doesn't show it).
                if !task.isDone && !(style.subtaskCount > 0 && style.blockEstimate > 0) && !style.ownEstimateSetAside {
                    Button("More Power Hours") { changeEstimate(by: 1) }
                    Button("Fewer Power Hours") { changeEstimate(by: -1) }
                }
                if let onMove {
                    Button("Move Up") { onMove(.up) }
                    Button("Move Down") { onMove(.down) }
                }
                if style.subtaskCount > 0 {
                    Button(style.subtasksFolded ? "Show subtasks" : "Hide subtasks") { onToggleSubtasks() }
                }
                #if os(macOS)
                if task.hasStand && !task.isDone {
                    Button("Stand") { app.standTask = task }
                }
                #endif
                proposalActions
            }
        }
        // Voice Control: "tap" and the title alone, without ", high priority".
        .accessibilityInputLabels(spokenInputLabels)
        // A check still waiting for its animation counts at once when Theo leaves the screen
        // (often on the way to Thalia): it's saved and delivered before iOS suspends Theo.
        // Only a line with such a check watches for that, not every line on the page.
        .background {
            if checkedPreview {
                SceneLeaveWatcher(action: commitPendingCheck)
            }
        }
        // Its details grow out of this line and shrink back into it.
        .detailZoomSource(task.rowID, in: detailZoom)
        #if os(macOS)
        // Typing a few letters with the list focused (as in Finder or Mail) finds a line by its
        // title: otherwise the list would read its ID ("SL-12") and priority marks ("!!!") first.
        .typeSelectEquivalent(task.trimmedTitle.isEmpty ? "New Task" : task.trimmedTitle)
        #endif
    }

    /// The check circle in front of the title. Its frame is a full circle's slot at every level,
    /// so a subtask's smaller circle sits centred where a full one would and the text starts at
    /// `textLeading`.
    private var checkCircle: some View {
        let side = checkSide
        let slot = side + 2 * CheckCircle.layoutMargin
        return CheckCircle(done: displayDone, priority: task.priority,
                           size: depth > 0 ? side * Self.subtaskCheckScale : side, action: tapCheck)
            .frame(width: slot, height: slot)
            // Centred on the title's first line: the circle grows with the text up to its
            // largest size; past that the line keeps growing and the circle stays in its middle.
            .padding(.top, (scaledCheck - side) / 2 - 3)
            .padding(.leading, -CheckCircle.layoutMargin)
            // Its wider touch area (see `CheckCircle`) wins over the title's tap where they meet.
            .zIndex(1)
    }

    /// What VoiceOver calls the line: its title and its priority.
    private var spokenTitle: String {
        let title = task.trimmedTitle.isEmpty ? "New task" : task.title
        guard task.priority != .normal else { return title }
        return title + ", " + task.priority.title.lowercased() + " priority"
    }

    /// The "Suggested" menu on the small line, as actions: VoiceOver can't reach the menu
    /// inside the line.
    @ViewBuilder
    private var proposalActions: some View {
        if task.traitProposalGroupID != nil, let proposal = app.store.traitProposal(for: task) {
            Button("Apply Suggested Values") {
                Motion.animate(Motion.list) { app.store.acceptProposal(task, proposal.traits) }
            }
            Button("Keep My Values") {
                Motion.animate(Motion.list) { app.store.dismissProposal(task) }
            }
        }
    }

    /// More / Fewer Power Hours from VoiceOver, Switch Control or Voice Control: one preset up
    /// or down, and the new amount is said.
    private func changeEstimate(by step: Int) {
        let value = PowerHours.step(task.estimate, by: step)
        // Saved (and synced) only when it changes: More at the largest amount stays there.
        if value != task.estimate {
            Motion.animate(Motion.list) { app.store.setEstimate([task], value) }
        }
        // Tutoring hours say so, as the line's "0,5 WITL" does.
        let spoken: String = value > 0 ? PowerHours.spoken(PowerHours.format(value, witl: task.isWITL)) : "No estimate"
        AccessibilityNotification.Announcement(spoken).post()
    }

    /// What Voice Control knows the line by: its title alone. None while it's typed in (its
    /// fields are reached one by one then).
    private var spokenInputLabels: [Text] {
        if isEditing { return [] }
        return [Text(task.trimmedTitle.isEmpty ? "New task" : task.trimmedTitle)]
    }

    #if os(iOS)
    /// What activating the line does: what a tap on its title does (while selecting, it picks
    /// the line instead). Said without the gesture, which Switch Control and Voice Control users
    /// make differently.
    private var spokenHint: String {
        if isEditing || app.isSelecting { return "" }
        return task.isDone ? "Shows the details" : "Edits the task"
    }
    #endif

    /// What VoiceOver reads after the title: done or not, then what the small line under the
    /// title shows, in its order.
    private var spokenFacts: String {
        var parts: [String] = [displayDone ? "Done" : "Open"]
        // Under its parent on the page: which level it's at (the line says nothing else of it).
        // Without its parent the small line names the parent instead.
        if depth > 0 && style.parentTitle == nil {
            parts.append(depth == 1 ? "Subtask" : "Subtask, level \(depth)")
        }
        if showNotesPreview, let preview = task.notesPreview { parts.append(preview) }
        parts += TaskMetaLine(task: task, style: style, today: today, showAge: showAge).spokenParts
        // The small line's "Suggested", only while it shows (its choices are the line's actions).
        if task.traitProposalGroupID != nil, let proposal = app.store.traitProposal(for: task) {
            parts.append("\(proposal.group.displayName) suggests other values")
        }
        if task.hasStand && !task.isDone { parts.append("Stand noted") }
        if style.subtaskCount > 0 {
            parts.append("\(style.subtasksDone) of \(style.subtaskCount) subtasks done" + (style.subtasksFolded ? ", folded" : ""))
        }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder
    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            // The task's ID (SL-12, or T-57 without a group), small and quiet in front.
            if let id = task.idLabel {
                Text(id)
                    .theoFont(.caption2, weight: .medium)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                    .accessibilityLabel("ID \(id)")
            }
            if task.priority != .normal {
                // Once done, the marks step back with the line (still readable, no longer red).
                Text(task.priority.marks)
                    .theoFont(.body, weight: .heavy)
                    .foregroundStyle(onHighlight ? AnyShapeStyle(HierarchicalShapeStyle.primary)
                                     : (displayDone ? AnyShapeStyle(HierarchicalShapeStyle.tertiary) : AnyShapeStyle(task.priority.color)))
                    .accessibilityLabel("\(task.priority.title) priority")
            }
            if isEditing {
                TextField("New Task", text: titleBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .theoFont(isParent ? .body : (depth > 0 ? .callout : .body), weight: isParent ? .semibold : nil)
                    .focused(focus, equals: task.rowID)
                    .onSubmit { onSplit([""]) }
                    // ⇧Tab may arrive as the back-tab character (the Mac's), with or without
                    // Shift among the modifiers.
                    .onKeyPress(keys: [.tab, Self.backTab], phases: .down) { press in
                        let back = press.modifiers.contains(.shift) || press.key == Self.backTab
                        onIndent(back ? -1 : 1)
                        return .handled
                    }
                    // ⇧Return: on to the description.
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        focus.wrappedValue = Self.notesFocusID(task)
                        return .handled
                    }
                    // Like a checklist in Notes: ⌫ in an empty line removes it, ↑ ↓ go to the
                    // lines around it, ⌘] ⌘[ indent and outdent while typing.
                    .onKeyPress(.delete, phases: .down) { _ in
                        guard task.title.isEmpty else { return .ignored }
                        onDeleteEmpty()
                        return .handled
                    }
                    .onKeyPress(.upArrow, phases: .down) { press in
                        guard press.modifiers.isDisjoint(with: [.shift, .option, .command]), !task.title.contains("\n") else { return .ignored }
                        onMoveFocus(-1)
                        return .handled
                    }
                    .onKeyPress(.downArrow, phases: .down) { press in
                        guard press.modifiers.isDisjoint(with: [.shift, .option, .command]), !task.title.contains("\n") else { return .ignored }
                        onMoveFocus(1)
                        return .handled
                    }
                    .onKeyPress(characters: CharacterSet(charactersIn: "[]"), phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        onIndent(press.characters == "]" ? 1 : -1)
                        return .handled
                    }
                    #if os(iOS)
                    .submitLabel(.next)
                    // Esc on an iPad's keyboard: done typing in the line.
                    .onKeyPress(.escape) {
                        focus.wrappedValue = nil
                        return .handled
                    }
                    #elseif os(macOS)
                    // Esc: done editing (Return would start the next line).
                    .onKeyPress(.escape) {
                        endEditing()
                        return .handled
                    }
                    .onExitCommand { endEditing() }
                    #endif
                    // Text and field swap in place: no cross-fade (a doubled, ghosted title) when
                    // editing starts or ends during a list animation.
                    .transition(.identity)
            } else {
                Text(task.title.isEmpty ? "New Task" : task.title)
                    .theoFont(isParent ? .body : (depth > 0 ? .callout : .body), weight: isParent ? .semibold : nil)
                    .strikethrough(displayDone, color: .secondary)
                    .foregroundStyle(displayDone || task.title.isEmpty ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.identity)
            }
        }
    }

    /// ⇧Tab as the Mac's keyboard reports it (U+0019, "back tab").
    static let backTab = KeyEquivalent("\u{19}")

    /// The check circle's side at the standard text size.
    static let standardCheckSide: CGFloat = 22
    /// The largest the circle grows with the text (Dynamic Type's accessibility sizes): big
    /// enough to see and hit, small enough to leave the title its room on an iPhone.
    static let largestCheckSide: CGFloat = 34
    /// A subtask's circle, a little smaller than its parent's.
    static let subtaskCheckScale: CGFloat = 0.86

    /// The circle's side for a value `@ScaledMetric` grew from `standardCheckSide`.
    static func cappedCheckSide(_ scaled: CGFloat) -> CGFloat { min(scaled, largestCheckSide) }

    /// Where a row's text (and its divider) starts: past the indent and the check circle
    /// (34 points at the standard text size).
    static func textLeading(depth: Int, checkSide: CGFloat = TaskRowView.standardCheckSide) -> CGFloat {
        checkSide + 12 + indent(depth: depth, checkSide: checkSide)
    }

    /// One circle's width for the first level, less for each deeper one, so deep subtasks keep
    /// room for their text on an iPhone. Both grow with the circle (30 and 18 points at the
    /// standard text size).
    static func indent(depth: Int, checkSide: CGFloat = TaskRowView.standardCheckSide) -> CGFloat {
        guard depth > 0 else { return 0 }
        let step = 18 * checkSide / standardCheckSide
        return checkSide + 2 * CheckCircle.layoutMargin + CGFloat(depth - 1) * step
    }

    /// Focus ID of a task's description field (the title's is `rowID`).
    static func notesFocusID(_ task: TaskItem) -> String { "n-" + task.uuid.uuidString }

    #if os(macOS)
    /// Esc while editing: the line stops editing and stays selected, so ↑↓, Space and Return
    /// go on from it. (An empty new line is discarded when it loses focus, so it isn't selected.)
    private func endEditing() {
        focus.wrappedValue = nil
        if !task.trimmedTitle.isEmpty, app.selectedRowIDs != [task.rowID] {
            app.selectedRowIDs = [task.rowID]
        }
        // The keyboard goes back to the list, so the next ↓ or Space acts on the line at once.
        app.wantsListFocus = true
    }
    #endif

    /// A check still waiting for its animation counts now (Theo is leaving the screen).
    private func commitPendingCheck() {
        guard checkedPreview else { return }
        checkedPreview = false
        onToggle()
    }

    private var notesBinding: Binding<String> {
        Binding(
            get: { task.notes },
            set: { newValue in
                guard newValue != task.notes else { return }
                task.notes = newValue
                task.touch()
            }
        )
    }

    private var titleBinding: Binding<String> {
        Binding(
            get: { task.title },
            set: { newValue in
                #if os(macOS)
                // ⌘V into an empty line of what ⌘X just cut: the cut lines themselves come back
                // (`onPasteCut`), and this line stays empty, to go once it's left.
                if task.title.isEmpty, newValue.count > 1, let onPasteCut {
                    let parts = newValue.components(separatedBy: CharacterSet.newlines)
                    if onPasteCut(parts.first ?? "", Array(parts.dropFirst())) { return }
                }
                #endif
                if newValue.contains(where: \.isNewline) {
                    // A Return typed splits the line; a line break that came with more text was
                    // pasted.
                    let typed = Composer.returnTyped(old: task.title, new: newValue) != nil
                    let parts = newValue.components(separatedBy: CharacterSet.newlines)
                    task.title = parts.first ?? ""
                    task.touch()
                    var rest = Array(parts.dropFirst())
                    // Two lines pasted (a note's date and one task) are read as a list too
                    // (`pasteLines`: the date stays out, list marks go, a ticked line too).
                    if !typed, rest.count == 1, !rest[0].trimmingCharacters(in: .whitespaces).isEmpty { rest.append("") }
                    onSplit(rest)
                } else if newValue != task.title {
                    task.title = newValue
                    task.touch()
                }
            }
        )
    }

    private func tapCheck() {
        if task.isDone || checkedPreview {
            checkedPreview = false
            // Reopened, it glides back up to where it ranks.
            if task.isDone { Motion.animate(Motion.list) { onToggle() } }
            return
        }
        // Show the check first, then let the line glide to the bottom (like Notes).
        checkedPreview = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(420))
            guard checkedPreview else { return }
            Motion.animate(Motion.list) {
                onToggle()
            }
            checkedPreview = false
        }
    }
}

/// Calls `action` when Theo leaves the screen (the app goes to the background, another app comes
/// in front). A line adds it only while it has a check to count first, so the scene's changes
/// don't redraw every line on the page.
private struct SceneLeaveWatcher: View {
    let action: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { action() }
            }
    }
}

/// Secondary information under a task title: deadline, repeat, Power Hours, plan, group, tags,
/// days carried over. The numbers (deadline, Power Hours) never shorten; when the line is tight
/// the parent, group, tags and carried-over days give way first. At accessibility text sizes
/// the parts go on in a second line instead.
struct TaskMetaLine: View {
    let task: TaskItem
    let style: RowStyle
    let today: Date
    let showAge: Bool
    /// The Power Hours open a menu of amounts (a task's own line; Plan and the matrix keep a
    /// tap for their own meaning).
    var editsEstimate = false

    @Environment(AppModel.self) private var app
    /// `.increased` on a selected Mac line (the accent highlight).
    @Environment(\.backgroundProminence) private var prominence
    /// At accessibility sizes the line goes on below instead of squeezing its parts.
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Tags shown by name; the others are counted ("+2").
    private static let tagLimit = 2

    /// What the line shows that takes some work to read from the task (the deadline's day, the
    /// repeat, the tags): read once each time the line is drawn.
    private struct LineFacts {
        let due: Date?
        let recurrence: Recurrence?
        let tags: [String]
        let estimate: String?
        let planned: Date?
        let carried: Int
    }

    private func readFacts() -> LineFacts {
        let due = task.dueLocal
        return LineFacts(due: due, recurrence: task.recurrence, tags: shownTags, estimate: estimateText,
                     planned: plannedToShow(due: due), carried: carriedDays)
    }

    /// Days it has been on the plan without being done, from the day its current run of plans
    /// began. 0 when it isn't planned, is done, or was planned before Theo kept track of that.
    private var carriedDays: Int {
        guard showAge, !task.isDone, task.plannedDay != nil, let since = task.plannedSince else { return 0 }
        return PlanAge.days(since: since, today: today)
    }

    /// "Planned since Mon · carried over 3 days".
    private func carriedHelp(_ days: Int) -> String {
        guard let since = task.plannedSince else { return "" }
        let day = days >= 7
            ? since.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : since.formatted(.dateTime.weekday(.abbreviated))
        return "Planned since \(day) · carried over \(days) day\(days == 1 ? "" : "s")"
    }

    /// Anything to show besides the days carried over.
    private func hasContent(_ facts: LineFacts) -> Bool {
        // Split up so the type checker doesn't have to solve one long chain of `!= nil`s.
        if let due = facts.due, !(dueDayIsHeading(due) && !task.dueHasTime) { return true }
        if facts.recurrence != nil || facts.estimate != nil { return true }
        if !facts.tags.isEmpty || task.isOngoing || facts.planned != nil { return true }
        if style.showGroup && task.group != nil { return true }
        if doneDay != nil { return true }
        return style.parentTitle != nil || task.traitProposalGroupID != nil
    }

    /// "Yesterday", "3 Nov": the (Theo) day a finished line was finished, where the page asks
    /// for it (`RowStyle.showsDoneDay`). A check-off at 1 a.m. counts for the day before, as in
    /// History.
    private var doneDay: String? {
        guard style.showsDoneDay, task.isDone, let done = task.completedAt else { return nil }
        return DateText.due(DayBoundary.current.start(of: done), hasTime: false, today: today)
    }

    /// On a page of day sections (Upcoming) the deadline's day is the heading above the line:
    /// the line then shows only the time, or nothing for a deadline without one.
    private func dueDayIsHeading(_ due: Date) -> Bool {
        style.hidesDueDay && !task.isDone && (0...6).contains(DateText.dayDelta(due, today: today))
    }

    /// Its tags, without the one the page is about (on #bills, "#bills" on every line says nothing).
    private var shownTags: [String] {
        let tags = task.tags
        guard let hidden = style.hiddenTag else { return tags }
        return tags.filter { $0 != hidden }
    }

    /// "Ongoing · yesterday": an ongoing task and when it was last checked off.
    private var ongoingText: String {
        guard let last = task.lastDoneAt else { return "Ongoing" }
        let days = -DateText.dayDelta(last, today: today)
        switch days {
        case ...0: return "Ongoing · done today"
        case 1: return "Ongoing · yesterday"
        default: return "Ongoing · \(days)d ago"
        }
    }

    /// The day it's planned for, unless that's also the deadline's day (the deadline says it).
    private func plannedToShow(due: Date?) -> Date? {
        guard style.showDeferred, !task.isDone, let planned = task.plannedDayLocal else { return nil }
        if let due, DateText.dayDelta(due, today: planned) == 0 { return nil }
        return planned
    }

    /// "0,5 PH", or "0,2 / 0,5 PH" once focus time has been booked on it. A line with
    /// subtasks shows the total of everything still open in it: "Σ 1,5 PH". Power Hours done
    /// during tutoring read "0,5 WITL".
    private var estimateText: String? {
        if showsBlockTotal {
            return "Σ " + PowerHours.format(style.blockEstimate)
        }
        let focused = task.focusSeconds / (PowerHours.minutesPerPH * 60)
        // Its own number doesn't count (a subtask in its group has Power Hours): none shown, as
        // the totals leave it out. Details still shows and edits it.
        if style.ownEstimateSetAside { return focused >= 0.05 ? PowerHours.format(focused) + " focused" : nil }
        switch (task.estimate > 0, focused >= 0.05) {
        case (true, true): return PowerHours.number(focused) + " / " + PowerHours.format(task.estimate, witl: task.isWITL)
        case (true, false): return PowerHours.format(task.estimate, witl: task.isWITL)
        case (false, true): return PowerHours.format(focused) + " focused"
        case (false, false): return nil
        }
    }

    private var showsBlockTotal: Bool {
        style.subtaskCount > 0 && style.blockEstimate > 0 && !task.isDone
    }

    /// Its own Power Hours are tutoring hours (not a block total, and not set aside).
    private var showsWITL: Bool {
        task.isWITL && task.estimate > 0 && !showsBlockTotal && !style.ownEstimateSetAside
    }

    private var estimateColor: Color {
        // Green once the focus time reaches its own number, unless that's set aside (not shown).
        if task.estimate > 0 && !style.ownEstimateSetAside && task.focusSeconds / 60 >= task.estimate * PowerHours.minutesPerPH { return .green }
        return showsWITL ? Tint.witl : .secondary
    }

    /// A part in a colour of its own. On a selected Mac line it turns white like the words
    /// around it (`.primary` is white there): blue, red or orange on the accent highlight is
    /// hard to read.
    private func hue(_ color: Color) -> AnyShapeStyle {
        prominence == .increased ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(color)
    }

    var body: some View {
        let facts = readFacts()
        if facts.carried >= 1 || hasContent(facts) {
            // At accessibility sizes the parts go on in a second line instead of being squeezed.
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(FlowLayout(spacing: 10, lineSpacing: 2))
                : AnyLayout(MetaLineLayout(spacing: 10))
            layout {
                if let day = doneDay {
                    Label(day, systemImage: "checkmark.circle")
                        .fixedSize()
                        .layoutPriority(2)
                        .accessibilityLabel("Finished " + day)
                }
                if let due = facts.due, !(dueDayIsHeading(due) && !task.dueHasTime) {
                    dueLabel(due)
                        .layoutPriority(2)
                }
                // With or without a deadline: a repeat is never invisible.
                if let recurrence = facts.recurrence {
                    let title = recurrence.title(firstDue: facts.due)
                    Image(systemName: "repeat")
                        .help(title)
                        .accessibilityLabel(title)
                }
                if facts.due != nil && task.dueHasTime && !task.isDone && !task.reminderOffsets.isEmpty {
                    // Notifications refused for Theo here: the bell says it won't ring.
                    let silent = NotificationAccess.shared.isDenied
                    Image(systemName: silent ? "bell.slash" : "bell.fill")
                        .opacity(silent ? 0.55 : 1)
                        .help(silent ? "Notifications are off for Theo here: Settings → Reminders & Focus" : "")
                        .metaDroppable()
                        .accessibilityLabel(silent ? "Reminder off: notifications are off on this device" : "Reminder on")
                }
                if task.isOngoing && !task.isDone {
                    Label(ongoingText, systemImage: "infinity")
                        .foregroundStyle(hue(Tint.ongoingInk))
                        .help("Ongoing: checking it off logs it for the day, the task stays")
                }
                if let estimate = facts.estimate {
                    estimateLabel(estimate)
                }
                if let planned = facts.planned {
                    if DateText.dayDelta(planned, today: today) == 0 {
                        // Planned for today: just Today's sun, the word would only crowd the line.
                        Image(systemName: "sun.max.fill")
                            .foregroundStyle(hue(Tint.today))
                            .accessibilityLabel("Planned for today")
                    } else {
                        let day = DateText.due(planned, hasTime: false, today: today)
                        Label(day, systemImage: "calendar.badge.checkmark")
                            .foregroundStyle(hue(Tint.planned))
                            .accessibilityLabel("Planned for " + day)
                    }
                }
                if let parentTitle = style.parentTitle {
                    // A subtask on the page without its parent: which line it belongs to. A tap
                    // shows where it sits.
                    ParentPeekLabel(task: task, title: parentTitle)
                        .layoutPriority(-1)
                }
                if style.showGroup, let group = task.group, group.deletedAt == nil {
                    // The group's colour on its icon; its name stays as calm as the rest. A done
                    // line's icon turns grey with its deadline.
                    Label {
                        Text(group.displayName)
                    } icon: {
                        Image(systemName: group.symbol)
                            .foregroundStyle(hue(task.isDone ? Color.secondary : group.color.color))
                    }
                    .layoutPriority(-1)
                    .metaDroppable()
                }
                let tags = facts.tags
                ForEach(Array(tags.prefix(Self.tagLimit)), id: \.self) { tag in
                    TagChip(tag: tag)
                        .layoutPriority(-1)
                        .metaDroppable()
                }
                if tags.count > Self.tagLimit {
                    Text("+\(tags.count - Self.tagLimit)")
                        .layoutPriority(-1)
                        .metaDroppable()
                        .help(tags.dropFirst(Self.tagLimit).map { "#" + $0 }.joined(separator: " "))
                        .accessibilityLabel("\(tags.count - Self.tagLimit) more tags")
                }
                if facts.carried >= 1 {
                    let carried = facts.carried
                    Label("\(carried)d", systemImage: "arrow.uturn.forward")
                        .foregroundStyle(hue(carried >= 3 ? Tint.todayInk : Color.secondary))
                        .layoutPriority(-1)
                        .metaDroppable()
                        .help(carriedHelp(carried))
                        .accessibilityLabel("Carried over \(carried) day\(carried == 1 ? "" : "s")")
                }
                if task.traitProposalGroupID != nil, let proposal = app.store.traitProposal(for: task) {
                    Menu {
                        TraitProposalMenu(task: task, group: proposal.group, traits: proposal.traits)
                    } label: {
                        Label("Suggested", systemImage: "wand.and.stars")
                            .foregroundStyle(hue(Tint.priorityInk))
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .accessibilityHint("\(proposal.group.displayName) suggests other values")
                }
            }
            .theoFont(.caption, weight: .medium)
            .labelStyle(CompactLabelStyle())
            .lineLimit(1)
            .foregroundStyle(.secondary)
        }
    }

    /// The line in words, in the order it shows its parts: what VoiceOver reads after a task's
    /// title (see `TaskRowView`). Reads only the task, so a row can ask for it without drawing it.
    var spokenParts: [String] {
        let facts = readFacts()
        var parts: [String] = []
        // "Done, finished yesterday": the row says "Done" already.
        if let day = doneDay {
            parts.append("Finished " + day)
        }
        if let due = facts.due {
            if !task.isDone && DateText.dayDelta(due, today: today) < 0 {
                parts.append("Was due " + DateText.dueInline(due, hasTime: false, today: today))
            } else {
                parts.append("Due " + DateText.due(due, hasTime: task.dueHasTime, today: today))
            }
        }
        if let recurrence = facts.recurrence {
            parts.append(recurrence.title(firstDue: facts.due))
        }
        if facts.due != nil && task.dueHasTime && !task.isDone && !task.reminderOffsets.isEmpty {
            parts.append("Reminder on")
        }
        if task.isOngoing && !task.isDone {
            parts.append(ongoingText)
        }
        if let estimate = facts.estimate {
            parts.append(PowerHours.spoken(estimate))
        }
        if let planned = facts.planned {
            parts.append(DateText.dayDelta(planned, today: today) == 0
                ? "Planned for today"
                : "Planned for " + DateText.due(planned, hasTime: false, today: today))
        }
        if let parentTitle = style.parentTitle {
            parts.append("Subtask of " + parentTitle)
        }
        if style.showGroup, let group = task.group, group.deletedAt == nil {
            parts.append("In " + group.displayName)
        }
        if !facts.tags.isEmpty {
            parts.append("Tagged " + facts.tags.joined(separator: ", "))
        }
        if facts.carried >= 1 {
            parts.append("Carried over \(facts.carried) day\(facts.carried == 1 ? "" : "s")")
        }
        return parts
    }

    /// "0,25 PH". On a task's own line a tap opens the amounts to pick from, as a passed
    /// deadline does; not on a parent's block total ("Σ 1,5 PH"), which isn't its own value,
    /// nor on the focus time of a line whose own number is set aside (it would change a number
    /// the line doesn't show; Details does that, and VoiceOver has no More / Fewer there either).
    @ViewBuilder
    private func estimateLabel(_ estimate: String) -> some View {
        let label = Label(estimate, systemImage: showsWITL ? "graduationcap" : "timer")
            .foregroundStyle(hue(estimateColor))
            .fixedSize()
        if editsEstimate && !task.isDone && !showsBlockTotal && !style.ownEstimateSetAside {
            Menu {
                ForEach(PowerHours.presets, id: \.self) { value in
                    Button {
                        Motion.animate(Motion.list) { app.store.setEstimate([task], value) }
                    } label: {
                        if task.estimate == value {
                            Label(PowerHours.format(value), systemImage: "checkmark")
                        } else {
                            Text(PowerHours.format(value))
                        }
                    }
                }
            } label: {
                label
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            #if os(macOS)
            .help("Change the Power Hours")
            #endif
            .accessibilityHint("Change the Power Hours")
            .layoutPriority(2)
        } else {
            label
                .help(showsWITL ? "WITL: Power Hours done during tutoring" : "")
                .layoutPriority(2)
        }
    }

    /// A new deadline re-ranks the line: it glides there.
    private func postpone(_ days: Int) {
        Motion.animate(Motion.list) { app.store.postpone([task], days: days, today: today) }
    }

    /// Overdue stays calm: "was due Mon" with a tap to move it, ranked at the top anyway.
    @ViewBuilder
    private func dueLabel(_ due: Date) -> some View {
        let delta = DateText.dayDelta(due, today: today)
        if !task.isDone && delta < 0 {
            Menu {
                Button("Today") { postpone(0) }
                Button("Tomorrow") { postpone(1) }
                Button("In 3 Days") { postpone(3) }
                // Next Monday, as Next Week means everywhere else (keeping the deadline's time).
                Button("Next Week") {
                    Motion.animate(Motion.list) { app.store.setDue([task], QuickDate.nextWeek.date(from: today)) }
                }
                Divider()
                Button("No Deadline", role: .destructive) { app.removeDeadline([task]) }
            } label: {
                Label("was due " + DateText.dueInline(due, hasTime: false, today: today), systemImage: "clock.arrow.circlepath")
                    .modifier(MetaPill(color: Tint.overdue, ink: Tint.pillInk))
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .fixedSize()
            #if os(macOS)
            .help("Move the deadline")
            #endif
            .accessibilityHint("Move the deadline")
        } else if dueDayIsHeading(due) {
            // Under its day's heading (Upcoming): only the time, in the same colours.
            let lateToday = delta == 0 && task.dueHasTime && due < Date()
            let label = Label(due.formatted(date: .omitted, time: .shortened), systemImage: lateToday ? "clock.badge.exclamationmark" : "clock")
            if delta == 0 {
                label
                    .modifier(MetaPill(color: Tint.today, ink: Tint.pillInk))
                    .fixedSize()
            } else {
                label
                    .foregroundStyle(hue(Tint.deadlineInk))
                    .fixedSize()
            }
        } else {
            let lateToday = !task.isDone && delta == 0 && task.dueHasTime && due < Date()
            let label = Label(DateText.due(due, hasTime: task.dueHasTime, today: today), systemImage: lateToday ? "clock.badge.exclamationmark" : "calendar")
            if !task.isDone && delta == 0 {
                // Due today stands out as a small pill, the one thing on the line to see first.
                label
                    .modifier(MetaPill(color: Tint.today, ink: Tint.pillInk))
                    .fixedSize()
            } else {
                label
                    .foregroundStyle(hue(task.isDone ? Color.secondary : Tint.deadlineInk))
                    .fixedSize()
            }
        }
    }
}

/// A parent line's subtasks at a glance: a small ring that fills as they get done, "2/5", and a
/// chevron. A tap folds or unfolds them.
struct SubtaskBadge: View {
    let done: Int
    let total: Int
    let folded: Bool
    let action: () -> Void

    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var ringSize: CGFloat { 11 * textScale }
    #else
    @ScaledMetric(relativeTo: .caption) private var ringSize: CGFloat = 13
    #endif
    /// `.increased` on a selected Mac line: white on the accent highlight, like the text.
    @Environment(\.backgroundProminence) private var prominence

    private var onHighlight: Bool { prominence == .increased }

    private var complete: Bool { total > 0 && done >= total }

    private var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    private var ink: AnyShapeStyle {
        if onHighlight { return AnyShapeStyle(HierarchicalShapeStyle.primary) }
        return complete ? AnyShapeStyle(TintShapeStyle.tint) : AnyShapeStyle(Color.secondary)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                MiniRing(fraction: fraction, tint: onHighlight ? Color.white : nil, lineWidth: max(1.5, ringSize * 0.16))
                    .frame(width: ringSize, height: ringSize)
                Text("\(done)/\(total)")
                    .rollingNumber(done)
                Image(systemName: "chevron.right")
                    .imageScale(.small)
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(folded ? 0 : 90))
            }
            .theoFont(.caption, weight: .semibold, design: .rounded)
            .foregroundStyle(ink)
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(onHighlight ? Color.white.opacity(0.22) : Color.secondary.opacity(0.1)))
            #if os(iOS)
            // A full 44-point touch area around the badge; the layout keeps the badge's size
            // (the negative padding below). The Mac's rows keep the capsule, so a click
            // beside it still selects the line.
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
        }
        // Borderless: inside a list row a custom button style can make the whole row the button.
        .buttonStyle(.borderless)
        #if os(iOS)
        .padding(.vertical, -10)
        .padding(.horizontal, -4)
        #endif
        .padding(.top, 1)
        .animation(Motion.resolved(Motion.tap), value: folded)
        #if os(macOS)
        .help(folded ? "Show Subtasks (→)" : "Hide Subtasks (←)")
        #endif
        .accessibilityLabel(folded ? "Show \(Counted.text(total, "subtask"))" : "Hide \(Counted.text(total, "subtask"))")
        .accessibilityValue("\(done) of \(total) done")
    }
}

/// Thin vertical lines that show which parent a nested line belongs to.
struct IndentGuides: View {
    let depth: Int

    var body: some View {
        ZStack(alignment: .leading) {
            ForEach(0..<depth, id: \.self) { level in
                Rectangle()
                    .fill(Color.secondary.opacity(0.22))
                    .frame(width: 1.5)
                    .offset(x: CGFloat(level) * 26 + 10)
            }
        }
        .padding(.vertical, -6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}

/// What a group suggests for a task that already had values of its own: take all of it, one
/// part, or keep the task as it is.
struct TraitProposalMenu: View {
    let task: TaskItem
    let group: TaskGroup
    let traits: GroupTraits

    @Environment(AppModel.self) private var app

    var body: some View {
        Section("\(group.displayName) suggests") {
            Button {
                Motion.animate(Motion.list) { app.store.acceptProposal(task, traits) }
            } label: {
                Label("Apply All", systemImage: "wand.and.stars")
            }
            ForEach(parts.indices, id: \.self) { index in
                let part = parts[index]
                Button(part.title) {
                    Motion.animate(Motion.list) { app.store.acceptProposal(task, part.traits) }
                }
            }
            Button(role: .destructive) {
                Motion.animate(Motion.list) { app.store.dismissProposal(task) }
            } label: {
                Label("Keep Mine", systemImage: "xmark")
            }
        }
    }

    /// Each suggested value on its own.
    private var parts: [(title: String, traits: GroupTraits)] {
        var result: [(title: String, traits: GroupTraits)] = []
        if let importance = traits.importance {
            let one = GroupTraits(importance: importance)
            result.append((one.summary.first ?? "Importance", one))
        }
        if let estimate = traits.estimate {
            let one = GroupTraits(estimate: estimate)
            result.append((one.summary.first ?? "Power Hours", one))
        }
        if let dueDays = traits.dueDays {
            let one = GroupTraits(dueDays: dueDays)
            result.append((one.summary.first ?? "Deadline", one))
        }
        return result.count > 1 ? result : []
    }
}

/// Marks a part of a task's small line that is left out whole when the line has no room for it.
private struct MetaDroppable: LayoutValueKey {
    static let defaultValue = false
}

extension View {
    /// Left out whole, not cut to "…", when the line has no room for it.
    func metaDroppable() -> some View {
        layoutValue(key: MetaDroppable.self, value: true)
    }
}

/// A task's small line, in one row: each part at its own width, in order. When the row runs out
/// of room, the parts marked droppable (group, tags, days carried over) that don't fit are left
/// out whole, so the line never ends in "Ho…" or "#…". What still doesn't fit (a long parent
/// title) is shortened, the lowest layout priority first, as in an HStack, but never below the
/// width it can draw at, so an icon never lands on its neighbours.
struct MetaLineLayout: Layout {
    var spacing: CGFloat = 10

    /// The width each part gets; nil: left out.
    private func partWidths(for available: CGFloat?, subviews: Subviews) -> [CGFloat?] {
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard let available else { return ideal }
        let indices = Array(subviews.indices)
        func total(_ included: [Bool]) -> CGFloat {
            let shown = indices.filter { included[$0] }
            return shown.reduce(0) { $0 + ideal[$1] } + spacing * CGFloat(max(shown.count - 1, 0))
        }
        var included = subviews.map { !$0[MetaDroppable.self] }
        for index in indices where !included[index] {
            included[index] = true
            if total(included) > available + 0.5 { included[index] = false }
        }
        var result: [CGFloat?] = indices.map { included[$0] ? ideal[$0] : nil }
        var excess = total(included) - available
        if excess > 0.5 {
            // The least each part draws at: a text shortens to "…", but an image or a fixed
            // label keeps its width, and squeezed below it would draw over its neighbours.
            let least = subviews.map { $0.sizeThatFits(ProposedViewSize(width: 0, height: nil)).width }
            let order = indices.filter { included[$0] }.sorted { subviews[$0].priority < subviews[$1].priority }
            for index in order where excess > 0.5 {
                guard let width = result[index] else { continue }
                let cut = min(excess, max(0, width - least[index]))
                result[index] = width - cut
                excess -= cut
            }
        }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = partWidths(for: proposal.width, subviews: subviews)
        var size = CGSize.zero
        var shown = 0
        for index in subviews.indices {
            guard let width = widths[index] else { continue }
            let part = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            size.width += width
            size.height = max(size.height, part.height)
            shown += 1
        }
        size.width += spacing * CGFloat(max(shown - 1, 0))
        // Never wider than offered: parts that can't shrink run past the end instead of
        // widening the row.
        if let limit = proposal.width { size.width = min(size.width, limit) }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = partWidths(for: bounds.width, subviews: subviews)
        var x = bounds.minX
        for index in subviews.indices {
            guard let width = widths[index] else {
                // Left out: placed far off the line, where it's never seen.
                subviews[index].place(at: CGPoint(x: bounds.minX - 100_000, y: bounds.midY), anchor: .leading,
                                      proposal: .unspecified)
                continue
            }
            subviews[index].place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading,
                                  proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

/// A word on a task's line that needs to be seen first (due today, overdue): its colour on a
/// faint capsule of the same colour.
struct MetaPill: ViewModifier {
    let color: Color
    /// The words' colour when `color` is too pale to read on its own wash (`Tint.pillInk`);
    /// nil: `color` itself. The wash keeps `color`.
    var ink: Color? = nil

    /// `.increased` on a selected Mac line: white on a faint white capsule, as colour on the
    /// accent highlight is hard to read.
    @Environment(\.backgroundProminence) private var prominence

    func body(content: Content) -> some View {
        let onHighlight = prominence == .increased
        return content
            .foregroundStyle(onHighlight ? Color.white : (ink ?? color))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(onHighlight ? Color.white.opacity(0.22) : color.opacity(0.13)))
    }
}

