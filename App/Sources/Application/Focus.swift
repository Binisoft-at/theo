import AppIntents
import Foundation
import SwiftUI
import UserNotifications
import TheoCore
#if os(iOS)
import UIKit
#endif

/// A running focus timer, Pomodoro style: a focus phase (one Power Hour, 50 minutes, by
/// default), then a break.
struct FocusSession: Codable, Equatable {
    enum Phase: String, Codable {
        case focus
        case rest
    }

    var taskID: UUID?
    var title: String
    var phase: Phase
    /// When the current stretch started counting.
    var startedAt: Date
    /// Length of the current stretch in seconds.
    var duration: TimeInterval
    /// Time left while paused (or while a new focus phase waits to be started).
    var pausedRemaining: TimeInterval?
    /// Focus phases finished in this session.
    var rounds = 0

    var isPaused: Bool { pausedRemaining != nil }

    func remaining(at now: Date) -> TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        return max(0, duration - now.timeIntervalSince(startedAt))
    }

    /// Time counted in the current stretch.
    func elapsed(at now: Date) -> TimeInterval {
        isPaused ? 0 : duration - remaining(at: now)
    }
}

/// The focus timer's banners ("Focus done", "Break's over"): their categories and buttons, which
/// `ReminderScheduler` registers and answers. They come in one thread, and they carry
/// `userInfo["focus"]`, so a tap opens the timer. Plain constants, readable from the
/// notification center's own thread.
enum FocusAlerts {
    /// "Focus done" (the break has started): Skip Break, Stop Focus.
    static let doneCategory = "theo.focus.done"
    /// "Focus done" on a Mac with the break screen: no buttons (Skip Break would be a way
    /// around the screen), and it goes once the screen is up (`BreakScreen`).
    static let quietDoneCategory = "theo.focus.done.quiet"
    /// The pending "Focus done" banner.
    static let doneIdentifier = "theo.focus"
    /// "Break's over": Start Focus, Stop Focus.
    static let breakCategory = "theo.focus.break"
    /// Skip Break and Start Focus: the next focus stretch starts now.
    static let nextAction = "theo.focus.next"
    static let stopAction = "theo.focus.stop"
    static let thread = "theo.focus"
    static let userInfoKey = "focus"
    /// `userInfo[userInfoKey]`: "done" (this device's stretch is over), "break" (break's over),
    /// "remote" (another device's stretch is over, `FocusBreakShare`).
    static let doneKind = "done"
    static let breakKind = "break"
    static let remoteKind = "remote"
    /// `userInfo`: when that break starts (seconds since 1970).
    static let breakAtKey = "breakAt"
}

extension AppModel {
    private static let focusKey = "focusSession"
    private static let focusNotificationID = FocusAlerts.doneIdentifier

    var focusMinutes: Double {
        let value = UserDefaults.standard.integer(forKey: Prefs.focusMinutes)
        return Double(value > 0 ? value : 50)
    }

    var breakMinutes: Double {
        let value = UserDefaults.standard.integer(forKey: Prefs.breakMinutes)
        return Double(value > 0 ? value : 10)
    }

    static func loadFocus() -> FocusSession? {
        // The screenshot demo starts without a timer: one an earlier shot started (focus-running)
        // isn't carried into the shots after it.
        guard !Persistence.isDemo else { return nil }
        guard let data = UserDefaults.standard.data(forKey: focusKey) else { return nil }
        return try? JSONDecoder().decode(FocusSession.self, from: data)
    }

