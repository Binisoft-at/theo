import AppIntents
import Foundation
import TheoCore

// The focus timer for Siri, Shortcuts, the Action button, Control Center and the Live Activity's
// buttons. They all run inside Theo on its one model (`theoModel()`), so the timer, its banners
// and the Live Activity change together. On iPhone and iPad they're `LiveActivityIntent`s: the
// system runs them in Theo's process (starting it in the background if needed), where they may
// start or update the Live Activity. The widget extension has stand-ins with the same names for
// the buttons and the control (Widgets/Sources/Extension/FocusActivityIntents.swift).

// MARK: - Siri and Shortcuts

/// "Start Focus": the timer on a task, or on the top task of today's plan. A timer that's
/// already there goes on instead: a pause or a break ends.
struct StartFocusIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Start Focus", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Starts Theo's focus timer: one Power Hour of focus, then a break. Without a task it focuses on the top task of today's plan; a paused timer goes on.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"))
    var task: TaskEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Start focus on \(\.$task)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = try theoModel()
        app.refreshDay()
        let message = try FocusIntentSupport.start(on: task, in: app)
        await FocusIntentSupport.settle()
        return .result(dialog: "\(message)")
    }
}

/// "Stop Focus": ends the timer and books the time focused on its task.
struct StopFocusIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Stop Focus", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Stops Theo's focus timer and books the time focused on its task.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = try theoModel()
        app.refreshDay()
        let message = FocusIntentSupport.stop(in: app)
        await FocusIntentSupport.settle()
        return .result(dialog: "\(message)")
    }
}

/// What the focus intents share.
@MainActor
enum FocusIntentSupport {
    /// The model for the Live Activity's buttons and the control, which answer nothing: nil
    /// where the timer isn't mirrored outside Theo (no real store).
    static func model() -> AppModel? {
        guard let app = AppModel.shared, app.mirrorsFocus else { return nil }
        return app
    }

    /// Starts the timer on `entity` (nil: today's top task, or the timer that's there goes on)
    /// and says what's running: "Focusing on “Write the report” until 11:13." English or German,
    /// like every answer (`IntentText`, App/Resources/Intents.xcstrings).
    static func start(on entity: TaskEntity?, in app: AppModel) throws -> String {
        // A phase that ran out while Theo was asleep is caught up first.
        app.tickFocus()
        var picked: TaskItem?
        if let entity {
            guard let task = app.store.task(id: entity.id), task.deletedAt == nil else { throw TheoIntentError.taskGone }
            guard !task.isDone else {
                let name = task.trimmedTitle.isEmpty ? entity.title : task.trimmedTitle
                return String(localized: "“\(name)” is already done.", table: "Intents")
            }
            picked = task
        }
        if let session = app.focus, entity == nil || session.taskID == entity?.id {
            if session.phase == .focus && !session.isPaused {
                return focusingSentence(app, already: true)
            }
            app.continueFocus()
        } else {
            app.startFocus(on: picked ?? app.nextFocusTask(), show: false)
        }
        return focusingSentence(app, already: false)
    }

    /// Stops the timer (booking the time) and says today's total.
    static func stop(in app: AppModel) -> String {
        app.tickFocus()
        guard let session = app.focus else {
            #if os(iOS)
            // The Live Activity's Stop: one left behind without a timer goes away too.
            FocusActivityBridge.setNeedsUpdate(for: app)
            #endif
            return String(localized: "The focus timer isn't running.", table: "Intents")
        }
        let name: String? = session.taskID == nil ? nil : session.title
        app.stopFocus()
        let hours = FocusLog.seconds(on: Date()) / (PowerHours.minutesPerPH * 60)
        let total = PowerHours.spokenAmount(hours)
        guard let name else { return String(localized: "Focus stopped. Today: \(total) focused.", table: "Intents") }
        return String(localized: "Stopped focusing on “\(name)”. Today: \(total) focused.", table: "Intents")
    }

    /// "Focusing on “Write the report” until 11:13.", or "Already focusing …" when it was
    /// running before. Whole sentences, so each one has its German version in the table (a
    /// sentence put together from pieces can't be translated).
    private static func focusingSentence(_ app: AppModel, already: Bool) -> String {
        guard let session = app.focus else { return String(localized: "The focus timer isn't running.", table: "Intents") }
        let now = Date()
        let end = now.addingTimeInterval(session.remaining(at: now)).formatted(date: .omitted, time: .shortened)
        if session.taskID == nil {
            return already
                ? String(localized: "Already focusing until \(end).", table: "Intents")
                : String(localized: "Focusing until \(end).", table: "Intents")
        }
        let title = session.title
        return already
            ? String(localized: "Already focusing on “\(title)” until \(end).", table: "Intents")
            : String(localized: "Focusing on “\(title)” until \(end).", table: "Intents")
    }

