#if os(macOS)
import AppKit
import SwiftUI
import TheoCore

/// Keeps Theo's main window on its screen.
///
/// A Mac window can end up bigger than the screen it's on, the bar where tasks are added out of
/// sight below the screen's bottom edge: restored after working on a bigger display, left that
/// size when a display is unplugged or its resolution or the Dock changes, or pushed bigger by
/// something it shows. macOS leaves it that way. This puts the window back inside the part of
/// the screen windows may use (below the menu bar, above the Dock) whenever it ends up outside it
/// without the person putting it there: when it opens, when the displays or the Space change,
/// and after any resize or move not made with the mouse.
///
/// A place the person chose is theirs (`WindowPlacement`): a window they dragged partly off the
/// screen stays there, through app switches, Spaces and restarts. It's only put back when it
/// can't be used that way any more: bigger than its screen, its title bar off every screen (so
/// it can't be grabbed), or the displays changed since (one unplugged, another resolution). Full
/// screen is left alone. The view also marks its window as Theo's main window (`MainWindow`).
struct WindowFitter: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowFitterView {
        WindowFitterView()
    }

    func updateNSView(_ nsView: WindowFitterView, context: Context) {}
}

final class WindowFitterView: NSView {
    private weak var watched: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    /// Bumped on every resize or move, so a burst of them (an animated resize) gets one check at
    /// its end.
    private var changeGeneration = 0
    /// When the person last moved the window with the mouse. A window they drag partly off the
    /// screen stays where they put it.
    private var lastMouseMove: Date?
    /// Set when the person starts dragging the window by its title bar, until the move ends.
    private var draggedByPerson = false
    /// Recent corrections. If something keeps pushing the window back out, it's left to win
    /// after a few, rather than the window jumping back and forth.
    private var corrections: [Date] = []