    /// `keepingDue`: the banner of a phase that has just run out ("Focus done" or "Break's
    /// over"), which is due this very moment and stays pending (see `finishPhase`).
    func saveFocus(keepingDue due: String? = nil) {
        guard !isSandbox else { return }
        if let focus, let data = try? JSONEncoder().encode(focus) {
            UserDefaults.standard.set(data, forKey: Self.focusKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.focusKey)
        }
        scheduleFocusNotification(keeping: due)
        // The other devices learn when the break comes (the iPhone rings for the Mac's).
        FocusBreakShare.publish(for: self)
        #if os(macOS)
        // The break covers the screens (or stops covering them).
        BreakScreen.shared.update(for: self)
        #endif
        #if os(iOS)
        // The Lock Screen and the Dynamic Island follow, once this change is complete (Pause,
        // Resume and +5 min note the phase's full length right after saving).
        FocusActivityBridge.setNeedsUpdate(for: self)
        // Control Center's Focus Timer shows on or off.
        FocusControlBridge.update(for: self)
        #endif
    }

    /// The timer shows outside Theo (the Live Activity) only for the real one: never for the
    /// tour's practice page, the screenshot demo or the in-memory store Theo falls back to.
    var mirrorsFocus: Bool {
        !isSandbox && !Persistence.isDemo && Persistence.storeKind != .memory
    }

    /// The task the timer runs on, unless it was deleted meanwhile (here or on another device).
    func currentFocusTask() -> TaskItem? {
        guard let id = focus?.taskID, let task = store.task(id: id), task.deletedAt == nil else { return nil }
        return task
    }

    /// The timer's task changed here or on another device (checked off, renamed, deleted): a
    /// new title goes into the session (the Lock Screen, the "Focus done" banner, the Mac's menu
    /// bar), and the Lock Screen drops Done once the task is done or gone. After every settled
    /// burst of saves and iCloud imports (`WidgetBridge.start`).
    func focusTaskMayHaveChanged() {
        guard focus?.taskID != nil else { return }
        // A phase that ran out while Theo slept (an iCloud change can wake it in the background)
        // ends first, as the focus intents do: banners booked again for a phase that's over
        // would repeat "Focus done" and move "Break's over".
        tickFocus()
        guard var session = focus, session.taskID != nil else { return }
        if let task = currentFocusTask(), !task.trimmedTitle.isEmpty, task.trimmedTitle != session.title {
            session.title = task.trimmedTitle
            focus = session
            // The banner is booked again with the new title; the activity and the control follow.
            saveFocus()
            return
        }
        #if os(iOS)
        FocusActivityBridge.updateIfTaskChanged(for: self)
        #endif
    }

    /// What "Start Focus" from Siri, Shortcuts or Control Center focuses on: today's top task,
    /// ranked as the timer's own picks rank it; nil when nothing is open on today's plan.
    func nextFocusTask() -> TaskItem? {
        let store = self.store
        // Only the open lines, not the whole history (often a cold start from Siri or a control).
        let open = store.openTasks()
        return FocusSuggestions.topTasks(open, groups: store.liveGroups(), app: self).first
    }

    /// Starts focusing on a task (or on nothing in particular). `show`: opens the timer too (not
    /// from Siri, Shortcuts or a control, which can run with Theo in the background).
    func startFocus(on task: TaskItem?, show: Bool = true) {
        if let current = focus { logStretch(current, now: Date()) }
        focus = FocusSession(
            taskID: task?.uuid,
            title: task?.trimmedTitle ?? "Focus",
            phase: .focus,
            startedAt: Date(),
            duration: focusMinutes * 60
        )
        saveFocus()
        if show { showFocus = true }
        // Started in Theo itself (Siri, Shortcuts and the controls pass `show: false`): the
        // system learns when focus usually starts and can suggest Start Focus then (Siri
        // Suggestions, Spotlight). Never for the tour, the demo or the in-memory store.
        if show && mirrorsFocus {
            Task { _ = try? await IntentDonationManager.shared.donate(intent: StartFocusIntent()) }
        }
    }