    /// The Lock Screen still showed the break after a focus stretch, and that break is over too:
    /// the tick left the next round waiting, so a Pause or "+5 min" meant for the break doesn't
    /// apply (it would start the next round, or lengthen it). The activity then shows "Ready for
    /// round 2 · Start" instead.
    static func breakRanOutUnseen(shown: FocusSession?, now: FocusSession?) -> Bool {
        guard let shown, let now else { return false }
        return shown.phase == .focus && !shown.isPaused && now.phase == .focus && now.isPaused && now.rounds > shown.rounds
    }

    /// Before an intent returns: Theo keeps running a little (the booked time reaches iCloud),
    /// and the Live Activity is up to date.
    static func settle() async {
        #if os(iOS)
        IntentBackgroundHold.begin()
        await FocusActivityBridge.settle()
        #endif
    }
}

#if os(iOS)
extension StartFocusIntent: LiveActivityIntent {}
extension StopFocusIntent: LiveActivityIntent {}

// MARK: - The Live Activity's buttons and the control

/// The Live Activity's first button: Pause, or Resume (Start, when the next round waits).
struct PauseResumeFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume Focus"
    static let openAppWhenRun: Bool = false
    /// Only for the Live Activity's button; Shortcuts and Siri have Start Focus and Stop Focus.
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        if let app = FocusIntentSupport.model() {
            let shown = app.focus
            app.tickFocus()
            if !FocusIntentSupport.breakRanOutUnseen(shown: shown, now: app.focus) {
                app.togglePauseFocus()
            }
            // Also without a timer: an activity left behind goes away.
            FocusActivityBridge.setNeedsUpdate(for: app)
        }
        await FocusIntentSupport.settle()
        return .result()
    }
}

/// The Live Activity's "+5 min": five minutes more of the phase (focus or break).
struct AddFocusTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Five More Minutes"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        if let app = FocusIntentSupport.model() {
            let shown = app.focus
            app.tickFocus()
            if !FocusIntentSupport.breakRanOutUnseen(shown: shown, now: app.focus) {
                app.addFocusMinutes(5)
            }
            FocusActivityBridge.setNeedsUpdate(for: app)
        }
        await FocusIntentSupport.settle()
        return .result()
    }
}

/// The Live Activity's Done: stops the timer (booking the time) and checks its task off, as the
/// timer's Task Done does.
struct FinishFocusTaskIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Focus Task"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        if let app = FocusIntentSupport.model() {
            app.tickFocus()
            app.finishFocusTask()
            FocusActivityBridge.setNeedsUpdate(for: app)
        }
        await FocusIntentSupport.settle()
        return .result()
    }
}

/// Control Center's, the Lock Screen's and the Action button's Focus Timer (`StartFocusControl`):
/// on starts the timer on the top task of today's plan (a paused one, or a break, goes on), off
/// stops it and books the time. Theo stays in the background; the Live Activity shows the timer,
/// and the control shows on while one is there (`FocusControlBridge`).
struct SetFocusRunningIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Focus Timer"
    static let openAppWhenRun: Bool = false
    /// Only for the control; Shortcuts and Siri have Start Focus and Stop Focus.
    static let isDiscoverable: Bool = false

    @Parameter(title: "Focusing")
    var value: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        if let app = FocusIntentSupport.model() {
            app.refreshDay()
            if value {
                _ = try? FocusIntentSupport.start(on: nil, in: app)
            } else {
                _ = FocusIntentSupport.stop(in: app)
            }
        }
        await FocusIntentSupport.settle()
        return .result()
    }
}

/// The control's action before it became an on/off switch (it only started the timer, or let
/// the one that's there go on). Nothing uses it any more; kept so an older system copy of the
/// control still finds it.
struct StartFocusFromControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Focus"
    static let openAppWhenRun: Bool = false
    /// Only for the control; Shortcuts and Siri have Start Focus.
    static let isDiscoverable: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        if let app = FocusIntentSupport.model() {
            app.refreshDay()
            _ = try? FocusIntentSupport.start(on: nil, in: app)
        }
        await FocusIntentSupport.settle()
        return .result()
    }
}
#endif
