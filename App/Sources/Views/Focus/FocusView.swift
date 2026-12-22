import SwiftUI
import Combine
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
struct FocusView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.self) private var environment

    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    @State private var now = Date()
    /// Stopped to switch to something else: the task's stand, to note where it was left.
    @State private var standTask: TaskItem?
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.notes.rawValue

    /// The phase's colour: the accent while focusing, green for a break.
    private var phaseColor: Color {
        app.focus?.phase == .rest ? Tint.done : (AccentChoice(rawValue: accentRaw) ?? .notes).color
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
            .padding(24)
            .sheet(item: $standTask, onDismiss: {
                // The stand is noted (or skipped): the timer that was stopped for it closes too.
                if app.focus == nil { app.showFocus = false }
            }) { task in
                StandSheet(task: task)
                    .theoStoredTextSize()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                FocusBackdrop(
                    progress: app.focus.map { FocusPhaseClock.progress(of: $0, at: now) } ?? 0,
                    dimmed: app.focus?.isPaused ?? true,
                    color: phaseColor
                )
                .ignoresSafeArea()
            }
            .navigationTitle("Focus")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .onReceive(clock) { tick($0) }
        .modifier(FocusHaptics(state: runState, rounds: app.focus?.rounds ?? 0))
        #if os(macOS)
        .frame(minWidth: 400, idealWidth: 460, minHeight: 460, idealHeight: 640)
        #else
        .presentationDetents([.large])
        #endif
    }

    /// Every second: the clock the ring reads, and the session's own bookkeeping.
    private func tick(_ date: Date) {
        now = date
        app.tickFocus(now: date)
    }

    private func running(_ session: FocusSession) -> some View {
        let remaining = session.remaining(at: now)
        // Measured against the whole phase: after Resume or +5 min the ring goes on from where
        // it was.
        let progress = FocusPhaseClock.progress(of: session, at: now)
        let isRest = session.phase == .rest
        // A task deleted meanwhile (here or on another device) is no task: the time can be
        // booked on another one.
        let task = session.taskID.flatMap { app.store.task(id: $0) }.flatMap { $0.deletedAt == nil ? $0 : nil }
        let content = VStack(spacing: 22) {
            header(session, isRest: isRest)
            ring(session, remaining: remaining, progress: progress, isRest: isRest)
            roundDots(session.rounds)
            mainControls(session, isRest: isRest)
            moreControls(task: task, bookable: task == nil, isRest: isRest)
            totals(task: task)
            Spacer(minLength: 0)
        }
        // On a small screen or at a large text size it scrolls instead of being cut off.
        return ViewThatFits(in: .vertical) {
            content
            ScrollView {
                content
                    .padding(.bottom, 16)
            }
        }
    }

    /// What's running, as a small capsule in the phase's colour ("Focus · Round 2", "Break"),
    /// over what's being focused on in large type.
    private func header(_ session: FocusSession, isRest: Bool) -> some View {
        let phase: String = isRest ? "Break" : (session.isPaused && session.rounds > 0 ? "Ready for the next round" : "Focus")
        let round: String = isRest || session.rounds == 0 ? "" : " · Round \(session.rounds + 1)"
        return VStack(spacing: Space.s) {
            HStack(spacing: Space.xs) {
                Image(systemName: isRest ? "cup.and.saucer.fill" : "scope")
                Text(phase + round)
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
    /// large light figures that roll down second by second, and when the phase ends.
    private func ring(_ session: FocusSession, remaining: TimeInterval, progress: Double, isRest: Bool) -> some View {
        let seconds = Int(remaining.rounded(.up))
        let time = Self.clockText(remaining)
        let figures: Color = session.isPaused ? Color.secondary : Color.primary
        let ends = now.addingTimeInterval(remaining).formatted(date: .omitted, time: .shortened)
        return ZStack {
            FocusDial(progress: progress, color: phaseColor, glowing: !session.isPaused)
            VStack(spacing: 2) {
                // A display figure sized for the fixed dial, like a glyph: it doesn't follow
                // the text size.
                Text(time)
                    .font(.system(size: 64, weight: .light, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(figures)
                    .contentTransition(.numericText(countsDown: true))
                    .animation(Motion.resolved(Motion.tap), value: seconds)
                Group {
                    if session.isPaused {
                        Label("Paused", systemImage: "pause.fill")
                    } else {
                        Label("Ends \(ends)", systemImage: isRest ? "cup.and.saucer" : "bell")
                    }
                }
                .labelStyle(.titleAndIcon)
                .theoFont(.subheadline, weight: .medium)
                .foregroundStyle(.secondary)
                .contentTransition(.opacity)
            }
        }
        .frame(width: FocusDial.side, height: FocusDial.side)
        .animation(Motion.resolved(Motion.layout), value: session.isPaused)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isRest ? "Break" : "Focus")
        .accessibilityValue("\(time) left")
    }

    /// A dot for every focus round done; a new one pops in with a little bounce.
    private func roundDots(_ rounds: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<max(rounds, 1), id: \.self) { index in
                roundDot(done: index < rounds)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(Motion.resolved(Motion.celebrate), value: rounds)
        .accessibilityLabel("\(rounds) rounds done")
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
                Motion.animate(Motion.tap) { togglePause(paused) }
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
                Motion.animate(Motion.tap) { addFiveMinutes() }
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
            Text(title)
                .theoFont(.caption, weight: .medium)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    /// The phase keeps its whole length across the pause, for the ring (`FocusPhaseClock`).
    private func togglePause(_ paused: Bool) {
        let before = app.focus
        if paused {
            app.resumeFocus()
        } else {
            app.pauseFocus()
        }
        if let before { FocusPhaseClock.carry(from: before, to: app.focus) }
    }

    /// Five minutes more, which the ring counts as part of the phase.
    private func addFiveMinutes() {
        let before = app.focus
        app.extendFocus(minutes: 5)
        if let before { FocusPhaseClock.carry(from: before, to: app.focus, adding: 5 * 60) }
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
            if bookable {
                FocusTaskMenu()
            }
            if let task, !task.isDone, task.deletedAt == nil {
                Button {
                    // Stop first: the running stretch is booked before an ongoing task logs
                    // its finished copy, so the time lands on today's copy.
                    app.stopFocus()
                    if !task.isDone {
                        Motion.animate(Motion.list) { app.toggle(task) }
                    }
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

    /// Not running: what a round is, today's top tasks to focus on (the time is booked on the one
    /// picked), and a start on nothing in particular.
    private var idle: some View {
        ScrollView {
            VStack(spacing: Space.l) {
                ZStack {
                    Circle()
                        .fill(phaseColor.opacity(0.14))
                    Circle()
                        .strokeBorder(phaseColor.opacity(0.25), lineWidth: 1)
                        .padding(-10)
                    Image(systemName: "timer")
                        .font(.system(size: 40, weight: .medium))
                        .foregroundStyle(phaseColor)
                }
                .frame(width: 96, height: 96)
                .padding(.top, Space.l)
                Text("Focus for one Power Hour")
                    .theoFont(.title2, weight: .bold, design: .rounded)
                Text("\(Int(app.focusMinutes)) minutes of focus, then a \(Int(app.breakMinutes))-minute break. Pick a task to book the time on it.")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                FocusTaskPicker()
                Button {
                    Motion.animate(Motion.layout) { app.startFocus(on: nil) }
                } label: {
                    Label("Start Without a Task", systemImage: "play.fill")
                        .frame(minWidth: 160)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                totals(task: nil)
            }
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Today's focused Power Hours, and this task's, rolling as time is booked.
    private func totals(task: TaskItem?) -> some View {
        let phPerSecond = 1 / (PowerHours.minutesPerPH * 60)
        // The running stretch is only booked on pause, stop or the end of the phase: counted
        // here as it runs, so the numbers move with the clock instead of jumping at the end.
        let live: Double = app.focus.map { $0.phase == .focus ? $0.elapsed(at: now) : 0 } ?? 0
        let today = (FocusLog.seconds(on: now) + live) * phPerSecond
        return VStack(spacing: 4) {
            Text("Today: \(PowerHours.format(today)) focused")
                .theoFont(.subheadline, weight: .medium)
                .rollingNumber(today)
            if let task {
                let running: Double = app.focus?.taskID == task.uuid ? live : 0
                let spent = (task.focusSeconds + running) * phPerSecond
                Text(task.estimate > 0
                     ? "On this task: \(PowerHours.number(spent)) of \(PowerHours.format(task.estimate))"
                     : "On this task: \(PowerHours.format(spent))")
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                    .rollingNumber(spent)
            }
        }
        .padding(.top, 6)
    }

    static func clockText(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The timer's dial: a bezel of sixty minute ticks around a thick ring that fills in the
/// phase's colour (a little deeper towards its head), glowing softly while it runs, with a bright
/// dot at its head where the time is.
private struct FocusDial: View {
    let progress: Double
    let color: Color
    let glowing: Bool

    static let side: CGFloat = 272
    private static let lineWidth: CGFloat = 16
    /// From the dial's edge to the middle of the ring: room for the ticks outside it.
    private static let inset: CGFloat = 26

    var body: some View {
        let shown = min(max(progress, 0), 1)
        let end = max(shown, 0.0001)
        ZStack {
            ForEach(0..<60, id: \.self) { index in
                tick(major: index % 5 == 0)
                    .rotationEffect(.degrees(Double(index) * 6))
            }
            Circle()
                .stroke(Palette.track, lineWidth: Self.lineWidth)
                .padding(Self.inset)
            Circle()
                .trim(from: 0, to: end)
                .stroke(
                    AngularGradient(colors: [color.opacity(0.55), color], center: .center, startAngle: .zero, endAngle: .degrees(360 * end)),
                    style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .padding(Self.inset)
                .shadow(color: color.opacity(glowing ? 0.45 : 0), radius: 12)
            Circle()
                .fill(.white)
                .frame(width: 7, height: 7)
                .shadow(color: .black.opacity(0.25), radius: 1)
                .offset(y: -(Self.side / 2 - Self.inset))
                .rotationEffect(.degrees(360 * shown))
                .opacity(shown > 0.004 ? 1 : 0)
        }
        .frame(width: Self.side, height: Self.side)
        .animation(Motion.resolved(Motion.layout), value: shown)
        .animation(Motion.resolved(Motion.layout), value: glowing)
    }

    /// One minute mark on the bezel; every fifth is longer.
    private func tick(major: Bool) -> some View {
        Capsule()
            .fill(Color.primary.opacity(major ? 0.32 : 0.13))
            .frame(width: major ? 2 : 1.2, height: major ? 8 : 4)
            .offset(y: -(Self.side / 2 - 5))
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
        TimelineView(.periodic(from: .now, by: 1)) { context in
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
        return Button {
            app.showFocus = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isRest ? "cup.and.saucer.fill" : "timer")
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
            .contentShape(Capsule())
            .tint(isRest ? Color.green : nil)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRest ? "Break running" : "Focus running")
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