    /// Pause, or go on after one (also the next round that waits for a tap). The phase keeps its
    /// whole length across the pause, for the ring (`FocusPhaseClock`). The timer's big button,
    /// the Live Activity and Siri all come here.
    func togglePauseFocus() {
        guard let before = focus else { return }
        if before.isPaused {
            resumeFocus()
        } else {
            pauseFocus()
        }
        FocusPhaseClock.carry(from: before, to: focus)
    }

    /// `minutes` more of the current phase (focus or break), which the ring counts as part of it.
    func addFocusMinutes(_ minutes: Double) {
        guard let before = focus else { return }
        extendFocus(minutes: minutes)
        FocusPhaseClock.carry(from: before, to: focus, adding: minutes * 60)
    }

    /// Gets going again: a break ends early, and a paused phase (or the next round waiting for a
    /// tap) goes on. A phase that ran out while Theo was asleep is caught up first.
    func continueFocus() {
        tickFocus()
        if focus?.phase == .rest { skipBreak() }
        if focus?.isPaused == true { togglePauseFocus() }
    }

    /// Task Done: the timer stops first, so the running stretch is booked before an ongoing task
    /// logs its finished copy (the time lands on today's copy); then the task is checked off,
    /// with `animation` (nil: none).
    func finishFocusTask(animation: Animation? = nil) {
        let task = currentFocusTask()
        stopFocus()
        guard let task, !task.isDone else { return }
        withAnimation(animation) { toggle(task) }
    }

    /// A focus banner: a tap opens the timer, Skip Break and Start Focus start the next focus
    /// stretch, Stop Focus stops (booking the time). A phase that ran out while Theo was asleep
    /// is caught up first, so the buttons act on the timer as it really is.
    /// `kind`: `FocusAlerts`' kinds. On an iPhone with Maria, a tap on "Focus done" or on
    /// another device's break opens Maria's Ultra-Rest instead of the timer.
    func handleFocusNotification(action: String, kind: String? = nil) {
        tickFocus()
        #if os(iOS)
        if action == UNNotificationDefaultActionIdentifier,
           kind == FocusAlerts.remoteKind || (kind == FocusAlerts.doneKind && focus?.phase == .rest) {
            if MariaLink.opensBreaks {
                MariaLink.openUltraRest()
                return
            }
            // Another device's timer: nothing of it to show here.
            if kind == FocusAlerts.remoteKind { return }
        }
        #endif
        switch action {
        case UNNotificationDefaultActionIdentifier:
            presentFocusFromOutside()
        case FocusAlerts.nextAction:
            continueFocus()
        case FocusAlerts.stopAction:
            stopFocus(close: false)
        default:
            break
        }
    }

    func pauseFocus() {
        guard var session = focus, !session.isPaused else { return }
        let now = Date()
        logStretch(session, now: now)
        session.pausedRemaining = session.remaining(at: now)
        focus = session
        saveFocus()
    }

    func resumeFocus() {
        guard var session = focus, let left = session.pausedRemaining else { return }
        session.startedAt = Date()
        session.duration = left
        session.pausedRemaining = nil
        focus = session
        saveFocus()
    }

    /// Ends the round, booking its time. `close`: also closes the timer (Stand keeps it open
    /// underneath its own sheet, which can't open from a sheet that's going away).
    func stopFocus(close: Bool = true) {
        if let session = focus { logStretch(session, now: Date()) }
        focus = nil
        if close { showFocus = false }
        saveFocus()
    }

    func extendFocus(minutes: Double) {
        guard var session = focus else { return }
        if let left = session.pausedRemaining {
            session.pausedRemaining = left + minutes * 60
        } else {
            session.duration += minutes * 60
        }
        focus = session
        saveFocus()
    }

    /// Minutes Keep Working on the break screen adds (Settings → Reminders & Focus → Focus Timer).
    var keepWorkingMinutes: Double {
        Double(HoldToKeepWorking.minutes(stored: UserDefaults.standard.integer(forKey: Prefs.keepWorkingMinutes)))
    }

