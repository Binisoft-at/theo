#if os(iOS)
import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

// The focus timer as a Live Activity: on the Lock Screen, in the Dynamic Island, and (the small
// version) in the Apple Watch's Smart Stack and in CarPlay. Built into the iPhone app, which
// starts, updates and ends it (`FocusActivityBridge`) and draws it in its widget gallery, and
// into the iPhone widget extension, which shows it (`FocusLiveActivity`). No pushes: Theo itself
// updates it, from its own controls, Siri, a banner's button or the activity's buttons. iPhone
// only: this folder is also built for the Mac and the watch, which have no ActivityKit.

/// The timer's Live Activity. Nothing about it is fixed: the task can change while it runs.
struct FocusActivityAttributes: ActivityAttributes {
    /// What the activity shows. Small: the system allows 4 KB.
    struct ContentState: Codable, Hashable {
        /// The task's title; empty while the timer runs on nothing in particular.
        var title: String
        var isBreak: Bool
        /// Where the bar starts: the phase's end minus its full length (the time before a pause
        /// and every "+5 min" counted, so the bar goes on from where it was).
        var phaseStart: Date
        /// When the phase runs out; while paused, when it would if it went on now.
        var phaseEnd: Date
        /// Seconds left while paused, or while the next round waits for a tap.
        var pausedRemaining: Double?
        /// While a focus phase runs: when the break after it ends (it starts by itself).
        var breakEnd: Date?
        /// Focus rounds finished in this session.
        var rounds: Int
        /// The timer runs on a task that's still open: Done checks it off.
        var hasTask: Bool
    }
}

/// The timer's colours, as in Theo: Theo Blue while focusing (the lighter one on dark
/// surfaces: the Dynamic Island, the watch's Smart Stack, a dark Lock Screen), done's green for
/// a break.
enum FocusActivityStyle {
    static let focus = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.659, green: 0.784, blue: 1.0, alpha: 1)
            : UIColor(red: 0.176, green: 0.424, blue: 0.827, alpha: 1)
    })
    static let rest: Color = WidgetTint.done
}

/// What the activity shows for a state: the phase as it really is now, also when it ran out
/// while Theo was asleep (`isStale`: the countdown reached its end and no update came since).
struct FocusActivityDisplay {
    /// Counting down over a span (the system redraws it second by second), or standing still.
    enum Clock {
        case running(ClosedRange<Date>)
        /// `left` seconds to go; `done`: how much of the phase is over (0...1).
        case stopped(left: Double, done: Double)
    }

    let symbol: String
    /// "Focus · Round 2", "Break", "Paused", "Ready for round 3", "Break's over".
    let caption: String
    let color: Color
    let clock: Clock
    /// When the running phase ends.
    let ends: Date?
    /// Running: the first button pauses; otherwise it goes on ("Resume", or "Start" for the next
    /// round).
    let isRunning: Bool
    let resumeTitle: String
    /// The countdown can show hours ("1:05:00"): it needs more room.
    let isLong: Bool

