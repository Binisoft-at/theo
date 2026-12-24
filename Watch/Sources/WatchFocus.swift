import SwiftUI
import SwiftData
import UserNotifications
import WatchKit
import WidgetKit
import TheoCore

/// A focus timer started on the watch for one task: one Power Hour of focus (or the length set
/// on iPhone or Mac), counted down by the system's own timer views, so it stays right in Always
/// On and while Theo isn't running. Each stretch of focus is booked on the task when it ends
/// (paused, stopped or done); the task's time syncs like any change.
struct WatchFocusSession: Codable, Equatable {
    var taskID: UUID
    var title: String
    /// When the current stretch started counting.
    var startedAt: Date
    /// Length of the current stretch in seconds.
    var duration: TimeInterval
    /// The whole session's length: the ring's full circle.
    var total: TimeInterval
    /// Time left while paused.
    var pausedRemaining: TimeInterval?

    var isPaused: Bool { pausedRemaining != nil }
    /// When the current stretch runs out.
    var end: Date { startedAt.addingTimeInterval(duration) }

    func remaining(at now: Date) -> TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        return max(0, duration - now.timeIntervalSince(startedAt))
    }

    /// Time counted in the current stretch (none while paused: it was booked on pausing).
    func elapsed(at now: Date) -> TimeInterval {
        isPaused ? 0 : duration - remaining(at: now)
    }

    /// How much of the whole session has passed, 0 to 1.
    func progress(at now: Date) -> Double {
        guard total > 0 else { return 0 }
        return min(1, max(0, 1 - remaining(at: now) / total))
    }

    // MARK: Kept across launches (this watch only)

    private static let key = "watch.focus"

    static func load() -> WatchFocusSession? {
        guard !Persistence.isDemo, let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WatchFocusSession.self, from: data)
    }

    static func save(_ session: WatchFocusSession?) {
        guard !Persistence.isDemo else { return }
        if let session, let data = try? JSONEncoder().encode(session) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

extension WatchModel {
    /// One Power Hour (50 minutes) unless iPhone or Mac set another length (synced).
    var focusMinutes: Double {
        let value = UserDefaults.standard.integer(forKey: Prefs.focusMinutes)
        return Double(value > 0 ? value : 50)
    }

    /// Starts focusing on `task` (a timer that was running is stopped and booked first).
    /// `startedAt`: only the screenshots start one in the past.
    func startFocus(on task: TaskItem, startedAt: Date = Date()) {
        if focus != nil { stopFocus() }
        let length = focusMinutes * 60
        focus = WatchFocusSession(
            taskID: task.uuid,
            title: task.trimmedTitle.isEmpty ? String(localized: "Untitled") : task.trimmedTitle,
            startedAt: startedAt,
            duration: length,
            total: length
        )
        focusChanged()
    }

    func pauseFocus() {
        guard var session = focus, !session.isPaused else { return }
        let now = Date()
        book(session.elapsed(at: now), on: session.taskID)
        session.pausedRemaining = session.remaining(at: now)
        focus = session
        focusChanged()
    }

    func resumeFocus() {
        guard var session = focus, let left = session.pausedRemaining else { return }
        session.startedAt = Date()
        session.duration = left
        session.pausedRemaining = nil
        focus = session
        focusChanged()
    }

    /// Ends the timer early, booking the time it ran.
    func stopFocus() {
        guard let session = focus else { return }
        book(session.elapsed(at: Date()), on: session.taskID)
        focus = nil
        focusChanged()
    }

    /// Five more minutes (or `seconds`), as on iPhone: the end moves on, the ring's full circle
    /// grows with it, and a paused timer gets them when it goes on.
    func extendFocus(by seconds: TimeInterval = 300) {
        guard var session = focus else { return }
        if let left = session.pausedRemaining {
            session.pausedRemaining = left + seconds
        } else {
            session.duration += seconds
        }
        session.total += seconds
        focus = session
        focusChanged()
    }

    /// Done, as on iPhone: the timer stops first (its time is booked, so an ongoing task's
    /// logged copy carries it), then the task is checked off, with Undo on the page underneath.
    /// A task finished or deleted meanwhile is left as it is.
    func finishFocusTask(context: ModelContext) {
        guard let session = focus else { return }
        stopFocus()
        let store = TaskStore(context: context)
        guard let task = store.task(id: session.taskID), task.deletedAt == nil, !task.isDone else { return }
        WKInterfaceDevice.current().play(.success)
        let record = Motion.animate { store.checkOff(task) }
        noteChecked(record)
    }

    /// The time is up (wherever Theo is, see `WatchRootView`, or when Theo comes back): books it
    /// and taps the wrist with the system's notification tap, which stands out from a check-off.
    /// Returns whether it was.
    @discardableResult
    func finishFocusIfOver(now: Date = Date()) -> Bool {
        guard let session = focus, !session.isPaused, session.remaining(at: now) <= 0 else { return false }
        book(session.duration, on: session.taskID, endingAt: session.end)
        // Only when it ran out just now with Theo in front. With the wrist down, or when it ran
        // out while Theo was away (Theo opened later, or by tapping it), the "Focus done"
        // notification has tapped the wrist instead (one tap, not two), unless notifications
        // are turned off for Theo: then this late tap is the only one.
        let justNow = now.timeIntervalSince(session.end) < 5
        if (justNow && WKApplication.shared().applicationState == .active) || !Self.notificationsAllowed {
            WKInterfaceDevice.current().play(.notification)
        }
        focus = nil
        focusChanged(timeIsUp: true)
        return true
    }

    /// Books focused time on the task, in Theo's real store only (never the demo data or a
    /// store held in memory), and in the day's log, which iPhone and Mac add to their "Today:
    /// … focused". `end`: when the stretch stopped counting. A task deleted meanwhile gets
    /// nothing.
    private func book(_ seconds: TimeInterval, on taskID: UUID, endingAt end: Date = Date()) {
        guard seconds >= 1, !Persistence.isDemo, Persistence.storeKind != .memory,
              let container = WatchStore.container else { return }
        FocusLog.add(seconds, on: end)
        let store = TaskStore(context: container.mainContext)
        guard let task = store.task(id: taskID), task.deletedAt == nil else { return }
        store.addFocusTime(task, seconds: seconds)
    }

    /// Whether Theo may show notifications, as last answered when a timer started (until then
    /// assumed, as the timer asks at its first start).
    static var notificationsAllowed = true

    /// The focused task's title was fixed on the wrist: the timer, Today's focus line, the face's
    /// countdown and the "Focus done" notification take the new one.
    func renameFocus(taskID: UUID, to title: String) {
        guard var session = focus, session.taskID == taskID, session.title != title else { return }
        session.title = title
        focus = session
        focusChanged()
    }

    /// Keeps the session, the watch face's countdown and the end-of-focus notification in step
    /// with the timer. `timeIsUp`: it ran out, so its "Focus done" is due this very moment and
    /// stays: it taps the wrist in Always On too (`WatchNotificationPresenter` keeps it quiet
    /// while Theo is in use, where the tap above has played).
    private func focusChanged(timeIsUp: Bool = false) {
        WatchFocusSession.save(focus)
        // The demo (screenshots) asks for nothing: no permission prompt over the screen.
        guard !Persistence.isDemo else { return }
        FocusOnFace.write(focus.map {
            FocusOnFace(title: $0.title, end: $0.end, total: $0.total, pausedRemaining: $0.pausedRemaining)
        })
        WidgetCenter.shared.reloadTimelines(ofKind: FocusOnFace.widgetKind)
        guard !timeIsUp else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [WatchNotificationPresenter.focusID])
        guard let session = focus, !session.isPaused else { return }
        let seconds = session.remaining(at: Date())
        guard seconds >= 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Focus done")
        content.body = session.title
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: WatchNotificationPresenter.focusID,
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        )
        // Asked once, the first time a timer starts; after that this answers at once. Paused
        // or stopped while the question was open: nothing to announce any more.
        Task { [weak self] in
            let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            WatchModel.notificationsAllowed = allowed
            guard let self, self.focus == session else { return }
            try? await center.add(request)
        }
    }
}

