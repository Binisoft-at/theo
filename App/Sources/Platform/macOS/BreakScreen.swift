#if os(macOS)
import AppKit
import SwiftUI
import TheoCore
import UserNotifications

/// The break on the Mac: when a focus stretch runs out, a sound plays and every screen is
/// covered until the break is over, so the timer no longer slides into the break unnoticed.
/// Going on is a choice: Keep Working has to be held for 10 seconds (pointer or Space key) and
/// gives a few more minutes, then the break comes again. Both are set in Settings → Reminders &
/// Focus → Focus Timer; with Break Screen off the "Focus done" banner comes instead.
@MainActor
final class BreakScreen {
    static let shared = BreakScreen()

    /// On unless turned off in Settings (this Mac only).
    static var isOn: Bool {
        UserDefaults.standard.object(forKey: Prefs.breakScreen) as? Bool ?? true
    }

    /// `-TheoBreakScreen` (screenshots): shown over the demo too.
    static var shotRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoBreakScreen")
    }

    private let model = BreakScreenModel()
    private var windows: [BreakWindow] = []
    /// Ends the running phase on the second (the menu bar's clock may be hidden, the Mac's
    /// own check comes once a minute).
    private var tick: Timer?
    private var tickAt: Date?
    private var observers: [NSObjectProtocol] = []

    var isShown: Bool { !windows.isEmpty }

    /// After every change of the timer (`saveFocus`), at launch and after the Mac wakes.
    func update(for app: AppModel) {
        startObserving()
        let session = app.focus
        let now = Date()
        scheduleTick(for: session)
        guard Self.isOn, app.mirrorsFocus || Self.shotRequested,
              let session, session.phase == .rest, !session.isPaused else {
            lower()
            return
        }
        let end = session.startedAt.addingTimeInterval(session.duration)
        guard end > now else {
            lower()
            return
        }
        model.breakEnd = end
        model.title = session.title
        model.minutes = Int(app.keepWorkingMinutes)
        model.keepWorking = { [weak app] in app?.keepWorking() }
        raise()
    }

    // MARK: - Covering the screens

    private func raise() {
        // No screen (a closed lid waking up): the screens' change covers them once they're back.
        guard windows.isEmpty, !NSScreen.screens.isEmpty else { return }
        model.endHold()
        windows = NSScreen.screens.map(makeWindow(on:))
        // Key without activating Theo, as the Quick Add panel: the app in front stays in front
        // (and gets the keyboard back afterwards), while the cover takes the clicks and the
        // Space key. A hidden Theo (⌘H) shows it too.
        NSApp.unhideWithoutActivation()
        let main = windows.first { $0.screen == NSScreen.main } ?? windows.first
        for window in windows {
            window.orderFrontRegardless()
        }
        main?.makeKey()
        let shown = windows
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.6
            for window in shown { window.animator().alphaValue = 1 }
        }
        // Fully there once the fade is over, whatever became of the animation.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(700))
            for window in shown where window.isVisible { window.alphaValue = 1 }
        }
        NSSound(named: "Glass")?.play()
        clearDoneBanner()
        ShotLog.note("break screen up on \(windows.count) screen(s)")
    }

    /// The "Focus done" banner (booked in case Theo isn't running when the stretch ends) goes:
    /// the cover says it. Once more a moment later, for a banner that came a little after.
    private func clearDoneBanner() {
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [FocusAlerts.doneIdentifier])
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            center.removeDeliveredNotifications(withIdentifiers: [FocusAlerts.doneIdentifier])
        }
    }

    private func lower() {
        guard !windows.isEmpty else { return }
        model.endHold()
        let closing = windows
        windows = []
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.4
            for window in closing { window.animator().alphaValue = 0 }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            for window in closing { window.orderOut(nil) }
        }
    }

    private func makeWindow(on screen: NSScreen) -> BreakWindow {
        let window = BreakWindow(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                                 backing: .buffered, defer: false)
        window.setFrame(screen.frame, display: false)
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        // Over every window, the menu bar and the Dock, on every Space and over full-screen apps.
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.identifier = NSUserInterfaceItemIdentifier("theo.breakScreen")
        window.alphaValue = 0
        let model = self.model
        window.onSpace = { down in
            if down { model.beginHold() } else { model.endHold() }
        }
        window.contentView = FirstClickHostingView(rootView: BreakScreenView(model: model))
        return window
    }

    // MARK: - On time

    private func scheduleTick(for session: FocusSession?) {
        let end: Date? = session.flatMap { $0.isPaused ? nil : $0.startedAt.addingTimeInterval($0.duration) }
        if tick != nil, FocusBreakPlan.sameMoment(end, tickAt) { return }
        tick?.invalidate()
        tick = nil
        tickAt = end
        guard let end else { return }
        let timer = Timer(fire: end.addingTimeInterval(0.05), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                let screen = BreakScreen.shared
                screen.tick = nil
                screen.tickAt = nil
                guard let app = AppModel.shared else { return }
                // The phase ends here (the break starts, or the next round waits); the update
                // comes with the save, and once more in case nothing changed.
                app.tickFocus()
                screen.update(for: app)
            }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // A screen plugged in or out, or its resolution changed: covered anew.
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let screen = BreakScreen.shared
                guard let app = AppModel.shared else { return }
                for window in screen.windows { window.orderOut(nil) }
                screen.windows = []
                // Also when nothing was covered: a break that began without a screen.
                screen.update(for: app)
            }
        })
        // Awake again: a break that ended meanwhile lets go, one that began meanwhile covers.
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard let app = AppModel.shared else { return }
                app.tickFocus()
                BreakScreen.shared.update(for: app)
            }
        })
    }
}

