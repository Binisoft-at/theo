import SwiftUI
import TheoCore

/// Not started, running or paused: what the timer's start and stop haptics follow.
private enum FocusRunState {
    case idle, running, paused
}

/// The timer starting and stopping can be felt: SwiftUI plays its start and stop taps on the
/// watch only, so the iPhone gets a light tap for both. A finished round is a success. A
/// modifier of its own with typed conditions, so the timer's body stays quick to type-check.
private struct FocusHaptics: ViewModifier {
    let state: FocusRunState
    let rounds: Int

    func body(content: Content) -> some View {
        content
            .sensoryFeedback(.start, trigger: state, condition: Self.started)
            .sensoryFeedback(.stop, trigger: state, condition: Self.stopped)
            #if os(iOS)
            .sensoryFeedback(.impact(weight: .light), trigger: state)
            #endif
            .sensoryFeedback(.success, trigger: rounds, condition: Self.roundDone)
    }

    private static func started(_ old: FocusRunState, _ new: FocusRunState) -> Bool { new == .running }
    private static func stopped(_ old: FocusRunState, _ new: FocusRunState) -> Bool { old == .running }
    private static func roundDone(_ old: Int, _ new: Int) -> Bool { new > old }
}

/// The focus timer: one Power Hour of focus (50 minutes by default), then a break. Focused
/// time is booked on the task and counts toward today's total.
///
/// Only the dial's figures and arc redraw every second (`FocusDialClock`); the totals and the
/// backdrop follow every few seconds, and the page itself only when the session changes. The
/// phase ends on time by itself (`endPhaseOnTime()`), not by checking every second.
struct FocusView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment

    /// Stopped to switch to something else: the task's stand, to note where it was left.
    @State private var standTask: TaskItem?
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    /// The phase's colour: the accent while focusing, green for a break.
    private var phaseColor: Color {
        app.focus?.phase == .rest ? Tint.done : (AccentChoice(rawValue: accentRaw) ?? .standard).color
    }

    private var runState: FocusRunState {
        guard let focus = app.focus else { return .idle }
        return focus.isPaused ? .paused : .running
    }

    /// Something small that comes and goes in place (Skip Break).
    private static let popIn: AnyTransition = .scale(scale: 0.92).combined(with: .opacity)

    var body: some View {
        NavigationStack {
            Group {
                if let session = app.focus {
                    running(session)
                        .transition(.blurReplace)
                } else {
                    idle
                        .transition(.blurReplace)
                }
            }
            .animation(Motion.resolved(Motion.layout), value: app.focus == nil)
            .padding(.horizontal, 24)
            .padding(.vertical, 24 - Self.scrollInset)
            .sheet(item: $standTask, onDismiss: {
                // The stand is noted (or skipped): the timer that was stopped for it closes too.
                if app.focus == nil { app.showFocus = false }
            }) { task in
                StandSheet(task: task)
                    .theoStoredTextSize()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                FocusBackdropClock(
                    session: app.focus,
                    length: app.focus.map { FocusPhaseClock.length(of: $0) } ?? 0,
                    color: phaseColor
                )
                .ignoresSafeArea()
            }
            .navigationTitle("Focus")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(macOS)
                // Esc closes it, as every sheet on the Mac (a Mac sheet takes Esc only from a
                // cancel button; Return no longer closes the timer by accident).
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                #else
                ToolbarItem(placement: .confirmationAction) {
                    // Esc on an iPad's keyboard closes it too.
                    Button("Close") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                #endif
            }
        }
        .task(id: app.focus) { await endPhaseOnTime() }
        .modifier(FocusHaptics(state: runState, rounds: app.focus?.rounds ?? 0))
        #if os(iOS)
        // VoiceOver's two-finger double-tap (Magic Tap) pauses and resumes, as the big button does.
        .accessibilityAction(.magicTap) {
            Motion.animate(Motion.tap) { app.togglePauseFocus() }
        }
        #endif
        #if os(macOS)
        .frame(minWidth: 400, idealWidth: 460, minHeight: 460, idealHeight: 640)
        #else
        .presentationDetents([.large])
        #endif
    }

    /// Ends the phase when it runs out (the break starts, or the next round waits for a tap):
    /// one wait per phase instead of a check every second. Starts again with every change of
    /// the session (Pause, Resume, +5 min, the next phase).
    private func endPhaseOnTime() async {
        // Waits again if it woke a little early (the session counts by the wall clock).
        while let session = app.focus, !session.isPaused {
            let left = session.remaining(at: Date())
            guard left > 0 else { break }
            try? await Task.sleep(for: .seconds(left + 0.05))
            guard !Task.isCancelled else { return }
        }
        guard app.focus?.isPaused == false else { return }
        Motion.animate(Motion.layout) { app.tickFocus() }
    }

    private func running(_ session: FocusSession) -> some View {
        let isRest = session.phase == .rest
        // Measured against the whole phase: after Resume or +5 min the ring goes on from where
        // it was. Read when the session changes, not every second.
        let length = FocusPhaseClock.length(of: session)
        // A task deleted meanwhile (here or on another device) is no task: the time can be
        // booked on another one. Looked up when the session changes, not every second.
        let task = app.currentFocusTask()
        let content = VStack(spacing: 22) {
            header(session, isRest: isRest)
            ring(session, length: length, isRest: isRest)
            roundDots(session.rounds)
            mainControls(session, isRest: isRest)
            moreControls(task: task, bookable: task == nil, isRest: isRest)
            FocusTotals(session: session, task: task)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Self.scrollInset)
        // On a small screen or at a large text size it scrolls instead of being cut off.
        return ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
                    .padding(.bottom, 16)
            }
        }
    }

    /// Which round is running, as a small capsule in the phase's colour ("Round 2", "Break"; the
    /// title already says Focus), over what's being focused on in large type.
    private func header(_ session: FocusSession, isRest: Bool) -> some View {
        let phase: String = isRest ? "Break" : (session.isPaused && session.rounds > 0 ? "Ready for the next round" : "Round \(session.rounds + 1)")
        return VStack(spacing: Space.s) {
            HStack(spacing: Space.xs) {
                Image(systemName: isRest ? "cup.and.saucer.fill" : "scope")
                Text(phase)
                    .contentTransition(.opacity)
            }
            .theoFont(.caption, weight: .bold)
            .textCase(.uppercase)
            .tracking(0.6)
            .foregroundStyle(phaseColor)
            .padding(.horizontal, Space.m)
            .padding(.vertical, 5)
            .background(phaseColor.opacity(0.14), in: Capsule())
            .animation(Motion.resolved(Motion.layout), value: phase)
            Text(session.title)
                .theoFont(.title2, weight: .bold, design: .rounded)
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
    }

    /// The dial: a bezel of minute ticks around a thick ring that fills in the phase's colour,
    /// glowing softly, with a bright head where the time is. In the middle the time left in
    /// large light figures that roll down second by second, and when the phase ends. The bezel
    /// is drawn once; only the arc and the figures follow the clock.
    private func ring(_ session: FocusSession, length: TimeInterval, isRest: Bool) -> some View {
        ZStack {
            FocusDialFace()
            FocusDialClock(session: session, length: length, color: phaseColor, isRest: isRest)
        }
        .frame(width: FocusDial.side, height: FocusDial.side)
        .animation(Motion.resolved(Motion.layout), value: session.isPaused)
    }

    /// A dot for every focus round done; a new one pops in with a little bounce. Nothing before
    /// the first round is done (a lone grey dot looked like a handle); the row keeps its height.
    private func roundDots(_ rounds: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<rounds, id: \.self) { _ in
                roundDot(done: true)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(height: 6)
        .animation(Motion.resolved(Motion.celebrate), value: rounds)
        .accessibilityLabel("\(Counted.text(rounds, "round")) done")
        .accessibilityHidden(rounds == 0)
    }

    @ViewBuilder
    private func roundDot(done: Bool) -> some View {
        if done {
            Capsule()
                .fill(phaseColor)
                .frame(width: 18, height: 6)
        } else {
            Capsule()
                .fill(Palette.track)
                .frame(width: 18, height: 6)
        }
    }

    /// The controls of a stopwatch: one big round Pause / Go On (its symbol morphs between the
    /// two) between Stop and five minutes more.
    private func mainControls(_ session: FocusSession, isRest: Bool) -> some View {
        let paused = session.isPaused
        let title: String = paused ? (session.rounds > 0 && !isRest ? "Start" : "Resume") : "Pause"
        return HStack(spacing: Space.xl) {
            roundButton("Stop", symbol: "stop.fill", role: .destructive) {
                app.stopFocus()
            }
            Button {
                Motion.animate(Motion.tap) { app.togglePauseFocus() }
            } label: {
                Image(systemName: paused ? "play.fill" : "pause.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 84, height: 84)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(phaseColor.onFillForeground(in: environment))
            .glassEffect(.regular.tint(phaseColor).interactive(), in: Circle())
            .shadow(color: phaseColor.opacity(0.35), radius: 18, y: 8)
            .accessibilityLabel(title)
            roundButton("+5 min", symbol: "goforward.5") {
                Motion.animate(Motion.tap) { app.addFocusMinutes(5) }
            }
        }
    }

    /// A round glass button with its name under it, like the Clock app's.
    private func roundButton(_ title: String, symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        VStack(spacing: Space.xs) {
            Button(role: role, action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 58, height: 58)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(role == .destructive ? Color.red : Color.primary)
            .glassEffect(.regular.interactive(), in: Circle())
            .accessibilityLabel(title)
            #if os(iOS)
            // Held at the largest sizes: the name and symbol, big, over the screen.
            .accessibilityShowsLargeContentViewer {
                Label(title, systemImage: symbol)
            }
            #endif
            Text(title)
                .theoFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        // Capped as the dial's line is: past it the names grew under the fixed circles and ran
        // off the sheet's foot.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Skip Break while resting, a task to book the time on (`bookable`: the timer runs on
    /// nothing in particular), Task Done and Stand.
    private func moreControls(task: TaskItem?, bookable: Bool, isRest: Bool) -> some View {
        // In one row where they fit, else one under the other.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                moreButtons(task: task, bookable: bookable, isRest: isRest)
            }
            VStack(spacing: 10) {
                moreButtons(task: task, bookable: bookable, isRest: isRest)
            }
        }
    }

    @ViewBuilder
    private func moreButtons(task: TaskItem?, bookable: Bool, isRest: Bool) -> some View {
            if isRest {
                Button("Skip Break") {
                    Motion.animate(Motion.layout) { app.skipBreak() }
                }
                .buttonStyle(.glass)
                .transition(Self.popIn)
            }
            #if os(iOS)
            // The break in Maria, the owner's app for rest (a break opens it by itself too).
            if isRest, MariaLink.isInstalled {
                Button {
                    MariaLink.openUltraRest()
                } label: {
                    Label("Ultra-Rest in Maria", systemImage: "figure.mind.and.body")
                }
                .buttonStyle(.glassProminent)
                .transition(Self.popIn)
            }
            #endif
            if bookable {
                FocusTaskMenu()
            }
            if let task, !task.isDone, task.deletedAt == nil {
                Button {
                    // Stops first, so the running stretch is booked before an ongoing task logs
                    // its finished copy (the time lands on today's copy), then checks it off.
                    app.finishFocusTask(animation: Motion.resolved(Motion.list))
                } label: {
                    Label("Task Done", systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(.glass)
                // Switching to something else: stop and note where the task was left.
                Button {
                    app.stopFocus(close: false)
                    standTask = task
                } label: {
                    Label("Stand", systemImage: "flag.checkered")
                }
                .buttonStyle(.glass)
                .help("Stop and note what you worked on and what's still open")
            }
    }

    /// The idle page's timer disc and its symbol: smaller on the Mac, where the sheet is short.
    #if os(macOS)
    private static let idleDiscSide: CGFloat = 72
    private static let idleSymbolSize: CGFloat = 30
    #else
    private static let idleDiscSide: CGFloat = 96
    private static let idleSymbolSize: CGFloat = 40
    #endif

    /// The sheet's top and bottom margin, inside what scrolls on iPhone and iPad: a page that
    /// scrolls (large text, a small screen) then runs down to the sheet's foot and passes under
    /// the home indicator, instead of being cut off 24 points above it. The Mac keeps the whole
    /// margin outside (its Start button sits on a fade that reaches past it).
    #if os(macOS)
    private static let scrollInset: CGFloat = 0
    #else
    private static let scrollInset: CGFloat = 24
    #endif

    /// Not running: what a round is, today's top tasks to focus on (the time is booked on the one
    /// picked), and a start on nothing in particular. On the Mac that start stays in view at the
    /// foot of the sheet, on a frosted fade, instead of scrolling under its edge.
    private var idle: some View {
        ScrollView {
            VStack(spacing: Space.l) {
                ZStack {
                    Circle()
                        .fill(phaseColor.opacity(0.14))
                    Circle()
                        .strokeBorder(phaseColor.opacity(0.25), lineWidth: 1)
                        .padding(-10)
                    Image(systemName: "scope")
                        .font(.system(size: Self.idleSymbolSize, weight: .medium))
                        .foregroundStyle(phaseColor)
                }
                .frame(width: Self.idleDiscSide, height: Self.idleDiscSide)
                .padding(.top, Space.l)
                Text("Focus for one Power Hour")
                    .theoFont(.title2, weight: .bold, design: .rounded)
                Text("\(Int(app.focusMinutes)) minutes of focus, then a \(Int(app.breakMinutes))-minute break. Pick a task to book the time on it.")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                FocusTaskPicker()
                #if !os(macOS)
                startButton
                #endif
                FocusTotals(session: nil, task: nil)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Self.scrollInset)
            #if os(macOS)
            // Clear of the scroll bar, which a mouse (or "Show scroll bars: Always") keeps shown.
            .padding(.horizontal, 16)
            #endif
        }
        .scrollBounceBehavior(.basedOnSize)
        #if os(macOS)
        // On a frosted fade, out to the sheet's edges, so the task rows never read through it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            startButton
                .padding(.vertical, Space.s)
                .frame(maxWidth: .infinity)
                .background(alignment: .bottom) {
                    Rectangle()
                        .fill(.regularMaterial)
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35)],
                                           startPoint: .top, endPoint: .bottom)
                        }
                        // Past the sheet's 24-point margin (`body`), to its edges.
                        .padding(.horizontal, -24)
                        .padding(.top, -16)
                        .padding(.bottom, -24)
                        .allowsHitTesting(false)
                }
        }
        #endif
    }

    /// A round on nothing in particular.
    private var startButton: some View {
        Button {
            Motion.animate(Motion.layout) { app.startFocus(on: nil) }
        } label: {
            Label("Start Without a Task", systemImage: "play.fill")
                .frame(minWidth: 160)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
    }

    /// How far the phase has run by `date`, from 0 (just started) to 1 (over), measured against
    /// its full `length` (`FocusPhaseClock`).
    static func progress(of session: FocusSession, length: TimeInterval, at date: Date) -> Double {
        guard length > 0 else { return 0 }
        return min(max((length - session.remaining(at: date)) / length, 0), 1)
    }

    static func clockText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The timer's dial: a bezel of sixty minute ticks around a thick ring that fills in the
/// phase's colour (a little deeper towards its head), glowing softly while it runs, with a bright
/// dot at its head where the time is. Its measures.
private enum FocusDial {
    static let side: CGFloat = 272
    static let lineWidth: CGFloat = 16
    /// From the dial's edge to the middle of the ring: room for the ticks outside it.
    static let inset: CGFloat = 26
}

/// What doesn't move: the bezel's ticks and the ring's track, drawn once (two shapes, not sixty
/// views).
private struct FocusDialFace: View {
    var body: some View {
        ZStack {
            FocusDialTicks(major: false)
                .fill(Color.primary.opacity(0.13))
            FocusDialTicks(major: true)
                .fill(Color.primary.opacity(0.32))
            Circle()
                .stroke(Palette.track, lineWidth: FocusDial.lineWidth)
                .padding(FocusDial.inset)
        }
        .frame(width: FocusDial.side, height: FocusDial.side)
        .accessibilityHidden(true)
    }
}

/// The bezel's minute marks in one path: every fifth (`major`) longer, or the others.
private struct FocusDialTicks: Shape {
    let major: Bool

    func path(in rect: CGRect) -> Path {
        let width: CGFloat = major ? 2 : 1.2
        let height: CGFloat = major ? 8 : 4
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        // Centred 5 points in from the top of the dial, before turning.
        let mark = CGRect(x: center.x - width / 2, y: center.y - side / 2 + 5 - height / 2, width: width, height: height)
        let shape = Path(roundedRect: mark, cornerRadius: width / 2)
        var path = Path()
        for index in 0..<60 where (index % 5 == 0) == major {
            let angle = CGFloat(index) * .pi / 30
            let turn = CGAffineTransform(translationX: center.x, y: center.y)
                .rotated(by: angle)
                .translatedBy(x: -center.x, y: -center.y)
            path.addPath(shape, transform: turn)
        }
        return path
    }
}

/// The ring's coloured arc and its bright head, at `progress` (0...1). No animation of its own:
/// it moves a hair a second, and Pause, Resume, +5 min and a new phase animate it where they
/// happen.
private struct FocusDialArc: View {
    let progress: Double
    let color: Color
    let glowing: Bool

    var body: some View {
        let shown = min(max(progress, 0), 1)
        let end = max(shown, 0.0001)
        ZStack {
            Circle()
                .trim(from: 0, to: end)
                .stroke(
                    AngularGradient(colors: [color.opacity(0.55), color], center: .center, startAngle: .zero, endAngle: .degrees(360 * end)),
                    style: StrokeStyle(lineWidth: FocusDial.lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(FocusDial.inset)
                .shadow(color: color.opacity(glowing ? 0.45 : 0), radius: 12)
            Circle()
                .fill(.white)
                .frame(width: 7, height: 7)
                .shadow(color: .black.opacity(0.25), radius: 1)
                .offset(y: -(FocusDial.side / 2 - FocusDial.inset))
                .rotationEffect(.degrees(360 * shown))
                .opacity(shown > 0.004 ? 1 : 0)
        }
        .frame(width: FocusDial.side, height: FocusDial.side)
        .animation(Motion.resolved(Motion.layout), value: glowing)
    }
}

/// The part of the dial that follows the clock: the arc and, in the middle, the time left in
/// large light figures that roll down second by second, over when the phase ends. Its seconds
/// are the session's own, so each figure shows for a whole second; while paused it stands still.
private struct FocusDialClock: View {
    let session: FocusSession
    /// The phase's full length (`FocusPhaseClock`).
    let length: TimeInterval
    let color: Color
    let isRest: Bool

    var body: some View {
        TimelineView(.periodic(from: Self.secondStart(of: session), by: session.isPaused ? 3600 : 1)) { context in
            face(remaining: session.remaining(at: context.date), date: context.date)
        }
    }

    /// When the figure shown changes: the stretch's start, plus its fraction of a second (a
    /// stretch after Resume needn't be whole seconds), plus a hair.
    static func secondStart(of session: FocusSession) -> Date {
        let fraction = session.duration.truncatingRemainder(dividingBy: 1)
        return session.startedAt.addingTimeInterval(fraction + 0.02)
    }

    private func face(remaining: TimeInterval, date: Date) -> some View {
        let seconds = Int(remaining.rounded(.up))
        let time = FocusView.clockText(remaining)
        let figures: Color = session.isPaused ? Color.secondary : Color.primary
        // A duration ("48 minutes, 5 seconds left"), not the figures, which sound like a time
        // of day; then paused, or when it ends.
        let spoken: String = FocusSpoken.timeLeft(seconds) + (session.isPaused ? ", paused" : ", ends " + endTime)
        return ZStack {
            FocusDialArc(
                progress: FocusView.progress(of: session, length: length, at: date),
                color: color,
                glowing: !session.isPaused
            )
            .accessibilityHidden(true)
            VStack(spacing: 2) {
                // A display figure sized for the fixed dial, like a glyph: it doesn't follow
                // the text size.
                Text(time)
                    .font(.system(size: 64, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(figures)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Motion.resolved(Motion.tap), value: seconds)
                status
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(isRest ? "Break" : "Focus")
            .accessibilityValue(spoken)
        }
    }

    /// When the phase runs out ("11:13"; it doesn't move while the phase runs).
    private var endTime: String {
        session.startedAt.addingTimeInterval(session.duration).formatted(date: .omitted, time: .shortened)
    }

    /// "Ends 11:13", or "Paused". Part of the fixed dial, like the figures: it stops growing at
    /// the first accessibility size and keeps inside the ring (only the time once "Ends" and the
    /// bell no longer fit).
    private var status: some View {
        let ends = endTime
        return Group {
            if session.isPaused {
                Label("Paused", systemImage: "pause.fill")
            } else {
                ViewThatFits(in: .horizontal) {
                    Label("Ends \(ends)", systemImage: isRest ? "cup.and.saucer" : "bell")
                    Text(ends)
                }
                .accessibilityLabel("Ends \(ends)")
            }
        }
        .labelStyle(.titleAndIcon)
        .theoFont(.subheadline, weight: .medium)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: 170)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .foregroundStyle(.secondary)
        .contentTransition(.opacity)
    }
}

/// Today's focused Power Hours, and this task's, rolling as time is booked. They move by
/// 0,01 PH every half minute, so they're read every few seconds, not every second.
private struct FocusTotals: View {
    let session: FocusSession?
    let task: TaskItem?

    var body: some View {
        let ticking = session.map { $0.phase == .focus && !$0.isPaused } ?? false
        TimelineView(.periodic(from: .now, by: ticking ? 5 : 3600)) { context in
            lines(now: context.date)
        }
    }

    private func lines(now: Date) -> some View {
        let phPerSecond = 1 / (PowerHours.minutesPerPH * 60)
        // The running stretch is only booked on pause, stop or the end of the phase: counted
        // here as it runs, so the numbers move with the clock instead of jumping at the end.
        let live: Double = session.map { $0.phase == .focus ? $0.elapsed(at: now) : 0 } ?? 0
        let today = (FocusLog.seconds(on: now) + live) * phPerSecond
        return VStack(spacing: 4) {
            Text("Today: \(PowerHours.format(today)) focused")
                .theoFont(.subheadline, weight: .medium)
                .rollingNumber(today)
                .accessibilityLabel(PowerHours.spoken("Today: \(PowerHours.format(today)) focused"))
            if let task {
                let running: Double = session?.taskID == task.uuid ? live : 0
                let spent = (task.focusSeconds + running) * phPerSecond
                let onTask: String = task.estimate > 0
                    ? "On this task: \(PowerHours.number(spent)) of \(PowerHours.format(task.estimate))"
                    : "On this task: \(PowerHours.format(spent))"
                Text(onTask)
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                    .rollingNumber(spent)
                    .accessibilityLabel(PowerHours.spoken(onTask))
            }
        }
        .padding(.top, 6)
    }
}

/// The backdrop's light follows the phase every few seconds: it rises over the whole phase, too
/// slowly for a step to show.
private struct FocusBackdropClock: View {
    let session: FocusSession?
    /// The phase's full length (`FocusPhaseClock`).
    let length: TimeInterval
    let color: Color

    var body: some View {
        let ticking = session.map { !$0.isPaused } ?? false
        TimelineView(.periodic(from: .now, by: ticking ? 5 : 3600)) { context in
            FocusBackdrop(
                progress: session.map { FocusView.progress(of: $0, length: length, at: context.date) } ?? 0,
                dimmed: session?.isPaused ?? true,
                color: color
            )
        }
    }
}

/// The timer's room: a soft wash of the phase's colour over the page. Its light rises as the
/// phase runs, like the sun through a window, and dims while paused.
private struct FocusBackdrop: View {
    let progress: Double
    let dimmed: Bool
    let color: Color

    var body: some View {
        let lift = Float(min(max(progress, 0), 1))
        let strength: Double = dimmed ? 0.12 : 0.3
        let left: Float = 0.6 - 0.2 * lift
        let middle: Float = 0.78 - 0.42 * lift
        let right: Float = 0.5 - 0.15 * lift
        let points: [SIMD2<Float>] = [
            [0, 0], [0.5, 0], [1, 0],
            [0, left], [0.5, middle], [1, right],
            [0, 1], [0.5, 1], [1, 1],
        ]
        let weights: [Double] = [0.5, 0, 0.3, 0.08, 1, 0.12, 0.4, 0.75, 0.55]
        let colors: [Color] = weights.map { color.opacity(strength * $0) }
        ZStack {
            Palette.canvas
            MeshGradient(width: 3, height: 3, points: points, colors: colors)
        }
        .animation(Motion.resolved(Motion.layout), value: dimmed)
    }
}

/// "Focus 23:41" — shown on Today while a timer runs; tap opens it. A calm capsule washed in
/// the tint (green for a break), with the time rolling down second by second.
struct FocusPill: View {
    let session: FocusSession
    @Environment(AppModel.self) private var app

    var body: some View {
        // On the dial's seconds (in the Focus toolbar both show), and still while paused.
        TimelineView(.periodic(from: FocusDialClock.secondStart(of: session), by: session.isPaused ? 3600 : 1)) { context in
            pill(remaining: session.remaining(at: context.date))
                // With the sheet closed the pill is the only timer on screen: it ends a phase
                // that ran out, so it never sits at 0:00 and the break starts on time.
                .onChange(of: context.date) { _, date in
                    if !session.isPaused, session.remaining(at: date) <= 0 {
                        app.tickFocus()
                    }
                }
        }
    }

    private func pill(remaining: TimeInterval) -> some View {
        let isRest = session.phase == .rest
        let seconds = Int(remaining.rounded(.up))
        let spoken: String = FocusSpoken.timeLeft(seconds) + (session.isPaused ? ", paused" : "")
        return Button {
            app.showFocus = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isRest ? "cup.and.saucer.fill" : "scope")
                    .foregroundStyle(.tint)
                Text(isRest ? "Break" : "Focus")
                Text(FocusView.clockText(remaining))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Motion.resolved(Motion.tap), value: seconds)
            }
            .theoFont(.caption, weight: .semibold)
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                Capsule()
                    .fill(.tint)
                    .opacity(0.15)
            }
            #if os(iOS)
            // A 44-point touch area around the pill; the layout keeps the pill's own height
            // (the negative padding below).
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
            .tint(isRest ? Color.green : nil)
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .padding(.vertical, -9)
        #endif
        .accessibilityLabel(isRest ? "Break running" : "Focus running")
        .accessibilityValue(spoken)
        // Voice Control: the word on the pill, or the timer's name.
        .accessibilityInputLabels([Text(isRest ? "Break" : "Focus"), Text("Focus Timer")])
    }
}

#if os(macOS)
/// Mac: a running timer's `FocusPill` in the toolbar of every page, so the time left is in sight
/// wherever you are; a click opens the timer. Today shows it in its header instead (the same
/// pill), so it isn't there twice. Applied to the page column (see `shrinkableColumn`).
struct FocusToolbarPill: ViewModifier {
    @Environment(AppModel.self) private var app

    /// The running timer, unless Today's header already shows it.
    private var shown: FocusSession? {
        guard let session = app.focus else { return nil }
        let todayInFront = app.selection == .today && app.searchText.isEmpty
        return todayInFront ? nil : session
    }

    func body(content: Content) -> some View {
        content
            .toolbar {
                if let session = shown {
                    ToolbarItem(placement: .primaryAction) {
                        FocusPill(session: session)
                            .help("The focus timer: click to open it")
                    }
                }
            }
    }
}
#endif
