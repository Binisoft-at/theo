import SwiftUI
import SwiftData
import TheoCore
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

@main
struct TheoApp: App {
    #if os(iOS)
    @UIApplicationDelegateAdaptor(TheoAppDelegate.self) private var appDelegate
    #else
    @NSApplicationDelegateAdaptor(TheoMacAppDelegate.self) private var macDelegate
    #endif

    @State private var app: AppModel
    #if os(macOS)
    /// Settings → Quick Add → Menu Bar: the icon, the icon with today's count, or nothing.
    @AppStorage(MenuBarStyle.preferenceKey) private var menuBarStyleRaw = MenuBarStyle.icon.rawValue
    #endif

    init() {
        // Day start, default Power Hours, focus lengths … the same on every device (before the
        // model reads them).
        if !Persistence.isDemo { SyncedSettings.start() }
        let container = Persistence.makeContainer()
        let model = AppModel(container: container)
        _app = State(initialValue: model)
        // Home Screen, Lock Screen, Mac desktop widgets and the Control Center button (the
        // demo data never reaches the widgets).
        WidgetBridge.start(app: model)
        // Finished tasks and their Power Hours for Thalia (never the demo data, never on the watch).
        ThaliaBridge.start(app: model)
        // Task IDs (T-57, SL-12), handed out on iPhone, iPad and Mac.
        TaskNumbering.start(app: model)
        // Expired trash and blank lines: once iCloud has delivered this launch (after the task
        // numbers' turn), at once on a store that doesn't sync.
        model.purgeWhenDelivered()
        // Open tasks in Spotlight (never the demo data).
        TaskSpotlight.start(app: model)
    }

    var body: some Scene {
        WindowGroup(id: "main") {
            Group {
                // `-TheoWidgetGallery`: every widget size drawn from the tasks (screenshots).
                if WidgetGallery.isRequested {
                    WidgetGallery()
                } else if SnippetGallery.isRequested {
                    // `-TheoSnippetGallery`: the cards Siri and Shortcuts show (screenshots).
                    SnippetGallery()
                } else {
                    RootView()
                }
            }
            .environment(app)
            .modelContainer(app.container)
        }
        .defaultSize(width: 1100, height: 760)
        #if os(macOS)
        // Apps with a menu bar extra otherwise start without their main window.
        .defaultLaunchBehavior(.presented)
        #endif
        #if os(iOS)
        // The background refresh (the identifier matches BGTaskSchedulerPermittedIdentifiers in
        // Config/iOS/Info.plist): the new day, the backup and the widgets without opening Theo.
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            await BackgroundRefresh.run()
        }
        #endif
        .commands {
            #if os(macOS)
            // View → Show / Hide Sidebar (⌃⌘S), as in every Mac app with a sidebar.
            SidebarCommands()
            #endif
            TheoCommands(app: app)
        }

        #if os(macOS)
        // Help → Keyboard Shortcuts (⌘/): the keys worth knowing, in a small window of their own
        // (the sidebar shows each page's key while ⌘ is held).
        Window("Keyboard Shortcuts", id: "shortcuts") {
            ShortcutLegend()
                .padding(20)
                // Two columns, so the whole list fits a 13-inch MacBook's screen at every text size.
                .frame(width: 720)
                .theoStoredTextSize()
                .modifier(LiveTheoLook())
        }
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .defaultPosition(.topTrailing)

        // Help → Add Test Note… (⇧⌘K): what the owner notices while testing, with pictures.
        Window(TestNotesWindow.title, id: TestNotesWindow.id) {
            TestNotesView(store: TestNotesStore.shared)
                .frame(minWidth: 460, idealWidth: 540, minHeight: 480, idealHeight: 720)
                .environment(app)
                .theoBodyFont()
                .theoStoredTextSize()
                .modifier(LiveTheoLook())
        }
        .restorationBehavior(.disabled)
        .defaultLaunchBehavior(.suppressed)
        .defaultPosition(.trailing)

        Settings {
            SettingsView()
                .environment(app)
                .modelContainer(app.container)
                .modifier(LiveTheoLook())
                // The rows at Theo's text size too (inside the size, which they read).
                .theoBodyFont()
                .theoStoredTextSize()
        }