/// A borderless panel that takes the keyboard without activating Theo: the Space key holds
/// Keep Working.
private final class BreakWindow: NSPanel {
    var onSpace: ((Bool) -> Void)?

    override var canBecomeKey: Bool { true }
    /// Never one of Theo's main windows (`MainWindow`).
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown || event.type == .keyUp, event.keyCode == 49 {
            if event.type == .keyUp {
                onSpace?(false)
            } else if !event.isARepeat {
                onSpace?(true)
            }
            return
        }
        super.sendEvent(event)
    }
}

/// The first click on the cover already presses Keep Working (no click just to bring it in).
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What every screen's cover shows, and the hold shared between them.
@MainActor
@Observable
final class BreakScreenModel {
    var breakEnd = Date()
    var title = "Focus"
    var minutes = HoldToKeepWorking.standardMinutes
    /// While Keep Working is held: since when.
    var pressedAt: Date?
    @ObservationIgnored var keepWorking: (() -> Void)?
    @ObservationIgnored private var holdTask: Task<Void, Never>?

    func beginHold() {
        guard pressedAt == nil else { return }
        pressedAt = Date()
        holdTask?.cancel()
        holdTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(HoldToKeepWorking.seconds))
            guard let self, !Task.isCancelled, self.pressedAt != nil else { return }
            self.pressedAt = nil
            self.holdTask = nil
            self.keepWorking?()
        }
    }

    func endHold() {
        holdTask?.cancel()
        holdTask = nil
        pressedAt = nil
    }
}

struct BreakScreenView: View {
    let model: BreakScreenModel

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                Spacer(minLength: 40)
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(Tint.done)
                    .padding(.bottom, 22)
                    .accessibilityHidden(true)
                Text("Time for a break")
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 20, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
                    .padding(.top, 10)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = model.breakEnd.timeIntervalSince(context.date)
                    Text(BreakCountdown.text(left))
                        .font(.system(size: 124, weight: .light, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                        .accessibilityLabel("\(Int(max(0, left) / 60 + 0.99)) minutes of break left")
                }
                .padding(.vertical, 26)
                Label("Ultra-Rest in Maria on your iPhone", systemImage: "iphone")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Tint.done.opacity(0.22)))
                Text("Stand up, look into the distance, breathe out slowly.")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 14)
                Spacer(minLength: 40)
                BreakHoldButton(model: model)
                Text("Hold it for 10 seconds, with the pointer or the Space key. Otherwise the screens come back when the break is over.")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.5))
                    .padding(.top, 14)
                    .padding(.bottom, 56)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)
        }
        .environment(\.colorScheme, .dark)
    }

    private var subtitle: String {
        model.title == "Focus" ? "Well done. Step away from the screen." : "Well done on \u{201C}\(model.title)\u{201D}. Step away from the screen."
    }

    private var background: some View {
        ZStack {
            // Opaque: the screen is off for work during the break.
            Color(red: 0.03, green: 0.06, blue: 0.09)
            RadialGradient(colors: [Tint.done.opacity(0.20), .clear], center: .center, startRadius: 40, endRadius: 720)
        }
        .ignoresSafeArea()
    }
}

/// Keep Working: a ring fills while it's held, and only a full 10 seconds count.
private struct BreakHoldButton: View {
    let model: BreakScreenModel

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: model.pressedAt == nil)) { context in
            let progress = HoldToKeepWorking.progress(pressedAt: model.pressedAt, now: context.date)
            let left = HoldToKeepWorking.secondsLeft(pressedAt: model.pressedAt, now: context.date)
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .stroke(.white.opacity(0.22), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Tint.done, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 15, weight: .semibold))
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.pressedAt == nil ? "Hold to Keep Working" : "Keep holding\u{2026} \(left)")
                        .font(.system(size: 18, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text("\(model.minutes) more minutes, then the break comes again")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.leading, 18)
            .padding(.trailing, 26)
            .padding(.vertical, 14)
            .background(Capsule().fill(.white.opacity(model.pressedAt == nil ? 0.12 : 0.2)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
            .contentShape(Capsule())
        }
        // Longer than the hold, so the press stays on until it's let go; the model counts the
        // 10 seconds.
        .onLongPressGesture(minimumDuration: HoldToKeepWorking.seconds + 30, maximumDistance: 80, perform: {}, onPressingChanged: { pressing in
            if pressing { model.beginHold() } else { model.endHold() }
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Keep Working")
        .accessibilityHint("\(model.minutes) more minutes of focus. With the pointer or the Space key, hold it for 10 seconds.")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.keepWorking?() }
    }
}
#endif
