import Foundation

/// Writes Theo's exchange files (format v1, `ExchangeFormat.swift`) into `appFolder` = `<group>/Theo`:
/// one complete file per day and `source.json`. Foundation only, so it's tested on Linux with a
/// temporary folder.
public enum ThaliaExchangeWriter {
    /// What a changed day file's `generatedAt` says. Thalia keeps the newest file of a day (on
    /// equal stamps the one whose JSON text sorts higher, `ExchangeInbox.isPreferred` there), so
    /// the stamp says how new the knowledge behind it is, not when it was written: a device that's
    /// behind (iCloud hasn't brought everything yet) then can't replace a complete day with an
    /// incomplete one.
    public struct Stamps: Sendable {
        /// Per day, the newest change behind its facts (`TheoExchange.dayStamps`).
        public var days: [String: Date]
        /// When tasks last changed (finished, reopened, deleted, moved), by id, trashed ones
        /// included: a fact that left a day is as new as that change.
        public var tasks: [String: Date]
        /// Every changed or `rewriteAll` day gets the time of writing: this device's view replaces
        /// what Thalia has (a repair, only right after iCloud brought this device up to date).
        public var useNow: Bool

        public init(days: [String: Date], tasks: [String: Date] = [:], useNow: Bool = false) {
            self.days = days
            self.tasks = tasks
            self.useNow = useNow
        }
    }

    /// `facts`: every fact of the last `BinisoftExchange.keepDays` days from Theo's own synced store,
    /// by day ("2026-11-22"). Writes only the days whose facts changed (a day that had a file and has
    /// nothing now gets `"facts":[]`, a day that never had anything gets no file), empties day files
    /// dated after today (the clock or the time zone went back) and removes day files older than
    /// `keepDays`. Returns whether anything changed. A day that can't be written doesn't stop the
    /// others: the error at the end (`WriteError`) still says whether anything changed.
    ///
    /// `mayEmptyAll`: whether an empty `facts` may empty days that have facts (stamped `now`). Only
    /// when delivering was switched off: an empty store (a new or reinstalled device before iCloud
    /// has delivered anything, another iCloud account) must never tell Thalia that two months of
    /// work are gone.
    ///
    /// `stamps`: see `Stamps`; nil stamps every changed day with `now`. `rewriteAll`: write every
    /// day that has facts or a file again, changed or not (with `Stamps.useNow`, a repair).
    @discardableResult
    public static func sync(_ facts: [String: [ExchangeFact]], source: String, appFolder: URL, today: String,
                            now: Date = Date(), timeZone: TimeZone = .current, mayEmptyAll: Bool = false,
                            stamps: Stamps? = nil, rewriteAll: Bool = false) throws -> Bool {
        let manager = FileManager.default
        var changed = false
        let nothingAtAll = facts.values.allSatisfy(\.isEmpty)
        var failures: [String] = []
        func write(_ file: ExchangeDayFile, to url: URL) {
            do {
                try BinisoftExchange.write(file.encoded(), to: url)
                changed = true
            } catch {
                failures.append("\(file.day): \(error)")
            }
        }
        for offset in 0...BinisoftExchange.keepDays {
            guard let day = BinisoftExchange.day(today, adding: -offset) else { continue }
            let url = BinisoftExchange.dayFileURL(appFolder: appFolder, day: day)
            let sorted = TheoExchange.ordered(facts[day] ?? [])
            let old = try? Data(contentsOf: url)
            // Never a file for a day without anything.
            if old == nil && sorted.isEmpty { continue }
            // Nothing at all from the store: leave what Thalia has (see `mayEmptyAll`).
            if nothingAtAll && !mayEmptyAll { continue }
            var previous: ExchangeDayFile?
            if let old, case .success(let read) = ExchangeReader.dayFile(old) { previous = read.file }
            // Unchanged: the file (and its generatedAt) stays as it is.
            if !rewriteAll, let previous,
               let same = try? ExchangeDayFile(source: source, day: day, generatedAt: previous.generatedAt,
                                               facts: sorted).encoded(),
               same == old { continue }
            // Switched off: the emptied days carry the time of writing, so Thalia takes the
            // values out (under the old stamp it would keep its fuller copy).
            let stamp = mayEmptyAll && nothingAtAll
                ? now : self.stamp(day: day, facts: sorted, previous: previous, stamps: stamps, now: now)
            write(ExchangeDayFile(source: source, day: day, generatedAt: ExchangeDate.string(stamp, timeZone: timeZone),
                                  facts: sorted), to: url)
        }
        let days = BinisoftExchange.daysFolder(appFolder: appFolder)
        let names = (try? manager.contentsOfDirectory(atPath: days.path)) ?? []
        // Days after today hold facts that belong to another day now: empty them (a missing file
        // would leave Thalia's copy as it is).
        for name in names where !nothingAtAll || mayEmptyAll {
            guard let day = BinisoftExchange.day(fromFileName: name), day > today else { continue }
            let url = days.appendingPathComponent(name)
            if let old = try? Data(contentsOf: url), case .success(let read) = ExchangeReader.dayFile(old),
               read.file.facts.isEmpty { continue }
            write(ExchangeDayFile(source: source, day: day, generatedAt: ExchangeDate.string(now, timeZone: timeZone),
                                  facts: []), to: url)
        }
        for name in BinisoftExchange.expiredDayFiles(names, today: today) {
            try? manager.removeItem(at: days.appendingPathComponent(name))
            changed = true
        }
        if !failures.isEmpty { throw WriteError(changed: changed, failures: failures) }
        return changed
    }