    /// Never in the way of a click: the view only watches its window.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window !== watched else { return }
        stopWatching()
        guard let window else { return }
        watched = window
        // "Open Theo", the Dock menu and banner clicks look for this window, never Settings.
        MainWindow.register(window)
        startWatching(window)
        // Not right here: asking for the content's size in the middle of SwiftUI's layout makes
        // it lay itself out inside its own layout.
        Task { @MainActor [weak window] in
            try? await Task.sleep(for: .milliseconds(100))
            if let window { WindowCheck.logState("attached", window) }
        }
        // SwiftUI applies the restored frame (or the default size) around the first layout.
        check(after: .milliseconds(300), reason: "open")
        check(after: .milliseconds(1500), reason: "open")
        check(after: .seconds(5), reason: "open")
        WindowCheck.startIfAsked(window: window)
    }

    private func startWatching(_ window: NSWindow) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowResized() }
            },
            // Moved without being resized: a sheet, the system or a restored position can put the
            // window's bottom below the Dock just the same.
            center.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowMoved() }
            },
            // Posted when the person starts dragging the window.
            center.addObserver(forName: NSWindow.willMoveNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    WindowCheck.log("will move")
                    self?.draggedByPerson = true
                }
            },
            // The person dragged one of its edges: the size and place are theirs.
            center.addObserver(forName: NSWindow.didEndLiveResizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.lastMouseMove = Date()
                    WindowPlacement.notePlacedByPerson()
                }
            },
            center.addObserver(forName: NSWindow.didChangeScreenNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(400), reason: "screen") }
            },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(600), reason: "full screen") }
            },
            center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(400), reason: "Dock") }
            },
            // Back to Theo, or the window comes into view: a window that was out of sight when
            // Theo opened (on another Space, or Theo started in the background) gets checked then.
            center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(300), reason: "key") }
            },
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let window = self.watched, window.occlusionState.contains(.visible) else { return }
                    self.check(after: .milliseconds(300), reason: "in view")
                }
            },
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(300), reason: "active") }
            },
            // A display plugged in or out, another resolution, the Dock bigger or moved.
            center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(600), reason: "displays") }
            },
        ]
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .milliseconds(400), reason: "Space") }
            },
            workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.check(after: .seconds(2), reason: "wake") }
            },
        ]
    }

    private func stopWatching() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        workspaceObservers = []
        watched = nil
    }

    private func windowResized() {
        guard let window = watched else { return }
        WindowCheck.log("resized to \(WindowCheck.describe(window.frame))")
        // A size the person drags is theirs.
        guard !window.inLiveResize else { return }
        checkWhenSettled(reason: "resize")
    }

    private func windowMoved() {
        guard let window = watched else { return }
        WindowCheck.log("moved to \(WindowCheck.describe(window.frame))")
        // A place the person drags the window to is theirs, also partly off the screen (see
        // `WindowPlacement`).
        let buttonDown = NSEvent.pressedMouseButtons != 0
        if draggedByPerson || buttonDown {
            lastMouseMove = Date()
            WindowPlacement.notePlacedByPerson()
            if !buttonDown { draggedByPerson = false }
            return
        }
        checkWhenSettled(reason: "move")
    }

    /// One check once a burst of resizes or moves is over, unless the person just moved the
    /// window with the mouse.
    private func checkWhenSettled(reason: String) {
        changeGeneration += 1
        let generation = changeGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.changeGeneration == generation else { return }
            if let moved = self.lastMouseMove, Date().timeIntervalSince(moved) < 1.5 { return }
            self.fit(reason: reason)
        }
    }

    private func check(after delay: Duration, reason: String) {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            self?.fit(reason: reason)
        }
    }

    private func fit(reason: String) {
        guard let window = watched else { return }
        guard window.isVisible, !window.isMiniaturized, !window.styleMask.contains(.fullScreen),
              !window.inLiveResize,
              // A window being dragged: wait for the next check.
              NSEvent.pressedMouseButtons == 0,
              let screen = window.screen ?? NSScreen.main else {
            WindowCheck.log("check (\(reason)) not now: visible \(window.isVisible), in Dock \(window.isMiniaturized), full screen \(window.styleMask.contains(.fullScreen)), resizing \(window.inLiveResize), mouse \(NSEvent.pressedMouseButtons)")
            return
        }
        // Just dragged by the person (to another display, say): theirs, for now.
        if let moved = lastMouseMove, Date().timeIntervalSince(moved) < 1.5 {
            WindowCheck.log("check (\(reason)) not now: just moved by the person")
            return
        }
        let visible = screen.visibleFrame
        let frame = window.frame
        guard !WindowFit.fits(frame, in: visible) else {
            if reason == "open" { WindowCheck.logState("fits (open)", window) }
            return
        }
        // Where the person put it, on the displays there are now: left there as long as it fits
        // its screen and its title bar can still be grabbed, partly off the screen or not.
        if WindowPlacement.isPersonsChoice {
            let tooBig = frame.width > visible.width + 1 || frame.height > visible.height + 1
            let grabbable = WindowPlacement.titleBarReachable(frame, titleBar: Self.titleBarHeight(window))
            guard tooBig || !grabbable else {
                WindowCheck.log("check (\(reason)): left where the person put it, \(WindowCheck.describe(frame))")
                return
            }
        }
        let now = Date()
        corrections.removeAll { now.timeIntervalSince($0) > 5 }
        guard corrections.count < 3 else {
            WindowCheck.log("fit (\(reason)) skipped: the window keeps being pushed out")
            return
        }
        corrections.append(now)
        // From now on the window can be made as small as the screen, whatever its content asked for.
        let room = window.contentRect(forFrameRect: visible).size
        let minimum = window.contentMinSize
        if minimum.width > room.width || minimum.height > room.height {
            window.contentMinSize = NSSize(width: min(minimum.width, room.width), height: min(minimum.height, room.height))
        }
        let target = WindowFit.fitted(frame, in: visible)
        WindowCheck.log("fit (\(reason)): \(WindowCheck.describe(frame)) to \(WindowCheck.describe(target)), screen \(WindowCheck.describe(visible))")
        window.setFrame(target, display: true, animate: false)
        // Theo put it there now, not the person.
        WindowPlacement.forget()
        // Whatever pushes the window back out shows up here.
        Task { @MainActor [weak window] in
            try? await Task.sleep(for: .milliseconds(700))
            if let window { WindowCheck.logState("after fit (\(reason))", window) }
        }
    }

    /// The title bar and toolbar along the window's top, where it's grabbed to move it.
    private static func titleBarHeight(_ window: NSWindow) -> CGFloat {
        let chrome = window.frame.height - window.contentLayoutRect.height
        return min(max(chrome, 22), 90)
    }
}

