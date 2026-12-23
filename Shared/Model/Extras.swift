import Foundation
import TheoCore

/// Small synced values that don't need a CloudKit field of their own: a JSON object of strings
/// stored in `extrasRaw` on tasks and groups. A new attribute kept here syncs right away, with no
/// CloudKit schema change and so no "Deploy Schema Changes" before the next TestFlight build.
/// Give it a typed accessor in an extension, e.g.
///
///     var colorTag: String? {
///         get { extras["colorTag"] }
///         set { setExtra("colorTag", newValue) }
///     }
///
/// Not for values the app filters or sorts on in a fetch (predicates can't see inside it), or
/// for anything large. All values share one CloudKit field, so setters write only when their
/// value changes: a needless write could overwrite another device's change to a different key.
enum Extras {
    nonisolated(unsafe) static let dateFormatter = ISO8601DateFormatter()

    /// Decoded values by raw text. Every accessor (`isOngoing`, `idLabel`, `loggedFor`…) reads
    /// through `decode`, many times per row and per list pass, so a hit skips the JSON parse.
    /// Since every line got its own ID ("num"), raw texts are unique per line, and a pass over
    /// the whole store (numbering, repair) reads each line once: the cache holds more than the
    /// lines of a few years, or every pass would parse every line again. The watch keeps only
    /// its windowed pages. NSCache is thread-safe and lets go of entries under pressure.
    private final class Decoded {
        let values: [String: String]
        init(_ values: [String: String]) { self.values = values }
    }

    nonisolated(unsafe) private static let decodedCache: NSCache<NSString, Decoded> = {
        let cache = NSCache<NSString, Decoded>()
        #if os(watchOS)
        cache.countLimit = 5000
        #else
        cache.countLimit = 25_000
        #endif
        return cache
    }()

    static func decode(_ raw: String) -> [String: String] {
        guard !raw.isEmpty else { return [:] }
        let key = raw as NSString
        if let known = decodedCache.object(forKey: key) { return known.values }
        guard let data = raw.data(using: .utf8),
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        decodedCache.setObject(Decoded(values), forKey: key)
        return values
    }

    static func encode(_ values: [String: String]) -> String {
        guard !values.isEmpty else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(values) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// `raw` with one key set (nil removes it), or nil when the key already has that value.
    static func updating(_ raw: String, key: String, to value: String?) -> String? {
        var values = decode(raw)
        guard values[key] != value else { return nil }
        values[key] = value
        return encode(values)
    }

    static func date(_ text: String?) -> Date? {
        text.flatMap { dateFormatter.date(from: $0) }
    }

    static func text(_ date: Date?) -> String? {
        date.map { dateFormatter.string(from: $0) }
    }
}

extension TaskItem {
    var extras: [String: String] {
        get { Extras.decode(extrasRaw) }
        set { extrasRaw = Extras.encode(newValue) }
    }

    /// Sets one value, writing `extrasRaw` only when it changes.
    func setExtra(_ key: String, _ value: String?) {
        if let raw = Extras.updating(extrasRaw, key: key, to: value) { extrasRaw = raw }
    }

    /// Ongoing ("laufend"): never finished. Checking it off logs a finished copy for that day
    /// (History and the day review count it) and the task itself stays open.
    var isOngoing: Bool {
        get { extras["ongoing"] == "1" }
        set { setExtra("ongoing", newValue ? "1" : nil) }
    }

    /// WITL: its Power Hours are done during tutoring ("0,5 witl"). They count like any others;
    /// totals list them on their own, the rest are focus hours.
    var isWITL: Bool {
        get { extras["witl"] == "1" }
        set { setExtra("witl", newValue ? "1" : nil) }
    }

    /// When an ongoing task was last checked off.
    var lastDoneAt: Date? {
        get { Extras.date(extras["lastDone"]) }
        set { setExtra("lastDone", Extras.text(newValue)) }
    }

    /// On a logged copy: the ongoing task it was logged for.
    var loggedFor: UUID? {
        get { extras["loggedFor"].flatMap(UUID.init(uuidString:)) }
        set { setExtra("loggedFor", newValue?.uuidString) }
    }

