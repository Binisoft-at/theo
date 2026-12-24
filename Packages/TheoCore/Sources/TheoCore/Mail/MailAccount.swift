import Foundation

/// Which kind of mailbox an account is. It decides the IMAP server, the webmail page and how
/// "Respond" opens a mail: only Gmail has links to a single message (through X-GM-MSGID).
public enum MailProvider: String, Codable, Sendable, CaseIterable {
    case gmail, gmx, webDe, custom

    public var title: String {
        switch self {
        case .gmail: "Gmail"
        case .gmx: "GMX"
        case .webDe: "web.de"
        case .custom: "Other"
        }
    }

    /// The IMAP server (TLS on port 993); nil for an own domain, where the owner types it.
    public var defaultHost: String? {
        switch self {
        case .gmail: "imap.gmail.com"
        case .gmx: "imap.gmx.net"
        case .webDe: "imap.web.de"
        case .custom: nil
        }
    }

    /// Where "Open webmail" goes. Gmail opens the message itself instead (`MailLinks.open`).
    public var defaultWebmail: String? {
        switch self {
        case .gmail: "https://mail.google.com/"
        case .gmx: "https://www.gmx.net/"
        case .webDe: "https://web.de/"
        case .custom: nil
        }
    }

    public var isGmail: Bool { self == .gmail }

    /// The provider an address most likely belongs to, for the Add Account form. A company
    /// on Google Workspace looks like an own domain here; the owner can pick Gmail by hand.
    public static func guess(address: String) -> MailProvider {
        let domain = MailAddress(address: address).domain
        if domain == "gmail.com" || domain == "googlemail.com" { return .gmail }
        if domain.hasPrefix("gmx.") { return .gmx }
        if domain == "web.de" { return .webDe }
        return .custom
    }
}

/// One mailbox Theo reads. Synced through the mail settings (without the password, which
/// lives in the Keychain under the account's id), so every device sees the same accounts.
public struct MailAccount: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String
    /// What the account list shows ("Gmail", "GMX", "example.org").
    public var label: String
    /// The mailbox's own address, lowercased.
    public var address: String
    public var provider: MailProvider
    public var host: String
    public var port: Int
    public var username: String
    /// The webmail page for "Open webmail"; nil uses the provider's (and an own domain has none).
    public var webmailURL: String?
    /// Which of the account colours its chip uses (0 ..< `colorCount`).
    public var colorIndex: Int
    public var enabled: Bool
    public var updatedAt: Date
    public var deleted: Bool

    /// How many chip colours there are; the app maps an index to a colour.
    public static let colorCount = 8

    public init(id: String, label: String, address: String, provider: MailProvider, host: String, port: Int = 993,
                username: String, webmailURL: String? = nil, colorIndex: Int = 0, enabled: Bool = true,
                updatedAt: Date, deleted: Bool = false) {
        self.id = id
        self.label = label
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.provider = provider
        self.host = host
        self.port = port
        self.username = username
        self.webmailURL = webmailURL
        self.colorIndex = colorIndex
        self.enabled = enabled
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    /// A new account with the provider's server and a colour no other account uses yet.
    /// The label is the provider's name (for an own domain the domain), with the address's
    /// first part added when another account already has that label ("Gmail (alex)").
    public static func new(address: String, provider: MailProvider, now: Date, existing: [MailAccount],
                           id: String = UUID().uuidString) -> MailAccount {
        let mailbox = MailAddress(address: address)
        let live = existing.filter { !$0.deleted }
        var label = provider == .custom && !mailbox.domain.isEmpty ? mailbox.domain : provider.title
        if live.contains(where: { $0.label == label }) {
            let local = mailbox.address.split(separator: "@").first.map(String.init) ?? mailbox.address
            label += " (" + local + ")"
        }
        let used = Set(live.map(\.colorIndex))
        let color = (0..<colorCount).first { !used.contains($0) } ?? live.count % colorCount
        let host = provider.defaultHost ?? (mailbox.domain.isEmpty ? "" : "imap." + mailbox.domain)
        return MailAccount(id: id, label: label, address: mailbox.address, provider: provider, host: host,
                           username: mailbox.address, colorIndex: color, updatedAt: now)
    }

    // Synced: a field a later version adds must not make this version drop the account.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        provider = (try? c.decodeIfPresent(MailProvider.self, forKey: .provider)) ?? .custom
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? provider.title
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? (provider.defaultHost ?? "")
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 993
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? address
        webmailURL = try c.decodeIfPresent(String.self, forKey: .webmailURL)
        colorIndex = try c.decodeIfPresent(Int.self, forKey: .colorIndex) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date(timeIntervalSince1970: 0)
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case id, label, address, provider, host, port, username, webmailURL, colorIndex, enabled, updatedAt, deleted
    }
}

