#if os(macOS)
import Foundation
import Observation
import ServiceManagement

/// Settings → Open at Login: Theo starts with the Mac (in the menu bar, its window open as
/// usual), through `SMAppService.mainApp`, the way the system's own Login Items list shows it.
/// The system keeps the setting, not Theo: it's read back from there each time (someone may
/// have switched it off in System Settings → General → Login Items), and it can wait for the
/// person's approval there.
@MainActor
@Observable
final class OpenAtLogin {
    static let shared = OpenAtLogin()

    /// What the system says right now.
    private(set) var status: SMAppService.Status
    /// Why the last change didn't work, in the system's words; nil when it did.
    private(set) var lastError: String?

    private init() {
        status = SMAppService.mainApp.status
    }

    /// Theo opens at login (approved and on).
    var isEnabled: Bool { status == .enabled }

    /// Asked for, but the person still has to allow it in System Settings → Login Items.
    var needsApproval: Bool { status == .requiresApproval }

    /// Reads the setting back from the system (Settings appearing, Theo coming forward).
    func refresh() {
        status = SMAppService.mainApp.status
    }

    /// On or off. The status follows what the system made of it.
    func set(_ enabled: Bool) {
        if enabled {
            register()
        } else {
            unregister()
        }
    }

    func register() {
        do {
            try SMAppService.mainApp.register()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            print("Theo: couldn't add Theo to the login items: \(error)")
        }
        refresh()
    }

    func unregister() {
        do {
            try SMAppService.mainApp.unregister()
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            print("Theo: couldn't remove Theo from the login items: \(error)")
        }
        refresh()
    }

    /// System Settings → General → Login Items, where it's approved or switched off.
    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
#endif