        // Hidden from Settings, or ⌘-dragged out of the menu bar (which the setter remembers).
        // The Quick Add shortcut, the Dock menu and Services work without it.
        MenuBarExtra(isInserted: Binding(
            get: { menuBarStyleRaw != MenuBarStyle.hidden.rawValue },
            set: { inserted in
                if !inserted { menuBarStyleRaw = MenuBarStyle.hidden.rawValue }
            }
        )) {
            MenuBarView()
                .environment(app)
                .modelContainer(app.container)
                .theoStoredTextSize()
                // The accent picked in Settings (its + icon, check circles, the focus line), not
                // the app's built-in yellow, and Theo's Light / Dark setting.
                .modifier(LiveTheoLook())
        } label: {
            MenuBarLabel()
                .environment(app)
                .modelContainer(app.container)
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}

extension AppModel {
    /// Whether a task line is selected, answered without fetching anything: the menus ask on
    /// every redraw, while typing too.
    var hasSelectedTasks: Bool {
        selectedRowIDs.contains { $0.hasPrefix("t-") }
    }

    /// What the Task menu acts on: the selected lines. On iPhone and iPad a list selects only in
    /// Select mode, so with none selected it's the line being typed in: a hardware keyboard's
    /// ⌘Return, ⌘I or ⌥⌘T work on it. With no line typed in either, the task whose details are
    /// open (the sheet). On the Mac, while a line of the list is typed in, it's that line (none
    /// while it's still empty), never the selection, which can be another line; typing anywhere
    /// else (the bottom bar, the search field, the details column) the commands are refused.
    var commandTasks: [TaskItem] {
        #if os(macOS)
        if let id = editingTaskID, NSApp.keyWindow?.firstResponder is NSTextView {
            guard let task = store.task(id: id), task.deletedAt == nil, !task.trimmedTitle.isEmpty else { return [] }
            return [task]
        }
        #endif
        let selected = selectedTasks
        #if os(iOS)
        if selected.isEmpty, let id = editingTaskID, let task = store.task(id: id),
           task.deletedAt == nil, !task.trimmedTitle.isEmpty {
            return [task]
        }
        if selected.isEmpty, detailTaskTakesCommands, let task = detailTask,
           task.deletedAt == nil, !task.trimmedTitle.isEmpty {
            return [task]
        }
        #endif
        return selected
    }

    /// Whether the Task menu has something to act on (`commandTasks`), answered without
    /// fetching anything.
    var hasCommandTasks: Bool {
        #if os(iOS)
        if editingTaskID != nil || (detailTask != nil && detailTaskTakesCommands) { return true }
        #elseif os(macOS)
        // The line being typed in, also with nothing selected. (Which field has the keys isn't
        // something the menu sees change; `run` and `commandTasks` check that when a key comes.)
        if editingTaskID != nil { return true }
        #endif
        return hasSelectedTasks
    }

    #if os(iOS)
    /// Whether the open Details task may take the Task menu's keys: not while the bottom bar,
    /// the search field or a line has the cursor (⌘Return there would check off the task
    /// beside it), and not while a stand is open, whose Save is ⌘Return too.
    private var detailTaskTakesCommands: Bool {
        editingTaskID == nil && !composerFocused && !searchFieldFocused && standTask == nil
    }
    #endif
}

/// Menu bar and iPad keyboard shortcuts.
struct TheoCommands: Commands {
    let app: AppModel

    /// Task commands act on the tour's practice page while the tour is open.
    private var target: AppModel { app.commandTarget }

    #if os(macOS)
    /// Text is being typed somewhere (the bottom bar, a line, the details, the search field or
    /// the menu bar panel): field editors and multi-line fields are text views.
    private var isEditingText: Bool {
        NSApp.keyWindow?.firstResponder is NSTextView
    }
    #endif

    /// No task selected (on iPhone and iPad, none typed in or in Details either): the Task menu's
    /// commands are dimmed (Start Focus aside: without a task it opens the timer, which offers
    /// today's top tasks). Read from the selected rows' ids, without fetching the tasks.
    private var nothingSelected: Bool {
        !target.hasCommandTasks
    }

