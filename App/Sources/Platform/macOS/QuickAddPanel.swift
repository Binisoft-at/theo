#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftData
import SwiftUI
import TheoCore

/// The Quick Add shortcut's floating panel, like Spotlight: it opens in front of whatever app is
/// active without bringing Theo (or its window) forward, takes a task, and goes away again.
///
/// - Return adds and closes; ⇧Return (or ⌘Return) adds and stays open for the next one.
/// - Esc, the shortcut again, or a click elsewhere closes it. Esc forgets the text; the other
///   two keep it for the next time (for a while).
/// - Pasted lines become one task each, every line read the way the menu bar reads one.
/// - Works while the main window is closed (Theo only in the menu bar).
@MainActor
final class QuickAddPanel {
    static let shared = QuickAddPanel()

    /// Why the panel closes: Esc and an add forget the text; a click elsewhere or the shortcut
    /// keeps it.
    enum CloseReason {
        case cancel, added, away
    }

    /// A task the panel added, and whether it went on today's plan.
    struct Added {
        let task: TaskItem
        let planned: Bool
    }

    /// Text left behind by a click elsewhere comes back for this long.
    private static let draftLifetime: TimeInterval = 10 * 60

    let state: QuickAddState
    private var panel: QuickAddWindow?
    private var host: NSView?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var closedAt: Date?

    private init() {
        state = QuickAddState()
    }

    var isShown: Bool { panel?.isVisible ?? false }

    /// The shortcut: opens the panel, or closes it when it's already open.
    func toggle() {
        if isShown {
            close(.away)
        } else {
            show()
        }
    }

    /// Opens the panel; `text` (from Services) is typed in, in place of any draft.
    func show(text: String? = nil) {
        guard let app = AppModel.shared else {
            GlobalHotKey.focusComposer()
            return
        }
        // Theo stays in the background, so the new-day check it does when it comes forward
        // happens here: "tomorrow" must mean the day after the real today.
        app.refreshDay()
        if let closedAt, Date().timeIntervalSince(closedAt) > Self.draftLifetime {
            state.text = ""
        }
        if let text { state.text = text }
        state.confirmation = nil
        // Tags may have changed since last time: counted again on the first `#`.
        state.tagCounts = nil
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.appearance = Self.appearance
        // A fresh SwiftUI view each time, so the field takes the cursor as it appears.
        let hosting = NSHostingView(rootView: QuickAddPanelRoot(app: app, state: state))
        let fitting = hosting.fittingSize.height
        let height = fitting > 40 && fitting < 800 ? ceil(fitting) : 120
        // From here on the panel follows the content's height itself (`fit(height:)`), keeping
        // its top edge where it is.
        hosting.sizingOptions = []
        place(panel, height: height)
        // Edge to edge inside the glass (replacing the last one), also should the glass leave
        // its content's frame alone.
        if let glass = panel.contentView as? NSGlassEffectView {
            hosting.frame = glass.bounds
            hosting.autoresizingMask = [.width, .height]
            glass.contentView = hosting
        }
        host = hosting
        // Key without activating Theo: the app in front stays in front.
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.invalidateShadow()
        startWatching(panel)
    }

    func close(_ reason: CloseReason) {
        stopWatching()
        guard let panel, panel.isVisible else { return }
        switch reason {
        case .cancel, .added:
            state.text = ""
        case .away:
            break
        }
        closedAt = Date()
        state.confirmation = nil
        panel.orderOut(nil)
        (panel.contentView as? NSGlassEffectView)?.contentView = nil
        host = nil
    }

    /// The content's height changed (a pasted list, the line under the field): grows or shrinks
    /// downward, like Spotlight, so the field stays where it was.
    func fit(height: CGFloat) {
        guard let panel, panel.isVisible, height > 20 else { return }
        let target = ceil(height)
        let frame = panel.frame
        guard abs(frame.height - target) > 0.5 else { return }
        panel.setFrame(NSRect(x: frame.minX, y: frame.maxY - target, width: frame.width, height: target), display: true)
        panel.invalidateShadow()
    }

    // MARK: - Window