    /// The break screen's Keep Working (held down for 10 seconds): the stretch that just ended
    /// goes on for `minutes` more, in the same round, and the break comes again after that.
    func keepWorking(minutes: Double? = nil) {
        guard var session = focus, session.phase == .rest else { return }
        session.phase = .focus
        session.rounds = max(0, session.rounds - 1)
        session.startedAt = Date()
        session.duration = (minutes ?? keepWorkingMinutes) * 60
        session.pausedRemaining = nil
        focus = session
        saveFocus()
    }

    /// Ends the break early and gets the next focus phase ready.
    func skipBreak() {
        guard focus?.phase == .rest else { return }
        finishPhase(now: Date(), ranOut: false)
    }

    /// Called when a phase runs out while a timer is visible (the focus sheet, Today's pill, the
    /// Mac's menu bar), and when the app becomes active.
    func tickFocus(now: Date = Date()) {
        #if os(iOS)
        // Once after launch: the Lock Screen shows the timer as it was loaded (or nothing).
        FocusActivityBridge.updateOnceAfterLaunch(for: self)
        #endif
        guard let session = focus, !session.isPaused, session.remaining(at: now) <= 0 else { return }
        finishPhase(now: now, ranOut: true)
    }

    /// Focus → break starts right away; break → the next focus phase waits for a tap. A phase
    /// that ran out while nobody looked ends when it really ended, not now: the break starts
    /// then, and if that break is over by now as well, it ends too. `ranOut`: the phase ran out
    /// (not Skip Break).
    private func finishPhase(now: Date, ranOut: Bool) {
        guard var session = focus else { return }
        repeat {
            let end = session.isPaused ? now : min(now, session.startedAt.addingTimeInterval(session.duration))
            logStretch(session, now: end)
            switch session.phase {
            case .focus:
                session.rounds += 1
                session.phase = .rest
                session.duration = breakMinutes * 60
                session.pausedRemaining = nil
            case .rest:
                session.phase = .focus
                session.duration = focusMinutes * 60
                session.pausedRemaining = session.duration
            }
            session.startedAt = end
        } while session.phase == .rest && session.remaining(at: now) <= 0
        focus = session
        // The banner of the phase that just ran out is due this very moment (Theo's own tick
        // comes a few milliseconds after the end, the banner a little later): it stays.
        let due: String? = ranOut ? (session.phase == .rest ? Self.focusNotificationID : Self.breakNotificationID) : nil
        saveFocus(keepingDue: due)
        #if os(iOS)
        // The break begins while Theo is on the iPhone's screen: Maria's Ultra-Rest opens by
        // itself (not for a break that began a while ago, caught up only now).
        if ranOut, mirrorsFocus, session.phase == .rest, now.timeIntervalSince(session.startedAt) < 30,
           UIApplication.shared.applicationState == .active, MariaLink.opensBreaks {
            MariaLink.openUltraRest()
        }
        #endif
    }

    /// Books focused time on the task and in that day's log. An ongoing task checked off during
    /// the stretch got a finished copy at that moment: the time up to then goes on the copy (it
    /// was work for that day), only the rest on the task.
    private func logStretch(_ session: FocusSession, now: Date) {
        guard session.phase == .focus else { return }
        let seconds = session.elapsed(at: now)
        guard seconds >= 5 else { return }
        // A phase that ran out before `now` stopped counting at its end.
        let end = session.startedAt.addingTimeInterval(seconds)
        if !isSandbox { FocusLog.add(seconds, on: end) }
        let store = self.store
        // A task deleted while the timer ran gets nothing booked in Recently Deleted.
        guard let id = session.taskID, let task = store.task(id: id), task.deletedAt == nil else { return }
        var cursor = session.startedAt
        // `lastDoneAt` keeps whole seconds only, hence the second of slack; the copies'
        // `completedAt` is exact.
        if let lastDone = task.lastDoneAt, lastDone.addingTimeInterval(1) > session.startedAt {
            // Only the task's own finished copies, not the whole history.
            let logs = store.logs(of: id)
                .compactMap { copy -> (copy: TaskItem, doneAt: Date)? in
                    guard copy.loggedFor == id, copy.isDone, let doneAt = copy.completedAt,
                          doneAt > session.startedAt else { return nil }
                    return (copy: copy, doneAt: doneAt)
                }
                .sorted { $0.doneAt < $1.doneAt }
            // Oldest first: each copy gets the focused time since the one before it.
            for entry in logs {
                let upTo = min(entry.doneAt, end)
                store.addFocusTime(entry.copy, seconds: upTo.timeIntervalSince(cursor))
                cursor = max(cursor, upTo)
            }
        }
        store.addFocusTime(task, seconds: end.timeIntervalSince(cursor))
    }

