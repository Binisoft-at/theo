import Foundation

/// What the app knows about iCloud sync at a moment: where the tasks are kept, the account,
/// the connection, what's running and what went wrong. `SyncState.resolve` turns it into the one
/// state the sync line, Settings and the banner show, so they always agree.
public struct SyncSignals: Equatable, Sendable {
    /// Where this launch keeps the tasks.
    public enum Store: Equatable, Sendable {
        /// On the device and in the private iCloud database (the normal case).
        case cloud
        /// On this device only.
        case local
        /// In memory only: nothing is kept after quitting.
        case memory
        /// The screenshot demo data (in memory, but nothing is wrong).
        case demo
    }

    /// The iCloud account, as CloudKit reports it.
    public enum Account: Equatable, Sendable {
        case available
        case noAccount
        /// Signed in, but the Apple Account has to be confirmed again (or is restricted).
        case needsAttention
        /// Not asked yet, or CloudKit couldn't tell.
        case unknown
    }

    public var store: Store
    public var account: Account
    public var isOnline: Bool
    /// An iCloud event has been running for a moment (short ones never show).
    public var showsActivity: Bool
    /// When iCloud last brought changes, and when this device's changes last went up.
    public var lastImport: Date?
    public var lastExport: Date?
    /// Changes saved here that iCloud hasn't taken yet.
    public var hasUnsentChanges: Bool
    /// Changes made here keep failing to go up (in plain words). Passing trouble stays out.
    public var uploadFailure: String?
    /// Changes from other devices keep failing to come in, or sync couldn't start.
    public var downloadFailure: String?
    /// iCloud has delivered this store's data at least once on this device.
    public var firstImportDone: Bool

    public init(
        store: Store = .cloud,
        account: Account = .available,
        isOnline: Bool = true,
        showsActivity: Bool = false,
        lastImport: Date? = nil,
        lastExport: Date? = nil,
        hasUnsentChanges: Bool = false,
        uploadFailure: String? = nil,
        downloadFailure: String? = nil,
        firstImportDone: Bool = true
    ) {
        self.store = store
        self.account = account
        self.isOnline = isOnline
        self.showsActivity = showsActivity
        self.lastImport = lastImport
        self.lastExport = lastExport
        self.hasUnsentChanges = hasUnsentChanges
        self.uploadFailure = uploadFailure
        self.downloadFailure = downloadFailure
        self.firstImportDone = firstImportDone
    }

    /// The last time anything synced, either way.
    public var lastSynced: Date? {
        [lastImport, lastExport].compactMap { $0 }.max()
    }
}

/// The one sync state everything shows, most serious first.
public enum SyncState: Equatable, Sendable {
    /// The screenshot demo data: reads as synced, so screenshots stay calm.
    case demo
    /// Kept on this device only (no iCloud store).
    case deviceOnly
    /// Kept in memory only: nothing is saved.
    case notSaved
    case signedOut
    case accountNeedsAttention
    /// A new device: iCloud is still bringing the tasks.
    case waitingForFirstSync
    case offline(lastSynced: Date?, pending: Bool)
    case syncing
    /// Changes made here aren't reaching iCloud.
    case uploadsFailing(String)
    /// Changes from other devices aren't coming in, or sync couldn't start.
    case failing(String)
    case synced(Date)
    /// Nothing heard from iCloud yet.
    case unknown

    /// The state for `signals`, checked in order of importance.
    public static func resolve(_ signals: SyncSignals) -> SyncState {
        switch signals.store {
        case .demo: return .demo
        case .local: return .deviceOnly
        case .memory: return .notSaved
        case .cloud: break
        }
        switch signals.account {
        case .noAccount: return .signedOut
        case .needsAttention: return .accountNeedsAttention
        case .available, .unknown: break
        }
        if !signals.isOnline {
            return .offline(lastSynced: signals.lastSynced, pending: signals.hasUnsentChanges)
        }
        if let failure = signals.uploadFailure { return .uploadsFailing(failure) }
        if let failure = signals.downloadFailure { return .failing(failure) }
        if signals.showsActivity { return signals.firstImportDone ? .syncing : .waitingForFirstSync }
        if !signals.firstImportDone { return .waitingForFirstSync }
        if let last = signals.lastSynced { return .synced(last) }
        return .unknown
    }

    /// Nothing worth a look: synced within `calm` seconds (or the demo data). The iPhone's
    /// Lists page shows no sync line then.
    public func isQuiet(at now: Date, calm: TimeInterval = 600) -> Bool {
        switch self {
        case .demo: return true
        case .synced(let date): return now.timeIntervalSince(date) < calm
        default: return false
        }
    }