/// Lets a notification show while Theo is on screen: without a delegate, watchOS drops every
/// banner for the app in front, Always On with the wrist down included, so "Focus done" never
/// tapped the wrist there. The timer's own "Focus done" only goes to the list while Theo is in
/// use (the timer has tapped the wrist itself then); in Always On, and for everything else, it
/// comes as usual. Tapping a task's reminder opens that task's details (`WatchOpenRequest`);
/// its buttons stay the iPhone's. Set at launch, never for the demo (`TheoWatchDelegate`).
final class WatchNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = WatchNotificationPresenter()
    /// The local notification that says a focus stretch is over while Theo isn't on screen.
    static let focusID = "theo.watch.focus"

    // The completion-handler form, answered on the main thread, as on iPhone and Mac
    // (`ReminderScheduler`): the `async` form hands the answer back on another thread.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let ownFocus = notification.request.identifier == WatchNotificationPresenter.focusID
        let answer = WatchPresentationAnswer(completionHandler)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                let inUse = WKApplication.shared().applicationState == .active
                let options: UNNotificationPresentationOptions = ownFocus && inUse ? [.list] : [.banner, .list, .sound]
                answer.call(options)
            }
        }
    }

    /// A tap on a reminder (the iPhone's carry the task's ID): Theo opens on that task. Any
    /// other answer (a button, a dismissal) only completes.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let opens = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        let taskID = (response.notification.request.content.userInfo["task"] as? String).flatMap { UUID(uuidString: $0) }
        let done = WatchResponseAnswer(completionHandler)
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                if opens, let taskID { WatchOpenRequest.shared.taskID = taskID }
                done.call()
            }
        }
    }
}

