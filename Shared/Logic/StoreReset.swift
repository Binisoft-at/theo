import Foundation
import CloudKit
import TheoCore

/// This device signed out of iCloud, or into another account, since Theo last looked. iCloud's
/// copy of the old account's tasks leaves the device with it (they stay safe in iCloud), but
/// nothing else would notice: no save and no import follows. So whoever watches the account
/// (`SyncMonitor` in the app, `WatchSyncState` on the watch) announces it here, and what shows
/// tasks outside the app follows: the widgets go back to "Open Theo" while the store is empty,
/// reminders and Spotlight are rebuilt from what's there. Nothing is ever deleted from the store.
@MainActor
enum StoreReset {
    /// Posted (a few seconds after a switch, and again once iCloud has set up the new account)
    /// so widgets, reminders and Spotlight rebuild from what the store holds now.
    nonisolated static let notification = Notification.Name("TheoStoreReset")

    /// The account Theo saw last, as CloudKit names it for Theo's container. Kept on this device
    /// only, never shown, logged or sent anywhere.
    private static let rememberedKey = "sync.accountID"

    /// Whether `status` (just read from `container`) means another account than the one seen
    /// last, or signed out since; the account seen is remembered for the next look. Offline (the
    /// account's ID can't be read), restricted or unclear answers never count as a switch.
    static func isSwitch(_ status: CKAccountStatus, container: CKContainer) async -> Bool {
        let look: AccountSwitch.Look
        switch status {
        case .available:
            let id = try? await container.userRecordID()
            look = .signedIn(id: id?.recordName)
        case .noAccount:
            look = .signedOut
        default:
            look = .unclear
        }
        // Read after the wait: two looks at once can't both count the same switch.
        let defaults = UserDefaults.standard
        let stored = defaults.string(forKey: rememberedKey)
        let outcome = AccountSwitch.outcome(of: look, remembered: stored)
        if outcome.remembered != stored {
            if let remembered = outcome.remembered {
                defaults.set(remembered, forKey: rememberedKey)
            } else {
                defaults.removeObject(forKey: rememberedKey)
            }
        }
        return outcome.isSwitch
    }

    /// Tells everything that follows the store, `seconds` from now: the old account's tasks
    /// leave the store a moment after the switch.
    static func announce(after seconds: Double) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            NotificationCenter.default.post(name: StoreReset.notification, object: nil)
        }
    }
}