    /// The stamp of a changed day: the newest change behind its facts and behind the facts that
    /// left it, never later than `now`, and newer than this device's file it replaces: what a
    /// device knows only grows, so a change that arrives late (another device was offline, or
    /// this one stamped every day with the time of writing in a repair) still wins in Thalia.
    /// Only when facts left together with their tasks (the store no longer has them at all: lost
    /// records, a restored backup) can it be older, so a device that lost data doesn't win.
    /// Without any change known, the previous file's stamp.
    static func stamp(day: String, facts: [ExchangeFact], previous: ExchangeDayFile?, stamps: Stamps?, now: Date) -> Date {
        guard let stamps, !stamps.useNow else { return now }
        var newest = stamps.days[day]
        var lostWithTask = false
        let current = Set(facts.map(\.id))
        for fact in previous?.facts ?? [] where !current.contains(fact.id) {
            guard let task = TheoExchange.taskID(ofFact: fact.id), let changed = stamps.tasks[task] else {
                lostWithTask = true
                continue
            }
            newest = max(newest ?? changed, changed)
        }
        let before = previous.flatMap { ExchangeDate.parse($0.generatedAt) }
        guard let newest else { return before ?? now }
        // Stamps are whole seconds: a second change within the same second still has to be newer.
        if let before, newest > before, min(newest, now).timeIntervalSince(before) < 1 {
            return before.addingTimeInterval(1)
        }
        let stamp = min(newest, now)
        // Never back behind this device's own last file of the day.
        if let before, stamp <= before, !lostWithTask { return before.addingTimeInterval(1) }
        return stamp
    }

    /// Some day files couldn't be written; the others were.
    public struct WriteError: Error, CustomStringConvertible {
        /// Whether other files changed all the same (Thalia should still be told).
        public let changed: Bool
        public let failures: [String]
        public var description: String { "day files not written: " + failures.joined(separator: "; ") }
    }

    /// Writes `source.json` right away when its refs, app name or version changed, otherwise at most
    /// once a day (the heartbeat Thalia shows as "last seen"). Returns whether it was written.
    @discardableResult
    public static func writeSource(refs: [ExchangeRef], appVersion: String?, source: String, app: String,
                                   appFolder: URL, now: Date = Date(), timeZone: TimeZone = .current) throws -> Bool {
        let url = sourceURL(appFolder: appFolder)
        if let old = try? Data(contentsOf: url), case .success(let info) = ExchangeReader.source(old),
           info.source == source, info.app == app, info.appVersion == appVersion, info.refs == refs,
           let written = info.generatedDate,
           ExchangeDate.day(written, timeZone: timeZone) == ExchangeDate.day(now, timeZone: timeZone) {
            return false
        }
        let info = ExchangeSourceInfo(source: source, app: app, appVersion: appVersion,
                                      generatedAt: ExchangeDate.string(now, timeZone: timeZone), refs: refs)
        try BinisoftExchange.write(BinisoftExchange.encode(info), to: url)
        return true
    }

    /// `<app folder>/exchange/source.json`
    public static func sourceURL(appFolder: URL) -> URL {
        BinisoftExchange.exchangeFolder(appFolder: appFolder).appendingPathComponent(BinisoftExchange.sourceFileName)
    }

    /// Thalia's `catalog.json` next to Theo's folder (`<group>/Thalia/exchange/catalog.json`); nil while
    /// Thalia hasn't written one on this device or it can't be read.
    public static func catalog(appFolder: URL) -> ExchangeCatalog? {
        let thalia = appFolder.deletingLastPathComponent().appendingPathComponent("Thalia", isDirectory: true)
        let url = BinisoftExchange.exchangeFolder(appFolder: thalia).appendingPathComponent(BinisoftExchange.catalogFileName)
        guard let data = try? Data(contentsOf: url), case .success(let catalog) = ExchangeReader.catalog(data) else { return nil }
        return catalog
    }
}
