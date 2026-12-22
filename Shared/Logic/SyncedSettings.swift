import Foundation

/// Settings that should mean the same on the iPhone, iPad, Mac and the watch, kept in iCloud's
/// key-value store next to the local values the app reads: when a new day starts, the Power
/// Hours a new task gets, where new tasks go, the focus and break lengths, the accent. A value
/// changed on one device reaches the others; a device that never set one takes the shared one.
/// The tour version seen is shared too (the highest wins), so a new device doesn't start the
/// whole tour and "What's new" shows once, not on every device.
@MainActor
enum SyncedSettings {
    static let keys = [Prefs.dayStartHour, Prefs.defaultEstimate, Prefs.newTaskPlacement,
                       Prefs.focusMinutes, Prefs.breakMinutes, Prefs.accent, Prefs.buddyPresence]
    /// Numbers where the highest one wins.
    static let highestKeys = [Prefs.tourSeenVersion]
    private static let prefix = "settings."
    private static var observers: [NSObjectProtocol] = []
    private static var applying = false

    static func start() {
        guard observers.isEmpty else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        observers.append(NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                                object: cloud, queue: .main) { _ in
            MainActor.assumeIsolated { pull() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { push() }
        })
        cloud.synchronize()
        pull()
        push()
    }

    /// iCloud's values into this device's settings (only what differs).
    static func pull() {
        applying = true
        defer { applying = false }
        let cloud = NSUbiquitousKeyValueStore.default
        let local = UserDefaults.standard
        for key in keys {
            guard let shared = cloud.object(forKey: prefix + key) else { continue }
            if !same(local.object(forKey: key), shared) { local.set(shared, forKey: key) }
        }
        for key in highestKeys {
            let shared = Int(cloud.longLong(forKey: prefix + key))
            if shared > local.integer(forKey: key) { local.set(shared, forKey: key) }
        }
    }

    /// This device's settings into iCloud (only values set here, only what differs).
    static func push() {
        guard !applying else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        let local = UserDefaults.standard
        var changed = false
        for key in keys {
            guard let value = local.object(forKey: key) else { continue }
            if !same(cloud.object(forKey: prefix + key), value) {
                cloud.set(value, forKey: prefix + key)
                changed = true
            }
        }
        for key in highestKeys {
            let value = local.integer(forKey: key)
            if Int64(value) > cloud.longLong(forKey: prefix + key) {
                cloud.set(Int64(value), forKey: prefix + key)
                changed = true
            }
        }
        if changed { cloud.synchronize() }
    }

    private static func same(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?): return (a as? NSObject)?.isEqual(b) ?? false
        default: return false
        }
    }
}
