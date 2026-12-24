import SwiftUI
import SwiftData
import TheoCore

/// Floating Liquid Glass composer at the bottom of a page. Type, hit Return, keep typing.
///
/// - Typed shortcuts: `!!`, `#tag`, `@group` and natural dates ("morgen 9 Uhr", "bis Freitag"),
///   previewed as chips. A chip shows which words it took; × or "No Deadline" puts them back.
/// - While an `@group` or `#tag` is typed, matching groups (with their path) or tags take the
///   chips' place; a tap puts the full word in ("@Work/Admin "). On the Mac (and from an iPad's
///   hardware keyboard) ↓ ↑ pick one, Tab or Return take it, Esc hides them.
/// - Buttons above the field set priority, deadline and group without typing.
/// - A leading "- " files the line as a subtask of the task added just before.
/// - "Subtasks" (or a typed indented "  - ") starts a task's steps right below it: Return starts
///   the next step, Return on an empty step adds the task with all its steps.
/// - Pasting several lines adds several tasks and keeps their indentation as subtasks.
/// - The ⊞ handle drags the task onto the Eisenhower matrix (urgency × importance); let go
///   to add it right there.
/// - Every add can be undone from the confirmation line, which also says what was understood.
struct QuickEntryBar: View {
    /// Where new tasks go when no `@group` is typed (nil = Quick Entry).
    var defaultGroupID: UUID?
    var placeholder = "Add a task"
    /// New tasks are planned for this day (Today, Plan).
    var plansFor: Date?
    /// Tags every new task gets (a tag's page adds its own tag).
    var defaultTags: [String] = []

    @Environment(AppModel.self) private var app
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @AppStorage(Prefs.newTaskPlacement) private var placementRaw = NewTaskPlacement.bottom.rawValue
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    @State private var text = ""
    @State private var parseCache = ParseCache()
    @State private var disabled: QuickParser.Options = []
    @State private var priorityChoice: Priority?
    @State private var dueChoice: DueChoice = .fromText
    @State private var groupChoice: GroupChoice = .fromText
    @State private var subtaskOff = false
    /// nil = from the text ("0,5PH"), 0 = none.
    @State private var estimateChoice: Double?
    /// WITL picked in the estimate chip's menu (nil: as typed, "0,5 witl").
    @State private var witlChoice: Bool?
    @State private var recurrenceChoice: RecurrenceChoice = .fromText
    /// A day read from the text picked as the deadline or as the day to plan it for (nil: as read).
    @State private var dateKind: DateKind?
    @Namespace private var kindSpace
    @State private var matrixChoice: MatrixGeometry.Cell?
    /// 1...10 from holding the ! chip; overrides the priority marks.
    @State private var importanceChoice: Int?
    @State private var showCustomEstimate = false
    @State private var customEstimateText = ""
    /// Custom… was picked on the send button's arc: Set adds the task, as every other value there does.
    @State private var addsAfterEstimate = false
    /// The last top-level task added here; "- " lines go under it.
    @State private var lastParent: TaskItem?
    @State private var confirmation: Confirmation?
    @State private var addedCount = 0
    /// Drops of the + between two tasks that added one: the + bounces back and taps lightly.
    @State private var insertDrops = 0
    /// The `@group` / `#tag` pick Tab or Return takes on the Mac and from an iPad's hardware
    /// keyboard (a position in the strip).
    @State private var highlight = 0
    #if os(iOS)
    /// Keys come from a hardware keyboard (only it sends key presses): the picks show a
    /// highlight, and Return takes it, as on the Mac. Typed on screen, Return adds the line as
    /// typed. Until the field loses the cursor.
    @State private var keyPicking = false
    #endif
    /// Esc hid the picks for exactly this text; typing on brings them back.
    @State private var suggestionsHiddenFor: String?
    /// The open tasks' tags, counted once per `#tag` word being typed.
    @State private var tagCountCache = TagCountCache()
    /// This bar's entry in `AppModel.composerHeights` (iPhone and iPad), which lifts the toast
    /// above it, and its height as last measured, put back when the page shows again.
    @State private var liftID = UUID()
    @State private var liftHeight: CGFloat = 0
    @FocusState private var focused: Bool
    #if os(macOS)
    /// The line the bar added last, selected when Esc hands the keys to the list (so ⌥⌘L or
    /// Space act on it, not on the line selected before). Gone once the bar loses the cursor
    /// another way or the next task is being typed.
    @State private var lastAddedRowID: String?
    #endif

    enum DueChoice: Equatable {
        case fromText
        case cleared
        case date(Date)
    }

    enum RecurrenceChoice: Equatable {
        case fromText
        case never
        case set(Recurrence)
    }

    /// What a day typed in the text is: the deadline or the day to plan it for.
    enum DateKind: Equatable {
        case deadline
        case plan
    }

    enum GroupChoice: Equatable {
        case fromText
        case quickEntry
        case group(UUID)
    }

    struct Confirmation: Identifiable {
        let id = UUID()
        let message: String
        let tasks: [TaskItem]
        /// One task was added: "Show" goes to it.
        var showsReveal = false
        /// Planned for today although it's due later: "Off Plan" takes it off today's plan.
        var offersOffPlan = false
        /// What was typed: Undo puts it back in the bar (when the bar is empty), to fix and add again.
        var typed = ""

        var hasExtraButtons: Bool { showsReveal || offersOffPlan }
    }

    // MARK: - What the entry will create

    private var options: QuickParser.Options { QuickParser.Options.all.subtracting(disabled) }

    /// In page order (each subgroup after its parent) and with parents, so "@Work/Admin" finds
    /// the subgroup. The picks above the field come from the same list, so a pick files where it says.
    private var groupRefs: [QuickParser.GroupRef] {
        GroupTree.ordered(groups).map { item in
            QuickParser.GroupRef(id: item.group.uuid, name: item.group.displayName, parentID: item.group.parentUUID)
        }
    }

    /// The same test `add()` uses to tell a pasted list from one line.
    /// One draft per page: its group, the day it plans for, its tags and its prompt tell pages apart.
    private var draftKey: String {
        [defaultGroupID?.uuidString ?? "-", plansFor.map { String(Int($0.timeIntervalSince1970)) } ?? "-",
         defaultTags.joined(separator: ","), placeholder].joined(separator: "|")
    }