    private static let breakNotificationID = "theo.focus.break"

    /// The end of the focus stretch and, scheduled with it, the end of the break that follows by
    /// itself: "Break's over" comes on time also while the iPhone stays locked. `keeping`: the
    /// banner of the phase that just ran out, which is due now and isn't taken back.
    private func scheduleFocusNotification(keeping due: String? = nil) {
        guard !isSandbox else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.focusNotificationID, Self.breakNotificationID].filter { $0 != due })
        FocusNotificationRun.current += 1
        guard let session = focus, !session.isPaused else { return }
        let left = max(1, session.remaining(at: Date()))
        var requests: [UNNotificationRequest] = []
        switch session.phase {
        case .focus:
            do {
                let content = UNMutableNotificationContent()
                content.title = "Focus done"
                #if os(iOS)
                content.body = MariaLink.opensBreaks
                    ? "\(session.title): time for a break. Tap for Ultra-Rest in Maria."
                    : "\(session.title): time for a \(Int(breakMinutes))-minute break."
                #else
                content.body = "\(session.title): time for a \(Int(breakMinutes))-minute break."
                #endif
                content.sound = .default
                content.categoryIdentifier = FocusAlerts.doneCategory
                #if os(macOS)
                // The break screen says it, over every screen: the banner only for a Theo that
                // isn't running then, without Skip Break (a way around the screen).
                if BreakScreen.isOn && mirrorsFocus { content.categoryIdentifier = FocusAlerts.quietDoneCategory }
                #endif
                content.threadIdentifier = FocusAlerts.thread
                content.userInfo = [FocusAlerts.userInfoKey: FocusAlerts.doneKind]
                requests.append(UNNotificationRequest(identifier: Self.focusNotificationID, content: content,
                                                      trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
            }
            requests.append(breakOverRequest(after: left + breakMinutes * 60))
        case .rest:
            requests.append(breakOverRequest(after: left))
        }
        let pending = requests
        let run = FocusNotificationRun.current
        Task { @MainActor [weak self] in
            let settings = await center.notificationSettings()
            if settings.authorizationStatus == .notDetermined && !Persistence.isDemo {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            }
            // Ended, paused or rescheduled while the permission was asked: these are stale.
            guard run == FocusNotificationRun.current, let self, let now = self.focus, !now.isPaused else { return }
            for request in pending { try? await center.add(request) }
        }
    }

    private func breakOverRequest(after seconds: TimeInterval) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Break's over"
        content.body = "Ready for the next focus stretch?"
        content.sound = .default
        content.categoryIdentifier = FocusAlerts.breakCategory
        content.threadIdentifier = FocusAlerts.thread
        content.userInfo = [FocusAlerts.userInfoKey: FocusAlerts.breakKind]
        return UNNotificationRequest(identifier: Self.breakNotificationID, content: content,
                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false))
    }
}

/// Counts the focus notification rebuilds, so one that waited for the permission doesn't add
/// requests a later one (or the end of the session) already replaced.
@MainActor
private enum FocusNotificationRun {
    static var current = 0
}
