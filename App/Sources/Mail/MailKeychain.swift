import Foundation
import Security

/// The mail passwords and the Claude key, as generic passwords in the Keychain. They sync through
/// iCloud Keychain (typed once, on the iPhone or the Mac), stay readable after the first unlock
/// (a fetch while the iPhone is locked) and never go into UserDefaults, iCloud's key-value store
/// or a log. No access group is named: the app's own one, the first of its
/// keychain-access-groups, is the same on iPhone, iPad and Mac, and the shared Binisoft group
/// would hand them to the other apps.
enum MailKeychain {
    /// Mail passwords, one item per account (the account's id).
    static var mailService: String { (Bundle.main.bundleIdentifier ?? "theo") + ".mail" }
    /// The Claude key, one item.
    static var claudeService: String { (Bundle.main.bundleIdentifier ?? "theo") + ".claude" }
    static let claudeAccount = "api-key"

    static func password(accountID: String) -> String? {
        get(service: mailService, account: accountID)
    }

    @discardableResult
    static func setPassword(_ password: String, accountID: String) -> Bool {
        set(password, service: mailService, account: accountID)
    }

    static func deletePassword(accountID: String) {
        delete(service: mailService, account: accountID)
    }

    static func claudeKey() -> String? {
        get(service: claudeService, account: claudeAccount)
    }

    @discardableResult
    static func setClaudeKey(_ key: String) -> Bool {
        set(key, service: claudeService, account: claudeAccount)
    }

    static func deleteClaudeKey() {
        delete(service: claudeService, account: claudeAccount)
    }

    /// How Settings shows a stored key: its last four characters ("…AbCd").
    static func hint(for key: String) -> String {
        "…" + String(key.suffix(4))
    }

    // MARK: - Items

    /// The stored text; nil when there is none (or the Keychain can't be read, as in an
    /// unsigned build).
    static func get(service: String, account: String) -> String? {
        var query = baseQuery(service: service, account: account)
        // The synced item and one made on this device alone (should one exist) both count.
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, let text = String(data: data, encoding: .utf8),
              !text.isEmpty else { return nil }
        return text
    }

    /// Replaces the stored text; false when the Keychain refused it.
    @discardableResult
    static func set(_ value: String, service: String, account: String) -> Bool {
        delete(service: service, account: account)
        var attributes = baseQuery(service: service, account: account)
        attributes[kSecAttrSynchronizable as String] = true
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        attributes[kSecValueData as String] = Data(value.utf8)
        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status != errSecSuccess { print("Theo: mail: the Keychain refused an item (\(status))") }
        return status == errSecSuccess
    }

    static func delete(service: String, account: String) {
        var query = baseQuery(service: service, account: account)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        _ = SecItemDelete(query as CFDictionary)
    }

    private static func baseQuery(service: String, account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        #if os(macOS)
        // The keychain iCloud syncs, as on iPhone; the Mac's older file keychain would ask for
        // the login password and never sync.
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }
}