    #if os(iOS)
    /// iPhone and iPad: typing in the line ends (the cursor leaves it), as before a tap on its
    /// circle, so the menu doesn't finish a line that's still open for typing.
    private func endTyping() {
        _ = UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
    #endif

    /// Runs a command that shows something in the main window. On the Mac that window may be
    /// closed (Theo keeps running in the menu bar) or behind Settings or Keyboard Shortcuts:
    /// it comes forward (or opens) first, and the command runs once it's there. Otherwise the
    /// page change would happen out of sight, and a sheet asked for (Focus, Day Review, New
    /// Group) would pop up whenever the window next opened.
    private func inMainWindow(_ action: @escaping @MainActor () -> Void) {
        #if os(macOS)
        if MainWindow.ownsKeyWindow {
            action()
            return
        }
        let wasVisible = MainWindow.isVisible
        // Activates Theo, and opens the main window when none is showing.
        MainWindow.reopen()
        Task { @MainActor in
            // Up to three seconds for the window to come forward, then a moment for the page
            // and its fields to take the change (a reopened window builds its pages first, as
            // the Dock menu's New Task waits for).
            var waited = 0
            while !MainWindow.ownsKeyWindow && waited < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            try? await Task.sleep(for: .milliseconds(wasVisible ? 50 : 500))
            action()
        }
        #else
        action()
        #endif
    }

    /// ⌘N. iPhone and iPad: open Details close first (they keep what was typed as they go), and
    /// the bar takes the cursor once the sheet is gone, instead of the bar hidden behind it.
    private func newTask() {
        #if os(iOS)
        let target = app.commandTarget
        if target.detailTask != nil {
            // A stand being written over the details would go with them: left alone.
            guard !Self.sheetOverDetails else { return }
            // Closed for something else: typing doesn't go on in the line (only a plain close
            // resumes it).
            target.resumeLineID = nil
            target.detailTask = nil
            Task { @MainActor in
                // Long enough for the sheet's closing animation.
                try? await Task.sleep(for: .milliseconds(600))
                // Not if something else opened meanwhile (a reminder, a second key): the bar
                // would sit behind it.
                guard !target.hasOpenSheet else { return }
                target.requestQuickEntry()
            }
            return
        }
        target.requestQuickEntry()
        #else
        app.commandTarget.requestQuickEntry()
        #endif
    }

    #if os(iOS)
    /// Something is presented over a sheet in the window in front (the stand opened from
    /// Details, an alert): a key must not close the sheet beneath it.
    private static var sheetOverDetails: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.contains(where: { scene in
            scene.activationState == .foregroundActive
                && scene.keyWindow?.rootViewController?.presentedViewController?.presentedViewController != nil
        })
    }

    /// A sheet a page presents itself (All Tasks' Filters, a Matrix cell's list) or an alert:
    /// AppModel doesn't track it. The search field's controller while it's typed in isn't one,
    /// nor is one on its way out (a sheet closing, a menu just picked from): a key pressed then
    /// still opens its sheet, as before, once that one is gone.
    private static var untrackedSheetUp: Bool {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.contains { scene in
            guard scene.activationState == .foregroundActive else { return false }
            var presented = scene.keyWindow?.rootViewController?.presentedViewController
            while let shown = presented, shown is UISearchController || shown.isBeingDismissed {
                presented = shown.presentedViewController
            }
            return presented != nil
        }
    }

    /// A sheet other than Details is up (a stand, Move…, the group editor, Import, Settings, the
    /// timer): the items that would open a sheet are dimmed. SwiftUI can't show one over it, and
    /// closing it from a key could throw away what it holds. Over Details they work
    /// (`openSheet(on:_:)`).
    private func sheetBlocksKeys(_ model: AppModel) -> Bool {
        model.hasOpenSheet && model.detailTask == nil
    }
    #endif

    /// Opens a sheet (or the Matrix grid) from a key or a menu item. iPhone and iPad: SwiftUI
    /// can't put a sheet over another one (it does nothing, and the sheet pops up later, when the
    /// one in front closes), so open Details close first (they keep what was typed as they go)
    /// and the sheet follows once they're gone, as for ⌘N. Over a stand or an alert in Details,
    /// or over any other sheet, nothing happens. Mac: at once, as before (its details are a
    /// column).
    private func openSheet(on target: AppModel, _ show: @escaping @MainActor (AppModel) -> Void) {
        #if os(iOS)
        guard target.hasOpenSheet else {
            // Not on the tour's practice page: it sits in the tour's own cover.
            if target.isSandbox || !Self.untrackedSheetUp { show(target) }
            return
        }
        guard target.detailTask != nil, !target.sheetHoldsWork, !Self.sheetOverDetails else { return }
        // Closed for something else: typing doesn't go on in the line (only a plain close
        // resumes it).
        target.resumeLineID = nil
        target.detailTask = nil
        Task { @MainActor in
            // Long enough for the sheet's closing animation.
            try? await Task.sleep(for: .milliseconds(600))
            // Not if something else opened meanwhile (a reminder, a second key): two sheets at
            // once, and one would pop up later.
            guard !target.hasOpenSheet, target.tour == nil else { return }
            show(target)
        }
        #else
        show(target)
        #endif
    }

