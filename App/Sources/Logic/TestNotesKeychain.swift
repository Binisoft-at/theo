import Foundation
import Security
import TheoCore

/// Send to Claude's repository and token in one keychain item every Binisoft app shares: the
/// shared keychain group all of them list (`SHARED_KEYCHAIN_GROUP`), synced through iCloud
/// Keychain, so it's set up once for all apps and all devices. Removing it in one app removes it
/// in all.
enum TestNotesKeychain {
    static let service = "at.binisoft.test-notes"
    static let account = "github"

    static func read() -> TestNotesConnection? {
        var query = base()
        if let group = sharedGroup { query[kSecAttrAccessGroup as String] = group }
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return TestNotesConnection(json: data)
    }

    /// False when the keychain refused it (an unsigned build, no shared group).
    @discardableResult
    static func write(_ connection: TestNotesConnection) -> Bool {
        guard let group = sharedGroup, let data = connection.json else { return false }
        delete()
        var attributes = base()
        attributes[kSecAttrAccessGroup as String] = group
        attributes[kSecAttrSynchronizable as String] = true
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        attributes[kSecValueData as String] = data
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess { print("Theo: test notes: the keychain refused the item (\(status))") }
        return status == errSecSuccess
    }

    static func delete() {
        var query = base()
        if let group = sharedGroup { query[kSecAttrAccessGroup as String] = group }
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        _ = SecItemDelete(query as CFDictionary)
    }

    /// "ABCDE12345.at.binisoft.shared": the team's prefix, read off an item of Theo's own (it
    /// lands in Theo's first group, "ABCDE12345.at.binisoft.theo"), and the group every
    /// Binisoft app lists.
    static let sharedGroup: String? = {
        guard let bundle = Bundle.main.bundleIdentifier, let team = teamPrefix() else { return nil }
        let company = bundle.split(separator: ".").dropLast().joined(separator: ".")
        guard !company.isEmpty else { return nil }
        return "\(team).\(company).shared"
    }()

    private static func teamPrefix() -> String? {
        var probe = base()
        probe[kSecAttrService as String] = (Bundle.main.bundleIdentifier ?? "theo") + ".team-probe"
        probe[kSecAttrAccount as String] = "probe"
        var query = probe
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        var status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            var add = probe
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            add[kSecValueData as String] = Data("probe".utf8)
            add[kSecReturnAttributes as String] = true
            status = SecItemAdd(add as CFDictionary, &result)
        }
        guard status == errSecSuccess, let attributes = result as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String,
              let team = group.split(separator: ".").first, !team.isEmpty else { return nil }
        return String(team)
    }

    private static func base() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(macOS)
        // The keychain iCloud syncs, as on iPhone (the Mac's file keychain has no groups).
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
