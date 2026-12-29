#if os(macOS)
import AppKit
import CoreServices
import SwiftData
import SwiftUI
import TheoCore

/// Theo's main window, the one with the pages, told apart from Settings, the Quick Add panel and
/// the menu bar panel: "Open Theo", the Dock menu, banner clicks and links open it even while only
/// Settings is open. `WindowFitter` registers each main window as it appears.
enum MainWindow {
    /// The main windows seen so far (weakly: a closed one may go away).
    nonisolated(unsafe) private static let registered = NSHashTable<NSWindow>.weakObjects()
    /// Set once the first one registered. Before that (the first moments after launch) any
    /// ordinary window counts, Settings and panels aside.
    nonisolated(unsafe) private static var hasRegistered = false
    /// Opens a new main window (`openWindow(id: "main")`), handed over by the menu bar icon,
    /// which is there from launch on.
    @MainActor static var opener: OpenWindowAction?

    @MainActor
    static func register(_ window: NSWindow) {
        registered.add(window)
        hasRegistered = true
        // It arrived: the next ask for a new window is a real one again (`openNew`).
        lastOpened = nil
    }

    /// Theo's main windows, on screen or not.
    static var windows: [NSWindow] {
        if hasRegistered { return registered.allObjects }
        return NSApp.windows.filter { window in
            guard window.canBecomeMain, !(window is NSPanel) else { return false }
            return !(window.identifier?.rawValue ?? "").localizedCaseInsensitiveContains("settings")
        }
    }

    /// A main window is on screen (Settings alone doesn't count).
    static var isVisible: Bool {
        windows.contains { $0.isVisible }
    }

    /// A main window is in the Dock.
    static var isInDock: Bool {
        windows.contains { $0.isMiniaturized }
    }

    /// The window in front (the key one) is a main window, or a sheet or popover on one (the
    /// tour's practice page, a sheet over the Stand overview). False while Settings, Keyboard
    /// Shortcuts or the menu bar panel is in front, or no window is open at all: the menu's
    /// commands then bring the main window forward first, or leave its tasks alone.
    @MainActor static var ownsKeyWindow: Bool {
        let mains = windows
        var window: NSWindow? = NSApp.keyWindow
        while let current = window {
            if mains.contains(where: { $0 === current }) { return true }
            window = current.sheetParent ?? current.parent
        }
        return false
    }

    /// Theo to the front with its main window: the one on screen comes forward (in front of
    /// Settings), one in the Dock comes back, and when there's none a new one opens. Works from
    /// anywhere, no SwiftUI environment needed.
    @MainActor
    static func reopen() {
        NSApp.activate()
        if showExisting() || openNew() { return }
        // Last resort: the "reopen" Apple event a click on the Dock icon sends.
        sendReopenEvent()
    }

    /// The main window on screen comes to the front, or one in the Dock comes back. False when
    /// there's neither.
    @MainActor
    static func showExisting() -> Bool {
        let all = windows
        if let shown = all.first(where: { $0.isVisible }) {
            shown.makeKeyAndOrderFront(nil)
            return true
        }
        if let docked = all.first(where: { $0.isMiniaturized }) {
            docked.deminiaturize(nil)
            return true
        }
        return false
    }

    /// When the last new main window was asked for.
    @MainActor private static var lastOpened: Date?

    /// A new main window, once the menu bar icon has handed over how to open one. A second ask
    /// within two seconds (⌘1 then ⌘2, a held key) counts the window already on its way, so only
    /// one opens.
    @MainActor
    static func openNew() -> Bool {
        guard let opener else { return false }
        if let last = lastOpened, Date().timeIntervalSince(last) < 2 { return true }
        lastOpened = Date()
        print("Theo: opening a main window")
        opener(id: "main")
        return true
    }

    @MainActor
    private static func sendReopenEvent() {
        let target = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEReopenApplication),
            targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        do {
            _ = try event.sendEvent(options: [.noReply], timeout: 2)
        } catch {
            print("Theo: reopen event failed: \(error)")
        }
    }
}