    init(state: FocusActivityAttributes.ContentState, isStale: Bool) {
        let length = max(state.phaseEnd.timeIntervalSince(state.phaseStart), 1)
        let phaseColor = state.isBreak ? FocusActivityStyle.rest : FocusActivityStyle.focus
        if let left = state.pausedRemaining {
            // The next round waits for a tap after a break (nothing of it has run yet).
            let waiting = !state.isBreak && state.rounds > 0 && left >= length - 1
            symbol = waiting ? "scope" : "pause.fill"
            if waiting {
                caption = "Ready for round \(state.rounds + 1)"
            } else {
                caption = state.isBreak ? "Break · Paused" : "Paused"
            }
            color = phaseColor
            clock = .stopped(left: left, done: min(max((length - left) / length, 0), 1))
            ends = nil
            isRunning = false
            resumeTitle = waiting ? "Start" : "Resume"
            isLong = left >= 3600
        } else if isStale && !state.isBreak {
            // The focus phase ran out while Theo was asleep: the break started by itself.
            let breakEnd = max(state.breakEnd ?? state.phaseEnd, state.phaseEnd.addingTimeInterval(1))
            symbol = "cup.and.saucer.fill"
            caption = "Break"
            color = FocusActivityStyle.rest
            clock = .running(state.phaseEnd...breakEnd)
            ends = breakEnd
            isRunning = true
            resumeTitle = "Resume"
            isLong = breakEnd.timeIntervalSince(state.phaseEnd) >= 3600
        } else if isStale {
            // The break is over: the next round waits for a tap.
            symbol = "scope"
            caption = "Break's over"
            color = FocusActivityStyle.focus
            clock = .stopped(left: 0, done: 1)
            ends = nil
            isRunning = false
            resumeTitle = "Start"
            isLong = false
        } else {
            symbol = state.isBreak ? "cup.and.saucer.fill" : "scope"
            if state.isBreak {
                caption = "Break"
            } else {
                caption = state.rounds > 0 ? "Focus · Round \(state.rounds + 1)" : "Focus"
            }
            color = phaseColor
            // Never a backwards range (it would stop the widget): the start is at most the end.
            clock = .running(min(state.phaseStart, state.phaseEnd)...state.phaseEnd)
            ends = state.phaseEnd
            isRunning = true
            resumeTitle = "Resume"
            isLong = length >= 3600
        }
    }

    /// The task, or, without one, that none was chosen (the time can still be booked in Theo).
    static func headline(_ state: FocusActivityAttributes.ContentState) -> String {
        state.title.isEmpty ? "No task chosen" : state.title
    }

    /// "23:41", or "1:05:00" from an hour on: how the running countdown reads, for one that
    /// stands still.
    static func clockText(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let rest = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, rest)
        }
        return String(format: "%d:%02d", minutes, rest)
    }
}

/// The Lock Screen (and banner) version: the phase and the task, the time left in large light
/// figures, a bar that fills as the phase runs, and the buttons. Takes plain values, so Theo's
/// widget gallery can draw it with a sample.
struct FocusActivityView: View {
    let state: FocusActivityAttributes.ContentState
    var isStale = false

