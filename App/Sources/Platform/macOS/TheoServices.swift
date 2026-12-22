#if os(macOS)
import AppKit

/// "Add to Theo" in every app's Services menu (select text, then right-click → Services, or the
/// app's menu → Services). The Quick Add panel opens with the selected text typed in, so what
/// will be added shows first: Return adds it (one task per line), Esc cancels. The service is
/// declared in Info.plist (`NSServices`, message `addToTheo`) and needs no entitlement. When
/// Theo isn't running, macOS opens it first.
@MainActor
final class TheoServices: NSObject {
    static let shared = TheoServices()

    /// The longest text taken in, so a whole page selected by mistake stays manageable.
    private static let maxLength = 4000

    /// Theo provides its services from now on; macOS is asked to pick up the menu item.
    static func register() {
        NSApp.servicesProvider = shared
        NSUpdateDynamicServices()
    }

    /// The `addToTheo` service (`NSMessage` in Info.plist): the selected text into the panel.
    @objc(addToTheo:userData:error:)
    func addToTheo(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        guard let raw = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return }
        let text = String(raw.prefix(Self.maxLength))
        Task { @MainActor in
            // Launched for this: the model comes up a moment after the request arrives.
            var waited = 0
            while AppModel.shared == nil && waited < 30 {
                try? await Task.sleep(for: .milliseconds(100))
                waited += 1
            }
            QuickAddPanel.shared.show(text: text)
        }
    }
}
#endif