    /// A page from the Go menu, in the main window (brought forward first on the Mac).
    private func goTo(_ item: SidebarItem) {
        inMainWindow { showPage(item) }
    }

    /// Shows the page. On the Mac the keyboard goes to the page's list, so ↓, Space and Return
    /// work at once instead of staying in the sidebar or a field.
    private func showPage(_ item: SidebarItem) {
        let target = app.commandTarget
        target.go(item)
        #if os(macOS)
        target.wantsListFocus = true
        #endif
    }

    /// A favorite group or view (⌃⌘1–9): always the person's own page in the main window, never
    /// the tour's practice page, which doesn't have it.
    private func showFavorite(_ item: SidebarItem) {
        inMainWindow {
            app.go(item)
            #if os(macOS)
            app.wantsListFocus = true
            #endif
        }
    }

    /// ⌘← / ⌘→: Today shows the day before or after the one it shows (switching to Today first);
    /// on Plan, Plan steps its own day and stays in front.
    /// While text is typed they move the cursor to the start or end of the line, as in any Mac
    /// text field: the menu gets the keys before the field does.
    private func stepDay(_ delta: Int) {
        #if os(macOS)
        if isEditingText {
            // What ⌘← and ⌘→ do in any Mac text field.
            let move = delta < 0
                ? #selector(NSStandardKeyBindingResponding.moveToLeftEndOfLine(_:))
                : #selector(NSStandardKeyBindingResponding.moveToRightEndOfLine(_:))
            _ = NSApp.sendAction(move, to: nil, from: nil)
            return
        }
        #endif
        inMainWindow {
            let target = app.commandTarget
            // Plan in front (no search over it, no page on top of it): its own day, as a tap on
            // its day strip.
            if target.selection == .plan && target.searchText.isEmpty && target.detailPath.isEmpty {
                target.planStepRequest = PlanStep(delta: delta)
                return
            }
            if target.selection != .today { showPage(.today) }
            // As the ‹ › in the Today card: the page glides to the other day.
            Motion.animate(Motion.list) { target.stepToday(by: delta) }
        }
    }

    /// ⌘] / ⌘[: the line being typed in, else the first selected line, one level in or out.
    /// (On the Mac the menu gets the keys before the line, so it passes them on to the line.)
    private func indent(by delta: Int) {
        #if os(macOS)
        if isEditingText {
            if let id = target.editingTaskID { target.indentRequest = IndentRequest(taskID: id, delta: delta) }
            return
        }
        #endif
        run { target in
            #if os(iOS)
            // iPhone and iPad: with none selected, the line being typed in (a new, still empty
            // one too), as the Mac does while typing.
            if !target.hasSelectedTasks, let id = target.editingTaskID {
                target.indentRequest = IndentRequest(taskID: id, delta: delta)
                return
            }
            #endif
            // The first selected line (on iPhone and iPad with none, the task whose details are
            // open: `commandTasks`).
            if let task = target.commandTasks.first { target.indentRequest = IndentRequest(taskID: task.uuid, delta: delta) }
        }
    }