    var body: some View {
        let display = FocusActivityDisplay(state: state, isStale: isStale)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                FocusActivityBadge(display: display, side: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(display.caption)
                        .font(.caption2.weight(.bold))
                        .textCase(.uppercase)
                        .tracking(0.5)
                        .foregroundStyle(display.color)
                        .lineLimit(1)
                    Text(FocusActivityDisplay.headline(state))
                        .font(.headline)
                        .foregroundStyle(state.title.isEmpty ? Color.secondary : Color.primary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 0) {
                    FocusActivityCountdown(display: display)
                        .font(.system(size: 32, weight: .light, design: .rounded))
                        .foregroundStyle(display.isRunning ? Color.primary : Color.secondary)
                        .frame(width: display.isLong ? 128 : 100, alignment: .trailing)
                    if let ends = display.ends {
                        Text("Ends \(ends, style: .time)")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            FocusActivityBar(display: display)
            FocusActivityButtons(state: state, display: display)
        }
        .fontDesign(.rounded)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        // The Lock Screen gives a Live Activity at most 160 points: larger text would cut off the
        // buttons.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The small version: the Apple Watch's Smart Stack and CarPlay. The phase, the time left, the
/// task and the bar; no buttons (a tap opens Theo).
struct FocusActivitySmallView: View {
    let state: FocusActivityAttributes.ContentState
    var isStale = false

    var body: some View {
        let display = FocusActivityDisplay(state: state, isStale: isStale)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: display.symbol)
                    .font(.headline)
                    .foregroundStyle(display.color)
                    .accessibilityLabel(display.caption)
                FocusActivityCountdown(display: display, alignment: .leading)
                    .font(.title3.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(FocusActivityDisplay.headline(state))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            FocusActivityBar(display: display)
        }
        .fontDesign(.rounded)
        .padding(6)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The phase's symbol on a soft disc of its colour.
struct FocusActivityBadge: View {
    let display: FocusActivityDisplay
    let side: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(display.color.opacity(0.2))
            Image(systemName: display.symbol)
                .font(.system(size: side * 0.4, weight: .semibold))
                .foregroundStyle(display.color)
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

/// The time left: drawn by the system second by second while the phase runs (also while Theo
/// sleeps), standing still otherwise.
struct FocusActivityCountdown: View {
    let display: FocusActivityDisplay
    var alignment: TextAlignment = .trailing

    var body: some View {
        Group {
            switch display.clock {
            case .running(let span):
                Text(timerInterval: span, countsDown: true)
            case .stopped(let left, _):
                Text(FocusActivityDisplay.clockText(left))
            }
        }
        .monospacedDigit()
        .multilineTextAlignment(alignment)
        .lineLimit(1)
    }
}

/// How much of the phase is over, filling as it runs.
struct FocusActivityBar: View {
    let display: FocusActivityDisplay

    var body: some View {
        Group {
            switch display.clock {
            case .running(let span):
                ProgressView(timerInterval: span, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            case .stopped(_, let done):
                ProgressView(value: done)
            }
        }
        .progressViewStyle(.linear)
        .tint(display.color)
        .accessibilityHidden(true)
    }
}

/// A ring that fills as the phase runs, with its symbol inside: the Dynamic Island's smallest
/// form.
struct FocusActivityRing: View {
    let display: FocusActivityDisplay

    var body: some View {
        Group {
            switch display.clock {
            case .running(let span):
                ProgressView(timerInterval: span, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    symbol
                }
            case .stopped(_, let done):
                ProgressView(value: done) {
                    EmptyView()
                } currentValueLabel: {
                    symbol
                }
            }
        }
        .progressViewStyle(.circular)
        .tint(display.color)
        .accessibilityLabel(display.caption)
    }

    private var symbol: some View {
        Image(systemName: display.symbol)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(display.color)
    }
}

/// Pause (or Resume, or Start for the next round), five minutes more, and Done when the timer
/// runs on an open task (it stops the timer and checks the task off) with a small Stop beside
/// it (it ends the timer and books the time, the task stays open), otherwise Stop. They run
/// inside Theo (`LiveActivityIntent`s).
struct FocusActivityButtons: View {
    let state: FocusActivityAttributes.ContentState
    let display: FocusActivityDisplay

    var body: some View {
        HStack(spacing: 8) {
            Button(intent: PauseResumeFocusIntent()) {
                FocusActivityButtonLabel(
                    title: display.isRunning ? "Pause" : display.resumeTitle,
                    symbol: display.isRunning ? "pause.fill" : "play.fill",
                    tint: display.color
                )
            }
            Button(intent: AddFocusTimeIntent()) {
                FocusActivityButtonLabel(title: "+5 min", symbol: nil, tint: nil)
            }
            .accessibilityLabel("Five minutes more")
            if state.hasTask {
                Button(intent: FinishFocusTaskIntent()) {
                    FocusActivityButtonLabel(title: "Done", symbol: "checkmark", tint: nil)
                }
                .accessibilityLabel("Task done")
                // A call or a change of plan: end the session without checking the task off.
                Button(intent: StopFocusIntent()) {
                    Image(systemName: "stop.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 40, height: 34)
                        .background {
                            Capsule()
                                .fill(Color.primary.opacity(0.1))
                        }
                        .contentShape(Capsule())
                }
                .accessibilityLabel("Stop focus")
            } else {
                Button(intent: StopFocusIntent()) {
                    FocusActivityButtonLabel(title: "Stop", symbol: "stop.fill", tint: nil)
                }
                .accessibilityLabel("Stop focus")
            }
        }
        .buttonStyle(.plain)
    }
}

/// A capsule button's face: the first one washed in the phase's colour, the others neutral.
private struct FocusActivityButtonLabel: View {
    let title: String
    let symbol: String?
    let tint: Color?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol)
                    .imageScale(.small)
            }
            Text(title)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 34)
        .background {
            Capsule()
                .fill(fill)
        }
        .contentShape(Capsule())
    }

    private var fill: Color {
        if let tint { return tint.opacity(0.3) }
        return Color.primary.opacity(0.1)
    }
}
#endif