    /// The day its current run of plans began: set when it's first planned, kept while it's
    /// carried or moved to another day, cleared when it comes off the plan or is done. The
    /// "carried over" count is the days since then.
    var plannedSince: Date? {
        get { Extras.date(extras["plannedSince"]) }
        set { setExtra("plannedSince", Extras.text(newValue)) }
    }

    /// On a subtask: the parent whose check-off closed it, so reopening the parent reopens it.
    var doneWith: UUID? {
        get { extras["doneWith"].flatMap(UUID.init(uuidString:)) }
        set { setExtra("doneWith", newValue?.uuidString) }
    }

    /// On a finished repeating task: the next occurrence its check-off filed, taken back when
    /// it's reopened before anyone changed that copy.
    var nextCopyID: UUID? {
        get { extras["nextCopy"].flatMap(UUID.init(uuidString:)) }
        set { setExtra("nextCopy", newValue?.uuidString) }
    }

    /// On an ongoing task's log: the deadline the repeat moved on from, restored when the log
    /// is taken back.
    var prevDue: Date? {
        get { Extras.date(extras["prevDue"]) }
        set { setExtra("prevDue", Extras.text(newValue)) }
    }

    /// Monthly and yearly repeats: the day of the month they started on (31 stays 31 after a
    /// shorter month).
    var repeatAnchorDay: Int? {
        get { extras["repeatDay"].flatMap { Int($0) } }
        set { setExtra("repeatDay", newValue.map { String($0) }) }
    }

    /// The group it was in before that group was deleted with "Keep Tasks", so Undo or Restore
    /// can file it back there.
    var formerGroup: UUID? {
        get { extras["formerGroup"].flatMap(UUID.init(uuidString:)) }
        set { setExtra("formerGroup", newValue?.uuidString) }
    }

    /// Where it stood in a group that was deleted since ("order|indent"), so Undo or Restore
    /// puts the group back line for line.
    var formerPlace: (order: Double, indent: Int)? {
        get {
            let parts = (extras["formerPlace"] ?? "").split(separator: "|")
            guard parts.count == 2, let order = Double(parts[0]), let indent = Int(parts[1]) else { return nil }
            return (order, indent)
        }
        set { setExtra("formerPlace", newValue.map { "\($0.order)|\($0.indent)" }) }
    }
}

extension TaskGroup {
    /// Sets one value, writing `extrasRaw` only when it changes.
    func setExtra(_ key: String, _ value: String?) {
        if let raw = Extras.updating(extrasRaw, key: key, to: value) { extrasRaw = raw }
    }

    /// The group it sat in before that group was deleted (it moved up a level then), so Undo or
    /// Restore can nest it again.
    var formerParent: UUID? {
        get { extras["formerParent"].flatMap(UUID.init(uuidString:)) }
        set { setExtra("formerParent", newValue?.uuidString) }
    }
}

// MARK: - Task IDs (see `TaskNumbers`)

extension TaskItem {
    /// The Theo-wide number ("T-57"), handed out by the numbering pass on iPhone, iPad and Mac.
    var number: Int? {
        get { extras[TaskNumbers.numberKey].flatMap(Int.init) }
        set { setExtra(TaskNumbers.numberKey, newValue.map(String.init)) }
    }

    /// The number within the group it was counted in ("SL-12").
    var groupNumber: TaskNumbers.GroupNumber? {
        get { extras[TaskNumbers.groupNumberKey].flatMap(TaskNumbers.GroupNumber.init(raw:)) }
        set { setExtra(TaskNumbers.groupNumberKey, newValue?.raw) }
    }

