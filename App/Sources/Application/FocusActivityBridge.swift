#if os(iOS)
import ActivityKit
import Foundation
import TheoCore
import WidgetKit

/// Keeps the focus timer's Live Activity (the Lock Screen, the Dynamic Island, the Apple Watch's
/// Smart Stack) in step with the session: it starts with the timer, changes with every Pause,
/// Resume, "+5 min", phase or task, and ends with it. Local only, no pushes: every change goes
/// through `AppModel.saveFocus()`, wherever it comes from (Theo's controls, Siri, a banner's
/// button, the activity's own buttons); a change of the timer's task anywhere comes through
/// `AppModel.focusTaskMayHaveChanged()`. Never for the tour's practice page, the screenshot demo
/// or the in-memory store (`AppModel.mirrorsFocus`). iPad has no Live Activities: nothing starts.
@MainActor
enum FocusActivityBridge {
    /// The last update asked for. Each waits for the one before, so they land in order.
    private static var work: Task<Void, Never>?
    /// An update is waiting to run: further changes until then are in it.
    private static var queued = false
    private static var updatedAfterLaunch = false
    /// What the last update put on the Lock Screen: the task's title and whether Done shows.
    private static var lastShown: (title: String, hasTask: Bool)?

    /// Brings the activity up to date once the current change is complete: the state is read
    /// when the update runs, not now (Pause, Resume and +5 min note the phase's full length
    /// right after saving), and a burst of changes makes one update.
    static func setNeedsUpdate(for app: AppModel) {
        guard app.mirrorsFocus, !queued else { return }
        queued = true
        let previous = work
        work = Task { @MainActor [weak app] in
            await previous?.value
            FocusActivityBridge.queued = false
            guard let app else { return }
            await FocusActivityBridge.apply(FocusActivityBridge.content(for: app))
        }
    }

    /// Once after launch: the activity shows the timer as it was loaded, or goes away when
    /// there is none (one left behind by a run that ended without a word).
    static func updateOnceAfterLaunch(for app: AppModel) {
        guard !updatedAfterLaunch, app.mirrorsFocus else { return }
        updatedAfterLaunch = true
        setNeedsUpdate(for: app)
        // The Focus Timer control too: a timer kept from before, or one that's gone.
        FocusControlBridge.update(for: app)
    }

    /// Waits for the updates asked for so far. An intent or a banner's button returns only
    /// then: Theo may be suspended right after.
    static func settle() async {
        await work?.value
    }

    /// The timer's task changed here or on another device (checked off, renamed, deleted):
    /// an update only when the Lock Screen would show something else (a paused timer's times
    /// move with every look, so they don't count).
    static func updateIfTaskChanged(for app: AppModel) {
        guard app.mirrorsFocus, let state = content(for: app)?.state else { return }
        if let shown = lastShown, shown.title == state.title, shown.hasTask == state.hasTask { return }
        setNeedsUpdate(for: app)
    }

    /// The state to show, with when it goes stale; nil without a timer.
    private static func content(for app: AppModel) -> ActivityContent<FocusActivityAttributes.ContentState>? {
        guard let session = app.focus else { return nil }
        let times = FocusActivityTimes.make(
            startedAt: session.startedAt,
            duration: session.duration,
            pausedRemaining: session.pausedRemaining,
            fullLength: FocusPhaseClock.length(of: session),
            isFocus: session.phase == .focus,
            breakLength: app.breakMinutes * 60,
            now: Date()
        )
        let task = app.currentFocusTask()
        let state = FocusActivityAttributes.ContentState(
            title: session.taskID == nil ? "" : session.title,
            isBreak: session.phase == .rest,
            phaseStart: times.phaseStart,
            phaseEnd: times.phaseEnd,
            pausedRemaining: session.pausedRemaining,
            breakEnd: times.breakEnd,
            rounds: session.rounds,
            hasTask: task.map { !$0.isDone } ?? false
        )
        return ActivityContent(state: state, staleDate: times.staleDate, relevanceScore: 100)
    }

    /// Updates the activity that's up, or starts one (Theo in front, or one of the focus
    /// intents running); without a timer, ends them all.
    private static func apply(_ content: ActivityContent<FocusActivityAttributes.ContentState>?) async {
        FocusActivityBridge.lastShown = content.map { (title: $0.state.title, hasTask: $0.state.hasTask) }
        let activities = Activity<FocusActivityAttributes>.activities
        guard let content else {
            for activity in activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        let shown = activities.filter { $0.activityState == .active || $0.activityState == .stale }
        if let current = shown.first {
            await current.update(content)
            for extra in activities where extra.id != current.id {
                await extra.end(nil, dismissalPolicy: .immediate)
            }
            return
        }
        // Dismissed from the Lock Screen, or ended by the system: a new one shows the change.
        for old in activities {
            await old.end(nil, dismissalPolicy: .immediate)
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        _ = try? Activity<FocusActivityAttributes>.request(
            attributes: FocusActivityAttributes(),
            content: content,
            pushType: nil
        )
    }
}

/// The Focus Timer control in Control Center, on the Lock Screen and the Action button
/// (`StartFocusControl` in the widget extension) shows whether a timer is there. The extension
/// can't read Theo's own settings, so that goes into the App Group (`FocusControlState`)
/// whenever it changes, and the control is asked to look again. Called from
/// `AppModel.saveFocus()`, which every change of the timer goes through, and once after launch.
/// Only for the real timer (`AppModel.mirrorsFocus`).
@MainActor
enum FocusControlBridge {
    /// The control's kind (Widgets/Sources/Extension/FocusLiveActivity.swift).
    static let kind = "TheoStartFocus"
    /// What the file says, once read or written here; nil until then.
    private static var written: Bool?

    static func update(for app: AppModel) {
        guard app.mirrorsFocus else { return }
        let running = app.focus != nil
        if written == nil { written = FocusControlState.load()?.isRunning }
        guard written != running else { return }
        do {
            try FocusControlState(isRunning: running).write()
            written = running
            ControlCenter.shared.reloadControls(ofKind: kind)
        } catch {
            print("Theo: focus control state not written: \(error)")
        }
    }
}
#endif