    /// Runs a Task command on the selected tasks. On the Mac a ⌘ shortcut reaches the menu before
    /// the field being typed in: while a line of the list is typed in, the commands act on that
    /// line (`commandTasks`), which becomes the selected one, so a line selected before can't
    /// take the next key; while text is edited anywhere else (the bottom bar, the search field,
    /// the details column) they do nothing, so typing never finishes, moves or changes a task
    /// that may not even be in sight. Nor while Settings, Keyboard Shortcuts or the menu bar
    /// panel is in front: the selection is the main window's, out of sight behind them.
    private func run(_ action: (AppModel) -> Void) {
        #if os(macOS)
        let typing = isEditingText
        guard !typing || target.editingTaskID != nil else { return }
        guard MainWindow.ownsKeyWindow else { return }
        if typing, let task = target.commandTasks.first, target.selectedRowIDs != [task.rowID] {
            target.selectedRowIDs = [task.rowID]
        }
        #else
        // Test Notes (a sheet UIKit shows over everything): ⌘Return there adds the note and
        // never finishes the task behind it.
        guard !TestNotesPresenter.isShowing else { return }
        #endif
        // A priority, deadline or plan from the menu re-ranks the line: it glides there.
        Motion.animate(Motion.list) { action(target) }
    }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Task") { inMainWindow { newTask() } }
                .keyboardShortcut("n")
                #if os(iOS)
                // Not over a sheet holding something half done (a stand, Move…, Settings): a key
                // must never throw it away. Details close for it (see `newTask()`).
                .disabled(app.commandTarget.hasOpenSheet && app.commandTarget.detailTask == nil)
                #endif
            Button("New Group…") { inMainWindow { openSheet(on: app.commandTarget) { $0.groupEditor = .new } } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                #if os(iOS)
                .disabled(sheetBlocksKeys(app.commandTarget))
                #endif
            Divider()
            Button("Import from Notes…") { inMainWindow { openSheet(on: app) { $0.showImport = true } } }
                .keyboardShortcut("i", modifiers: [.command, .shift])
                #if os(iOS)
                // Not behind the tour either (Import is the main window's), as Settings.
                .disabled(app.tour != nil || sheetBlocksKeys(app))
                #endif
        }