    /// The ID to show: the group's ("SL-12") while the task is in that group and the group has a
    /// prefix, else the Theo-wide one ("T-57"); nil until the numbering pass has run.
    var idLabel: String? {
        let values = extras
        if let group, group.deletedAt == nil, let prefix = group.idPrefix,
           let counted = values[TaskNumbers.groupNumberKey].flatMap(TaskNumbers.GroupNumber.init(raw:)),
           counted.groupID == group.uuid.uuidString {
            return TaskNumbers.label(prefix: prefix, number: counted.number)
        }
        return values[TaskNumbers.numberKey].flatMap(Int.init).map { TaskNumbers.label(prefix: TaskNumbers.mainPrefix, number: $0) }
    }

    /// Every ID the task answers to in search ("SL-12" and "T-57").
    var idLabels: [String] {
        var labels: [String] = []
        if let label = idLabel { labels.append(label) }
        if let number { labels.append(TaskNumbers.label(prefix: TaskNumbers.mainPrefix, number: number)) }
        return labels
    }
}

extension TaskGroup {
    /// The prefix of its tasks' IDs ("SL"); set by the numbering pass from the name, changeable
    /// in the group editor.
    var idPrefix: String? {
        get { extras[TaskNumbers.prefixKey].flatMap { $0.isEmpty ? nil : $0 } }
        set { setExtra(TaskNumbers.prefixKey, newValue.map(TaskNumbers.cleanPrefix).flatMap { $0.isEmpty ? nil : $0 }) }
    }
}

// MARK: - Stand

extension TaskItem {
    /// Where the task was left, oldest first (`TaskStand`).
    var standEntries: [StandEntry] {
        get { TaskStand.decode(extras[TaskStand.key]) }
        set { setExtra(TaskStand.key, TaskStand.encode(newValue)) }
    }

    /// Whether a stand was recorded (cheap: no decoding of the entries).
    var hasStand: Bool { extras[TaskStand.key] != nil }

    /// On a finished part split off with a stand: the task it came from.
    var partOf: UUID? {
        get { extras[TaskStand.partOfKey].flatMap(UUID.init(uuidString:)) }
        set { setExtra(TaskStand.partOfKey, newValue?.uuidString) }
    }
}

// MARK: - Thalia

extension TaskGroup {
    /// The group as the Binisoft exchange needs it (name, place, Thalia category).
    var exchangeRecord: TheoExchange.GroupRecord {
        TheoExchange.GroupRecord(id: uuid.uuidString, name: name, parentID: parentUUID?.uuidString,
                                 category: extras[TheoExchange.categoryKey],
                                 categoryTitle: extras[TheoExchange.categoryTitleKey],
                                 modifiedAt: modifiedAt)
    }
}

extension TaskItem {
    /// Where it was checked off (`TheoExchange.DoneContext`), nil for tasks finished before
    /// this was kept.
    var doneContext: TheoExchange.DoneContext? {
        TheoExchange.DoneContext(raw: extras[TheoExchange.doneContextKey])
    }
}

// MARK: - Plan history

extension TaskItem {
    /// The days the task was on a plan ("2026-12-01", the newest 40), so a past day's review and
    /// History still count it after it was carried over to a later day.
    var plannedDays: [String] {
        get { (extras["plannedDays"] ?? "").split(separator: ",").map(String.init) }
        set { setExtra("plannedDays", newValue.isEmpty ? nil : newValue.suffix(40).joined(separator: ",")) }
    }

    static func planKey(_ day: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// On the plan of the day starting at `dayStart`: now, or before it was carried over.
    func wasPlanned(on dayStart: Date) -> Bool {
        isPlanned(for: dayStart) || plannedDays.contains(Self.planKey(dayStart))
    }

    /// On a past day's page (Today stepped back): what was finished during it, and what was on
    /// its plan and is still open. An ongoing task's logs stand for it, as in History.
    func isOnPastPage(of dayStart: Date) -> Bool {
        guard deletedAt == nil else { return false }
        if isDone { return isOnPage(of: dayStart) }
        return !isOngoing && wasPlanned(on: dayStart)
    }

    /// Notes a day the task is planned for.
    func notePlanned(_ day: Date) {
        let key = Self.planKey(day)
        let days = plannedDays
        if !days.contains(key) { plannedDays = days + [key] }
    }
}
