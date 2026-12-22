#if os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

/// The focus timer on the Lock Screen, in the Dynamic Island and, in its small version, in the
/// Apple Watch's Smart Stack and in CarPlay. Theo starts, updates and ends it
/// (`FocusActivityBridge` in the app); the views are in Widgets/Sources/Views/FocusActivity.swift.
/// A tap opens the timer in Theo.
struct FocusLiveActivity: Widget {
    private static let link = URL(string: "theo://focus")!

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FocusActivityAttributes.self) { context in
            FocusActivityLockScreen(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(nil)
                .widgetURL(Self.link)
        } dynamicIsland: { context in
            Self.island(context)
        }
        .supplementalActivityFamilies([.small])
    }

    /// The Dynamic Island: the phase's symbol and the time left side by side; expanded, the
    /// phase and the task, the bar and the buttons; smallest, a ring that fills.
    private static func island(_ context: ActivityViewContext<FocusActivityAttributes>) -> DynamicIsland {
        let display = FocusActivityDisplay(state: context.state, isStale: context.isStale)
        return DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                FocusActivityBadge(display: display, side: 44)
                    .padding(.leading, 4)
            }
            DynamicIslandExpandedRegion(.trailing) {
                FocusActivityCountdown(display: display)
                    .font(.system(size: 30, weight: .light, design: .rounded))
                    .foregroundStyle(display.color)
                    .frame(width: display.isLong ? 116 : 90, alignment: .trailing)
                    .padding(.trailing, 4)
            }
            DynamicIslandExpandedRegion(.center) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(display.caption)
                        .font(.caption2.weight(.bold))
                        .textCase(.uppercase)
                        .foregroundStyle(display.color)
                    Text(FocusActivityDisplay.headline(context.state))
                        .font(.subheadline.weight(.semibold))
                }
                .lineLimit(1)
                .fontDesign(.rounded)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            DynamicIslandExpandedRegion(.bottom) {
                VStack(spacing: 10) {
                    FocusActivityBar(display: display)
                    FocusActivityButtons(state: context.state, display: display)
                }
                .fontDesign(.rounded)
                .padding(.top, 4)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
        } compactLeading: {
            Image(systemName: display.symbol)
                .foregroundStyle(display.color)
                .accessibilityLabel(display.caption)
        } compactTrailing: {
            // A fixed width: a running countdown would otherwise take the island's whole width.
            // A fixed size too, so "49:59" always fits that width.
            FocusActivityCountdown(display: display)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(display.color)
                .frame(width: display.isLong ? 62 : 46, alignment: .trailing)
        } minimal: {
            FocusActivityRing(display: display)
        }
        .keylineTint(display.color)
        .widgetURL(Self.link)
    }
}

/// The Lock Screen's activity, or its small version where the system asks for that (the Apple
/// Watch, CarPlay).
private struct FocusActivityLockScreen: View {
    let state: FocusActivityAttributes.ContentState
    let isStale: Bool
    @Environment(\.activityFamily) private var family

    var body: some View {
        switch family {
        case .small:
            FocusActivitySmallView(state: state, isStale: isStale)
        default:
            FocusActivityView(state: state, isStale: isStale)
        }
    }
}

/// Control Center, the Lock Screen's controls and the Action button: the Focus Timer switch.
/// On starts the timer on the top task of today's plan (a paused one goes on), off stops it and
/// books the time, without opening Theo; the Lock Screen and the Dynamic Island show the timer.
/// It shows on while a timer is there. The kind stays the one of the earlier "Start Focus"
/// button, so a control already placed keeps its place.
struct StartFocusControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TheoStartFocus", provider: FocusControlProvider()) { isOn in
            ControlWidgetToggle("Focus Timer", isOn: isOn, action: SetFocusRunningIntent()) { on in
                Label(on ? "Focusing" : "Start Focus", systemImage: "timer")
            }
        }
        .displayName("Focus Timer")
        .description("Starts or stops Theo's focus timer. It focuses on the top task of today's plan.")
    }
}

/// Whether a focus timer is there, from the file Theo writes whenever that changes
/// (`FocusControlState`); off until Theo has written it.
struct FocusControlProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        FocusControlState.load()?.isRunning ?? false
    }
}
#endif