    private func makePanel() -> QuickAddWindow {
        let panel = QuickAddWindow(
            contentRect: NSRect(x: 0, y: 0, width: QuickAddLayout.width, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = "Quick Add"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .utilityWindow
        // Liquid Glass, like Spotlight on macOS 26: it rounds itself and draws its own edge, and
        // the window's shadow follows its shape.
        let glass = NSGlassEffectView()
        glass.cornerRadius = QuickAddLayout.cornerRadius
        panel.contentView = glass
        return panel
    }

    /// Centred in the upper part of the screen the mouse is on.
    private func place(_ panel: NSPanel, height: CGFloat) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let top = visible.maxY - (visible.height * 0.22).rounded()
        let x = (visible.midX - QuickAddLayout.width / 2).rounded()
        panel.setFrame(NSRect(x: x, y: top - height, width: QuickAddLayout.width, height: height), display: false)
    }

    /// Theo's own Light / Dark setting (nil follows the system).
    private static var appearance: NSAppearance? {
        let choice = AppearanceChoice(rawValue: UserDefaults.standard.string(forKey: Prefs.appearance) ?? "") ?? .system
        switch choice {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - Keys

    private func startWatching(_ panel: NSPanel) {
        stopWatching()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, self.handle(event) else { return event }
                return nil
            }
        }
        // A click in another app or another Theo window.
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.close(.away)
            }
        }
    }

    private func stopWatching() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    /// Keys typed in the panel, seen before the field and the menu bar get them (⌘Return would
    /// otherwise be the Task menu's Mark as Done). True when the panel took the key.
    private func handle(_ event: NSEvent) -> Bool {
        guard let panel, event.window === panel else { return false }
        // Typing through an input method (Japanese, Chinese, ...): Return and Esc are its own.
        if let editor = panel.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if handlePicks(event, flags: flags) { return true }
        switch Int(event.keyCode) {
        case kVK_Escape:
            close(.cancel)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            // ⌥Return types a line break: one task per line.
            if flags.contains(.option) { return false }
            // While a task's subtasks are typed: the next one, or (on an empty one) add all.
            // ⇧Return adds what's there right away.
            let keepOpen = flags.contains(.shift) || flags.contains(.command)
            switch Composer.onReturn(state.text) {
            case .nextStep(let next) where !keepOpen:
                state.text = next
                return true
            case .add(let ready):
                state.text = ready
            default:
                break
            }
            submit(keepOpen: keepOpen)
            return true
        case kVK_Tab:
            // Tab starts the task's subtasks below it (there's nowhere else to go).
            let typed = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !typed.isEmpty, !typed.contains(where: \.isNewline), flags.isDisjoint(with: [.shift, .command, .option, .control]) {
                state.text = Composer.startingSteps(typed)
            }
            return true
        case kVK_Delete where flags.contains(.command):
            // Deletes back to the start of the line, as in any text field (never the Task
            // menu's Delete, which acts on the main window's selection).
            _ = perform(#selector(NSStandardKeyBindingResponding.deleteToBeginningOfLine(_:)))
            return true
        default:
            break
        }
        guard flags.contains(.command) else { return false }
        return handleCommand(event, shift: flags.contains(.shift))
    }

    /// While an `@group` or `#tag` is typed and its picks show (as under the bottom bar): ↓ ↑
    /// move the highlight, Tab or Return take it, Esc hides the picks until the text changes.
    /// Return adds the task as always with ⇧, ⌥, ⌘ or ⌃ held, or when the word is typed in full
    /// already ("@home" for Home). True when the picks took the key.
    private func handlePicks(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        let picks = currentPicks()
        guard !picks.isEmpty else { return false }
        let plain = flags.isDisjoint(with: [.shift, .command, .option, .control])
        switch Int(event.keyCode) {
        case kVK_DownArrow:
            state.moveHighlight(by: 1, count: picks.count)
            return true
        case kVK_UpArrow:
            state.moveHighlight(by: -1, count: picks.count)
            return true
        case kVK_Tab where plain:
            guard let pick = state.highlighted(in: picks) else { return false }
            state.accept(pick)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            guard plain, let pick = state.highlighted(in: picks), !TokenCompletion.isTyped(pick.insertion, in: state.text) else { return false }
            state.accept(pick)
            return true
        case kVK_Escape:
            state.suggestionsHiddenFor = state.text
            return true
        default:
            return false
        }
    }

    /// The picks for what's typed now (none while no `@` or `#` word is being typed).
    private func currentPicks() -> [QuickAddSuggestion] {
        guard state.suggestionsHiddenFor != state.text, TokenCompletion.activeToken(in: state.text) != nil,
              let app = AppModel.shared else { return [] }
        return QuickAddSuggestions.items(for: state.text, hiddenFor: state.suggestionsHiddenFor, groups: app.store.liveGroups(),
                                         state: state, store: app.store)
    }

    /// ⌘ shortcuts: editing ones go to the field, ⌘W and ⌘. close, ⌘Q quits; every other one
    /// belongs to Theo's window and does nothing here.
    private func handleCommand(_ event: NSEvent, shift: Bool) -> Bool {
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch key {
        case "w", ".":
            close(.cancel)
            return true
        case "q":
            return false
        case "v":
            _ = perform(#selector(NSText.paste(_:)))
            return true
        case "c":
            _ = perform(#selector(NSText.copy(_:)))
            return true
        case "x":
            _ = perform(#selector(NSText.cut(_:)))
            return true
        case "a":
            _ = perform(#selector(NSText.selectAll(_:)))
            return true
        case "z":
            _ = perform(shift ? Selector(("redo:")) : Selector(("undo:")))
            return true
        default:
            // ⌘← ⌘→ ⌘↑ ⌘↓ (function keys) move the cursor in the field.
            if let scalar = key.unicodeScalars.first, (0xF700...0xF8FF).contains(scalar.value) { return false }
            // ⌃⌘Space: Emoji & Symbols for the field, opened here (Theo's menu may not get the key
            // while another app is in front).
            if key == " " && event.modifierFlags.contains(.control) {
                NSApp.orderFrontCharacterPalette(nil)
                return true
            }
            return true
        }
    }

    /// Sends an editing action up from the field.
    private func perform(_ action: Selector) -> Bool {
        panel?.firstResponder?.tryToPerform(action, with: nil) ?? false
    }

    // MARK: - Adding

    /// Return: adds what's typed. Kept open, the field empties and says what was added.
    private func submit(keepOpen: Bool) {
        let raw = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            // Return in an empty panel just closes it.
            if !keepOpen { close(.cancel) }
            return
        }
        guard let app = AppModel.shared else { return }
        // The panel may have been open across the start of a new day.
        app.refreshDay()
        let added = addTasks(raw, app: app)
        // A new #tag counts from the next pick on.
        state.tagCounts = nil
        guard !added.isEmpty else {
            // Only shortcuts ("!! #home") and no title yet: nothing to add.
            NSSound.beep()
            return
        }
        state.text = ""
        if keepOpen {
            state.confirm(confirmation(for: added, app: app))
        } else {
            close(.added)
        }
    }

    /// One task per line, each added the way the menu bar adds one: parsed on the logical day
    /// with the groups, filed by `@group` (else Quick Entry) at the place Settings says, and on
    /// today's plan unless its deadline is on a later day. The store saves each one.
    private func addTasks(_ raw: String, app: AppModel) -> [Added] {
        let store = app.store
        let today = app.dayStart
        let refs = store.liveGroups().map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
        let placement = NewTaskPlacement(rawValue: UserDefaults.standard.string(forKey: Prefs.newTaskPlacement) ?? "") ?? .bottom
        let lines = QuickAddCapture.lines(raw)
        // "Top of Section" puts each task above the one before: a list goes in last line first,
        // so it still reads in its order (a list with subtasks goes in as it is).
        let flipped = lines.count > 1 && placement == .top && lines.allSatisfy { $0.level == 0 }
        let ordered: [Composer.Line] = flipped ? Array(lines.reversed()) : lines
        var added: [Added] = []
        var parents: [(task: TaskItem, planned: Bool)] = []
        // A line typed on its own, or a task typed with its subtasks, shows what it reads in the
        // preview; in a list of several tasks, and in the subtasks, a day alone stays text, as no
        // chips show what each of those lines would get.
        let isList = lines.filter { $0.level == 0 }.count > 1
        // The new lines glide into any list that's open in Theo's window, saved once.
        Motion.animate(Motion.list) {
            store.holdingSaves {
                for line in ordered {
                    let entry = isList || line.level > 0
                        ? QuickParser.parseListLine(line.title, groups: refs, now: today)
                        : QuickParser.parse(line.title, groups: refs, now: today)
                    guard !entry.title.isEmpty else { continue }
                    if line.level > 0, line.level <= parents.count {
                        // A subtask goes under the line above it, on the plan when its task is.
                        let parent = parents[line.level - 1]
                        let task = store.addSubtask(entry, to: parent.task)
                        // "plan Monday" typed on the line wins over its task's day.
                        if parent.planned, entry.plannedDay == nil { store.plan([task], for: today) }
                        parents = Array(parents.prefix(line.level)) + [(task, parent.planned)]
                        added.append(Added(task: task, planned: parent.planned))
                        continue
                    }
                    let task = store.addTask(entry, defaultGroupID: nil, placement: placement)
                    // Read from the task, so a repeat's first date counts. "plan Monday" put it there already.
                    let planned = entry.plannedDay == nil && QuickAddCapture.plansToday(due: task.dueLocal, today: today)
                    if planned { store.plan([task], for: today) }
                    parents = [(task, planned)]
                    added.append(Added(task: task, planned: planned))
                }
            }
        }
        return flipped ? Array(added.reversed()) : added
    }

    /// "Added to Work · due Friday · !!" (read back from the task, worded as the composer and
    /// the menu bar say it) plus "· on today" when it went on today's plan; "Added 3 tasks" for
    /// a list.
    private func confirmation(for added: [Added], app: AppModel) -> String {
        let topLevel = added.filter { $0.task.indent == 0 }
        if added.count > 1, topLevel.count == 1, let first = topLevel.first {
            let steps = added.count - 1
            return "Added “\(first.task.trimmedTitle)” with \(steps) subtask" + (steps == 1 ? "" : "s") + (first.planned ? " · on today" : "")
        }
        guard added.count == 1, let first = added.first else {
            let planned = added.filter(\.planned).count
            let onToday = planned == 0 ? "" : (planned == added.count ? " · on today" : " · \(planned) on today")
            return "Added \(added.count) tasks" + onToday
        }
        let task = first.task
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
            witl: task.isWITL
        )
        return "Added to " + understood + (first.planned ? " · on today" : "")
    }
}

/// The panel's window: borderless and non-activating, yet it takes the keyboard. It never
/// becomes the main window, so `MainWindow.isVisible` doesn't count it.
final class QuickAddWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// What the panel shows: the text being typed (kept while the panel is away, see
/// `QuickAddPanel.CloseReason`) and the "Added to …" line.
@MainActor
@Observable
final class QuickAddState {
    var text = ""
    var confirmation: String?
    /// Counts the adds that keep the panel open: the + and the check bounce with each one.
    private(set) var addedCount = 0
    @ObservationIgnored private var confirmationID = UUID()
    /// The `@group` / `#tag` pick Tab or Return takes (↓ ↑ move it); back to the first as the
    /// text changes.
    var highlight = 0
    /// Esc hid the picks for this text; they come back once it changes.
    var suggestionsHiddenFor: String?
    /// Open tasks per tag for the `#` picks: counted once, on the first `#` after the panel
    /// opened, instead of on every key typed. Not observed: it only caches.
    @ObservationIgnored var tagCounts: [String: Int]?

    /// The pick Tab or Return would take.
    func highlighted(in items: [QuickAddSuggestion]) -> QuickAddSuggestion? {
        guard !items.isEmpty else { return nil }
        return items[min(max(highlight, 0), items.count - 1)]
    }

    /// ↓ / ↑ through the picks (and round again).
    func moveHighlight(by step: Int, count: Int) {
        guard count > 0 else { return }
        let current = min(max(highlight, 0), count - 1)
        highlight = (current + step + count) % count
    }

    /// Puts the pick in place of the word being typed ("@wo" → "@Work/Admin ") to type on.
    func accept(_ item: QuickAddSuggestion) {
        text = TokenCompletion.complete(text, with: item.insertion)
        highlight = 0
    }

    /// The text changed (typed, or a pick taken): the first pick again, and hidden picks back.
    func textChanged(to newText: String) {
        highlight = 0
        if suggestionsHiddenFor != newText { suggestionsHiddenFor = nil }
    }

    /// "Added to Work · due Friday · !!" under the field for a moment.
    func confirm(_ message: String) {
        let id = UUID()
        confirmationID = id
        confirmation = message
        addedCount += 1
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard let self, self.confirmationID == id else { return }
            self.confirmation = nil
        }
    }
}

/// One `@group` or `#tag` pick under the panel's field: a group (its icon in its colour, and its
/// path) or a tag (how many open tasks have it).
struct QuickAddSuggestion: Identifiable {
    let id: String
    /// "Work › Admin" or "#invoices".
    let title: String
    /// What replaces the word being typed: "@Work/Admin", "#invoices".
    let insertion: String
    let color: Color
    /// A group's icon; a tag has none.
    let symbol: String?
    /// Open tasks with the tag.
    let count: Int?
    /// A switched-off group.
    let dimmed: Bool

    var isGroup: Bool { symbol != nil }
}

/// The panel's `@group` / `#tag` picks, found the way the bottom bar finds them
/// (`TokenCompletion`, up to six).
enum QuickAddSuggestions {
    @MainActor
    static func items(for text: String, hiddenFor: String?, groups: [TaskGroup], state: QuickAddState,
                      store: TaskStore) -> [QuickAddSuggestion] {
        guard hiddenFor != text, let token = TokenCompletion.activeToken(in: text) else { return [] }
        switch token.kind {
        case .group:
            // A subtask line (typed after Tab) goes under its task, whatever group it names.
            if text.contains(where: \.isNewline), (QuickAddCapture.lines(text).last?.level ?? 0) > 0 { return [] }
            let refs = groups.map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
            let off = GroupTree.inactiveIDs(groups)
            return TokenCompletion.groups(matching: token.prefix, in: refs).compactMap { match -> QuickAddSuggestion? in
                guard let group = groups.first(where: { $0.uuid == match.id }) else { return nil }
                return QuickAddSuggestion(
                    id: "g-" + group.uuid.uuidString,
                    title: match.path.joined(separator: " › "),
                    insertion: match.insertion,
                    color: group.color.color,
                    symbol: group.symbol,
                    count: nil,
                    dimmed: off.contains(group.uuid)
                )
            }
        case .tag:
            let counts = tagCounts(state: state, store: store)
            return TokenCompletion.tags(matching: token.prefix, counts: counts).map { found in
                QuickAddSuggestion(
                    id: "t-" + found.tag,
                    title: "#" + found.tag,
                    insertion: found.insertion,
                    color: TheoColor.forTag(found.tag).color,
                    symbol: nil,
                    count: found.count,
                    dimmed: false
                )
            }
        }
    }

    /// Open tasks per tag, fetched on the first `#` and kept until the panel opens again.
    @MainActor
    private static func tagCounts(state: QuickAddState, store: TaskStore) -> [String: Int] {
        if let cached = state.tagCounts { return cached }
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
        let open = (try? store.context.fetch(descriptor)) ?? []
        let counts = TokenCompletion.tagCounts(open.map { $0.tags })
        state.tagCounts = counts
        return counts
    }
}

/// Reading what's typed in the panel: the menu bar's rules, line by line.
enum QuickAddCapture {
    /// The text as one line, or for a pasted list (or a task typed with its subtasks) each line
    /// that isn't ticked off (the open lines under a ticked one a level higher) and its level,
    /// list markers ("- ", "• ", "[ ] ") dropped, as the composer reads a pasted list.
    static func lines(_ raw: String) -> [Composer.Line] {
        guard raw.contains(where: \.isNewline) else { return [Composer.Line(title: raw, level: 0)] }
        return Composer.openLines(Composer.lines(raw))
    }

    /// For one task typed with its subtasks below it: how many (nil for a list of tasks).
    static func steps(_ lines: [Composer.Line]) -> Int? {
        guard lines.count > 1, lines[0].level == 0, !lines.dropFirst().contains(where: { $0.level == 0 }) else { return nil }
        return lines.count - 1
    }

    /// The menu bar's rule: on today's plan unless the deadline is on a later day.
    static func plansToday(due: Date?, today: Date) -> Bool {
        CaptureSummary.plansToday(due: due, today: today)
    }
}

enum QuickAddLayout {
    static let width: CGFloat = 560
    static let cornerRadius: CGFloat = 24
    /// The content's distance from the panel's sides.
    static let inset: CGFloat = 20
    /// The icons' column (at standard text size), so the field's text and the line under it
    /// start at the same place.
    static let iconColumn: CGFloat = 22
    static let gap: CGFloat = 12
}

/// The panel's SwiftUI content with what the main window gives its views: the model, the
/// store, Theo's text size and accent colour.
private struct QuickAddPanelRoot: View {
    let app: AppModel
    let state: QuickAddState

    var body: some View {
        QuickAddPanelView(state: state)
            .environment(app)
            .modelContainer(app.container)
            .theoTextSize(TextSizeChoice.current)
            .tint((AccentChoice(rawValue: UserDefaults.standard.string(forKey: Prefs.accent) ?? "") ?? .standard).color)
    }
}

/// The field and, under it, what will be understood (or what was just added). The icons sit in
/// one column, so the field's text and the line under it start at the same place; the line under
/// the field changes with a soft blur, and the + (and the check) bounce with each add that keeps
/// the panel open.
private struct QuickAddPanelView: View {
    @Bindable var state: QuickAddState
    @Environment(AppModel.self) private var app
    @Environment(\.textScale) private var textScale
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @FocusState private var focused: Bool

    /// What the line under the field shows.
    private enum FooterKind: Equatable {
        case hint, preview, added, picks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            field
            Divider()
                .padding(.horizontal, QuickAddLayout.inset)
            footerLine
        }
        .frame(width: QuickAddLayout.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            Task { @MainActor in
                QuickAddPanel.shared.fit(height: newHeight)
            }
        }
        .onAppear {
            focused = true
            Task { @MainActor in
                // Again once the panel is key, in case it wasn't yet.
                try? await Task.sleep(for: .milliseconds(80))
                focused = true
            }
        }
        .onChange(of: state.text) { _, newText in
            state.textChanged(to: newText)
        }
    }

    /// The icons' column at Theo's text size.
    private var iconColumn: CGFloat { (QuickAddLayout.iconColumn * textScale).rounded() }

    private var field: some View {
        HStack(alignment: .firstTextBaseline, spacing: QuickAddLayout.gap) {
            Image(systemName: "plus.circle.fill")
                .foregroundStyle(.tint)
                .symbolEffect(.bounce, value: state.addedCount)
                .frame(width: iconColumn)
            TextField("New task — try “Report bis Freitag !! #work”", text: $state.text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused($focused)
                .accessibilityLabel("New task")
        }
        .theoFont(.title2)
        .padding(.horizontal, QuickAddLayout.inset)
        .padding(.vertical, 16)
    }

    /// The line under the field. What it shows crosses over in place (a soft blur) instead of
    /// stacking up, so the panel keeps its height.
    private var footerLine: some View {
        let animation = Motion.resolved(Motion.tap)
        let items = picks
        return ZStack(alignment: .leading) {
            footer(items)
        }
        .theoFont(.callout)
        .lineLimit(1)
        .contentTransition(.opacity)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, QuickAddLayout.inset)
        .padding(.vertical, 12)
        .animation(animation, value: footerKind(items))
        .animation(animation, value: state.addedCount)
    }

    private func footerKind(_ items: [QuickAddSuggestion]) -> FooterKind {
        if !items.isEmpty { return .picks }
        if !trimmed.isEmpty { return .preview }
        return state.confirmation == nil ? .hint : .added
    }

    /// The `@group` / `#tag` picks for the word being typed, as under the bottom bar.
    private var picks: [QuickAddSuggestion] {
        QuickAddSuggestions.items(for: state.text, hiddenFor: state.suggestionsHiddenFor, groups: groups, state: state, store: app.store)
    }

    private var trimmed: String {
        state.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var groupRefs: [QuickParser.GroupRef] {
        groups.map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
    }

    @ViewBuilder
    private func footer(_ items: [QuickAddSuggestion]) -> some View {
        if !items.isEmpty {
            QuickAddPickStrip(items: items, highlightedID: state.highlighted(in: items)?.id, iconColumn: iconColumn) { item in
                state.accept(item)
            }
            .transition(.blurReplace)
        } else if !trimmed.isEmpty {
            preview(QuickAddCapture.lines(trimmed))
                .transition(.blurReplace)
        } else if let message = state.confirmation {
            row("checkmark.circle.fill", .tint, Text(message).foregroundStyle(.secondary))
                .symbolEffect(.bounce, value: state.addedCount)
                .transition(.blurReplace)
        } else {
            row("keyboard", .tertiary, Text("Return adds · Tab adds subtasks · ⇧Return adds another · Esc cancels").foregroundStyle(.tertiary))
                .transition(.blurReplace)
        }
    }

    @ViewBuilder
    private func preview(_ lines: [Composer.Line]) -> some View {
        if lines.isEmpty {
            row("checkmark.circle", .secondary, Text("No open task in these lines: nothing to add").foregroundStyle(.secondary))
        } else if lines.count == 1 {
            singlePreview(lines[0].title)
        } else if let steps = QuickAddCapture.steps(lines) {
            stepsPreview(lines[0].title, steps: steps)
        } else {
            listPreview(lines.map(\.title))
        }
    }

    /// "Umzug  →  with 2 subtasks · Work · ☀ on today".
    private func stepsPreview(_ line: String, steps: Int) -> some View {
        let entry = QuickParser.parse(line, groups: groupRefs, now: app.dayStart).withFirstOccurrence(today: app.dayStart)
        let group = groups.first { $0.uuid == entry.groupID }
        let title = Text(entry.title.isEmpty ? "…" : entry.title).fontWeight(.semibold).foregroundStyle(Color.primary)
        let words = (steps == 1 ? "with 1 subtask" : "with \(steps) subtasks") + " · " + (group?.displayName ?? "Quick Entry")
        let rest = Text("  →  " + words + " · Return on an empty line adds").foregroundStyle(Color.secondary)
        return row("list.bullet.indent", .tint, Text("\(title)\(rest)"))
    }

    /// "Report  →  Work · due Friday · !! · #work · ☀ on today", in the group's colour.
    private func singlePreview(_ line: String) -> some View {
        let entry = QuickParser.parse(line, groups: groupRefs, now: app.dayStart).withFirstOccurrence(today: app.dayStart)
        let group = groups.first { $0.uuid == entry.groupID }
        let symbol = group?.symbol ?? "tray.and.arrow.down"
        let color: Color = group?.color.color ?? .secondary
        return row(symbol, color, previewText(entry, group: group))
    }

    private func previewText(_ entry: ParsedEntry, group: TaskGroup?) -> Text {
        guard !entry.title.isEmpty else {
            return Text("Type what to do; “!!”, “#tag”, “@group” and dates are read from the text").foregroundStyle(.secondary)
        }
        var detail = CaptureSummary.describe(
            groupName: group?.displayName ?? "Quick Entry",
            due: entry.due,
            dueHasTime: entry.dueHasTime,
            today: app.dayStart,
            priority: entry.priority,
            estimate: entry.estimate,
            defaultEstimate: app.store.traits(of: group).estimate ?? PowerHours.defaultForNewTasks,
            recurrence: entry.recurrence,
            ongoing: entry.ongoing,
            witl: entry.witl,
            plannedDay: entry.plannedDay
        )
        for tag in entry.tags {
            detail += " · #" + tag
        }
        let title = Text(entry.title).fontWeight(.semibold).foregroundStyle(Color.primary)
        let rest = Text("  →  " + detail).foregroundStyle(Color.secondary)
        guard entry.plannedDay == nil, QuickAddCapture.plansToday(due: entry.due, today: app.dayStart) else {
            return Text("\(title)\(rest)")
        }
        return Text("\(title)\(rest)\(onToday(nil))")
    }

    /// "3 tasks  →  one per line · ☀ 2 on today".
    private func listPreview(_ lines: [String]) -> some View {
        let refs = groupRefs
        let entries = lines
            .map { QuickParser.parseListLine($0, groups: refs, now: app.dayStart).withFirstOccurrence(today: app.dayStart) }
            .filter { !$0.title.isEmpty }
        let planned = entries.filter { $0.plannedDay == nil && QuickAddCapture.plansToday(due: $0.due, today: app.dayStart) }.count
        let label: String = entries.count == 1 ? "1 task" : "\(entries.count) tasks"
        let count = Text(label).fontWeight(.semibold).foregroundStyle(Color.primary)
        let rest = Text("  →  one per line").foregroundStyle(Color.secondary)
        let text: Text
        if planned == 0 {
            text = Text("\(count)\(rest)")
        } else {
            text = Text("\(count)\(rest)\(onToday(planned == entries.count ? nil : planned))")
        }
        return row("list.bullet", .tint, text)
    }

    /// " · ☀ on today" (or " · ☀ 2 on today"), in Today's orange.
    private func onToday(_ count: Int?) -> Text {
        let words: String = count.map { "\($0) on today" } ?? "on today"
        return Text(" · \(Image(systemName: "sun.max.fill")) \(words)").foregroundStyle(Tint.today)
    }

    /// An icon in the column under the field's +, and the words lined up with the field's text.
    private func row<S: ShapeStyle>(_ symbol: String, _ style: S, _ text: Text) -> some View {
        HStack(spacing: QuickAddLayout.gap) {
            Image(systemName: symbol)
                .foregroundStyle(style)
                .frame(width: iconColumn)
            text
                .truncationMode(.tail)
        }
    }
}

/// The `@group` / `#tag` picks in the line under the panel's field, like the bottom bar's: the
/// highlighted one (accent tint and ring) is what Tab or Return takes, ↓ ↑ glide the highlight
/// and keep it in view, a click takes any of them. A folder or # in the icon column says which
/// kind they are.
private struct QuickAddPickStrip: View {
    let items: [QuickAddSuggestion]
    let highlightedID: String?
    let iconColumn: CGFloat
    let onPick: (QuickAddSuggestion) -> Void

    var body: some View {
        let animation = Motion.resolved(Motion.tap)
        return HStack(spacing: QuickAddLayout.gap) {
            Image(systemName: items.first?.isGroup == true ? "folder" : "number")
                .foregroundStyle(.secondary)
                .frame(width: iconColumn)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(items) { item in
                            pickButton(item)
                                .id(item.id)
                        }
                    }
                    .padding(.vertical, 2)
                    .animation(animation, value: items.map(\.id))
                    .animation(animation, value: highlightedID)
                }
                .onChange(of: highlightedID) { _, id in
                    guard let id else { return }
                    Motion.animate(Motion.tap) { proxy.scrollTo(id) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Suggestions")
    }

    private func pickButton(_ item: QuickAddSuggestion) -> some View {
        let highlighted = item.id == highlightedID
        let fill: AnyShapeStyle = highlighted ? AnyShapeStyle(TintShapeStyle.tint.opacity(0.22)) : AnyShapeStyle(Color.secondary.opacity(0.12))
        let titleStyle: AnyShapeStyle = item.isGroup ? AnyShapeStyle(HierarchicalShapeStyle.primary) : AnyShapeStyle(item.color)
        return Button {
            onPick(item)
        } label: {
            HStack(spacing: 4) {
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
            .padding(.vertical, 5)
            .background {
                Capsule().fill(fill)
            }
            .overlay {
                Capsule()
                    .strokeBorder(TintShapeStyle.tint.opacity(highlighted ? 0.8 : 0), lineWidth: 1.5)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.isGroup ? item.title : item.title + ", \(item.count ?? 0) open tasks")
        .accessibilityHint(item.isGroup ? "Files the task in this group" : "Adds this tag")
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }
}
#endif
