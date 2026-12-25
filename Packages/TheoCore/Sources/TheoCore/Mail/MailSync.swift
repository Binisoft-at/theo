import Foundation

/// Something kept in one of the synced mail lists. Items are never overwritten as a whole
/// list: two devices' lists are joined item by item, and a deleted item stays behind as a
/// tombstone (`deleted`) for a while so the deletion reaches the other devices. Equatable, so
/// the merge can see two devices' copies are the same without encoding them.
public protocol MailSyncItem: Encodable, Equatable {
    var syncID: String { get }
    var updatedAt: Date { get }
    var deleted: Bool { get }
    /// How many of the fields an older version doesn't know this copy has set. An older version
    /// writes back what it read without them and at the same time: of two copies with the same
    /// time, the one with more of them wins, so the older version can't wipe them.
    var syncDetail: Int { get }
}

extension MailSyncItem {
    public var syncDetail: Int { 0 }
}

extension MailAccount: MailSyncItem { public var syncID: String { id } }
extension MailGroup: MailSyncItem {
    public var syncID: String { id }
    public var syncDetail: Int { ownAddresses ? 1 : 0 }
}
extension MailRule: MailSyncItem { public var syncID: String { id } }
extension MailMemoryItem: MailSyncItem {
    public var syncID: String { id }
    public var syncDetail: Int { (aiTopic != nil ? 1 : 0) + (ownerTopic != nil ? 1 : 0) }
}
extension MailDecision: MailSyncItem {
    public var syncID: String { key }
    public var syncDetail: Int { topic != nil ? 1 : 0 }
}
extension MailAnalysis: MailSyncItem {
    public var syncID: String { key }
    public var syncDetail: Int { (topicName != nil ? 1 : 0) + (sender != nil ? 1 : 0) }
}
extension MailQuestion: MailSyncItem { public var syncID: String { id } }

/// Merging, pruning and the text form of the synced mail lists (iCloud's key-value store
/// keeps each as one JSON string).
public enum MailSync {
    /// Both lists joined by id. Of two versions of an item the newer one wins (to the
    /// millisecond, as the text keeps the time); at the same time a deletion wins, then the one
    /// with more of the newer fields (`syncDetail`), and otherwise the larger encoded form, so
    /// every device picks the same.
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
        // The usual case: this device's copy and iCloud's are the same. Equal values encode
        // equally, so the tie-break below would keep x too, after encoding both.
        if x == y { return x }
        let xTime = millis(x.updatedAt), yTime = millis(y.updatedAt)
        if xTime != yTime { return xTime > yTime ? x : y }
        if x.deleted != y.deleted { return x.deleted ? x : y }
        if x.syncDetail != y.syncDetail { return x.syncDetail > y.syncDetail ? x : y }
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

    /// The list made to fit in `maxBytes` of text (iCloud's key-value store holds 1 MB for all of
    /// Theo, and going over stops all of its syncing): while its JSON is larger, the oldest tenth
    /// of the live items goes, by `date` and then id, so every device drops the same ones.
    /// Tombstones stay. The order is kept.
    public static func capped<T: MailSyncItem>(_ items: [T], maxBytes: Int, date: (T) -> Date) -> [T] {
        var kept = items
        while encode(kept).utf8.count > maxBytes {
            let live = kept.filter { !$0.deleted }
                .sorted { date($0) != date($1) ? date($0) < date($1) : $0.syncID < $1.syncID }
            guard !live.isEmpty else { break }
            let dropped = Set(live.prefix(max(1, live.count / 10)).map(\.syncID))
            kept.removeAll { !$0.deleted && dropped.contains($0.syncID) }
        }
        return kept
    }

    /// Whether `merged` (this device's list joined with iCloud's and trimmed) holds something
    /// iCloud's `remote` lacks: an item it doesn't have, a newer version of one, a deletion of
    /// one, or fields an older version left out of it (`syncDetail`). Only then does this device
    /// need to write the list back. Dates count to the millisecond, as the text keeps them; items
    /// trimmed away don't count.
    public static func isAhead<T: MailSyncItem>(_ merged: [T], of remote: [T]) -> Bool {
        var theirs: [String: T] = [:]
        for item in remote { theirs[item.syncID] = item }
        return merged.contains { item in
            guard let other = theirs[item.syncID] else { return true }
            let mine = millis(item.updatedAt), their = millis(other.updatedAt)
            if mine != their { return mine > their }
            return (item.deleted && !other.deleted)
                || (item.deleted == other.deleted && item.syncDetail > other.syncDetail)
        }
    }

    static func millis(_ date: Date) -> Double {
        (date.timeIntervalSince1970 * 1000).rounded()
    }

