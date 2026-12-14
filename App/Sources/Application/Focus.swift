import Foundation
import UserNotifications
import TheoCore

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

/// Focused time per logical day on this device, for the totals.
enum FocusLog {
    private static let key = "focusLog"

    private static func dayKey(_ date: Date) -> String {
        let start = DayBoundary.current.start(of: date)
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: start)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func add(_ seconds: TimeInterval, on date: Date) {
        var log = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        log[dayKey(date), default: 0] += seconds
        UserDefaults.standard.set(log, forKey: key)
    }

    static func seconds(on date: Date) -> TimeInterval {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Double])?[dayKey(date)] ?? 0
    }
}

extension AppModel {
    private static let focusKey = "focusSession"
    private static let focusNotificationID = "theo.focus"

    var focusMinutes: Double {
        let value = UserDefaults.standard.integer(forKey: Prefs.focusMinutes)
        return Double(value > 0 ? value : 50)
    }

    var breakMinutes: Double {
        let value = UserDefaults.standard.integer(forKey: Prefs.breakMinutes)
        return Double(value > 0 ? value : 10)
    }

    static func loadFocus() -> FocusSession? {
        guard let data = UserDefaults.standard.data(forKey: focusKey) else { return nil }
        return try? JSONDecoder().decode(FocusSession.self, from: data)
    }

    func saveFocus() {
        guard !isSandbox else { return }
        if let focus, let data = try? JSONEncoder().encode(focus) {
            UserDefaults.standard.set(data, forKey: Self.focusKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.focusKey)
        }
        scheduleFocusNotification()
    }

    /// Starts focusing on a task (or on nothing in particular) and shows the timer.
    func startFocus(on task: TaskItem?) {
        if let current = focus { logStretch(current, now: Date()) }
        focus = FocusSession(
            taskID: task?.uuid,
            title: task?.trimmedTitle ?? "Focus",
            phase: .focus,
            startedAt: Date(),
            duration: focusMinutes * 60
        )
        saveFocus()
        showFocus = true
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

    /// Ends the break early and gets the next focus phase ready.
    func skipBreak() {
        guard focus?.phase == .rest else { return }
        finishPhase(now: Date())
    }

    /// Called every second while a timer is visible (the focus sheet, Today's pill), and when the
    /// app becomes active.
    func tickFocus(now: Date = Date()) {
        guard let session = focus, !session.isPaused, session.remaining(at: now) <= 0 else { return }
        finishPhase(now: now)
    }

    /// Focus → break starts right away; break → the next focus phase waits for a tap. A phase
    /// that ran out while nobody looked ends when it really ended, not now: the break starts
    /// then, and if that break is over by now as well, it ends too.
    private func finishPhase(now: Date) {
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
        saveFocus()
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
            let logs = store.liveTasks()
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
    /// itself: "Break's over" comes on time also while the iPhone stays locked.
    private func scheduleFocusNotification() {
        guard !isSandbox else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.focusNotificationID, Self.breakNotificationID])
        FocusNotificationRun.current += 1
        guard let session = focus, !session.isPaused else { return }
        let left = max(1, session.remaining(at: Date()))
        var requests: [UNNotificationRequest] = []
        switch session.phase {
        case .focus:
            let content = UNMutableNotificationContent()
            content.title = "Focus done"
            content.body = "\(session.title): time for a \(Int(breakMinutes))-minute break."
            content.sound = .default
            requests.append(UNNotificationRequest(identifier: Self.focusNotificationID, content: content,
                                                  trigger: UNTimeIntervalNotificationTrigger(timeInterval: left, repeats: false)))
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