/// Where the person put Theo's main window. Dragging the window (or one of its edges) marks its
/// place as theirs, for the displays connected right then, and `WindowFitterView` leaves it
/// there, partly off the screen or not, until it can't be used there any more. Kept across
/// launches (this Mac only), so a restored window stays where it was left. Theo moving the
/// window itself, or other displays, end it.
@MainActor
enum WindowPlacement {
    /// The displays' arrangement when the person last placed the window.
    private static let key = "window.placedByPerson"

    /// The connected displays, each with its place and size (the Dock and menu bar aside).
    static var displays: String {
        NSScreen.screens.map { WindowCheck.describe($0.frame) }.joined(separator: " | ")
    }

    /// The window is where the person last put it, and the displays are still the same.
    static var isPersonsChoice: Bool {
        UserDefaults.standard.string(forKey: key) == displays
    }

    static func notePlacedByPerson() {
        let current = displays
        guard UserDefaults.standard.string(forKey: key) != current else { return }
        UserDefaults.standard.set(current, forKey: key)
        WindowCheck.log("placed by the person on \(current)")
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// Whether enough of the window's title bar (and toolbar) is on a screen, clear of the menu
    /// bar and the Dock, to grab it with the mouse.
    static func titleBarReachable(_ frame: CGRect, titleBar: CGFloat) -> Bool {
        let strip = CGRect(x: frame.minX, y: frame.maxY - titleBar, width: frame.width, height: titleBar)
        let width = min(80, frame.width)
        let height = min(12, titleBar)
        return NSScreen.screens.contains { screen in
            let overlap = strip.intersection(screen.visibleFrame)
            return !overlap.isNull && overlap.width >= width && overlap.height >= height
        }
    }
}

/// A column of the Mac window (sidebar, page, details) that is never taller than the window
/// offers it. Each column of a split view sets its own smallest size, and a window can't be
/// smaller than its tallest column's: one column whose content wouldn't shrink (on a real Mac,
/// one asked for 1834 points on a 1084-point screen) held the whole window taller than the
/// screen, whatever `WindowFitter` did. Such content now runs past the column's bottom edge
/// instead, and `-TheoWindowLog` names the column and the height it asked for.
struct ShrinkableColumn: Layout {
    let name: String

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        var size = content.sizeThatFits(proposal)
        if let offered = proposal.height, offered.isFinite {
            if size.height > offered + 1 {
                let name = self.name
                let needed = size.height
                MainActor.assumeIsolated { WindowCheck.noteColumn(name, needs: needed, offered: offered) }
            }
            size.height = min(size.height, max(offered, 0))
        }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
    }
}

extension View {
    /// See `ShrinkableColumn`. The page column, which every page is shown in, also carries what
    /// the Mac shows on every page: a running focus timer's pill in the toolbar
    /// (`FocusToolbarPill`).
    @ViewBuilder
    func shrinkableColumn(_ name: String) -> some View {
        if name == "page" {
            ShrinkableColumn(name: name) { self }
                .modifier(FocusToolbarPill())
        } else {
            ShrinkableColumn(name: name) { self }
        }
    }
}

/// `-TheoWindowCheck` (CI): goes through the pages, the details column, the sheets and the
/// largest text size, and prints the window's frame and the smallest size it allows at each
/// step, so whatever pushes the window bigger shows up. Then it hangs the window off the bottom
/// of the screen and zooms it, to see `WindowFitter` put it back, and places it half off the
/// side as the person would, to see it stay there (and come back once its title bar is off every
/// screen). `-TheoWindowLog` prints only the fitter's own moves. Both write to standard error,
/// starting each line with "WINDOW".
@MainActor
enum WindowCheck {
    private static var started = false