    /// JSON with sorted keys and ISO 8601 dates in milliseconds (`isoText`); "" if it can't be
    /// encoded.
    public static func encode<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(isoText(date))
        }
        guard let data = try? encoder.encode(value) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The value from its JSON; nil for no text or text that doesn't read. Dates may have
    /// fractions of a second or not.
    public static func decode<T: Decodable>(_ type: T.Type, from text: String?) -> T? {
        guard let text, !text.isEmpty else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let text = try container.decode(String.self)
            guard let date = isoDate(text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not an ISO 8601 date: " + text)
            }
            return date
        }
        return try? decoder.decode(type, from: Data(text.utf8))
    }

    // MARK: - Dates

    /// "2026-12-23T04:26:40.800Z": UTC, to the millisecond. Whole seconds (the encoder's own
    /// .iso8601) aren't enough: a change and its undo within one second would look equally new
    /// after the round trip, and the tie-break would then give the other devices the deletion
    /// or the older choice. Written by hand so every platform writes the same digits.
    static func isoText(_ date: Date) -> String {
        let millis = (date.timeIntervalSince1970 * 1000).rounded()
        let total = millis.isFinite && abs(millis) < 2.5e14 ? Int64(millis) : 0
        let seconds = floorDiv(total, 1000), ms = total - seconds * 1000
        let days = floorDiv(seconds, 86400), time = seconds - days * 86400
        let (year, month, day) = civilDate(days)
        func two(_ v: Int64) -> String { MailText.padded(Int(v), 2) }
        return MailText.padded(Int(year), 4) + "-" + two(month) + "-" + two(day) + "T" + two(time / 3600) + ":"
            + two(time % 3600 / 60) + ":" + two(time % 60) + "." + MailText.padded(Int(ms), 3) + "Z"
    }

    /// An ISO 8601 date and time: "2026-12-23T04:26:40Z", with or without a fraction of a
    /// second, in UTC ("Z") or with an offset ("+01:00"). Nil for anything else.
    static func isoDate(_ text: String) -> Date? {
        let c = Array(text.utf8)
        func digits(_ from: Int, _ count: Int) -> Int64? {
            guard from >= 0, from + count <= c.count else { return nil }
            var value: Int64 = 0
            for byte in c[from..<(from + count)] {
                guard byte >= 48, byte <= 57 else { return nil }
                value = value * 10 + Int64(byte - 48)
            }
            return value
        }
        func at(_ i: Int, _ character: Unicode.Scalar) -> Bool { i < c.count && c[i] == UInt8(ascii: character) }
        guard at(4, "-"), at(7, "-"), at(10, "T") || at(10, "t"), at(13, ":"), at(16, ":"),
              let year = digits(0, 4), let month = digits(5, 2), let day = digits(8, 2),
              let hour = digits(11, 2), let minute = digits(14, 2), let second = digits(17, 2),
              (1...12).contains(month), (1...31).contains(day), hour < 24, minute < 60, second < 61 else { return nil }
        var i = 19
        var fraction = 0.0
        if at(i, ".") {
            var end = i + 1
            while end < c.count, c[end] >= 48, c[end] <= 57 { end += 1 }
            guard end > i + 1 else { return nil }
            fraction = Double("0." + String(decoding: c[(i + 1)..<end], as: UTF8.self)) ?? 0
            i = end
        }
        var offset: Int64 = 0
        if at(i, "Z") || at(i, "z") {
            guard i + 1 == c.count else { return nil }
        } else if at(i, "+") || at(i, "-") {
            let colon = at(i + 3, ":") ? 1 : 0
            guard let hours = digits(i + 1, 2), let minutes = digits(i + 3 + colon, 2), i + 5 + colon == c.count else { return nil }
            offset = (hours * 3600 + minutes * 60) * (at(i, "-") ? -1 : 1)
        } else {
            return nil
        }
        let seconds = daysSinceEpoch(year, month, day) * 86400 + hour * 3600 + minute * 60 + second - offset
        return Date(timeIntervalSince1970: Double(seconds) + fraction)
    }

    static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 {
        let q = a / b
        return (a % b != 0 && (a < 0) != (b < 0)) ? q - 1 : q
    }

    /// Days since 1970-01-01 of a date in the proleptic Gregorian calendar.
    static func daysSinceEpoch(_ year: Int64, _ month: Int64, _ day: Int64) -> Int64 {
        let y = month <= 2 ? year - 1 : year
        let era = floorDiv(y, 400)
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The date of a day counted from 1970-01-01 (the inverse of `daysSinceEpoch`).
    static func civilDate(_ days: Int64) -> (year: Int64, month: Int64, day: Int64) {
        let z = days + 719_468
        let era = floorDiv(z, 146_097)
        let dayOfEra = z - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let mp = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, day)
    }

    /// A list from its JSON where an item this version can't read is skipped and the rest
    /// survive; nil when the text isn't a list at all.
    public static func decodeList<T: Decodable>(_ type: T.Type, from text: String?) -> [T]? {
        decode([ExchangeLossy<T>].self, from: text).map { $0.compactMap(\.value) }
    }
}