/// A task a tapped reminder asked to open, until `WatchRootView` takes it: at once while Theo
/// runs, or as it appears after a launch by the tap.
@MainActor
@Observable
final class WatchOpenRequest {
    static let shared = WatchOpenRequest()
    var taskID: UUID?

    private init() {}

    /// The waiting task's ID, once.
    func take() -> UUID? {
        guard let id = taskID else { return nil }
        taskID = nil
        return id
    }
}

/// The system's handler for a tapped notification, handed to the main thread and called there once.
private final class WatchResponseAnswer: @unchecked Sendable {
    private let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    func call() {
        handler()
    }
}

/// The system's answer handler, handed to the main thread and called there once.
private final class WatchPresentationAnswer: @unchecked Sendable {
    private let handler: (UNNotificationPresentationOptions) -> Void

    init(_ handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        self.handler = handler
    }

    func call(_ options: UNNotificationPresentationOptions) {
        handler(options)
    }
}

/// The focus timer: a calm ring that empties as the time runs, the minutes left in the middle
/// and the task under it. Pause, Done (checks the task off) and Stop sit in the bottom bar
/// (Double Tap pauses and resumes), five more minutes at the top; in Always On only the ring and
/// the time stay. The time running out is noticed wherever Theo is (`WatchRootView`).
struct WatchFocusView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.modelContext) private var context
    @Environment(\.isLuminanceReduced) private var systemDimmed
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.standard.rawValue

    private var accent: Color { (AccentChoice(rawValue: accentRaw) ?? .standard).color }
    /// Always On (wrist down), or forced by the screenshots (`WatchModel.forcesAlwaysOn`).
    private var dimmed: Bool { systemDimmed || WatchModel.forcesAlwaysOn }

    var body: some View {
        Group {
            if let session = model.focus {
                timer(session)
            } else {
                // Stopped or done (here or from Today): nothing left to show.
                Color.clear
                    .onAppear { dismiss() }
            }
        }
        .navigationTitle("Focus")
    }

    private func timer(_ session: WatchFocusSession) -> some View {
        VStack(spacing: 6) {
            // The time over the ring, held inside it (beside it, "Ends 12:17 AM" ran into the
            // stroke).
            ring(session)
                .overlay {
                    VStack(spacing: 0) {
                        time(session)
                            .font(.system(.title2, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        if !dimmed {
                            // The title says Focus already: when it ends, as on iPhone (just the
                            // time where "Ends 12:17 AM" doesn't fit inside the ring).
                            Group {
                                if session.isPaused {
                                    Text("Paused")
                                } else {
                                    let end = session.end.formatted(date: .omitted, time: .shortened)
                                    ViewThatFits(in: .horizontal) {
                                        Text("Ends \(end)")
                                        Text(end)
                                    }
                                    .accessibilityLabel(Text("Ends \(end)"))
                                }
                            }
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        }
                    }
                    .padding(.horizontal, 18)
                }
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
            if !dimmed {
                Text(session.title)
                    .font(.footnote)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 8)
        .toolbar {
            // Up top, out of the ring's way (on a small watch it needs the room): grey and
            // quiet like Stop, a light glyph on it.
            ToolbarItem(placement: .topBarTrailing) {
                if !dimmed {
                    Button {
                        Motion.animate(Motion.tap) { model.extendFocus() }
                    } label: {
                        Image(systemName: "goforward.5")
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                    }
                    .tint(.gray)
                    .accessibilityLabel(Text("5 more minutes"))
                }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                if !dimmed {
                    Button {
                        Motion.animate(Motion.tap) {
                            if session.isPaused { model.resumeFocus() } else { model.pauseFocus() }
                        }
                    } label: {
                        // The bar fills the button with the accent, like Lists: a dark glyph on it.
                        Image(systemName: session.isPaused ? "play.fill" : "pause.fill")
                            .fontWeight(.semibold)
                            .foregroundStyle(.black)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .handGestureShortcut(.primaryAction)
                    .accessibilityLabel(session.isPaused ? Text("Resume") : Text("Pause"))
                    Spacer()
                    // Done green with a dark check, like Done in a task's details.
                    Button {
                        model.finishFocusTask(context: context)
                    } label: {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(.black)
                    }
                    .tint(Tint.done)
                    .accessibilityLabel(Text("Task Done"))
                    .accessibilityHint(Text("Checks off the task and stops the timer"))
                    Spacer()
                    // Quieter than Pause: grey, with a light glyph.
                    Button {
                        model.stopFocus()
                    } label: {
                        Image(systemName: "stop.fill")
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                    }
                    .tint(.gray)
                    .accessibilityLabel(Text("Stop Focus"))
                    .accessibilityHint(Text("Books the time; the task stays open"))
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The minutes left: the system's own countdown while it runs (right in Always On without
    /// redrawing), a still number while paused.
    @ViewBuilder
    private func time(_ session: WatchFocusSession) -> some View {
        if let left = session.pausedRemaining {
            Text(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))
        } else {
            Text(timerInterval: session.startedAt...session.end, countsDown: true)
        }
    }

    /// Empties as the time runs: redrawn every second on screen, every minute in Always On.
    /// Paused, it stands still and isn't redrawn (resuming makes a new session, and the
    /// schedule with it).
    private func ring(_ session: WatchFocusSession) -> some View {
        TimelineView(.periodic(from: session.startedAt, by: session.isPaused ? 3600 : 1)) { context in
            let progress = session.progress(at: context.date)
            ZStack {
                Circle()
                    .stroke(accent.opacity(0.22), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: CGFloat(1 - progress))
                    .stroke(dimmed ? accent.opacity(0.6) : accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(4)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// On Today while a focus timer runs: the task and the time left; a tap goes back to the timer.
struct WatchFocusRow: View {
    let session: WatchFocusSession

    @Environment(WatchModel.self) private var model

    var body: some View {
        Button {
            model.show(.focus)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: session.isPaused ? "pause.circle.fill" : "scope")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Tint.powerHours)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title)
                        .lineLimit(1)
                    Group {
                        if let left = session.pausedRemaining {
                            Text("Paused · \(Duration.seconds(left).formatted(.time(pattern: .minuteSecond)))")
                        } else {
                            Text(timerInterval: session.startedAt...session.end, countsDown: true)
                        }
                    }
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityHint(Text("Opens the focus timer"))
    }
}