    static let isLogging: Bool = {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-TheoWindowLog") || args.contains("-TheoWindowCheck")
    }()

    private static var columnNeeds: [String: Int] = [:]

    /// A column whose content asked for more height than it was offered; logged each time a
    /// column asks for more than it has before.
    static func noteColumn(_ name: String, needs height: CGFloat, offered: CGFloat) {
        guard isLogging else { return }
        let rounded = Int(height.rounded())
        guard rounded > columnNeeds[name, default: 0] else { return }
        columnNeeds[name] = rounded
        log("column \(name) asks for \(rounded) points of height, offered \(Int(offered.rounded()))")
    }

    static func log(_ line: @autoclosure () -> String) {
        guard isLogging else { return }
        FileHandle.standardError.write(Data(("WINDOW " + line() + "\n").utf8))
    }

    static func describe(_ rect: CGRect) -> String {
        "\(number(rect.minX)),\(number(rect.minY)) \(number(rect.width))x\(number(rect.height))"
    }

    static func describe(_ size: CGSize) -> String {
        "\(number(size.width))x\(number(size.height))"
    }

    /// A window's largest size is "no limit" (`CGFloat.greatestFiniteMagnitude`), which `Int(_:)`
    /// can't hold and stops the app on.
    private static func number(_ value: CGFloat) -> String {
        value.isFinite && abs(value) < 1_000_000 ? String(Int(value.rounded())) : "any"
    }

    /// The window's frame, its screen and every size limit on it, including the one its content
    /// asks for (`fittingSize`), which `contentMinSize` doesn't show. Never call it from inside a
    /// layout pass (such as `viewDidMoveToWindow`): `fittingSize` lays the content out.
    static func logState(_ label: String, _ window: NSWindow) {
        guard isLogging else { return }
        let screen = window.screen
        let screens = NSScreen.screens.map { describe($0.visibleFrame) }.joined(separator: " | ")
        let fitting = window.contentView.map { describe($0.fittingSize) } ?? "none"
        log("\(label): frame \(describe(window.frame)), screen \(screen.map { describe($0.visibleFrame) } ?? "none") of [\(screens)], content min \(describe(window.contentMinSize)), min \(describe(window.minSize)), max \(describe(window.maxSize)), content needs \(fitting), zoomed \(window.isZoomed), visible \(window.isVisible), on this Space \(window.isOnActiveSpace), autosave \"\(window.frameAutosaveName)\"")
    }

    static func startIfAsked(window: NSWindow) {
        guard !started, ProcessInfo.processInfo.arguments.contains("-TheoWindowCheck"), let app = AppModel.shared else { return }
        started = true
        Task { @MainActor in
            await run(window: window, app: app)
        }
    }

    private static func pause(_ milliseconds: Int) async {
        try? await Task.sleep(for: .milliseconds(milliseconds))
    }