/// Where a mail belongs on the Mail page. `ignored` comes only from a rule or the owner,
/// never from Claude.
public enum MailCategory: String, Codable, Sendable, CaseIterable {
    case important, normal, other, ignored

    public var title: String {
        switch self {
        case .important: "Important"
        case .normal: "Normal"
        case .other: "Other"
        case .ignored: "Ignored"
        }
    }
}

/// The language of what Claude writes (summaries, reasons, suggested tasks, questions, the
/// buddy's take). The app's own interface stays English either way.
public enum MailLanguage: String, Codable, Sendable, CaseIterable {
    case german, english, mailLanguage

    public var title: String {
        switch self {
        case .german: "Deutsch"
        case .english: "English"
        case .mailLanguage: "The email's language"
        }
    }

    /// How the prompt names it.
    public var promptName: String {
        switch self {
        case .german: "German"
        case .english: "English"
        case .mailLanguage: "the language of each email"
        }
    }
}

/// How often Theo checks mail while it runs. `onOpen`: only when the Mail page opens.
public enum MailInterval: Int, Codable, Sendable, CaseIterable {
    case tenMinutes = 10, thirtyMinutes = 30, hour = 60, onOpen = 0

    public var title: String {
        switch self {
        case .tenMinutes: "Every 10 minutes"
        case .thirtyMinutes: "Every 30 minutes"
        case .hour: "Every hour"
        case .onOpen: "Only when I open Mail"
        }
    }

    /// The time between checks; nil for `onOpen`.
    public var seconds: TimeInterval? { rawValue > 0 ? TimeInterval(rawValue) * 60 : nil }
}

/// The synced mail settings: accounts (no passwords), groups and the few single values.
/// Accounts and groups merge item by item; the single values go together and the side
/// changed last wins (`scalarsUpdatedAt`).
public struct MailSettings: Codable, Sendable, Equatable {
    public var accounts: [MailAccount]
    public var groups: [MailGroup]
    /// "What matters to me": free text the owner writes for Claude.
    public var instructions: String
    public var language: MailLanguage
    public var interval: MailInterval
    /// The Claude model the owner chose; nil until he picks one.
    public var modelID: String?
    /// When instructions, language, interval or model last changed.
    public var scalarsUpdatedAt: Date

    public init(accounts: [MailAccount] = [], groups: [MailGroup] = [], instructions: String = "",
                language: MailLanguage = .german, interval: MailInterval = .thirtyMinutes, modelID: String? = nil,
                scalarsUpdatedAt: Date = Date(timeIntervalSince1970: 0)) {
        self.accounts = accounts
        self.groups = groups
        self.instructions = instructions
        self.language = language
        self.interval = interval
        self.modelID = modelID
        self.scalarsUpdatedAt = scalarsUpdatedAt
    }

    public static let empty = MailSettings()

    public var liveAccounts: [MailAccount] { accounts.filter { !$0.deleted } }
    public var liveGroups: [MailGroup] { groups.filter { !$0.deleted } }

    // Synced: one account or group this version can't read is skipped, not the whole blob,
    // and a missing value falls back to its default.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let accounts = (try? c.decodeIfPresent([ExchangeLossy<MailAccount>].self, forKey: .accounts)) ?? nil
        self.accounts = (accounts ?? []).compactMap(\.value)
        let groups = (try? c.decodeIfPresent([ExchangeLossy<MailGroup>].self, forKey: .groups)) ?? nil
        self.groups = (groups ?? []).compactMap(\.value)
        instructions = (try? c.decodeIfPresent(String.self, forKey: .instructions)) ?? ""
        language = ((try? c.decodeIfPresent(MailLanguage.self, forKey: .language)) ?? nil) ?? .german
        interval = ((try? c.decodeIfPresent(MailInterval.self, forKey: .interval)) ?? nil) ?? .thirtyMinutes
        modelID = (try? c.decodeIfPresent(String.self, forKey: .modelID)) ?? nil
        scalarsUpdatedAt = ((try? c.decodeIfPresent(Date.self, forKey: .scalarsUpdatedAt)) ?? nil) ?? Date(timeIntervalSince1970: 0)
    }

    enum CodingKeys: String, CodingKey {
        case accounts, groups, instructions, language, interval, modelID, scalarsUpdatedAt
    }
}
