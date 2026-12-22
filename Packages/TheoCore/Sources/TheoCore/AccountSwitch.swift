import Foundation

/// Notices when a device signed out of iCloud, or into another account, since Theo last looked,
/// so what it shows outside the app from the old account (widgets, reminders, Spotlight) can go.
/// Theo remembers the account's ID for its own iCloud container on the device only; it's never
/// shown, logged or sent anywhere.
public enum AccountSwitch {
    /// What a look at the iCloud account found.
    public enum Look: Equatable, Sendable {
        /// Signed in. `id` is nil when it couldn't be read (offline, say): that tells nothing.
        case signedIn(id: String?)
        case signedOut
        /// Restricted, temporarily unavailable or not known: says nothing about a switch.
        case unclear
    }

    /// What follows from a look.
    public struct Outcome: Equatable, Sendable {
        /// Another account than the remembered one, or signed out since it was remembered.
        public var isSwitch: Bool
        /// The account to remember from now on (nil: none).
        public var remembered: String?

        public init(isSwitch: Bool, remembered: String?) {
            self.isSwitch = isSwitch
            self.remembered = remembered
        }
    }

    /// The outcome of `look` against the account remembered so far. The first account ever seen
    /// is only remembered; signing out counts once (the account is forgotten with it), so
    /// signing in again afterwards, to whichever account, isn't a second switch.
    public static func outcome(of look: Look, remembered stored: String?) -> Outcome {
        switch look {
        case .signedIn(let id):
            guard let id, !id.isEmpty else { return Outcome(isSwitch: false, remembered: stored) }
            return Outcome(isSwitch: stored != nil && stored != id, remembered: id)
        case .signedOut:
            return Outcome(isSwitch: stored != nil, remembered: nil)
        case .unclear:
            return Outcome(isSwitch: false, remembered: stored)
        }
    }
}
