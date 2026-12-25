import Foundation
import TheoCore

/// What stays on this device only: the fetched mails (their text never goes to iCloud), where
/// each mailbox's next fetch carries on, and when mail was last fetched.
struct MailCacheFile: Codable, Sendable {
    /// The inbox's UIDVALIDITY and the highest UID seen in it.
    struct Cursor: Codable, Sendable, Equatable {
        var uidValidity: UInt32
        var lastUID: UInt32
    }

    var messages: [MailMessage] = []
    /// By account id.
    var cursors: [String: Cursor] = [:]
    var lastFetch: Date?
}

/// The Buddy page's last look and answer, with the task each ref named then: opening the page
/// shows them again without asking Claude.
struct BuddyCacheFile: Codable, Sendable {
    var report: BuddyReport?
    var answer: BuddyAnswer?
    /// Ref ("T-57", "#12") → the task's uuid.
    var refs: [String: UUID] = [:]
}

/// The files in Application Support/Theo/Mail. Written in order on a queue of their own, each
/// atomically, so a write never blocks a tap and a later write never loses to an earlier one.
enum MailFiles {
    static let cacheName = "cache.json"
    static let usageName = "usage.json"
    static let buddyName = "buddy.json"

    private static let queue = DispatchQueue(label: "theo.mail.files", qos: .utility)

    static var folder: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base
            .appendingPathComponent("Theo", isDirectory: true)
            .appendingPathComponent("Mail", isDirectory: true)
    }

    /// The file's value; nil when there is none or it doesn't read (a damaged file starts over).
    static func read<T: Decodable>(_ type: T.Type, name: String) -> T? {
        guard let url = folder?.appendingPathComponent(name, isDirectory: false),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func write<T: Encodable & Sendable>(_ value: T, name: String) {
        guard let directory = folder else { return }
        queue.async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try JSONEncoder().encode(value).write(to: directory.appendingPathComponent(name, isDirectory: false), options: .atomic)
            } catch {
                print("Theo: mail: couldn't write \(name): \(error.localizedDescription)")
            }
        }
    }
}

/// The iCloud key-value keys of the synced mail lists, each one JSON string, merged item by item
/// (`MailSync`) rather than overwritten.
enum MailCloudKeys {
    static let settings = "mail.settings"
    static let rules = "mail.rules"
    static let memory = "mail.memory"
    static let decisions = "mail.decisions"
    static let analyses = "mail.analyses"
    static let questions = "mail.questions"
    static let all: Set<String> = [settings, rules, memory, decisions, analyses, questions]
    /// Which device sorts right now (see `MailCenter.otherDeviceSorts`). Not in `all`: it isn't a
    /// list, and `pull` has nothing to merge for it.
    static let sorting = "mail.sorting"

    /// An iCloud key-value change that brought only mail lists, other devices' focus time or
    /// their next break (`FocusBreakShare`).
    /// Mail writes come with every analysis batch and every Add, ✕ or correction elsewhere: the
    /// calendar bridges, which look again at every change, have nothing to do for them.
    static func onlyMailOrFocus(_ note: Notification) -> Bool {
        guard let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String], !keys.isEmpty else { return false }
        return keys.allSatisfy { $0.hasPrefix("mail.") || FocusLog.isLogKey($0) || $0.hasPrefix("focusBreak.") }
    }
}

/// What Mail reads at launch away from the main thread: the local files and what the Keychain
/// holds (never the secrets themselves, only whether they are there and the key's hint).
struct MailStartup: Sendable {
    var cache = MailCacheFile()
    var usage: ClaudeUsage?
    var keyHint: String?
    /// The accounts with a stored password.
    var passwords: Set<String> = []

    static func load(accountIDs: [String]) -> MailStartup {
        var startup = MailStartup()
        startup.cache = MailFiles.read(MailCacheFile.self, name: MailFiles.cacheName) ?? MailCacheFile()
        startup.usage = MailFiles.read(ClaudeUsage.self, name: MailFiles.usageName)
        startup.keyHint = MailKeychain.claudeKey().map { MailKeychain.hint(for: $0) }
        startup.passwords = Set(accountIDs.filter { MailKeychain.password(accountID: $0) != nil })
        return startup
    }
}