    private var isMultiline: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline) }

    private var liveParent: TaskItem? {
        guard let lastParent, lastParent.modelContext != nil, !lastParent.isDeleted, lastParent.deletedAt == nil else { return nil }
        return lastParent
    }

    /// Set while the text starts with "- " and there's a task to file it under.
    private var subtaskParent: TaskItem? {
        guard !subtaskOff, !isMultiline, Composer.subtaskBody(text) != nil else { return nil }
        return liveParent
    }

    /// The text read on the logical day, so "morgen" typed at 01:30 is the day after today's page.
    /// Read once per change: every chip asks for it, many times per keystroke otherwise.
    private var parsed: ParsedEntry {
        let source = subtaskParent != nil ? (Composer.subtaskBody(text) ?? text) : text
        let refs = groupRefs
        let key = ParseCache.Key(text: source, options: options.rawValue, day: app.dayStart,
                                 groups: refs.map { $0.id.uuidString + $0.name + ($0.parentID?.uuidString ?? "") }.joined())
        if parseCache.key == key, let entry = parseCache.entry { return entry }
        let entry = QuickParser.parse(source, groups: refs, options: options, now: app.dayStart)
        parseCache.key = key
        parseCache.entry = entry
        return entry
    }

    /// The last reading of the text (a reference, so filling it never redraws the view).
    final class ParseCache {
        struct Key: Equatable {
            var text: String
            var options: Int
            var day: Date
            var groups: String
        }
        var key: Key?
        var entry: ParsedEntry?
    }

    /// What the chips show. A pasted list is read line by line when it's added, so its chips
    /// show only what's picked for every line.
    private var chipEntry: ParsedEntry { isMultiline ? ParsedEntry(title: "") : parsed }

    /// The pasted lines that become tasks: ticked-off lines ("- [x] ") are left out, and the
    /// open lines under one come in a level higher, as Import reads a note (`Composer.openLines`).
    static func openLines(_ lines: [Composer.Line]) -> [Composer.Line] {
        Composer.openLines(lines)
    }

    private var effectivePriority: Priority { priorityChoice ?? chipEntry.priority }

    /// The entry with its typed day turned into the plan day or the deadline, as picked.
    private func withDateKind(_ entry: ParsedEntry) -> ParsedEntry {
        switch dateKind {
        case .plan?: entry.planningDue()
        case .deadline?: entry.dueInsteadOfPlan()
        case nil: entry
        }
    }

    /// What the chips show, with the deadline-or-plan pick applied.
    private var datedEntry: ParsedEntry { withDateKind(chipEntry) }

    /// A day typed without "bis", "until" or "plan" ("Montag", "am Freitag", "tomorrow"): the
    /// chips ask whether it's the deadline or the day to do it.
    private var asksDateKind: Bool {
        let entry = chipEntry
        return !isMultiline && dueChoice == .fromText && entry.dueIsUnclear && entry.reminderOffsets == nil
            && !disabled.contains(.dates)
    }

    private var effectiveDue: (date: Date, hasTime: Bool)? {
        switch dueChoice {
        case .fromText:
            let entry = datedEntry
            return entry.due.map { (date: $0, hasTime: entry.dueHasTime) }
        case .cleared:
            return nil
        case .date(let date):
            return (date: date, hasTime: false)
        }
    }

    /// The deadline came from words in the text (not from a pick or an "every Monday").
    private var dueFromText: Bool { dueChoice == .fromText && datedEntry.dueText != nil }

    /// The repeat came from words in the text.
    private var repeatFromText: Bool { recurrenceChoice == .fromText && chipEntry.recurrence != nil }

    /// Power Hours picked or typed (0 = explicitly none); nil leaves it to the default.
    private var chosenEstimate: Double? { estimateChoice ?? chipEntry.estimate }
    private var effectiveWITL: Bool { witlChoice ?? chipEntry.witl }
    /// What the task will get: picked or typed, else its group's trait, else the default.
    private var effectiveEstimate: Double {
        chosenEstimate ?? targetTraits.estimate ?? PowerHours.defaultForNewTasks
    }
    /// Traits of the group the task will land in.
    private var targetTraits: GroupTraits {
        let groupID = subtaskParent?.groupID ?? targetGroupID
        return app.store.traits(of: groups.first(where: { $0.uuid == groupID }))
    }

    private var effectiveRecurrence: Recurrence? {
        switch recurrenceChoice {
        case .fromText: chipEntry.recurrence
        case .never: nil
        case .set(let recurrence): recurrence
        }
    }

    /// Group chosen with the button, or the page's group.
    private var baseGroupID: UUID? {
        switch groupChoice {
        case .fromText: defaultGroupID
        case .quickEntry: nil
        case .group(let id): id
        }
    }

    private var targetGroupID: UUID? {
        if case .fromText = groupChoice, let typed = chipEntry.groupID { return typed }
        return baseGroupID
    }

    private func groupName(_ id: UUID?) -> String {
        groups.first(where: { $0.uuid == id })?.displayName ?? "Quick Entry"
    }

    // MARK: - Look and motion

    /// The accent as it's chosen in Settings, for the chips and picks that wear it.
    private var accent: Color { (AccentChoice(rawValue: accentRaw) ?? .standard).color }

    /// Everything the chips show. When it changes (a word typed, a pick made) they glide to
    /// their new state instead of jumping.
    private struct ChipsState: Equatable {
        var text: String
        var priority: Priority?
        var importance: Int?
        var due: DueChoice
        var estimate: Double?
        var recurrence: RecurrenceChoice
        var dateKind: DateKind?
        var group: GroupChoice
        var matrix: MatrixGeometry.Cell?
        var disabled: QuickParser.Options
        var subtaskOff: Bool
    }

    private var chipsState: ChipsState {
        ChipsState(text: text, priority: priorityChoice, importance: importanceChoice, due: dueChoice,
                   estimate: estimateChoice, recurrence: recurrenceChoice, dateKind: dateKind, group: groupChoice,
                   matrix: matrixChoice, disabled: disabled, subtaskOff: subtaskOff)
    }

    /// A chip that comes or goes grows in or shrinks away while the others make room.
    fileprivate static var chipTransition: AnyTransition { AnyTransition.scale(scale: 0.9).combined(with: .opacity) }

    /// What rises out of the bar (the chips, the picks, the confirmation) and sinks back into it;
    /// with Reduce Motion it only fades.
    @MainActor fileprivate static var riseTransition: AnyTransition {
        Motion.reduceMotion ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity)
    }

    // The bar's round controls (+, grid, send): full 44-point touch targets on iPhone and iPad,
    // with the bar as tall as before and the text keeping its margins; compact on the Mac.
    #if os(iOS)
    private static let handleSide: CGFloat = 44
    private static let barSpacing: CGFloat = 4
    private static let barPadding = EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
    private static let fieldInset: CGFloat = 8
    #else
    private static let handleSide: CGFloat = 28
    private static let barSpacing: CGFloat = 12
    private static let barPadding = EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
    private static let fieldInset: CGFloat = 0
    #endif

    // MARK: - Views

    var body: some View {
        VStack(spacing: 8) {
            if let confirmation {
                confirmationRow(confirmation)
                    .transition(Self.riseTransition)
            }
            if focused {
                aboveField
                    .transition(Self.riseTransition)
            }
            field
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        #if os(iOS)
        // iPhone and iPad: the toast rises above the bar (and its chips) instead of covering it.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            liftHeight = height
            app.composerHeights[liftID] = height
        }
        // Back on this page (another tab, or a page closed on top of it): the same height isn't
        // measured anew, so the last one counts again.
        .onAppear {
            if liftHeight > 0 { app.composerHeights[liftID] = liftHeight }
        }
        .onDisappear {
            app.composerHeights[liftID] = nil
            // Whatever the field reads by now: a view on its way out may not report losing
            // the cursor, and a stuck flag would keep the Task menu dimmed.
            app.composerFocused = false
        }
        // iPad at regular width: as wide as the list's lines above it, centred (see
        // `ReadableWidth`); the frosted fade below still spans the page.
        .frame(maxWidth: sizeClass == .regular ? ReadableWidth.pad : .infinity)
        .frame(maxWidth: .infinity)
        // While typing, the lines behind the chips and the field soften into a frosted fade, so
        // what floats above the keyboard reads on its own instead of on top of the list's words.
        // On iPad at regular width the frost stays all the time, down over the home indicator,
        // so no task reads through the bar or in the gap below it.
        .background(alignment: .bottom) {
            if focused || confirmation != nil || sizeClass == .regular {
                // Fully frosted from just above the chips down, so no line of the list
                // reads between them; only the short stretch above fades out.
                Rectangle()
                    .fill(.regularMaterial)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                    .padding(.top, -20)
                    // iPad: down over the home indicator. Not on iPhone, where the tab bar is there.
                    .ignoresSafeArea(.container, edges: sizeClass == .regular ? Edge.Set.bottom : [])
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        #endif
        #if os(macOS)
        // As wide as the list above it, not the whole window.
        .frame(maxWidth: 920)
        .frame(maxWidth: .infinity)
        // Always on a frosted fade: the list's lines soften just above the bar, and none reads
        // through it or in the gap below it at the window's edge.
        .background(alignment: .bottom) {
            Rectangle()
                .fill(.regularMaterial)
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .padding(.top, -20)
                .ignoresSafeArea(.container, edges: .bottom)
                .allowsHitTesting(false)
        }
        #endif
        // The send button pops in with the first letter; the chips rise with the keyboard; the
        // confirmation slides up from behind them.
        .animation(Motion.resolved(Motion.tap), value: text.isEmpty)
        .animation(Motion.resolved(Motion.layout), value: focused)
        .animation(Motion.resolved(Motion.layout), value: confirmation?.id)
        .onChange(of: app.wantsQuickEntryFocus) { _, wants in
            if wants { focusNow() }
        }
        .onAppear {
            // Back on this page: what was being typed here is still there.
            if text.isEmpty, let draft = app.composerDrafts[draftKey] { text = draft }
            if text.isEmpty, let demo = app.composerDemoText {
                text = demo
                app.composerDemoText = nil
            }
            if app.wantsQuickEntryFocus { focusNow() }
        }
        .onChange(of: focused) { _, isFocused in
            app.composerFocused = isFocused
            if !isFocused && text.isEmpty { groupChoice = .fromText }
            #if os(macOS)
            if !isFocused { lastAddedRowID = nil }
            #elseif os(iOS)
            if !isFocused { keyPicking = false }
            #endif
        }
        .alert("Estimate", isPresented: $showCustomEstimate) {
            TextField("Power Hours, e.g. 1,5", text: $customEstimateText)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
            Button("Set") {
                if let value = PowerHours.parse(customEstimateText) {
                    estimateChoice = value
                    if addsAfterEstimate { add() }
                }
                customEstimateText = ""
                addsAfterEstimate = false
            }
            Button("Cancel", role: .cancel) {
                customEstimateText = ""
                addsAfterEstimate = false
            }
        } message: {
            Text("1 PH = 50 minutes of focused work.")
        }
        .onChange(of: text) { oldValue, newValue in
            app.composerDrafts[draftKey] = newValue.isEmpty ? nil : newValue
            #if os(macOS)
            if oldValue.isEmpty && !newValue.isEmpty { lastAddedRowID = nil }
            #endif
            if newValue.isEmpty {
                disabled = []
                subtaskOff = false
                dateKind = nil
            }
            // Each letter typed ranks the picks anew: the best one is highlighted again.
            highlight = 0
            if suggestionsHiddenFor != newValue { suggestionsHiddenFor = nil }
            // Return in the multi-line field arrives as a line break (wherever the cursor was).
            // A paste that ends in one isn't Return: it waits to be added like any other text.
            if let before = Composer.returnTyped(old: oldValue, new: newValue) {
                text = before
                returnPressed()
            } else if newValue.last?.isNewline == true, !(oldValue.last?.isNewline ?? false) {
                // A word autocorrected as Return was typed changes a little more than the break.
                let typed = newValue.count - oldValue.count <= 3
                text = String(newValue.reversed().drop { $0.isNewline }.reversed())
                if typed { returnPressed() }
            }
        }
    }

    private var field: some View {
        HStack(spacing: Self.barSpacing) {
            insertHandle
            TextField(placeholder, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .theoFont(.body)
                .lineLimit(1...5)
                .padding(.vertical, Self.fieldInset)
                .focused($focused)
                .onSubmit(returnPressed)
                #if os(iOS)
                .submitLabel(.done)
                #endif
                // While the @group / #tag picks show: ↓ ↑ move, Tab or Return take one, Esc hides
                // them (on iPad from a hardware keyboard; the on-screen one sends no key presses).
                .onKeyPress(.downArrow) { moveHighlight(by: 1) }
                .onKeyPress(.upArrow) { moveHighlight(by: -1) }
                .onKeyPress(.tab, phases: .down) { press in acceptHighlighted(press, isReturn: false) }
                .onKeyPress(.return, phases: .down) { press in acceptHighlighted(press, isReturn: true) }
                .onKeyPress(.escape) { hideSuggestions() }
                #if os(iOS)
                // A key from a hardware keyboard: from now on the best pick is highlighted, so
                // Return on "#bi" takes #bills instead of making a new tag "bi".
                .onKeyPress(phases: .down) { _ in
                    if !keyPicking { keyPicking = true }
                    return .ignored
                }
                #endif
            matrixHandle
            if !text.isEmpty {
                sendButton
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(Self.barPadding)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 24))
    }

    /// Tap adds; hold and point at a value on the arc picks the Power Hours, letting go adds
    /// with them.
    private var sendButton: some View {
        HoldSlidePicker(options: Self.estimateOptions, title: "Power Hours", onTap: add) { index in
            pickEstimate(index)
        } label: {
            Image(systemName: "arrow.up.circle.fill")
                .theoFont(.title2)
                // Capped as the + and the grid are, so the typed words keep the bar's width.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .foregroundStyle(.tint)
                .frame(minWidth: Self.handleSide, minHeight: Self.handleSide)
                .modifier(ComposerHoverFill(shape: Circle()))
        }
        .accessibilityLabel(isMultiline ? "Add \(Self.openLines(Composer.lines(text)).count) Tasks" : "Add Task")
        .accessibilityHint("Adds the task; its actions add it with Power Hours")
        .accessibilityAddTraits(.isButton)
        // The hold and slide for VoiceOver, Switch Control and Voice Control: the first presets
        // as actions.
        .accessibilityActions {
            ForEach(Array(PowerHours.presets.prefix(4)), id: \.self) { value in
                Button("Add with " + PowerHours.spoken(PowerHours.format(value))) {
                    estimateChoice = value
                    add()
                }
            }
        }
        .help("Add · hold and slide to set the Power Hours")
    }

    /// While an `@group` or `#tag` is typed, the picks for it take the chips' place: they rise
    /// out of the field as the word starts and sink back into it once it's picked or finished,
    /// while the chips fade out and back in.
    private var aboveField: some View {
        let items = suggestions
        let picking = !items.isEmpty
        return ZStack(alignment: .leading) {
            if picking {
                ComposerSuggestionStrip(items: items, highlightedID: highlightedID(in: items), accent: accent) { item in
                    accept(item)
                }
                .transition(Self.riseTransition)
            } else {
                controls
                    .transition(.opacity)
            }
        }
        .animation(Motion.resolved(Motion.tap), value: picking)
    }

    // MARK: - @group and #tag picks

    /// What the strip above the field offers for the `@group` or `#tag` being typed (up to 6).
    private var suggestions: [ComposerSuggestion] {
        guard focused, suggestionsHiddenFor != text, let token = TokenCompletion.activeToken(in: text) else {
            tagCountCache.counts = nil
            return []
        }
        switch token.kind {
        case .group:
            tagCountCache.counts = nil
            // A "- " subtask goes under its parent, whatever group is typed.
            return subtaskParent == nil ? groupSuggestions(token.prefix) : []
        case .tag:
            return tagSuggestions(token.prefix)
        }
    }

    /// Groups with their icon in their colour and their path ("Work › Admin"); switched-off
    /// ones dimmed.
    private func groupSuggestions(_ query: String) -> [ComposerSuggestion] {
        let off = GroupTree.inactiveIDs(groups)
        let matches = TokenCompletion.groups(matching: query, in: groupRefs)
        return matches.compactMap { match -> ComposerSuggestion? in
            guard let group = groups.first(where: { $0.uuid == match.id }) else { return nil }
            return ComposerSuggestion(
                id: "g-" + group.uuid.uuidString,
                title: match.path.joined(separator: " › "),
                insertion: match.insertion,
                color: group.color.color,
                symbol: group.symbol,
                isGroup: true,
                count: nil,
                dimmed: off.contains(group.uuid)
            )
        }
    }

    /// The open tasks' tag counts, read once per `#tag` word instead of on every keystroke and
    /// redraw (a reference, so filling it never redraws the view). Let go of when no `#tag` is
    /// being typed.
    final class TagCountCache {
        var counts: [String: Int]?
    }

    /// Tags of the open tasks, with how many have each.
    private func tagSuggestions(_ query: String) -> [ComposerSuggestion] {
        let counts: [String: Int]
        if let known = tagCountCache.counts {
            counts = known
        } else {
            let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
            let openTasks = (try? app.store.context.fetch(descriptor)) ?? []
            counts = TokenCompletion.tagCounts(openTasks.map { $0.tags })
            tagCountCache.counts = counts
        }
        return TokenCompletion.tags(matching: query, counts: counts).map { found in
            ComposerSuggestion(
                id: "t-" + found.tag,
                title: "#" + found.tag,
                insertion: found.insertion,
                color: TheoColor.forTag(found.tag).color,
                symbol: nil,
                isGroup: false,
                count: found.count,
                dimmed: false
            )
        }
    }

    /// The pick Tab or Return takes: on the Mac always one; on iPhone and iPad only while keys
    /// come from a hardware keyboard (`keyPicking`).
    private func highlightedID(in items: [ComposerSuggestion]) -> String? {
        #if os(iOS)
        guard keyPicking else { return nil }
        #endif
        guard !items.isEmpty else { return nil }
        return items[min(max(highlight, 0), items.count - 1)].id
    }

    /// Puts the pick in place of the word being typed ("@wo" → "@Work/Admin ") and keeps typing.
    private func accept(_ item: ComposerSuggestion) {
        text = TokenCompletion.complete(text, with: item.insertion)
        if item.isGroup {
            // A group picked here wins over one chosen on the group chip.
            disabled.remove(.group)
            groupChoice = .fromText
        } else {
            disabled.remove(.tags)
        }
        highlight = 0
        focused = true
    }

    /// ↓ / ↑ move the highlight through the picks (and round again).
    private func moveHighlight(by step: Int) -> KeyPress.Result {
        let count = suggestions.count
        guard count > 0 else {
            #if os(iOS)
            // ↑ in the empty bar (a keyboard's): into the list's last line, as in Notes.
            if step < 0 && text.isEmpty {
                app.requestLineCursor(first: false)
                return .handled
            }
            #endif
            return .ignored
        }
        #if os(iOS)
        // The first arrow shows the highlight, on the best pick.
        if !keyPicking {
            keyPicking = true
            highlight = 0
            return .handled
        }
        #endif
        let current = min(max(highlight, 0), count - 1)
        highlight = (current + step + count) % count
        return .handled
    }

    /// Tab or Return take the highlighted pick while the strip shows. Return adds the task as
    /// always when there's no strip, when the word is typed in full already ("@home" for Home),
    /// or with ⇧, ⌥, ⌘ or ⌃ held.
    private func acceptHighlighted(_ press: KeyPress, isReturn: Bool) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.shift, .option, .command, .control]) else { return .ignored }
        let items = suggestions
        #if os(iOS)
        // Tab takes the best pick even before anything showed the highlight, as on the Mac.
        if !isReturn && !keyPicking, let first = items.first {
            keyPicking = true
            accept(first)
            return .handled
        }
        #endif
        guard let id = highlightedID(in: items), let item = items.first(where: { $0.id == id }) else { return .ignored }
        if isReturn && TokenCompletion.isTyped(item.insertion, in: text) { return .ignored }
        accept(item)
        return .handled
    }

    /// Esc hides the picks until the text changes.
    private func hideSuggestions() -> KeyPress.Result {
        // Nothing to hide: Esc leaves the bar, as everywhere on the Mac (and in a line on iPad).
        guard !suggestions.isEmpty else {
            guard focused else { return .ignored }
            #if os(macOS)
            // The task just added is what the next key acts on, as Esc in a line selects that
            // line. One not on this page (typed @Other) leaves the list to pick its first line.
            if let added = lastAddedRowID { app.selectedRowIDs = [added] }
            lastAddedRowID = nil
            #endif
            focused = false
            #if os(macOS)
            // The keys go back to the list (as Esc in a line does): ↑ ↓, Space and Return work
            // at once, without a click on the list first.
            app.wantsListFocus = true
            #endif
            return .handled
        }
        suggestionsHiddenFor = text
        return .handled
    }

    /// One-tap priority, deadline, group and subtask, plus what was understood from the text.
    /// As words are typed or picks made, the chips glide to their new state: new ones grow in,
    /// the others make room.
    private var controls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            // One glass for all chips: they're drawn together, and a chip that comes or goes
            // flows out of its neighbour instead of popping in on its own.
            GlassEffectContainer(spacing: 4) {
                chipRow
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .animation(Motion.resolved(Motion.tap), value: chipsState)
        }
        .scrollClipDisabled()
    }

    /// A day understood from the words (and the Deadline | Plan question with it) leads the
    /// row, so it's in sight right where the eye is instead of past the idle chips' edge.
    private var datesLead: Bool {
        !isMultiline && (dueFromText || datedEntry.plannedDay != nil)
    }

    private var chipRow: some View {
        let entry = chipEntry
        let lineCount: Int = isMultiline ? Self.openLines(Composer.lines(text)).count : 0
        let datesLead = self.datesLead
        return HStack(spacing: 8) {
            if datesLead {
                dateChips
            }
            if isMultiline {
                if let steps = typedSteps {
                    chipLabel(steps == 1 ? "1 subtask" : "\(steps) subtasks", symbol: "list.bullet.indent", color: accent, active: true,
                              colorsTitle: false, number: Double(steps))
                        .transition(Self.chipTransition)
                } else {
                    chipLabel("\(lineCount) tasks", symbol: "list.bullet.indent", color: accent, active: true, colorsTitle: false, number: Double(lineCount))
                        .transition(Self.chipTransition)
                }
            } else {
                subtaskChip
                stepsChip
            }
            priorityChip
            if !datesLead {
                dateChips
            }
            estimateChip
            if effectiveDue != nil || effectiveRecurrence != nil {
                repeatChip
                    .transition(Self.chipTransition)
            }
            if let matrixChoice {
                removableChip(MatrixGeometry.describe(matrixChoice), symbol: "square.grid.3x3.fill", color: accent, colorsTitle: false) {
                    self.matrixChoice = nil
                }
                .transition(Self.chipTransition)
            }
            if subtaskParent == nil {
                groupChip
                    .transition(Self.chipTransition)
            }
            if entry.ongoing {
                removableChip("Ongoing", symbol: "infinity", color: Tint.ongoing) { disabled.insert(.ongoing) }
                    .transition(Self.chipTransition)
            }
            // "erinnere mich 30 min vorher", "remind me": a reminder at (or before) the deadline.
            if let offsets = entry.reminderOffsets, !offsets.isEmpty {
                removableChip(Reminders.describe(offsets: offsets), symbol: "bell.fill", color: Tint.deadline, colorsTitle: false) {
                    disabled.insert(.reminders)
                }
                .transition(Self.chipTransition)
            }
            if !isMultiline {
                descriptionChip(hasNotes: !entry.notes.isEmpty)
                    .transition(Self.chipTransition)
            }
            ForEach(entry.tags, id: \.self) { tag in
                removableChip("#" + tag, color: TheoColor.forTag(tag).color) { disabled.insert(.tags) }
                    .transition(Self.chipTransition)
            }
            if text.isEmpty {
                Text(liveParent == nil ? "Try “plan Friday !! #home”" : "Start with “- ” for a subtask")
                    .theoFont(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 6)
                    .transition(.opacity)
            }
        }
    }

    /// The plan day ("plan Monday → Mon 16 Nov"), the deadline, and for a day typed alone the
    /// question which of the two it is, right next to its words.
    @ViewBuilder
    private var dateChips: some View {
        let entry = datedEntry
        if let day = entry.plannedDay {
            planChip(day: day, words: entry.planText)
                .transition(Self.chipTransition)
        }
        // While a day typed alone is the plan day, the deadline waits behind the question.
        if !(asksDateKind && entry.plannedDay != nil) {
            HStack(spacing: 2) {
                dueChip
                if dueFromText {
                    notADateButton(entry.dueText ?? "")
                        .transition(Self.chipTransition)
                }
            }
            .transition(Self.chipTransition)
        }
        if asksDateKind {
            dateKindToggle(isPlan: entry.plannedDay != nil)
                .transition(Self.chipTransition)
        }
    }

    /// "plan Montag → Mon 16 Nov": on that day's plan. Its menu turns it into the deadline or
    /// gives the words back to the title.
    private func planChip(day: Date, words: String?) -> some View {
        let isToday = DateText.dayDelta(day, today: app.dayStart) == 0
        let shownDay = isToday ? "Today" : DateText.shortDay(day)
        let title = words.map { ($0.count > 28 ? String($0.prefix(27)) + "…" : $0) + " → " + shownDay } ?? "Plan " + shownDay
        return Menu {
            Button {
                dateKind = .deadline
            } label: {
                Label("Make It the Deadline", systemImage: "calendar")
            }
            Divider()
            Button(role: .destructive) {
                // Words read as a plan day go back into the title; a day picked as Plan goes back
                // to being the deadline.
                if chipEntry.plannedDay != nil {
                    disabled.insert(.plans)
                } else {
                    dateKind = .deadline
                }
            } label: {
                Label("Not Planned", systemImage: "xmark.circle")
            }
        } label: {
            chipLabel(title, symbol: "sun.max.fill", color: isToday ? Tint.today : Tint.planned, active: true)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Planned for \(shownDay)")
    }

    /// Deadline | Plan, for a day typed alone. The picked side slides under the finger.
    private func dateKindToggle(isPlan: Bool) -> some View {
        HStack(spacing: 0) {
            kindSegment("Deadline", symbol: "calendar", color: Tint.deadline, selected: !isPlan) { dateKind = .deadline }
            kindSegment("Plan", symbol: "sun.max.fill", color: Tint.planned, selected: isPlan) { dateKind = .plan }
        }
        .padding(2)
        .glassEffect(.regular, in: .capsule)
        .sensoryFeedback(.selection, trigger: isPlan)
        .animation(Motion.resolved(Motion.tap), value: isPlan)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Deadline or plan day")
    }

    private func kindSegment(_ title: String, symbol: String, color: Color, selected: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .imageScale(.small)
                Text(title)
            }
            .theoFont(.caption, weight: .semibold)
            .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background {
                if selected {
                    Capsule(style: .continuous)
                        .fill(color.gradient)
                        .matchedGeometryEffect(id: "kind", in: kindSpace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The deadline chip is a menu, so the × that gives the date's words back to the title sits
    /// next to it.
    private func notADateButton(_ words: String) -> some View {
        Button {
            disabled.formUnion([.dates, .exactDates])
        } label: {
            Image(systemName: "xmark.circle.fill")
                .imageScale(.medium)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
                .frame(minWidth: 24, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Not a date")
        .accessibilityHint("Keeps “\(words)” in the title")
        .help("Not a date: keeps the words in the title")
    }

    /// A description in one tap: everything after " // " goes there. Lit once there is one.
    private func descriptionChip(hasNotes: Bool) -> some View {
        Button {
            if !text.contains(" // ") {
                text = text.trimmingCharacters(in: .whitespaces) + " // "
            }
            focused = true
        } label: {
            chipLabel("Description", symbol: "text.alignleft", color: accent, active: hasNotes, colorsTitle: false)
        }
        .buttonStyle(.plain)
        .accessibilityValue(hasNotes ? "Added" : "")
        .accessibilityHint("Adds “ // ” to the text; what you type after it becomes the description")
    }

    /// For one task typed with its steps below it: how many steps (nil for a pasted list).
    private var typedSteps: Int? {
        let lines = Self.openLines(Composer.lines(text))
        guard lines.count >= 1, lines[0].level == 0, !lines.dropFirst().contains(where: { $0.level == 0 }) else { return nil }
        return lines.count - 1
    }

    /// Starts the task's subtasks right below it, in the same entry.
    @ViewBuilder
    private var stepsChip: some View {
        if subtaskParent == nil, !text.trimmingCharacters(in: .whitespaces).isEmpty {
            Button {
                text = Composer.startingSteps(text)
                focused = true
            } label: {
                chipLabel("Subtasks", symbol: "list.bullet.indent", color: accent, active: false, colorsTitle: false)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Adds lines for subtasks below the task. Return starts the next one, Return on an empty one adds everything.")
            .help("Add subtasks below: Return for the next one, Return on an empty one adds everything")
            .transition(Self.chipTransition)
        }
    }

    @ViewBuilder
    private var subtaskChip: some View {
        if let parent = subtaskParent {
            Button {
                subtaskOff = true
            } label: {
                chipLabel("Under “\(parent.trimmedTitle)”", symbol: "arrow.turn.down.right", color: accent, active: true, removable: true,
                          colorsTitle: false)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Adds it as a normal task instead")
            .transition(Self.chipTransition)
        } else if let parent = liveParent, Composer.subtaskBody(text) == nil {
            Button {
                subtaskOff = false
                text = "- " + text
            } label: {
                chipLabel("Under “\(parent.trimmedTitle)”", symbol: "arrow.turn.down.right", color: accent, active: false)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Adds it under “\(parent.trimmedTitle)”")
            .transition(Self.chipTransition)
        }
    }

    /// Tap steps through ! / !! / !!!; hold and slide picks an importance level 1–10.
    private var priorityChip: some View {
        let level = effectivePriority
        let title: String
        if let importanceChoice {
            title = "Importance \(importanceChoice)"
        } else {
            title = level == .normal ? "Priority" : level.marks
        }
        return HoldSlidePicker(options: (1...Matrix.levels).map(String.init), title: "Importance") {
            importanceChoice = nil
            priorityChoice = level.next
        } onPick: { index in
            importanceChoice = index + 1
        } label: {
            chipLabel(title, symbol: level == .normal && importanceChoice == nil ? "exclamationmark" : nil,
                      color: importanceChoice.map { Matrix.priority(forImportance: Matrix.importance(forLevel: $0)).color } ?? level.color,
                      active: level != .normal || importanceChoice != nil)
        }
        .accessibilityLabel("Priority")
        .accessibilityValue(importanceChoice.map { "Importance \($0)" } ?? level.title)
        .accessibilityHint("Raises the priority; adjust for an importance from 1 to 10")
        // Swipe up or down (VoiceOver) steps the importance, as holding and sliding does.
        .accessibilityAdjustableAction { direction in adjustImportance(direction, from: level) }
    }

    /// One importance level up or down from the one picked, or from the priority's own level.
    private func adjustImportance(_ direction: AccessibilityAdjustmentDirection, from level: Priority) {
        let current = importanceChoice ?? Matrix.level(forImportance: Matrix.importance(for: level, current: Matrix.defaultImportance))
        switch direction {
        case .increment: importanceChoice = min(Matrix.levels, current + 1)
        case .decrement: importanceChoice = max(1, current - 1)
        @unknown default: break
        }
    }

    static let estimateOptions = PowerHours.presets.map { PowerHours.number($0) } + ["Custom…"]

    private func pickEstimate(_ index: Int) {
        guard index < PowerHours.presets.count else {
            addsAfterEstimate = true
            showCustomEstimate = true
            return
        }
        estimateChoice = PowerHours.presets[index]
        add()
    }

    /// Drag the + up between two tasks to add one right there (what's typed, or an empty line to
    /// type into). It moves at once, no hold needed; a ghost follows the finger while a faint +
    /// waits in the bar, and the + bounces back once the line is in. A tap just starts typing.
    private var insertHandle: some View {
        let carrying = app.insertDragLocation != nil
        return insertGlyph(carrying: carrying)
            .frame(minWidth: Self.handleSide, minHeight: Self.handleSide)
            .modifier(ComposerHoverFill(shape: Circle()))
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .highPriorityGesture(insertDrag)
            // A light tap as the + is picked up, and another as it lands between two tasks.
            .sensoryFeedback(.impact(weight: .light), trigger: carrying) { _, new in new }
            .sensoryFeedback(.impact(weight: .light), trigger: insertDrops)
            .accessibilityLabel("New task")
            .accessibilityHint("Drag up between two tasks to add one there")
            .help("Drag between two tasks to add one there")
    }

    /// The + (an arrow while a "- " subtask is typed, morphing between the two). While it's out
    /// with the finger only a faint one stays behind; it bounces with every task added.
    private func insertGlyph(carrying: Bool) -> some View {
        let isSubtask = subtaskParent != nil
        let animation = Motion.resolved(Motion.tap)
        return Image(systemName: isSubtask ? "arrow.turn.down.right" : "plus.circle.fill")
            .theoFont(.title2)
            .foregroundStyle(.tint)
            .contentTransition(.symbolEffect(.replace))
            .symbolEffect(.bounce, value: addedCount + insertDrops)
            .opacity(carrying ? 0.3 : 1)
            .scaleEffect(carrying ? 0.8 : 1)
            .animation(animation, value: carrying)
            .animation(animation, value: isSubtask)
            // Past the first accessibility size the + kept growing and squeezed what's typed
            // into a narrow column, broken mid-word ("Mon-day").
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    #if os(iOS)
    private static let dragThreshold: CGFloat = 14
    #else
    private static let dragThreshold: CGFloat = 6
    #endif
    /// How far above where it started the + has to be let go to add a line.
    private static let dropLift: CGFloat = 36

    /// The + travelling with the finger over a list (see `insertHandle`).
    private var insertDrag: some Gesture {
        DragGesture(minimumDistance: Self.dragThreshold, coordinateSpace: .global)
            .onChanged { drag in
                if app.insertDragLocation == nil {
                    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    app.insertDragTitle = isMultiline ? "" : (typed.isEmpty ? "" : dragEntry.title)
                }
                app.insertDragLocation = drag.location
            }
            .onEnded { drag in
                app.insertDragLocation = nil
                // Let go on (or just above) the bar: nothing is added. A tap that wobbled a
                // little isn't a drag at all.
                guard drag.translation.height < -Self.dropLift else { return }
                dropBetween(at: drag.location)
            }
    }

    /// What the dragged + carries: the text read without "@group" (where it's dropped decides
    /// the group, so a typed "@home" stays in the title) plus the picks from the chips. A held
    /// importance travels as its priority band, a matrix cell as its band and deadline.
    private var dragEntry: ParsedEntry {
        let source = Composer.subtaskBody(text) ?? text
        var entry = withDateKind(QuickParser.parse(source, groups: groupRefs, options: options.subtracting(.group), now: app.dayStart))
        entry.groupID = nil
        entry.groupName = nil
        entry.tags += defaultTags.filter { !entry.tags.contains($0) }
        if let priorityChoice { entry.priority = priorityChoice }
        switch dueChoice {
        case .fromText:
            break
        case .cleared:
            entry.due = nil
            entry.dueHasTime = false
        case .date(let date):
            entry.due = date
            entry.dueHasTime = false
        }
        if let estimateChoice { entry.estimate = estimateChoice }
        switch recurrenceChoice {
        case .fromText: break
        case .never: entry.recurrence = nil
        case .set(let recurrence): entry.recurrence = recurrence
        }
        if let matrixChoice {
            entry.priority = Matrix.priority(forImportance: Matrix.importance(forLevel: matrixChoice.level))
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: app.dayStart)
            entry.due = matrixChoice.days.map { calendar.date(byAdding: .day, value: $0, to: today) ?? today }
            entry.dueHasTime = false
        } else if let importanceChoice {
            entry.priority = Matrix.priority(forImportance: Matrix.importance(forLevel: importanceChoice))
        }
        return entry
    }

    private func dropBetween(at location: CGPoint) {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let entry: ParsedEntry? = !typed.isEmpty && !isMultiline ? dragEntry : nil
        guard app.insertHandler?(location, entry) == true else { return }
        insertDrops += 1
        if entry != nil {
            text = ""
            resetChoices()
        }
    }

    private var dueChip: some View {
        let due = effectiveDue
        // What Voice Control answers to: the day the chip shows ("Tomorrow"), then its name.
        let spokenDay: String = due.map { DateText.due($0.date, hasTime: $0.hasTime, today: app.dayStart) } ?? "Date"
        return Menu {
            ForEach(QuickDate.allCases) { quick in
                Button {
                    dueChoice = .date(quick.date(from: app.dayStart))
                } label: {
                    Label(quick.title, systemImage: quick.symbol)
                }
            }
            if let due, dueFromText, !due.hasTime, datedEntry.plannedDay == nil {
                Divider()
                Button {
                    dateKind = .plan
                } label: {
                    Label("Plan for That Day Instead", systemImage: "sun.max")
                }
            }
            if due != nil {
                Divider()
                Button(role: .destructive) {
                    // A date read from the text gives its words back to the title.
                    if dueFromText {
                        disabled.formUnion([.dates, .exactDates])
                    } else {
                        dueChoice = .cleared
                    }
                } label: {
                    Label("No Deadline", systemImage: "calendar.badge.minus")
                }
            }
        } label: {
            chipLabel(dueTitle, symbol: "calendar", color: Tint.deadline, active: due != nil)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Deadline")
        // What the chip shows ("bis Freitag, Fri 13 Nov"), so what the words were read as can be
        // checked before adding.
        .accessibilityValue(due == nil ? "None" : dueTitle.replacingOccurrences(of: "→", with: ","))
        .accessibilityInputLabels([Text(spokenDay), Text("Deadline")])
    }

    /// "Date", "Tomorrow", or for a date read from the text the words it took and the day they
    /// mean: "bis Freitag → Fri 13 Nov".
    private var dueTitle: String {
        guard let due = effectiveDue else { return "Date" }
        guard dueFromText, let words = datedEntry.dueText else {
            return DateText.due(due.date, hasTime: due.hasTime, today: app.dayStart)
        }
        let shown = words.count > 28 ? String(words.prefix(27)) + "…" : words
        var day = DateText.shortDay(due.date)
        if due.hasTime { day += " " + due.date.formatted(date: .omitted, time: .shortened) }
        return "\(shown) → \(day)"
    }

    private var groupChip: some View {
        let id = targetGroupID
        let group = groups.first { $0.uuid == id }
        return Menu {
            Button {
                groupChoice = .quickEntry
                disabled.insert(.group)
            } label: {
                Label("Quick Entry", systemImage: "tray.and.arrow.down")
            }
            ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                Button {
                    groupChoice = .group(item.group.uuid)
                    disabled.insert(.group)
                } label: {
                    Label(GroupTree.path(of: item.group, in: groups), systemImage: item.group.symbol)
                }
            }
        } label: {
            // The group's colour on its icon; its name stays in the chip's text colour.
            chipLabel(
                groupName(id),
                symbol: group?.symbol ?? "tray.and.arrow.down",
                color: group?.color.color ?? .secondary,
                active: id != defaultGroupID,
                colorsTitle: false
            )
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Group")
        .accessibilityValue(groupName(id))
        .accessibilityInputLabels([Text(groupName(id)), Text("Group")])
    }

    private var estimateChip: some View {
        let value = effectiveEstimate
        return Menu {
            ForEach(PowerHours.presets, id: \.self) { preset in
                Button {
                    estimateChoice = preset
                } label: {
                    Label(PowerHours.format(preset), systemImage: preset == value ? "checkmark" : "timer")
                }
            }
            Button {
                // Only picks the amount (an earlier Custom… from the arc may not have been answered).
                addsAfterEstimate = false
                showCustomEstimate = true
            } label: {
                Label("Custom…", systemImage: "slider.horizontal.3")
            }
            Divider()
            Toggle(isOn: Binding(get: { effectiveWITL }, set: { witlChoice = $0 })) {
                Label("WITL (During Tutoring)", systemImage: "graduationcap")
            }
            if value > 0 {
                Divider()
                Button(role: .destructive) {
                    estimateChoice = 0
                } label: {
                    Label("No Estimate", systemImage: "xmark.circle")
                }
            }
        } label: {
            // The default shows dimmed; a picked or typed estimate in colour. The number rolls.
            let witl = effectiveWITL && value > 0
            chipLabel(value > 0 ? PowerHours.format(value, witl: witl) : "No PH", symbol: witl ? "graduationcap.fill" : "timer",
                      color: witl ? Tint.witl : Tint.powerHours,
                      active: (chosenEstimate != nil || witl) && value > 0, number: value)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Estimate in Power Hours")
        .accessibilityValue(value > 0 ? PowerHours.spoken(PowerHours.format(value, witl: effectiveWITL)) : "None")
        .accessibilityInputLabels([Text("Power Hours"), Text("Estimate")])
    }

    private var repeatChip: some View {
        let recurrence = effectiveRecurrence
        return Menu {
            ForEach(Recurrence.common, id: \.self) { option in
                Button {
                    recurrenceChoice = .set(option)
                } label: {
                    Label(option.title, systemImage: option == recurrence ? "checkmark" : "repeat")
                }
            }
            if recurrence != nil {
                Divider()
                Button(role: .destructive) {
                    // A repeat read from the text gives its words back to the title.
                    if repeatFromText {
                        disabled.insert(.recurrence)
                    } else {
                        recurrenceChoice = .never
                    }
                } label: {
                    Label("Don't Repeat", systemImage: "xmark.circle")
                }
            }
        } label: {
            chipLabel(recurrence.map { $0.title(firstDue: effectiveDue?.date) } ?? "Repeat", symbol: "repeat", color: .indigo, active: recurrence != nil)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Repeat")
        .accessibilityValue(recurrence.map { $0.title(firstDue: effectiveDue?.date) } ?? "Never")
    }

    /// Drag it onto the full-screen grid; tapping only explains it, so it never gets in the way.
    /// Once a cell is picked it fills in the accent.
    private var matrixHandle: some View {
        let lifted: Bool = app.matrixDrag != nil
        return matrixGlyph
            .frame(width: Self.handleSide, height: Self.handleSide)
            .modifier(ComposerHoverFill(shape: Circle()))
            .contentShape(Rectangle())
            .gesture(matrixHandleDrag)
            .onTapGesture {
                app.show("Drag the grid handle to set when it's due and how important it is", symbol: "square.grid.3x3")
            }
            // A light tap as the task is picked up onto the grid, like the +.
            .sensoryFeedback(.impact(weight: .light), trigger: lifted) { _, new in new }
            .accessibilityLabel("Urgency and importance")
            .accessibilityHint("Drag onto the grid to set the deadline and importance")
            // Drag only: VoiceOver sets both with the Deadline chip and the adjustable Priority chip.
            .accessibilityHidden(true)
            .help("Drag onto the grid to set when it's due and how important it is")
    }

    private var matrixGlyph: some View {
        let placed = matrixChoice != nil
        let style: AnyShapeStyle = placed ? AnyShapeStyle(TintShapeStyle.tint) : AnyShapeStyle(HierarchicalShapeStyle.secondary)
        return Image(systemName: placed ? "square.grid.3x3.fill" : "square.grid.3x3")
            .theoFont(.body, weight: .medium)
            .foregroundStyle(style)
            .contentTransition(.symbolEffect(.replace))
            .animation(Motion.resolved(Motion.tap), value: placed)
            // Capped as the + is (see `insertGlyph`).
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// The task travelling with the finger onto the grid (see `matrixHandle`).
    private var matrixHandleDrag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                let title = parsed.title.trimmingCharacters(in: .whitespaces)
                app.matrixDrag = MatrixDrag(title: title, location: value.location)
            }
            .onEnded { value in
                dropOnMatrix(at: value.location)
            }
    }

    private func dropOnMatrix(at location: CGPoint) {
        let frame = app.matrixCanvasFrame
        app.matrixDrag = nil
        guard frame.width > 0, frame.contains(location) else { return }
        matrixChoice = MatrixGeometry.cell(at: CGPoint(x: location.x - frame.minX, y: location.y - frame.minY), in: frame.size)
        // Dropping a typed task files it right away; without text it sets up the next one.
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { add() }
    }

    private func removableChip(_ title: String, symbol: String? = nil, color: Color, colorsTitle: Bool = true,
                               onRemove: @escaping () -> Void) -> some View {
        Button(action: onRemove) {
            chipLabel(title, symbol: symbol, color: color, active: true, removable: true, colorsTitle: colorsTitle)
        }
        .buttonStyle(.plain)
    }

    /// A chip: a small glass capsule. Picked or read from the text, it wears the colour of what
    /// it means; otherwise it stays grey. A group's colour, and the accent (which can be a light
    /// yellow), go only on the icon and the glass (`colorsTitle: false`), so the words stay in
    /// the text colour. With `number`, the value in its title rolls when it changes; other titles
    /// cross-fade.
    private func chipLabel(_ title: String, symbol: String?, color: Color, active: Bool, removable: Bool = false,
                           colorsTitle: Bool = true, number: Double? = nil) -> some View {
        let glass: Glass = active ? Glass.regular.tint(color.opacity(0.15)).interactive() : Glass.regular.interactive()
        let ink: AnyShapeStyle = active ? AnyShapeStyle(color) : AnyShapeStyle(HierarchicalShapeStyle.secondary)
        let titleInk: AnyShapeStyle = active && !colorsTitle ? AnyShapeStyle(HierarchicalShapeStyle.primary) : ink
        let change: ContentTransition = number.map { ContentTransition.numericText(value: $0) } ?? .opacity
        return HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
                    .foregroundStyle(ink)
            }
            Text(title)
                .lineLimit(1)
                .foregroundStyle(titleInk)
                .contentTransition(change)
            if removable {
                Image(systemName: "xmark")
                    .imageScale(.small)
                    .foregroundStyle(titleInk)
                    .opacity(0.6)
            }
        }
        .theoFont(.caption, weight: .semibold)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .modifier(ComposerHoverFill(shape: Capsule()))
        .glassEffect(glass, in: .capsule)
    }

    /// "Added to Work · due Friday" with Undo (and Show, Off Plan). It slides up from behind the
    /// chips; while it's up, each new add bounces its check and cross-fades the words.
    private func confirmationRow(_ confirmation: Confirmation) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.tint)
                .symbolEffect(.bounce, value: confirmation.id)
            Text(confirmation.message)
                .theoFont(.footnote, weight: .medium)
                .lineLimit(2)
                .contentTransition(.opacity)
            Spacer(minLength: 4)
            confirmationButtons(confirmation)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private func confirmationButtons(_ confirmation: Confirmation) -> some View {
        HStack(spacing: 12) {
            if confirmation.offersOffPlan, let task = confirmation.tasks.first {
                Button("Off Plan") {
                    Motion.animate(Motion.list) { app.plan([task], for: nil) }
                    self.confirmation = nil
                }
                .foregroundStyle(.secondary)
                .accessibilityHint("Takes it off today's plan; it stays due on its day")
            }
            if confirmation.showsReveal, let task = confirmation.tasks.first {
                Button("Show") {
                    app.reveal(task)
                }
            }
            Button("Undo") {
                undo(confirmation)
            }
        }
        .theoFont(.footnote, weight: .semibold)
        .buttonStyle(.borderless)
        .fixedSize()
    }

    // MARK: - Actions

    private func focusNow() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            focused = true
            // The cursor leaves the line it was in, in the same update, so this bar (kept out
            // on iPhone while a line is typed in) stays.
            app.editingTaskID = nil
            app.wantsQuickEntryFocus = false
        }
    }

    /// Return: the next step while a task's steps are being typed, otherwise add.
    private func returnPressed() {
        switch Composer.onReturn(text) {
        case .nextStep(let next):
            text = next
            focused = true
        case .add(let ready):
            text = ready
            add()
        }
    }

    private func add() {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            focused = false
            return
        }
        #if os(macOS)
        // What the last ⌘X cut, pasted here: the cut lines themselves come back to this page
        // (with their finished steps, Power Hours, deadlines and numbers), not new ones. Plan has
        // no list of its own for that: there they go back to their groups, on the day's plan.
        if let mark = app.lastCut, TaskClipboard.sameText(raw, mark.text),
           app.cutPasteHandler?(raw) ?? (plansFor != nil && app.putBackCut(raw, toGroup: defaultGroupID, keepsGroups: true, plansFor: plansFor)) {
            text = ""
            resetChoices()
            return
        }
        #endif
        let created: [TaskItem]
        var parent: TaskItem?
        // Tasks typed with their own plan day ("plan Monday") stay off this page's day.
        var ownPlan = Set<ObjectIdentifier>()
        if raw.contains(where: \.isNewline) {
            created = addLines(Self.openLines(Composer.lines(raw)), ownPlan: &ownPlan)
        } else {
            var entry = withDateKind(parsed)
            guard !entry.title.isEmpty else { return }
            entry.priority = effectivePriority
            entry.due = effectiveDue?.date
            entry.dueHasTime = effectiveDue?.hasTime ?? false
            entry.estimate = chosenEstimate
            // WITL marks the Power Hours it gets, the typed ones or the default.
            entry.witl = effectiveWITL
            if entry.witl, entry.estimate == nil { entry.estimate = effectiveEstimate }
            entry.recurrence = effectiveRecurrence
            // Something that repeats needs a first date: today.
            if entry.recurrence != nil && entry.due == nil {
                entry.due = Calendar.current.startOfDay(for: app.dayStart)
            }
            if let subtaskParent {
                let task = Motion.animate(Motion.list) { app.store.addSubtask(entry, to: subtaskParent) }
                if app.collapsedTaskIDs.contains(subtaskParent.uuid) { app.toggleSubtasks(subtaskParent) }
                created = [task]
                parent = subtaskParent
                if entry.plannedDay != nil { ownPlan.insert(ObjectIdentifier(task)) }
            } else {
                let groupID = targetGroupID
                entry.groupID = groupID
                let placement = NewTaskPlacement(rawValue: placementRaw) ?? .bottom
                let task = Motion.animate(Motion.list) { app.store.addTask(entry, defaultGroupID: groupID, placement: placement) }
                lastParent = task
                created = [task]
                if entry.plannedDay != nil { ownPlan.insert(ObjectIdentifier(task)) }
            }
        }
        guard !created.isEmpty else { return }
        if !defaultTags.isEmpty {
            for task in created {
                let missing = defaultTags.filter { !task.tags.contains($0) }
                if !missing.isEmpty { task.tags = task.tags + missing }
            }
            app.store.save()
        }
        // In the same glide as the add: on Today a new task shows once it's planned, and a picked
        // rank puts it straight where it belongs instead of jumping there after. One save for a
        // whole pasted list.
        Motion.animate(Motion.list) {
            app.store.holdingSaves {
                for task in created {
                    if let group = task.group, group.isCollapsed { app.store.setCollapsed(group, false) }
                    if let matrixChoice {
                        app.store.placeOnMatrix(task, days: matrixChoice.days, level: matrixChoice.level, today: app.dayStart)
                    } else if let importanceChoice {
                        app.store.setImportance([task], Matrix.importance(forLevel: importanceChoice))
                    }
                    if let plansFor, !ownPlan.contains(ObjectIdentifier(task)) { app.store.plan([task], for: plansFor) }
                }
            }
        }
        var confirmation = makeConfirmation(for: created, under: parent)
        confirmation.typed = raw
        show(confirmation)
        addedCount += 1
        text = ""
        #if os(macOS)
        lastAddedRowID = created.last?.rowID
        #endif
        resetChoices()
        // The group stays picked while adding several tasks; keep the keyboard up for rapid entry.
        focused = true
    }

    /// "Added to Work · due Friday · !!" for one task (what was understood, read back from the
    /// task itself), with Show; "Added 3 tasks" for a list. A task planned for today that's due
    /// on a later day says "on today" and offers to take it off the plan.
    private func makeConfirmation(for created: [TaskItem], under parent: TaskItem?) -> Confirmation {
        let topLevel = created.filter { $0.indent == 0 }
        if created.count > 1, topLevel.count == 1, let task = topLevel.first {
            let steps = created.count - 1
            return Confirmation(message: "Added “\(task.trimmedTitle)” with \(steps) subtask" + (steps == 1 ? "" : "s"),
                                tasks: created, showsReveal: true)
        }
        guard created.count == 1, let task = created.first else {
            return Confirmation(message: "Added \(created.count) tasks", tasks: created)
        }
        let summary = CaptureSummary.describe(
            groupName: parent == nil ? groupName(task.groupID) : nil,
            due: task.dueLocal,
            dueHasTime: task.dueHasTime,
            today: app.dayStart,
            priority: task.priority,
            estimate: task.estimate,
            defaultEstimate: app.store.traits(of: task.group).estimate ?? PowerHours.defaultForNewTasks,
            recurrence: task.recurrence,
            ongoing: task.isOngoing,
            witl: task.isWITL,
            plannedDay: task.plannedDayLocal
        )
        var message: String
        if let parent {
            message = "Added under “\(parent.trimmedTitle)”" + (summary.isEmpty ? "" : " · " + summary)
        } else {
            message = "Added to " + summary
        }
        if !task.reminderOffsets.isEmpty {
            message += " · 🔔 " + Reminders.describe(offsets: task.reminderOffsets)
        }
        let plansToday = task.plannedDayLocal.map { DateText.dayDelta($0, today: app.dayStart) == 0 } ?? false
        let dueLater = task.dueLocal.map { DateText.dayDelta($0, today: app.dayStart) > 0 } ?? false
        let offersOffPlan = plansToday && dueLater
        if offersOffPlan { message += " · on today" }
        return Confirmation(message: message, tasks: created, showsReveal: true, offersOffPlan: offersOffPlan)
    }

    private func resetChoices() {
        disabled = []
        priorityChoice = nil
        importanceChoice = nil
        dueChoice = .fromText
        estimateChoice = nil
        witlChoice = nil
        recurrenceChoice = .fromText
        dateKind = nil
        matrixChoice = nil
        subtaskOff = false
    }

    /// A pasted list (or a task typed with its steps): each line is a task, indented lines become
    /// subtasks of the line above. Priority and deadline picked on the chips apply to every line,
    /// Power Hours and repeat to the top-level ones; otherwise each line keeps what it says.
    private func addLines(_ lines: [Composer.Line], ownPlan: inout Set<ObjectIdentifier>) -> [TaskItem] {
        var created: [TaskItem] = []
        var parents: [TaskItem] = []
        let store = app.store
        // One task typed with its steps (Subtasks): its own line reads as a line typed alone does, with
        // the Deadline | Plan pick. A day alone stays text only in a list of several tasks.
        let oneTask = lines.filter { $0.level == 0 }.count == 1
        Motion.animate(Motion.list) {
            // One save for the whole list, not several for each line.
            store.holdingSaves {
                for line in lines {
                    // A day alone stays text in a list: it shows no chips to undo a guess.
                    var entry = oneTask && line.level == 0
                        ? withDateKind(QuickParser.parse(line.title, groups: groupRefs, options: options, now: app.dayStart))
                        : QuickParser.parseListLine(line.title, groups: groupRefs, options: options, now: app.dayStart)
                    guard !entry.title.isEmpty else { continue }
                    if let priorityChoice { entry.priority = priorityChoice }
                    // 0 stays "no estimate" instead of falling back to the default. The picked
                    // Power Hours and repeat go to the tasks, not to each of their subtasks.
                    if let estimateChoice, line.level == 0 { entry.estimate = estimateChoice }
                    switch dueChoice {
                    case .fromText:
                        break
                    case .cleared:
                        entry.due = nil
                        entry.dueHasTime = false
                    case .date(let date):
                        entry.due = date
                        entry.dueHasTime = false
                    }
                    switch recurrenceChoice {
                    case .fromText: break
                    case .never: entry.recurrence = nil
                    case .set(let recurrence): if line.level == 0 { entry.recurrence = recurrence }
                    }
                    // Something that repeats needs a first date: today.
                    if entry.recurrence != nil && entry.due == nil {
                        entry.due = Calendar.current.startOfDay(for: app.dayStart)
                    }
                    let task: TaskItem
                    if line.level > 0, line.level <= parents.count {
                        task = store.addSubtask(entry, to: parents[line.level - 1])
                    } else {
                        let groupID = entry.groupID ?? baseGroupID
                        entry.groupID = groupID
                        task = store.addTask(entry, defaultGroupID: groupID, placement: .bottom)
                    }
                    parents = Array(parents.prefix(line.level)) + [task]
                    created.append(task)
                    if entry.plannedDay != nil { ownPlan.insert(ObjectIdentifier(task)) }
                }
            }
        }
        // "- " lines typed next go under the last top-level task of the list.
        if let last = created.last(where: { $0.indent == 0 }) { lastParent = last }
        return created
    }

    private func show(_ confirmation: Confirmation) {
        self.confirmation = confirmation
        let id = confirmation.id
        let seconds = confirmation.hasExtraButtons ? 5.0 : 4.0
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if self.confirmation?.id == id { self.confirmation = nil }
        }
    }

    private func undo(_ confirmation: Confirmation) {
        Motion.animate(Motion.list) { app.store.purge(confirmation.tasks) }
        if let lastParent, confirmation.tasks.contains(where: { $0 === lastParent }) { self.lastParent = nil }
        self.confirmation = nil
        // The words come back, ready to fix and add again (unless something new is being typed).
        if text.isEmpty, !confirmation.typed.isEmpty {
            text = confirmation.typed
            focused = true
        }
    }
}

/// One pick above the composer: a group (its icon in its colour, and its path) or a tag (how
/// many open tasks have it).
private struct ComposerSuggestion: Identifiable {
    let id: String
    /// "Work › Admin" or "#invoices".
    let title: String
    /// What replaces the word being typed: "@Work/Admin", "#invoices".
    let insertion: String
    let color: Color
    /// A group's icon; a tag has none.
    let symbol: String?
    let isGroup: Bool
    /// Open tasks with the tag.
    let count: Int?
    /// A switched-off group.
    let dimmed: Bool

    var accessibilityText: String {
        if isGroup { return dimmed ? title + ", switched off" : title }
        let tasks = count == 1 ? "1 open task" : "\(count ?? 0) open tasks"
        return title + ", " + tasks
    }
}

/// The `@group` / `#tag` picks while one is typed: a tap puts it in the text. Scrolls sideways
/// when there's no room; on the Mac the highlighted one is what Tab or Return takes. As more is
/// typed, picks that no longer fit shrink away and the others close up; ↓ ↑ glide the
/// highlight from pick to pick and keep it in view.
private struct ComposerSuggestionStrip: View {
    let items: [ComposerSuggestion]
    let highlightedID: String?
    let accent: Color
    let onPick: (ComposerSuggestion) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                picks
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .onChange(of: highlightedID) { _, id in
                guard let id else { return }
                Motion.animate(Motion.tap) { proxy.scrollTo(id) }
            }
        }
    }

    private var picks: some View {
        let animation = Motion.resolved(Motion.tap)
        let ids = items.map(\.id)
        return HStack(spacing: 8) {
            ForEach(items) { item in
                pickButton(item)
                    .transition(QuickEntryBar.chipTransition)
            }
        }
        .animation(animation, value: ids)
        .animation(animation, value: highlightedID)
    }

    private func pickButton(_ item: ComposerSuggestion) -> some View {
        let highlighted = item.id == highlightedID
        return Button {
            onPick(item)
        } label: {
            ComposerSuggestionLabel(item: item, highlighted: highlighted, accent: accent)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.accessibilityText)
        .accessibilityHint(item.isGroup ? "Files the task in this group" : "Adds this tag")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}

/// A capsule like the chips: a group's icon in its colour and its path in the text colour, or
/// the tag in its colour and how many open tasks have it. The highlighted one (what Tab or
/// Return takes on the Mac or from an iPad's keyboard) wears an accent tint and ring.
private struct ComposerSuggestionLabel: View {
    let item: ComposerSuggestion
    let highlighted: Bool
    let accent: Color

    var body: some View {
        let glass: Glass = highlighted ? Glass.regular.tint(accent.opacity(0.22)).interactive() : Glass.regular.interactive()
        return HStack(spacing: 4) {
            if let symbol = item.symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
                    .foregroundStyle(item.color)
            }
            Text(item.title)
                .lineLimit(1)
                .foregroundStyle(titleStyle)
            if let count = item.count {
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .theoFont(.caption, weight: .semibold)
        .opacity(item.dimmed ? 0.5 : 1)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .modifier(ComposerHoverFill(shape: Capsule()))
        .glassEffect(glass, in: .capsule)
        .overlay {
            Capsule()
                .strokeBorder(accent.opacity(highlighted ? 0.8 : 0), lineWidth: 1.5)
        }
        .contentShape(Capsule())
    }

    /// A group's path stays in the text colour (its colour is on its icon); a tag shows its own.
    private var titleStyle: AnyShapeStyle {
        item.isGroup ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(item.color)
    }
}

/// The hover fill of the composer's own controls on the Mac (and on the iPad with a pointer): a
/// soft grey behind the control while the pointer is over it.
private struct ComposerHoverFill<S: Shape>: ViewModifier {
    let shape: S
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .background {
                shape
                    .fill(Color.secondary.opacity(hovering ? 0.14 : 0))
                    .animation(Motion.hover, value: hovering)
            }
            .onHover { hovering = $0 }
    }
}

/// iPhone (and an iPad window narrowed to the tab bar): while a line of the page's list is typed
/// in, the page's bottom bar steps aside, so the keyboard's own bar is the only one above the
/// keyboard and a stray tap can't jump into the bar. A wide iPad and the Mac keep the bar.
struct ComposerStepsAside: ViewModifier {
    @Environment(AppModel.self) private var app

    /// Folded away rather than removed: the bar keeps what was typed in it and the chips picked
    /// for it (priority, date, estimate, group), its confirmation of the last task added, and
    /// where its "- step" lines go. Removed, all of that went with it and only the text came
    /// back. Folded to no height, it takes no taps and VoiceOver skips it. Not clipped: the bar's
    /// frosted fade reaches above it (and on iPad and the Mac down to the window's edge), and a
    /// clip would cut that off all the time; folded, it's invisible anyway.
    func body(content: Content) -> some View {
        let hidden = hides
        return content
            .frame(height: hidden ? 0 : nil, alignment: .top)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }

    /// ⌘N or New Task while a line is typed in brings the bar back for the cursor.
    @MainActor
    private var hides: Bool {
        #if os(iOS)
        return app.editingTaskID != nil && !app.wantsQuickEntryFocus
            && (app.showsTabs || UIDevice.current.userInterfaceIdiom == .phone)
        #else
        return false
        #endif
    }
}

extension View {
    /// A page's bottom bar, out of the way while a line of its list is typed in on iPhone.
    func stepsAsideWhileEditing() -> some View {
        modifier(ComposerStepsAside())
    }

    /// A page's entry bar. On iPhone and iPad a bar of the page, so the lines passing under it
    /// soften as they do under the tab bar instead of reading through the glass; the Mac keeps
    /// its inset and the bar's own frosted fade. The inset is the same size either way.
    func composerBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        let content: Bar = bar()
        #if os(iOS)
        return safeAreaBar(edge: .bottom) { content }
        #else
        return safeAreaInset(edge: .bottom) { content }
        #endif
    }
}