/// The menu bar icon. It is the one SwiftUI view that exists right after launch, so it
/// makes sure the main window is open (apps with a menu bar extra can start without it) and
/// hands `MainWindow` the way to open another (the main window hands it over too, for when the
/// icon is hidden). While a focus timer runs it shows the time left ("⏱ 23:41", a cup during a
/// break, a pause sign while paused), and it ends a phase that ran out even with every window
/// closed, so the break starts on time. Otherwise a check mark, with how many tasks today still
/// has open when Settings asks for it.
struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AppModel.self) private var app
    @AppStorage(MenuBarStyle.preferenceKey) private var styleRaw = MenuBarStyle.icon.rawValue
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil })
    private var groups: [TaskGroup]
    /// The clock the time left is read on, every second while a phase runs.
    @State private var now = Date()

    var body: some View {
        icon
            .task {
                MainWindow.opener = openWindow
                try? await Task.sleep(for: .milliseconds(600))
                guard !MainWindow.isVisible, !MainWindow.isInDock else { return }
                print("Theo: opening main window from menu bar label")
                openWindow(id: "main")
            }
            .task(id: app.focus) {
                guard let session = app.focus, !session.isPaused else { return }
                while !Task.isCancelled {
                    let date = Date()
                    now = date
                    if session.remaining(at: date) <= 0 {
                        // The next phase changes `app.focus`, which starts this again.
                        app.tickFocus(now: date)
                        return
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }

    /// One Image: the menu bar shows a label's single Image whole, but drops a symbol placed
    /// inside a Text. So the symbol and its text are drawn into one picture (`barImage`).
    @ViewBuilder
    private var icon: some View {
        if let session = app.focus {
            let symbol: String = session.isPaused ? "pause.circle" : (session.phase == .rest ? "cup.and.saucer.fill" : "scope")
            let clock = FocusView.clockText(session.remaining(at: now))
            Image(nsImage: Self.barImage(symbol: symbol, text: clock))
                .accessibilityLabel("Focus, \(clock) left")
        } else {
            // Counted only when it's shown; nothing left open shows the check alone.
            let count = styleRaw == MenuBarStyle.count.rawValue ? todayCount : 0
            if count > 0 {
                Image(nsImage: Self.barImage(symbol: "checkmark.circle", text: "\(count)"))
                    .accessibilityLabel("\(count) open today")
            } else {
                Image(systemName: "checkmark.circle")
            }
        }
    }

    /// A symbol and a short text side by side, as one template picture: the menu bar tints it
    /// for its light or dark look, as it does its own symbols.
    @MainActor
    private static func barImage(symbol: String, text: String) -> NSImage {
        let content = HStack(spacing: 3) {
            Image(systemName: symbol)
            Text(text)
                .monospacedDigit()
        }
        .font(.system(size: 13))
        .foregroundStyle(Color.black)
        let renderer = ImageRenderer(content: content)
        // The sharpest screen's scale (at least 2x), not the key window's screen: every menu
        // bar shows this one picture, and a 2x one still draws cleanly on a 1x display.
        let scale = max(2, NSScreen.screens.map(\.backingScaleFactor).max() ?? 2)
        renderer.scale = scale
        guard let drawn = renderer.cgImage else {
            let fallback = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage()
            fallback.isTemplate = true
            return fallback
        }
        // Sized in points, so it's as tall as the menu bar's text, not twice as tall.
        let image = NSImage(cgImage: drawn, size: NSSize(width: CGFloat(drawn.width) / scale,
                                                         height: CGFloat(drawn.height) / scale))
        image.isTemplate = true
        return image
    }

    /// Open tasks on today's page, counted as the sidebar counts Today.
    private var todayCount: Int {
        let today = app.dayStart
        return openTasks.activeOnly(groups).focusFiltered(groups, ids: app.focusFilterShown)
            .filter { PageBuilder.isOnToday($0, dayStart: today) }.count
    }
}

/// The Mac's app-level hooks: the Quick Add shortcut, the daily care a window's scene phase
/// doesn't trigger on the Mac (it stays "active" for days), a save on quit, and the Dock menu.
/// Last-resort safety net: if there is still no window shortly after launch, it sends itself the
/// same "reopen" Apple event a click on the Dock icon sends.
final class TheoMacAppDelegate: NSObject, NSApplicationDelegate {
    /// Moves Theo into the new day also while its window is closed (the menu bar and the Quick
    /// Add panel then show and plan for today, not yesterday).
    private var dayTimer: Timer?

    /// Before any window opens: no window tabs (each would mirror the one window, since every
    /// page lives in one model; View would offer Show Tab Bar), and "Add to Theo" in every app's
    /// Services menu.
    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            NSWindow.allowsAutomaticWindowTabbing = false
            TheoServices.register()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        dayTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated {
                AppModel.shared?.refreshDay()
                // A focus phase that ran out ends on time also while the menu bar icon is hidden
                // and every window is closed (the icon's own clock checks it otherwise).
                AppModel.shared?.tickFocus()
                // Mail per the interval in Settings, also with every window closed.
                AppModel.shared?.mail.refreshPerInterval()
            }
        }
        // A few seconds' leeway lets the Mac group this wakeup with others (saves battery).
        dayTimer?.tolerance = 6
        // CloudKit's silent pushes: changes from the iPhone arrive within seconds instead of
        // whenever the Mac happens to check.
        NSApplication.shared.registerForRemoteNotifications()
        MainActor.assumeIsolated {
            HotKeyChoice.retireRefused()
            GlobalHotKey.shared.apply(HotKeyChoice.stored)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !MainWindow.isVisible else { return }
            print("Theo: opening main window via reopen event")
            MainWindow.reopen()
        }
        // Screenshots: the Quick Add panel over the window, with a sample task typed in.
        if ProcessInfo.processInfo.arguments.contains("-TheoQuickAddPanel") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                QuickAddPanel.shared.state.text = "Report bis Freitag !! #work"
                QuickAddPanel.shared.show()
            }
        }
        let arguments = ProcessInfo.processInfo.arguments
        // Screenshots: Help → Keyboard Shortcuts, its small window beside the main one.
        if arguments.contains("-TheoShortcutsWindow") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                guard let open = MainWindow.opener else {
                    ShotLog.note("no window opener for the keyboard shortcuts")
                    return
                }
                open(id: "shortcuts")
                ShotLog.note("keyboard shortcuts window opened")
            }
        }
        // Opened again during a break (or the Mac restarted in one): the break covers the
        // screens again until it's over.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard let app = AppModel.shared else { return }
            app.tickFocus()
            BreakScreen.shared.update(for: app)
        }
        // Screenshots: Test Notes with a note begun on Today and two made-up ones.
        if arguments.contains("-TheoTestNotes") { TestNotesWindow.showForScreenshots() }
        // Screenshots: the break screen, a little over two minutes into the break after a
        // stretch on today's first task.
        if arguments.contains("-TheoBreakScreen") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                guard let app = AppModel.shared else { return }
                let planned = app.store.liveTasks().filter { !$0.isDone && $0.isPlanned(for: app.dayStart) }
                app.startFocus(on: planned.first, show: false)
                guard var session = app.focus else { return }
                session.phase = .rest
                session.rounds = 1
                session.duration = app.breakMinutes * 60
                session.startedAt = Date().addingTimeInterval(-138)
                session.pausedRemaining = nil
                app.focus = session
                BreakScreen.shared.update(for: app)
            }
        }
        // Screenshots: the focus timer opened without a task (today's top tasks to pick from),
        // or running on today's first task while Plan shows (the toolbar pill, the menu bar time).
        if arguments.contains("-TheoFocusPicker") || arguments.contains("-TheoFocusRunning") {
            let running = arguments.contains("-TheoFocusRunning")
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                guard let app = AppModel.shared else { return }
                guard running else {
                    app.showFocus = true
                    return
                }
                let planned = app.store.liveTasks().filter { !$0.isDone && $0.isPlanned(for: app.dayStart) }
                app.startFocus(on: planned.first)
                try? await Task.sleep(for: .seconds(1.5))
                app.showFocus = false
                app.go(.plan)
            }
        }
    }

    /// A click on the Dock icon while only Settings (or the menu bar panel) is open: macOS counts
    /// that as a window shown and would bring nothing up, so the main window comes forward (or
    /// opens) here.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated { () -> Bool in
            guard flag, !MainWindow.isVisible else { return true }
            let handled = MainWindow.showExisting() || MainWindow.openNew()
            return !handled
        }
    }

    /// Switching back to Theo: a new day, the daily backup and the reminders are checked here,
    /// because the window's scene phase doesn't change when another app comes to the front.
    func applicationDidBecomeActive(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let app = AppModel.shared else { return }
            app.refreshDay()
            app.backups.backUpIfDue()
            app.reminders?.scheduleSoon()
            app.mail.refreshPerInterval()
            // Back from System Settings → Login Items: the switch shows what was decided there.
            OpenAtLogin.shared.refresh()
        }
    }

    /// ⌘Q right after typing: the last edits are saved, and while iCloud hasn't taken them yet
    /// Theo stays a few more seconds (at most six, less as soon as they're up), so the iPhone
    /// gets them now and not the next time Theo opens on this Mac. Nothing waits when there's
    /// nothing to send, no connection, no iCloud account, or a store that doesn't sync.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { () -> NSApplication.TerminateReply in
            guard let app = AppModel.shared else { return .terminateNow }
            let sync = app.sync
            let hadEdits = sync.hasUnsavedEdits
            app.store.save()
            guard sync.shouldWaitForUpload(afterSaving: hadEdits) else { return .terminateNow }
            // Out of sight right away, as if it had quit; the Dock shows it until it has.
            NSApp.hide(nil)
            Task { @MainActor in
                // The save's notice reaches the monitor first.
                await Task.yield()
                _ = await sync.waitForUpload(timeout: 6)
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    /// The last edits handed to the store (and iCloud) instead of relying on autosave, also
    /// when quitting didn't go through `applicationShouldTerminate`.
    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated {
            guard let app = AppModel.shared else { return }
            app.store.save()
        }
    }

    /// Right-click on the Dock icon.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let newTask = NSMenuItem(title: "New Task", action: #selector(dockNewTask), keyEquivalent: "")
        newTask.target = self
        menu.addItem(newTask)
        let today = NSMenuItem(title: "Today", action: #selector(dockToday), keyEquivalent: "")
        today.target = self
        menu.addItem(today)
        // The focus timer: opened, or stopped while it runs (the time is booked, as with the
        // menu bar's Stop Focus).
        let running = MainActor.assumeIsolated { AppModel.shared?.focus != nil }
        let focus = NSMenuItem(title: running ? "Stop Focus" : "Focus Timer…", action: #selector(dockFocus), keyEquivalent: "")
        focus.target = self
        menu.addItem(focus)
        return menu
    }

    /// The Dock is already about Theo, so this opens its window with the cursor in the bar at
    /// the bottom, whatever the Quick Add shortcut opens.
    @objc private func dockNewTask() {
        MainActor.assumeIsolated {
            GlobalHotKey.focusComposer()
        }
    }

    @objc private func dockToday() {
        MainActor.assumeIsolated {
            MainWindow.reopen()
            guard let app = AppModel.shared else { return }
            // Today itself (also after a night asleep), not a day stepped to earlier.
            app.refreshDay()
            app.stepToday(by: 0)
            app.go(.today)
        }
    }

    @objc private func dockFocus() {
        MainActor.assumeIsolated {
            guard let app = AppModel.shared else { return }
            if app.focus != nil {
                app.stopFocus()
            } else if let url = TheoLink.focus.url {
                app.openLink(url)
            }
        }
    }
}
#endif
