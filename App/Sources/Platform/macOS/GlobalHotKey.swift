#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Observation

/// The key combination for Quick Add from any app (Settings → Quick Add from any app): the
/// floating panel, or Theo forward with the cursor in the bar at the bottom (`HotKeyTarget`).
/// Stored per Mac. Never ⌃⌥Space: that's the system's "next input source" shortcut, used by
/// anyone typing in two languages. Never a key with only ⌥ or ⌥⇧ either: macOS 15 and later
/// refuse those for shortcuts that work from any app.
enum HotKeyChoice: String, CaseIterable, Identifiable {
    case ctrlOptCmdN, ctrlOptCmdT, shiftCmdSpace, off

    /// UserDefaults key (this Mac only).
    static let preferenceKey = "hotkey.quickEntry"
    static let standard: HotKeyChoice = .ctrlOptCmdN

    /// The stored choice, or the standard one.
    static var stored: HotKeyChoice {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(HotKeyChoice.init(rawValue:)) ?? standard
    }

    /// ⌥⇧Space, offered before, becomes the standard key: macOS 15 and later refuse shortcuts
    /// with only ⌥ and ⇧, so it never worked there. Done before the shortcut is registered, and
    /// so Settings doesn't show a choice its menu no longer has.
    static func retireRefused() {
        let defaults = UserDefaults.standard
        if defaults.string(forKey: preferenceKey) == "optShiftSpace" {
            defaults.set(standard.rawValue, forKey: preferenceKey)
        }
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ctrlOptCmdN: "⌃⌥⌘N"
        case .ctrlOptCmdT: "⌃⌥⌘T"
        case .shiftCmdSpace: "⇧⌘Space"
        case .off: "Off"
        }
    }

    /// Carbon virtual key code; nil = off.
    var keyCode: UInt32? {
        switch self {
        case .ctrlOptCmdN: return UInt32(kVK_ANSI_N)
        case .ctrlOptCmdT: return UInt32(kVK_ANSI_T)
        case .shiftCmdSpace: return UInt32(kVK_Space)
        case .off: return nil
        }
    }

    /// Carbon modifier mask.
    var modifiers: UInt32 {
        switch self {
        case .ctrlOptCmdN, .ctrlOptCmdT: return UInt32(controlKey | optionKey | cmdKey)
        case .shiftCmdSpace: return UInt32(cmdKey | shiftKey)
        case .off: return 0
        }
    }
}

/// What the Quick Add shortcut opens (Settings → Quick Add → Opens). Stored per Mac.
enum HotKeyTarget: String, CaseIterable, Identifiable {
    /// A small panel in front of the app you're in (`QuickAddPanel`); Theo stays behind.
    case panel
    /// Theo to the front with the cursor in the bar at the bottom (before v8).
    case window

    /// UserDefaults key (this Mac only).
    static let preferenceKey = "hotkey.target"
    static let standard: HotKeyTarget = .panel

    /// The stored choice, or the standard one.
    static var stored: HotKeyTarget {
        UserDefaults.standard.string(forKey: preferenceKey).flatMap(HotKeyTarget.init(rawValue:)) ?? standard
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .panel: "Floating panel"
        case .window: "Theo's window"
        }
    }
}

/// A system-wide shortcut through Carbon's `RegisterEventHotKey`: it works inside the sandbox
/// and needs no Accessibility permission. Pressing it opens the floating Quick Add panel (again,
/// it closes it), or with Settings → Quick Add → Opens on "Theo's window", activates Theo, opens
/// the main window if it's closed, and puts the cursor in the composer (the same as ⌘N inside
/// Theo). Observable, so Settings and the shortcut list show whether the shortcut really works.
@MainActor
@Observable
final class GlobalHotKey {
    static let shared = GlobalHotKey()

    /// "THEO", so the system can tell our hot key apart.
    private static let signature: OSType = 0x5448454F

    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var handlerRef: EventHandlerRef?
    /// The shortcut that works right now (`.off` while none is registered).
    private(set) var current: HotKeyChoice = .off
    /// The shortcut asked for that couldn't be registered (usually another app, or a second copy
    /// of Theo, already uses it, or macOS keeps it for itself); nil when it works or is off.
    private(set) var failed: HotKeyChoice?

    private init() {}

    /// Whether `choice` is the shortcut that works right now (never for `.off`).
    func isWorking(_ choice: HotKeyChoice) -> Bool {
        choice != .off && current == choice
    }

    /// Registers `choice` (replacing the previous one); `.off` just removes it.
    func apply(_ choice: HotKeyChoice) {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        current = .off
        failed = nil
        guard let keyCode = choice.keyCode else { return }
        installHandlerIfNeeded()
        guard handlerRef != nil else {
            // Without the handler a press would never reach Theo.
            failed = choice
            return
        }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            keyCode,
            choice.modifiers,
            EventHotKeyID(signature: Self.signature, id: 1),
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard status == 0, let ref else {
            // Usually another app (or a second copy of Theo) already owns the combination.
            print("Theo: couldn't register the Quick Add shortcut \(choice.title) (\(status))")
            failed = choice
            return
        }
        hotKeyRef = ref
        current = choice
    }

    /// The application-wide handler (`theoHotKeyPressed`), installed once.
    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var ref: EventHandlerRef?
        let status = InstallEventHandler(GetApplicationEventTarget(), theoHotKeyPressed, 1, &pressed, nil, &ref)
        if status == 0 {
            handlerRef = ref
        } else {
            print("Theo: couldn't install the hot key handler (\(status))")
        }
    }

    /// The shortcut was pressed: the floating panel (pressed again, it closes), or Theo's
    /// window, as Settings → Quick Add → Opens says.
    static func fire() {
        switch HotKeyTarget.stored {
        case .panel:
            QuickAddPanel.shared.toggle()
        case .window:
            focusComposer()
        }
    }

    /// Theo to the front with the cursor in the composer. Also the Dock menu's "New Task".
    static func focusComposer() {
        let wasVisible = MainWindow.isVisible
        // Activates Theo, and opens the main window when none is showing.
        MainWindow.reopen()
        Task { @MainActor in
            // Let the window become key (or appear) first, so the field can take the focus.
            try? await Task.sleep(for: .milliseconds(wasVisible ? 50 : 500))
            guard let app = AppModel.shared else { return }
            // From outside Theo, a new task means today, not a day stepped to earlier.
            app.refreshDay()
            app.commandTarget.stepToday(by: 0)
            app.commandTarget.requestQuickEntry()
        }
    }
}

/// Carbon's callback for our hot key. A C function pointer can't capture anything, so it hops
/// to the main actor and calls `GlobalHotKey.fire()`.
private func theoHotKeyPressed(_ call: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    Task { @MainActor in GlobalHotKey.fire() }
    return 0
}
#endif
