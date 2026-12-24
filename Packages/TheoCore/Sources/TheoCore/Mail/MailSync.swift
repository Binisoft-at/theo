import Foundation

/// Something kept in one of the synced mail lists. Items are never overwritten as a whole
/// list: two devices' lists are joined item by item, and a deleted item stays behind as a
/// tombstone (`deleted`) for a while so the deletion reaches the other devices.
public protocol MailSyncItem: Encodable {
    var syncID: String { get }
    var updatedAt: Date { get }
    var deleted: Bool { get }
}

extension MailAccount: MailSyncItem { public var syncID: String { id } }
extension MailGroup: MailSyncItem { public var syncID: String { id } }
extension MailRule: MailSyncItem { public var syncID: String { id } }
extension MailMemoryItem: MailSyncItem { public var syncID: String { id } }
extension MailDecision: MailSyncItem { public var syncID: String { key } }
extension MailAnalysis: MailSyncItem { public var syncID: String { key } }
extension MailQuestion: MailSyncItem { public var syncID: String { id } }

/// Merging, pruning and the text form of the synced mail lists (iCloud's key-value store
/// keeps each as one JSON string).
public enum MailSync {
    /// Both lists joined by id. Of two versions of an item the newer one wins; at the same time
    /// a deletion wins, and otherwise the larger encoded form, so every device picks the same.
    /// The result is sorted by id: the same items always give the same text, so devices don't
    /// keep writing a list back and forth that only differs in order.
    public static func merge<T: MailSyncItem>(_ a: [T], _ b: [T]) -> [T] {
        var best: [String: T] = [:]
        for item in a + b {
            if let current = best[item.syncID] {
                best[item.syncID] = winner(current, item)
            } else {
                best[item.syncID] = item
            }
        }
        return best.keys.sorted().compactMap { best[$0] }
    }

    static func winner<T: MailSyncItem>(_ x: T, _ y: T) -> T {
        if x.updatedAt != y.updatedAt { return x.updatedAt > y.updatedAt ? x : y }
        if x.deleted != y.deleted { return x.deleted ? x : y }
        return encode(y) > encode(x) ? y : x
    }

    /// Two settings joined: accounts and groups item by item; instructions, language, interval
    /// and model together, from the side that changed them last.
    public static func merge(_ a: MailSettings, _ b: MailSettings) -> MailSettings {
        var result: MailSettings
        if a.scalarsUpdatedAt != b.scalarsUpdatedAt {
            result = a.scalarsUpdatedAt > b.scalarsUpdatedAt ? a : b
        } else {
            result = encode(scalars(of: b)) > encode(scalars(of: a)) ? b : a
        }
        result.accounts = merge(a.accounts, b.accounts)
        result.groups = merge(a.groups, b.groups)
        return result
    }

    static func scalars(of settings: MailSettings) -> MailSettings {
        var copy = settings
        copy.accounts = []
        copy.groups = []
        return copy
    }

    /// A list trimmed to stay small: tombstones older than `tombstoneAge` go, live items older
    /// than `maxAge` (by `date`) go, and of the rest only the newest `keep` stay. The order is
    /// the merge's (by id).
    public static func prune<T: MailSyncItem>(_ items: [T], keep: Int, now: Date, maxAge: TimeInterval,
                                              tombstoneAge: TimeInterval, date: (T) -> Date) -> [T] {
        let tombstones = items.filter { $0.deleted && now.timeIntervalSince($0.updatedAt) <= tombstoneAge }
        var live = items.filter { !$0.deleted && now.timeIntervalSince(date($0)) <= maxAge }
        if live.count > max(0, keep) {
            live.sort { date($0) != date($1) ? date($0) > date($1) : $0.syncID < $1.syncID }
            live = Array(live.prefix(max(0, keep)))
        }
        return (live + tombstones).sorted { $0.syncID < $1.syncID }
    }

    /// JSON with sorted keys and ISO 8601 dates; "" if it can't be encoded.
    public static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The value from its JSON; nil for no text or text that doesn't read.
    public static func decode<T: Decodable>(_ type: T.Type, from text: String?) -> T? {
        guard let text, !text.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: Data(text.utf8))
    }

    /// A list from its JSON where an item this version can't read is skipped and the rest
    /// survive; nil when the text isn't a list at all.
    public static func decodeList<T: Decodable>(_ type: T.Type, from text: String?) -> [T]? {
        decode([ExchangeLossy<T>].self, from: text).map { $0.compactMap(\.value) }
    }
}