        #if os(iOS)
        // ⌘, opens Settings on the iPad too, as on every Apple keyboard (the Mac's Settings
        // window has it already). Not while the tour covers the window, nor over another sheet
        // (over Details, they close first).
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openSheet(on: app) { $0.showSettings = true } }
                .keyboardShortcut(",")
                .disabled(app.tour != nil || sheetBlocksKeys(app))
        }
        #endif

        CommandGroup(after: .toolbar) {
            Button("Bigger Text") { TextSizeChoice.step(1) }
                .keyboardShortcut("+")
            Button("Smaller Text") { TextSizeChoice.step(-1) }
                .keyboardShortcut("-")
            Button("Standard Text Size") { TextSizeChoice.reset() }
                .keyboardShortcut("0")
            #if os(macOS)
            Button(app.showInspector ? "Hide Details" : "Show Details") {
                Motion.animate(Motion.layout) { app.showInspector.toggle() }
            }
                .keyboardShortcut("i", modifiers: [.command, .option])
            #endif
            Divider()
        }

        // Today's Group By and Finished Tasks, under Show / Hide Sidebar, where a Mac app keeps
        // how its content is shown (still in Today's ⋯ menu too); the iPad's View menu too.
        CommandGroup(after: .sidebar) {
            TodayViewOptions()
        }

        CommandMenu("Go") {
            // Searches every task from any page (the field at the top of the Mac's sidebar, the
            // iPad's toolbar field, the Search tab on iPhone).
            Button("Find…") { inMainWindow { app.wantsSearchFocus = true } }
                .keyboardShortcut("f")
            Divider()
            Button("Today") {
                inMainWindow {
                    // Today itself, not a day stepped away to earlier.
                    app.commandTarget.stepToday(by: 0)
                    showPage(.today)
                }
            }
                .keyboardShortcut("1")
            Button("Previous Day") { stepDay(-1) }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Button("Next Day") { stepDay(1) }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Back to Today") {
                inMainWindow {
                    let target = app.commandTarget
                    Motion.animate(Motion.list) { target.stepToday(by: 0) }
                    showPage(.today)
                }
            }
                .keyboardShortcut("t")
            Divider()
            Button("Plan") { goTo(.plan) }
                .keyboardShortcut("2")
            Button("Upcoming") { goTo(.upcoming) }
                .keyboardShortcut("3")
            Button("Matrix") { goTo(.matrix) }
                .keyboardShortcut("4")
            Button("Quick Entry") { goTo(.quickEntry) }
                .keyboardShortcut("5")
            Button("History") { goTo(.history) }
                .keyboardShortcut("6")
            Button("Recently Deleted") { goTo(.trash) }
                .keyboardShortcut("7")
            Button("Priority") { goTo(.priority) }
                .keyboardShortcut("8")
            Button("Day Review") {
                inMainWindow { openSheet(on: app.commandTarget) { $0.reviewDay = DayRef(start: $0.dayStart) } }
            }
                .keyboardShortcut("9")
                #if os(iOS)
                .disabled(sheetBlocksKeys(app.commandTarget))
                #endif
            Divider()
            Button("Overview") { goTo(.overview) }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button("Mail") { goTo(.mail) }
                .keyboardShortcut("e", modifiers: [.command, .shift])
            Button("Buddy") { goTo(.buddy) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button("All Tasks") { goTo(.allTasks) }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            // The sidebar's Favorites, in its order, as Mail's Go to Favorite Mailbox. The tour's
            // practice page has none of them.
            let favorites = Array(app.favoritePages.prefix(9))
            if !favorites.isEmpty {
                Divider()
                ForEach(Array(favorites.enumerated()), id: \.offset) { index, page in
                    Button(page.title) { showFavorite(page.item) }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .control])
                }
                .disabled(app.tourModel != nil)
            }
            Divider()
            Button("Focus Timer") { inMainWindow { openSheet(on: app.commandTarget) { $0.showFocus = true } } }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                #if os(iOS)
                .disabled(sheetBlocksKeys(app.commandTarget))
                #endif
        }

        CommandGroup(replacing: .help) {
            // On the main window: the tour is a sheet there. iPhone and iPad: as the other items
            // that open a sheet (`openSheet(on:_:)`), so it never pops up later behind one.
            Button("Theo Tour") { inMainWindow { openSheet(on: app) { $0.startTour() } } }
                #if os(iOS)
                .disabled(app.tour != nil || sheetBlocksKeys(app))
                #endif
            #if os(macOS)
            Button("Keyboard Shortcuts") {
                if let open = MainWindow.opener { open(id: "shortcuts") }
            }
                .keyboardShortcut("/")
            Divider()
            // What the owner notices while testing, with a picture of the window in front.
            Button("Add Test Note…") { TestNotesWindow.addNote() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            Button("Test Notes") { TestNotesWindow.open() }
            #else
            Divider()
            // iPad with a keyboard: as the round button, over any sheet.
            Button("Add Test Note…") { TestNotesPresenter.open() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
            #endif
        }

        CommandMenu("Task") {
            // Read once for all the commands below.
            let noSelection = nothingSelected
            #if os(iOS)
            // A sheet other than Details is up: what would open a sheet is dimmed.
            let sheetUp = sheetBlocksKeys(target)
            #endif
            Button("Mark as Done / Not Done") {
                run { target in
                    let tasks = target.commandTasks
                    guard !tasks.isEmpty else { return }
                    let typedID = tasks.count == 1 ? target.editingTaskID : nil
                    #if os(macOS)
                    let typed = isEditingText && typedID == tasks[0].uuid
                    // Typed in a line: the line is left first, so what was typed in it counts.
                    if typed { _ = NSApp.keyWindow?.makeFirstResponder(nil) }
                    #else
                    let typed = !target.hasSelectedTasks && typedID == tasks[0].uuid
                    #endif
                    let onScreen = tasks.allSatisfy { target.rowIDsOnScreen.contains($0.rowID) }
                    #if os(iOS)
                    // None selected (the line being typed in, the details' fields): typing ends
                    // first, unless the list takes the typed line on to the next one.
                    if !target.hasSelectedTasks && !(typed && onScreen) { endTyping() }
                    #endif
                    // Lines of the list on screen: checked off as Space does (ongoing ones are
                    // logged), and on to the next open line.
                    if onScreen {
                        target.checkRequest = CheckRequest(taskIDs: tasks.map(\.uuid), typedLine: typed)
                        return
                    }
                    // One line as its checkbox (Undo when it does more than tick the line);
                    // several together, ongoing ones logged, as Space does.
                    target.markDone(tasks, !tasks.allSatisfy(\.isDone))
                }
            }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(noSelection)
            Button("New Subtask") {
                run { target in
                    if let task = target.commandTasks.first { target.addSubtask(to: task) }
                }
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Details…") {
                run { target in
                    if let task = target.commandTasks.first {
                        #if os(iOS)
                        // From the line being typed in: typing goes on there once they close.
                        if !target.hasSelectedTasks && target.editingTaskID == task.uuid { target.resumeLineID = task.uuid }
                        #endif
                        target.showDetails(task)
                        #if os(macOS)
                        // The cursor goes to the description in the details column. A request
                        // no column took soon is dropped, so it never lands in another task's
                        // details later.
                        target.wantsDetailsFocus = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(600))
                            target.wantsDetailsFocus = false
                        }
                        #endif
                    }
                }
            }
            .keyboardShortcut("i")
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Button("Duplicate") {
                run { target in
                    for task in target.commandTasks { target.store.duplicate(task) }
                }
            }
            .keyboardShortcut("d")
            .disabled(noSelection)
            Divider()
            Button("Move Up") {
                run { target in
                    if let task = target.commandTasks.first { target.moveRequest = MoveRequest(taskID: task.uuid, up: true) }
                }
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Move Down") {
                run { target in
                    if let task = target.commandTasks.first { target.moveRequest = MoveRequest(taskID: task.uuid, up: false) }
                }
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Make Subtask of Line Above") {
                indent(by: 1)
            }
            .keyboardShortcut("]")
            .disabled(noSelection && target.editingTaskID == nil)
            Button("Outdent") {
                indent(by: -1)
            }
            .keyboardShortcut("[")
            .disabled(noSelection && target.editingTaskID == nil)
            Divider()
            Menu("Priority") {
                ForEach(Priority.allCases.reversed()) { priority in
                    Button(priority.title) {
                        run { target in target.store.setPriority(target.commandTasks, priority) }
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(priority.rawValue)")), modifiers: [.command, .option])
                }
            }
            .disabled(noSelection)
            Button("Raise Priority") {
                run { target in
                    for task in target.commandTasks { target.store.setPriority([task], task.priority.next) }
                }
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(noSelection)
            // Also without a task: the timer then offers today's top tasks.
            Button("Start Focus") {
                run { target in
                    let task = target.commandTasks.first
                    #if os(iOS)
                    // Over the timer itself it starts there, in sight.
                    if target.showFocus && !target.sheetHoldsWork {
                        target.startFocus(on: task)
                        return
                    }
                    #endif
                    // The timer starts once it can be seen (over Details: once they've closed).
                    openSheet(on: target) { $0.startFocus(on: task) }
                }
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            #if os(iOS)
            .disabled(sheetUp && !target.showFocus)
            #endif
            // The running timer, without opening it.
            let focusPaused = target.focus?.isPaused == true
            Button(focusPaused ? "Resume Focus" : "Pause Focus") {
                let target = self.target
                if target.focus?.isPaused == true {
                    target.resumeFocus()
                } else {
                    target.pauseFocus()
                }
            }
            .keyboardShortcut("f", modifiers: [.command, .option, .shift])
            .disabled(target.focus == nil)
            Button("Stop Focus") {
                target.stopFocus()
            }
            .disabled(target.focus == nil)
            Button("Record Stand…") {
                run { target in
                    if let task = target.commandTasks.first, !task.isDone { openSheet(on: target) { $0.standTask = task } }
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Button("Place in Matrix…") {
                run { target in
                    if let task = target.commandTasks.first { openSheet(on: target) { $0.matrixTask = task } }
                }
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Menu("Estimate") {
                ForEach(PowerHours.presets, id: \.self) { value in
                    Button(PowerHours.format(value)) {
                        run { target in target.store.setEstimate(target.commandTasks, value) }
                    }
                }
                Button("None") {
                    run { target in target.store.setEstimate(target.commandTasks, 0) }
                }
                Divider()
                // One preset up or down, each task from its own estimate (one save per new
                // value, also with every line selected).
                Button("More Power Hours") {
                    run { target in
                        let byValue = Dictionary(grouping: target.commandTasks) { PowerHours.step($0.estimate, by: 1) }
                        for (value, tasks) in byValue { target.store.setEstimate(tasks, value) }
                    }
                }
                .keyboardShortcut(.upArrow, modifiers: [.command, .control])
                Button("Fewer Power Hours") {
                    run { target in
                        let byValue = Dictionary(grouping: target.commandTasks) { PowerHours.step($0.estimate, by: -1) }
                        for (value, tasks) in byValue { target.store.setEstimate(tasks, value) }
                    }
                }
                .keyboardShortcut(.downArrow, modifiers: [.command, .control])
            }
            .disabled(noSelection)
            Button("Ongoing / Not Ongoing") {
                run { target in
                    let tasks = target.commandTasks
                    target.store.setOngoing(tasks, !tasks.allSatisfy(\.isOngoing))
                }
            }
            .disabled(noSelection)
            Button("Fold / Unfold Subtasks") {
                run { target in
                    if let task = target.commandTasks.first { Motion.animate(Motion.list) { target.toggleSubtasks(task) } }
                }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Deadline Today") {
                run { target in target.store.setDue(target.commandTasks, QuickDate.today.date(from: target.dayStart)) }
            }
            .keyboardShortcut("t", modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Deadline Tomorrow") {
                run { target in target.store.setDue(target.commandTasks, QuickDate.tomorrow.date(from: target.dayStart)) }
            }
            .keyboardShortcut("t", modifiers: [.command, .option, .shift])
            .disabled(noSelection)
            // No shortcut: ⌥⌘D belongs to the Dock and ⌃⌘D to Look Up.
            Button("Deadline…") {
                run { target in
                    let tasks = target.commandTasks
                    if !tasks.isEmpty { openSheet(on: target) { $0.dateBatch = TaskBatch(tasks: tasks) } }
                }
            }
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Button("Plan for Today") {
                run { target in target.plan(target.commandTasks, for: target.dayStart) }
            }
            // ⌥⌘J ("jetzt"): ⌥⌘D belongs to the Mac (it shows and hides the Dock).
            .keyboardShortcut("j", modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Plan for Tomorrow") {
                run { target in target.deferToTomorrow(target.commandTasks) }
            }
            .keyboardShortcut("l", modifiers: [.command, .option])
            .disabled(noSelection)
            Button("Plan for…") {
                run { target in
                    let tasks = target.commandTasks.filter { !$0.isDone }
                    if !tasks.isEmpty { openSheet(on: target) { $0.planBatch = TaskBatch(tasks: tasks) } }
                }
            }
            .keyboardShortcut("k", modifiers: [.command, .option])
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Button("Move to…") {
                run { target in
                    let tasks = target.commandTasks
                    if !tasks.isEmpty { openSheet(on: target) { $0.moveBatch = TaskBatch(tasks: tasks) } }
                }
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Button("Tags…") {
                run { target in
                    let tasks = target.commandTasks
                    if !tasks.isEmpty { openSheet(on: target) { $0.tagBatch = TaskBatch(tasks: tasks) } }
                }
            }
            .disabled(noSelection)
            #if os(iOS)
            .disabled(sheetUp)
            #endif
            Divider()
            // Dimmed with nothing selected, ⌘⌫ reaches the field being typed in by itself.
            Button("Delete") {
                #if os(macOS)
                if isEditingText {
                    // ⌘⌫ while typing deletes back to the start of the line, as everywhere on the Mac.
                    _ = NSApp.sendAction(#selector(NSStandardKeyBindingResponding.deleteToBeginningOfLine(_:)), to: nil, from: nil)
                    return
                }
                // Not the main window's lines while Settings or another window is in front: the
                // Undo it offers would show where nobody sees it.
                guard MainWindow.ownsKeyWindow else { return }
                #endif
                target.delete(target.selectedTasks)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            // Only selected lines, never the line being typed in: there ⌘⌫ deletes back to the
            // start of the line.
            .disabled(!target.hasSelectedTasks)
        }
    }
}

/// View → Group Today By and Finished Tasks, each a submenu with the current choice ticked,
/// the same settings as Today's ⋯ menu.
private struct TodayViewOptions: View {
    @AppStorage(Prefs.todayGrouping) private var groupingRaw = TodayGrouping.ranked.rawValue
    @AppStorage(Prefs.completedMode) private var completedRaw = CompletedMode.bottom.rawValue

    var body: some View {
        Picker("Group Today By", selection: $groupingRaw) {
            ForEach(TodayGrouping.allCases) { grouping in
                Text(grouping.title).tag(grouping.rawValue)
            }
        }
        .pickerStyle(.menu)
        Picker("Finished Tasks", selection: $completedRaw) {
            ForEach(CompletedMode.allCases) { mode in
                Text(mode.title).tag(mode.rawValue)
            }
        }
        .pickerStyle(.menu)
    }
}

#if os(macOS)
/// Theo's accent and its Light / Dark setting, live (picked in Settings or arriving from another
/// device), for the windows outside RootView, which sets them for the main window: Settings,
/// Keyboard Shortcuts and the menu bar panel.
private struct LiveTheoLook: ViewModifier {
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceChoice.system.rawValue

    func body(content: Content) -> some View {
        content
            .tint((AccentChoice(rawValue: accentRaw) ?? .standard).color)
            .preferredColorScheme((AppearanceChoice(rawValue: appearanceRaw) ?? .system).colorScheme)
    }
}
#endif
