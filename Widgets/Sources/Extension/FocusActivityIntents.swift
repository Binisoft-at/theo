#if os(iOS)
import AppIntents
import Foundation

// The focus timer's Live Activity buttons and the Focus Timer control, as the widget extension
// knows them. Theo has the real intents with the same names
// (App/Sources/Application/FocusIntents.swift). They're `LiveActivityIntent`s, so the system runs
// Theo's version inside Theo (starting it in the background if needed), which changes the timer
// and the Live Activity; these only stand in for them where the buttons are drawn. Keep names,
// titles and (no) parameters the same as Theo's, like `CheckOffTaskFromWidgetIntent`.

struct PauseResumeFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or Resume Focus"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct AddFocusTimeIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Five More Minutes"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}

struct FinishFocusTaskIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Finish Focus Task"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// Theo's is also offered to Siri and Shortcuts ("Stop focus in Theo"); this one only stands in
/// for the Live Activity's Stop button, so it isn't offered twice.
struct StopFocusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Stop Focus", table: "Intents")
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// The Focus Timer control's switch. The system sets `value` to on or off and runs Theo's
/// version, which starts or stops the timer.
struct SetFocusRunningIntent: SetValueIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Focus Timer"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    @Parameter(title: "Focusing")
    var value: Bool

    func perform() async throws -> some IntentResult {
        .result()
    }
}

/// The control's action before it became an on/off switch; kept like Theo's.
struct StartFocusFromControlIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Focus"
    static let openAppWhenRun: Bool = false
    static let isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        .result()
    }
}
#endif