    /// Something is wrong and needs the user (not just time or a connection).
    public var needsAttention: Bool {
        switch self {
        case .notSaved, .signedOut, .accountNeedsAttention, .uploadsFailing, .failing: return true
        default: return false
        }
    }

    /// The cloud symbol beside the status.
    public var symbolName: String {
        switch self {
        case .demo, .synced: return "checkmark.icloud"
        case .syncing, .waitingForFirstSync, .unknown: return "icloud"
        case .offline, .deviceOnly, .signedOut: return "icloud.slash"
        case .notSaved, .accountNeedsAttention, .uploadsFailing, .failing: return "exclamationmark.icloud"
        }
    }
}

/// Whether the changes saved on this device have reached iCloud: the last save compared with the
/// start of the last upload that worked. An upload that was already running when the save
/// happened doesn't count (it may not have taken the change).
public struct UploadLedger: Equatable, Sendable {
    public private(set) var lastLocalSave: Date?
    public private(set) var coveredUpTo: Date?

    public init(lastLocalSave: Date? = nil, coveredUpTo: Date? = nil) {
        self.lastLocalSave = lastLocalSave
        self.coveredUpTo = coveredUpTo
    }

    public var hasUnsentChanges: Bool {
        guard let lastLocalSave else { return false }
        return (coveredUpTo ?? .distantPast) < lastLocalSave
    }

    /// Something was saved on this device.
    public mutating func saved(at date: Date) {
        lastLocalSave = max(lastLocalSave ?? .distantPast, date)
    }

    /// An upload that started at `start` finished without an error.
    public mutating func uploaded(startedAt start: Date) {
        coveredUpTo = max(coveredUpTo ?? .distantPast, start)
    }
}

/// One side of sync (uploads, downloads or the setup) and its last problem. Only trouble that
/// lasts is shown: a definitive error (iCloud full, signed out) at once, others after two
/// failures in a row; passing ones (no connection, iCloud busy, an edit on two devices at once)
/// never, as iCloud retries them by itself.
public struct SyncTrouble: Equatable, Sendable {
    /// The last problem in plain words, until something works again.
    public private(set) var message: String?
    public private(set) var isPassing = false
    public private(set) var isDefinitive = false
    public private(set) var failuresInRow = 0

    public init() {}

    public mutating func failed(_ message: String, passing: Bool, definitive: Bool) {
        self.message = message
        isPassing = passing
        isDefinitive = definitive && !passing
        if !passing { failuresInRow += 1 }
    }

    public mutating func succeeded() {
        message = nil
        isPassing = false
        isDefinitive = false
        failuresInRow = 0
    }

    /// The problem worth showing, if any.
    public var lasting: String? {
        guard let message, !isPassing else { return nil }
        return isDefinitive || failuresInRow >= 2 ? message : nil
    }
}

/// The last iCloud events as short lines for the sync report: type, time, outcome and the
/// error's domain and code. Never a task's text or an account's ID, so it's safe to paste.
public enum SyncEventLog {
    public static let limit = 30

    /// "2026-12-17 10:42:03 export ok 0.8s" or "2026-12-17 10:42:03 import failed CKErrorDomain 3".
    /// `innerCodes` are the codes inside a partial failure: "… CKErrorDomain 2 (14 22) …".
    public static func line(type: String, start: Date, end: Date, succeeded: Bool,
                            errorDomain: String? = nil, errorCode: Int? = nil, innerCodes: [Int] = [],
                            timeZone: TimeZone = .current) -> String {
        var parts = [timestamp(start, timeZone: timeZone), type]
        if succeeded {
            parts.append("ok")
        } else {
            parts.append("failed")
            if let errorDomain { parts.append(errorDomain) }
            if let errorCode { parts.append(String(errorCode)) }
            if !innerCodes.isEmpty {
                parts.append("(" + innerCodes.map(String.init).joined(separator: " ") + ")")
            }
        }
        let seconds = max(0, end.timeIntervalSince(start))
        parts.append(String(format: "%.1fs", seconds))
        return parts.joined(separator: " ")
    }

    /// `line` added to `lines`, keeping the newest `limit`.
    public static func appending(_ line: String, to lines: [String]) -> [String] {
        Array((lines + [line]).suffix(limit))
    }

    /// "2026-12-17 10:42:03" in `timeZone`, the same in every language.
    public static func timestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04ld-%02ld-%02ld %02ld:%02ld:%02ld",
                      c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}