    private static func run(window: NSWindow, app: AppModel) async {
        // Every step below is Theo's own doing, never a place the person chose.
        WindowPlacement.forget()
        await pause(3000)
        let visible = window.screen?.visibleFrame ?? .zero
        log("screen \(describe(visible)), at launch \(describe(window.frame)), content min \(describe(window.contentMinSize))")

        app.showInspector = false
        await pause(1000)
        await measure("today without details", window)
        app.showInspector = true
        await pause(1000)
        let pages: [(String, SidebarItem)] = [
            ("today", .today), ("plan", .plan), ("overview", .overview), ("mail", .mail), ("buddy", .buddy),
            ("all tasks", .allTasks),
            ("upcoming", .upcoming), ("matrix", .matrix), ("quick entry", .quickEntry),
            ("priority", .priority), ("history", .history), ("recently deleted", .trash),
        ]
        for (name, item) in pages {
            app.go(item)
            await pause(1200)
            await measure(name, window)
        }
        app.go(.today)
        await pause(800)

        if let task = app.store.liveTasks().first(where: { !$0.isDone }) {
            app.showDetails(task)
            await pause(1200)
            await measure("today, a task's details", window)
            app.detailTask = task
            await pause(1500)
            logSheet("task sheet", window)
            app.detailTask = nil
            await pause(1000)
        }
        app.startTour()
        await pause(2000)
        logSheet("tour", window)
        app.finishTour()
        await pause(1000)
        app.reviewDay = DayRef(start: app.dayStart)
        await pause(1500)
        logSheet("day review", window)
        app.reviewDay = nil
        await pause(1000)
        app.showFocus = true
        await pause(1500)
        logSheet("focus", window)
        app.showFocus = false
        await pause(1000)
        app.groupEditor = .new
        await pause(1500)
        logSheet("new group", window)
        app.groupEditor = nil
        await pause(1000)
        log("sheets closed: \(describe(window.frame))")

        let size = UserDefaults.standard.string(forKey: Prefs.textSize)
        UserDefaults.standard.set(TextSizeChoice.huge.rawValue, forKey: Prefs.textSize)
        await pause(1200)
        log("huge text set: \(describe(window.frame))")
        await measure("today, huge text", window)
        app.go(.plan)
        await pause(1200)
        await measure("plan, huge text", window)
        UserDefaults.standard.set(size, forKey: Prefs.textSize)
        app.go(.today)
        await pause(1200)

        // As after a bigger display is unplugged: taller than the screen, hanging off its bottom.
        let tall = NSRect(x: window.frame.minX, y: visible.minY - 400, width: window.frame.width, height: visible.height + 300)
        window.setFrame(tall, display: true)
        log("made too tall: \(describe(window.frame))")
        await pause(2000)
        log("after the fitter: \(describe(window.frame)), inside the screen: \(WindowFit.fits(window.frame, in: visible))")

        window.zoom(nil)
        await pause(2000)
        log("zoomed: \(describe(window.frame)), inside the screen: \(WindowFit.fits(window.frame, in: visible))")
        window.zoom(nil)
        await pause(2000)
        log("zoomed back: \(describe(window.frame)), inside the screen: \(WindowFit.fits(window.frame, in: visible))")

        // Moved down without a resize, its bottom below the Dock (by Theo, not the person, even if
        // the zoom counted as theirs).
        WindowPlacement.forget()
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: visible.minY - 200))
        log("moved down: \(describe(window.frame))")
        await pause(1500)
        log("after a move: \(describe(window.frame)), inside the screen: \(WindowFit.fits(window.frame, in: visible))")

        // As if the person dragged it half off the right edge: it stays where they put it (the
        // move gets the same check as coming back to Theo).
        let inside = window.frame
        let half = NSRect(x: visible.maxX - (inside.width / 2).rounded(), y: inside.minY, width: inside.width, height: inside.height)
        WindowPlacement.notePlacedByPerson()
        window.setFrame(half, display: true)
        await pause(2000)
        log("placed half off the screen by the person: \(describe(window.frame)), left there: \(abs(window.frame.minX - half.minX) < 1)")
        // Its title bar off every screen: it can't be grabbed, so it comes back.
        let lost = NSRect(x: visible.maxX + 200, y: inside.minY, width: inside.width, height: inside.height)
        window.setFrame(lost, display: true)
        await pause(1500)
        log("title bar off every screen: \(describe(window.frame)), inside the screen: \(WindowFit.fits(window.frame, in: visible))")
        WindowPlacement.forget()
        log("check done")
    }

    /// The window made small, to see how small the page lets it get, then put back.
    private static func measure(_ label: String, _ window: NSWindow) async {
        let normal = window.frame
        window.setFrame(NSRect(x: normal.minX, y: normal.maxY - 320, width: 520, height: 320), display: true)
        await pause(1000)
        let smallest = window.frame.size
        let minimum = window.contentMinSize
        window.setFrame(normal, display: true)
        await pause(600)
        log("\(label): \(describe(window.frame)), smallest \(describe(smallest)), content min \(describe(minimum))")
    }

    private static func logSheet(_ label: String, _ window: NSWindow) {
        let sheet = window.attachedSheet.map { describe($0.frame) } ?? "none"
        log("\(label): window \(describe(window.frame)), sheet \(sheet)")
    }
}
#endif
