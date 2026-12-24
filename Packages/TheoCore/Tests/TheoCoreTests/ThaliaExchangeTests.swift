import Foundation
import Testing
@testable import TheoCore

/// Theo's side of the Binisoft exchange (format v1): which facts Theo builds, how it writes and
/// tidies its day files, and how it reads Thalia's catalog. Neutral sample data only.
@Suite("Thalia exchange")
struct ThaliaExchangeTests {
    let vienna = TimeZone(identifier: "Europe/Vienna")!

    /// "Arbeit" mapped to Thalia's 3 Arbeit, "Arbeit/Kunden" mapped to 3.2 Kunden, "Haushalt" not mapped.
    var groups: [TheoExchange.GroupRecord] {
        [
            TheoExchange.GroupRecord(id: "A1", name: "Arbeit"),
            TheoExchange.GroupRecord(id: "91AB", name: "Kunden", parentID: "A1", category: "3.2", categoryTitle: "Kunden"),
            TheoExchange.GroupRecord(id: "22CD", name: "Haushalt"),
        ]
    }

    func date(_ text: String) -> Date { ExchangeDate.parse(text)! }

    func done(_ id: String, _ title: String, group: String?, at: String, estimate: Double = 0,
              order: Double = 0, indent: Int = 0) -> TheoExchange.TaskRecord {
        TheoExchange.TaskRecord(id: id, title: title, groupID: group, isDone: true, completedAt: date(at),
                                estimate: estimate, sortOrder: order, indent: indent)
    }

    func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("theo-exchange-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Theo", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func fixture(_ path: String) throws -> Data {
        let base = try #require(Bundle.module.resourceURL)
        return try Data(contentsOf: base.appendingPathComponent("Fixtures/exchange/" + path))
    }

    // MARK: 1. Facts

    @Test func finishedTasksBecomeStableFactsWithTheirGroup() throws {
        let tasks = [done("6F1A2C", "Rechnung schreiben", group: "91AB", at: "2026-11-22T18:04:00+01:00", estimate: 1.5)]
        let first = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        let second = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        #expect(first == second)
        let facts = try #require(first["2026-11-22"])
        let task = try #require(facts.first { $0.kind == "task.done" })
        #expect(task.id == "task-6F1A2C")
        #expect(task.ref == "grp-91AB")
        #expect(task.refTitle == "Arbeit/Kunden")
        // The Theo group comes with the title.
        #expect(task.title == "Rechnung schreiben (Arbeit/Kunden)")
        #expect(task.origin == "app")
        #expect(task.at == "2026-11-22T18:04:00+01:00")
        #expect(task.thalia == ExchangeThaliaHint(category: "3.2", categoryTitle: "Kunden"))
        let ph = try #require(facts.first { $0.kind == "ph" })
        #expect(ph.id == "ph-6F1A2C")
        #expect(ph.value == 1.5)
        #expect(ph.unit == "PH")
        #expect(ph.ref == "grp-91AB")
        #expect(ph.thalia == task.thalia)
        #expect(facts.allSatisfy { $0.isFromApp && $0.isKnown })
    }

    @Test func timesAreWrittenWithTheirOffsetAndWithoutFractions() throws {
        let tasks = [done("T1", "Ablage", group: "22CD", at: "2026-07-01T08:15:30.750Z")]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-07-01", timeZone: vienna)
        let at = try #require(facts["2026-07-01"]?.first?.at)
        #expect(at == "2026-07-01T10:15:30+02:00")
        let utc = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-07-01", timeZone: TimeZone(identifier: "UTC")!)
        #expect(utc["2026-07-01"]?.first?.at == "2026-07-01T08:15:30Z")
    }

    @Test func theTitleCarriesTheGroupAndTheID() {
        var task = done("I1", "Rechnung schreiben", group: "91AB", at: "2026-11-22T09:00:00+01:00")
        task.idLabel = "KU-12"
        #expect(TheoExchange.factTitle(task, group: "Arbeit/Kunden") == "Rechnung schreiben (Arbeit/Kunden · KU-12)")
        task.idLabel = "T-57"
        #expect(TheoExchange.factTitle(task, group: nil) == "Rechnung schreiben (T-57)")
        task.idLabel = nil
        #expect(TheoExchange.factTitle(task, group: nil) == "Rechnung schreiben")
    }

    // MARK: 2. The day in the device's time zone

    @Test func aTaskFinishedLateInUTCBelongsToTheNextViennaDay() {
        let tasks = [done("T2", "Spät", group: "22CD", at: "2026-11-22T23:30:00Z")]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-23", timeZone: vienna)
        #expect(facts["2026-11-23"]?.count == 1)
        #expect(facts["2026-11-22"] == nil)
    }

    // MARK: 3. Written files read back

    @Test func writtenFilesReadBackWithoutComplaints() throws {
        let folder = temporaryFolder()
        let tasks = [done("6F1A2C", "Rechnung schreiben", group: "91AB", at: "2026-11-22T18:04:00+01:00", estimate: 1.5)]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        try ThaliaExchangeWriter.sync(facts, source: TheoExchange.source, appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T18:04:05+01:00"), timeZone: vienna)
        let data = try Data(contentsOf: BinisoftExchange.dayFileURL(appFolder: folder, day: "2026-11-22"))
        guard case .success(let read) = ExchangeReader.dayFile(data, folder: "Theo", fileName: "2026-11-22.json") else {
            Issue.record("day file not readable")
            return
        }
        #expect(read.skipped.isEmpty)
        #expect(read.file.facts.count == 2)
        #expect(read.file.generatedAt == "2026-11-22T18:04:05+01:00")

        try ThaliaExchangeWriter.writeSource(refs: TheoExchange.refs(groups: groups), appVersion: "1.1.0",
                                             source: TheoExchange.source, app: TheoExchange.appName, appFolder: folder,
                                             now: date("2026-11-22T18:04:05+01:00"), timeZone: vienna)
        let source = try Data(contentsOf: ThaliaExchangeWriter.sourceURL(appFolder: folder))
        guard case .success(let info) = ExchangeReader.source(source, folder: "Theo") else {
            Issue.record("source.json not readable")
            return
        }
        #expect(info.source == "theo")
        #expect(info.app == "Theo")
        #expect(info.appVersion == "1.1.0")
        #expect(info.refs.allSatisfy { $0.kind == "group" })
        #expect(info.refs.map(\.title) == ["Arbeit", "Arbeit/Kunden", "Haushalt", "Quick Entry (ohne Gruppe)"])
        #expect(info.refs.last?.id == "ohne-gruppe")
        // The JSON as the exchange writes it: no escaped slashes.
        #expect(String(decoding: source, as: UTF8.self).contains("Arbeit/Kunden"))
    }

    // MARK: 4. Keeping the files in step

    @Test func unchangedFactsLeaveTheFileAlone() throws {
        let folder = temporaryFolder()
        let tasks = [done("T3", "Ablage", group: "22CD", at: "2026-11-22T10:30:00+01:00", estimate: 0.5)]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        let url = BinisoftExchange.dayFileURL(appFolder: folder, day: "2026-11-22")
        #expect(try ThaliaExchangeWriter.sync(facts, source: "theo", appFolder: folder, today: "2026-11-22",
                                              now: date("2026-11-22T12:00:00+01:00"), timeZone: vienna))
        let before = try Data(contentsOf: url)
        #expect(try !ThaliaExchangeWriter.sync(facts, source: "theo", appFolder: folder, today: "2026-11-22",
                                               now: date("2026-11-22T13:00:00+01:00"), timeZone: vienna))
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func aReopenedTaskDisappearsAndAnEmptiedDayKeepsAnEmptyFile() throws {
        let folder = temporaryFolder()
        var task = done("T4", "Rechnung schreiben", group: "91AB", at: "2026-11-21T09:00:00+01:00")
        let other = done("T5", "Keller aufräumen", group: "22CD", at: "2026-11-21T10:00:00+01:00")
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task, other], groups: groups, today: "2026-11-22", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T08:00:00+01:00"), timeZone: vienna)
        // Reopened: gone from the day's file.
        task.isDone = false
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task, other], groups: groups, today: "2026-11-22", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T09:00:00+01:00"), timeZone: vienna)
        let url = BinisoftExchange.dayFileURL(appFolder: folder, day: "2026-11-21")
        let afterReopen = try Data(contentsOf: url)
        guard case .success(let read) = ExchangeReader.dayFile(afterReopen) else {
            Issue.record("day file not readable")
            return
        }
        #expect(read.file.facts.map(\.id) == ["task-T5"])
        // Nothing left on that day (another day still has something): the file stays, with no facts.
        let elsewhere = done("T9", "Anderswo", group: "22CD", at: "2026-11-22T07:00:00+01:00")
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [elsewhere], groups: groups, today: "2026-11-22", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T10:00:00+01:00"), timeZone: vienna)
        let afterEmpty = try Data(contentsOf: url)
        guard case .success(let empty) = ExchangeReader.dayFile(afterEmpty) else {
            Issue.record("day file not readable")
            return
        }
        #expect(empty.file.facts.isEmpty)
        #expect(String(decoding: afterEmpty, as: UTF8.self).contains("\"facts\":[]"))
        // A day that never had anything gets no file.
        #expect(!FileManager.default.fileExists(atPath: BinisoftExchange.dayFileURL(appFolder: folder, day: "2026-11-20").path))
    }

    @Test func movingTheFinishDateRewritesBothDays() throws {
        let folder = temporaryFolder()
        var task = done("T6", "Ablage", group: "22CD", at: "2026-11-20T09:00:00+01:00")
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task], groups: groups, today: "2026-11-22", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T08:00:00+01:00"), timeZone: vienna)
        task.completedAt = date("2026-11-21T09:00:00+01:00")
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task], groups: groups, today: "2026-11-22", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T09:00:00+01:00"), timeZone: vienna)
        func facts(_ day: String) throws -> [String] {
            let data = try Data(contentsOf: BinisoftExchange.dayFileURL(appFolder: folder, day: day))
            guard case .success(let read) = ExchangeReader.dayFile(data) else { return ["unreadable"] }
            return read.file.facts.map(\.id)
        }
        #expect(try facts("2026-11-20") == [])
        #expect(try facts("2026-11-21") == ["task-T6"])
    }

    @Test func anEmptyStoreNeverEmptiesThaliasDays() throws {
        // A new or reinstalled device before iCloud delivered anything: the days stay as they are.
        let folder = temporaryFolder()
        let task = done("T8", "Ablage", group: "22CD", at: "2026-11-21T09:00:00+01:00")
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task], groups: groups, today: "2026-11-22", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T08:00:00+01:00"), timeZone: vienna)
        let url = BinisoftExchange.dayFileURL(appFolder: folder, day: "2026-11-21")
        let before = try Data(contentsOf: url)
        #expect(try !ThaliaExchangeWriter.sync([:], source: "theo", appFolder: folder, today: "2026-11-22",
                                               now: date("2026-11-22T09:00:00+01:00"), timeZone: vienna))
        #expect(try Data(contentsOf: url) == before)
        // Switched off ("An Thalia liefern"): now every day is emptied.
        #expect(try ThaliaExchangeWriter.sync([:], source: "theo", appFolder: folder, today: "2026-11-22",
                                              now: date("2026-11-22T10:00:00+01:00"), timeZone: vienna, mayEmptyAll: true))
        let emptied = try Data(contentsOf: url)
        guard case .success(let read) = ExchangeReader.dayFile(emptied) else {
            Issue.record("day file not readable")
            return
        }
        #expect(read.file.facts.isEmpty)
    }

    @Test func dayFilesOlderThan62DaysAreRemoved() throws {
        #expect(BinisoftExchange.expiredDayFiles(["2026-09-20.json", "2026-09-21.json", "2026-11-22.json", ".x.json"],
                                                 today: "2026-11-22") == ["2026-09-20.json"])
        let folder = temporaryFolder()
        let days = BinisoftExchange.daysFolder(appFolder: folder)
        try FileManager.default.createDirectory(at: days, withIntermediateDirectories: true)
        for name in ["2026-09-20.json", "2026-09-21.json", ".x.json"] {
            try Data("{}".utf8).write(to: days.appendingPathComponent(name))
        }
        try ThaliaExchangeWriter.sync([:], source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T08:00:00+01:00"), timeZone: vienna)
        let left = try FileManager.default.contentsOfDirectory(atPath: days.path).sorted()
        #expect(left == [".x.json", "2026-09-21.json"])
    }

    @Test func noFactsForTheFutureOrBeyond62Days() {
        let tasks = [
            done("F1", "Morgen", group: "22CD", at: "2026-11-23T09:00:00+01:00"),
            done("F2", "Alt", group: "22CD", at: "2026-09-20T09:00:00+02:00"),
            done("F3", "Gerade noch", group: "22CD", at: "2026-09-21T09:00:00+02:00"),
        ]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        #expect(Array(facts.keys) == ["2026-09-21"])
    }

    // MARK: 5. Thalia's test files

    @Test func thaliasTestFilesReadAndTheoWritesTheSameShape() throws {
        let day = try fixture("Theo/exchange/days/2026-11-22.json")
        guard case .success(let read) = ExchangeReader.dayFile(day, folder: "Theo", fileName: "2026-11-22.json") else {
            Issue.record("fixture day file not readable")
            return
        }
        #expect(read.skipped.isEmpty)
        #expect(read.file.facts.count == 4)
        let sourceData = try fixture("Theo/exchange/source.json")
        guard case .success(let source) = ExchangeReader.source(sourceData, folder: "Theo") else {
            Issue.record("fixture source.json not readable")
            return
        }
        #expect(source.refs.count == 2)
        let catalogData = try fixture("Thalia/exchange/catalog.json")
        guard case .success = ExchangeReader.catalog(catalogData) else {
            Issue.record("fixture catalog not readable")
            return
        }
        // Theo's own output for the same day: the same kinds, ids, groups, categories and units.
        let tasks = [
            done("6F1A2C", "Rechnung schreiben", group: "91AB", at: "2026-11-22T18:04:00+01:00"),
            done("77C0", "Rechnung schreiben", group: "91AB", at: "2026-11-22T18:00:00+01:00", estimate: 1.5),
            done("0B3E11", "Keller aufräumen", group: "22CD", at: "2026-11-22T10:30:00+01:00"),
            done("81D2", "Ablage", group: "22CD", at: "2026-11-22T11:00:00+01:00", estimate: 0.5),
        ]
        let ours = try #require(TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        for expected in read.file.facts {
            let mine = try #require(ours.first { $0.id == expected.id }, "missing \(expected.id)")
            #expect(mine.kind == expected.kind)
            #expect(mine.ref == expected.ref)
            #expect(mine.refTitle == expected.refTitle)
            #expect(mine.origin == expected.origin)
            #expect(mine.unit == expected.unit)
            #expect(mine.value == expected.value)
            // Thalia's file leaves the category off one fact; Theo puts it on every fact of a mapped group.
            if let category = expected.thalia { #expect(mine.thalia == category) }
        }
        let file = ExchangeDayFile(source: "theo", day: "2026-11-22", generatedAt: "2026-11-22T18:04:05+01:00", facts: ours)
        let encoded = try file.encoded()
        guard case .success(let back) = ExchangeReader.dayFile(encoded, folder: "Theo", fileName: "2026-11-22.json") else {
            Issue.record("own day file not readable")
            return
        }
        #expect(back.file == file)
    }

    // MARK: 6. Only Theo's own records

    @Test func everyFactIsRecordedInTheoItself() {
        let tasks = [done("H1", "Ablage", group: "22CD", at: "2026-11-22T10:00:00+01:00", estimate: 0.25)]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        #expect(facts.values.flatMap { $0 }.allSatisfy { $0.origin == ExchangeOrigin.app.rawValue })
    }

    // MARK: 7. FNV-1a

    @Test func fnv1aMatchesTheReferenceValues() {
        #expect(ExchangeHash.hex("") == "cbf29ce484222325")
        #expect(ExchangeHash.hex("a") == "af63dc4c8601ec8c")
        #expect(ExchangeHash.hex("foobar") == "85944171f73967e8")
    }

    // MARK: 8. Theo's own rules

    @Test func groupsCarryTheirCategoryAndSubgroupsInheritIt() throws {
        let local = [
            TheoExchange.GroupRecord(id: "W", name: "Arbeit", category: "3", categoryTitle: "Arbeit"),
            TheoExchange.GroupRecord(id: "WK", name: "Kunden", parentID: "W"),
            TheoExchange.GroupRecord(id: "WI", name: "Intern", parentID: "W", category: "3.2", categoryTitle: "Kunden"),
            TheoExchange.GroupRecord(id: "H", name: "Haushalt"),
        ]
        let tasks = [
            done("1", "a", group: "WK", at: "2026-11-22T09:00:00+01:00"),
            done("2", "b", group: "WI", at: "2026-11-22T09:01:00+01:00"),
            done("3", "c", group: "H", at: "2026-11-22T09:02:00+01:00"),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: local, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        #expect(facts.first { $0.id == "task-1" }?.thalia?.category == "3")
        #expect(facts.first { $0.id == "task-2" }?.thalia?.category == "3.2")
        #expect(facts.first { $0.id == "task-3" }?.thalia == nil)
        #expect(facts.first { $0.id == "task-1" }?.refTitle == "Arbeit/Kunden")
    }

    @Test func tasksWithoutAGroupAreFiledUnderOhneGruppe() throws {
        let tasks = [
            done("N1", "Notiz", group: nil, at: "2026-11-22T09:00:00+01:00", estimate: 0.25),
            done("N2", "Aus gelöschter Gruppe", group: "gone", at: "2026-11-22T09:05:00+01:00"),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        #expect(facts.allSatisfy { $0.ref == "ohne-gruppe" && $0.refTitle == "Quick Entry (ohne Gruppe)" && $0.thalia == nil })
        #expect(facts.contains { $0.id == "ph-N1" && $0.value == 0.25 })
    }

    @Test func powerHoursCountLikeTheDayReview() throws {
        // A finished line with 1 PH whose finished subtask has 0,5 PH of its own: only the subtask
        // counts; a finished line without estimated subtasks counts itself; no estimate, no ph.
        let tasks = [
            done("P", "Projekt", group: "22CD", at: "2026-11-22T12:00:00+01:00", estimate: 1, order: 1, indent: 0),
            done("S", "Schritt", group: "22CD", at: "2026-11-22T11:00:00+01:00", estimate: 0.5, order: 2, indent: 1),
            done("L", "Allein", group: "22CD", at: "2026-11-22T10:00:00+01:00", estimate: 0.75, order: 3, indent: 0),
            done("Z", "Ohne PH", group: "22CD", at: "2026-11-22T09:00:00+01:00", estimate: 0, order: 4, indent: 0),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        let ph = facts.filter { $0.kind == "ph" }
        #expect(Set(ph.map(\.id)) == ["ph-S", "ph-L"])
        #expect(ph.reduce(0) { $0 + ($1.value ?? 0) } == PowerHours.total(tasks))
        #expect(facts.filter { $0.kind == "task.done" }.count == 4)
    }

    /// One day as Theo's day review shows it: a group and its subgroup, an indented task, an
    /// ongoing task with its finished copy, a subtask of an open task. The day's `ph` facts add up
    /// to exactly the Power Hours Theo shows for it (3 PH).
    @Test func aDaysPowerHoursAddUpToWhatTheoShows() throws {
        func open(_ id: String, _ title: String, group: String, estimate: Double, order: Double, indent: Int = 0) -> TheoExchange.TaskRecord {
            TheoExchange.TaskRecord(id: id, title: title, groupID: group, isDone: false, completedAt: nil,
                                    estimate: estimate, sortOrder: order, indent: indent)
        }
        let tasks = [
            // Arbeit: "Projekt" (1 PH) has an indented step with PH of its own, so only the step
            // counts (0,5); "Ablage" counts (0,75); the ongoing "Lesen" stays open, its finished
            // copy at the end of the group counts (0,25). Arbeit: 1,5 PH.
            done("PR", "Projekt", group: "A1", at: "2026-11-22T12:00:00+01:00", estimate: 1, order: 1),
            done("EN", "Entwurf", group: "A1", at: "2026-11-22T11:00:00+01:00", estimate: 0.5, order: 2, indent: 1),
            open("LE", "Lesen", group: "A1", estimate: 0.25, order: 3),
            done("AB", "Ablage", group: "A1", at: "2026-11-22T09:00:00+01:00", estimate: 0.75, order: 4),
            done("LC", "Lesen", group: "A1", at: "2026-11-22T17:00:00+01:00", estimate: 0.25, order: 5),
            // Arbeit/Kunden: the step of the open "Angebot" stands on its own (0,5), "Rechnung"
            // counts (1). Kunden: 1,5 PH.
            open("AN", "Angebot", group: "91AB", estimate: 2, order: 1),
            done("PP", "Preise prüfen", group: "91AB", at: "2026-11-22T10:00:00+01:00", estimate: 0.5, order: 2, indent: 1),
            done("RE", "Rechnung", group: "91AB", at: "2026-11-22T15:00:00+01:00", estimate: 1, order: 3),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna,
                                                    dayStartHour: 4)["2026-11-22"])
        let ph = facts.filter { $0.kind == "ph" }
        #expect(Set(ph.map(\.id)) == ["ph-EN", "ph-AB", "ph-LC", "ph-PP", "ph-RE"])
        #expect(ph.reduce(0) { $0 + ($1.value ?? 0) } == 3)
        #expect(ph.filter { $0.ref == "grp-A1" }.reduce(0) { $0 + ($1.value ?? 0) } == 1.5)
        #expect(ph.filter { $0.ref == "grp-91AB" }.reduce(0) { $0 + ($1.value ?? 0) } == 1.5)
        // Every finished line is a task.done, the open ones are not.
        #expect(facts.filter { $0.kind == "task.done" }.count == 6)
    }

    /// "An Thalia liefern" is on unless switched off, also after an update that never stored it.
    @Test func deliveringStaysOnUnlessSwitchedOff() {
        // Never stored anywhere (a new install, or an update): on, waiting a moment for iCloud.
        let fresh = TheoExchange.deliverSwitch(cloud: nil, local: nil)
        #expect(fresh.isOn)
        #expect(!fresh.isKnown)
        // Stored on: on.
        #expect(TheoExchange.deliverSwitch(cloud: true, local: nil).isOn)
        #expect(TheoExchange.deliverSwitch(cloud: nil, local: true).isOn)
        // Switched off (on any device): off; iCloud's value wins over this device's copy.
        #expect(!TheoExchange.deliverSwitch(cloud: false, local: true).isOn)
        #expect(!TheoExchange.deliverSwitch(cloud: nil, local: false).isOn)
        #expect(TheoExchange.deliverSwitch(cloud: true, local: false).isOn)
    }

    /// A (finished, 1 PH), B (open), B's subtask (finished, 0,25 PH): the subtask isn't A's, so
    /// both count, as on Today.
    @Test func aSubtaskOfAnOpenTaskDoesntSwallowTheLineAbove() throws {
        let open = TheoExchange.TaskRecord(id: "B", title: "Offen", groupID: "22CD", isDone: false, completedAt: nil,
                                           estimate: 0.25, sortOrder: 2, indent: 0)
        let tasks = [
            done("A", "Fertig", group: "22CD", at: "2026-11-22T12:00:00+01:00", estimate: 1, order: 1, indent: 0),
            open,
            done("B1", "Schritt von B", group: "22CD", at: "2026-11-22T11:00:00+01:00", estimate: 0.25, order: 3, indent: 1),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        #expect(Set(facts.filter { $0.kind == "ph" }.map(\.id)) == ["ph-A", "ph-B1"])
        #expect(facts.filter { $0.kind == "task.done" }.count == 2)
    }

    func stamp(_ folder: URL, _ day: String) throws -> String {
        let data = try Data(contentsOf: BinisoftExchange.dayFileURL(appFolder: folder, day: day))
        guard case .success(let read) = ExchangeReader.dayFile(data) else { return "unreadable" }
        return read.file.generatedAt
    }

    func syncStamped(_ tasks: [TheoExchange.TaskRecord], folder: URL, now: String, changed: [String: Date] = [:],
                     useNow: Bool = false, rewriteAll: Bool = false) throws {
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        let days = TheoExchange.dayStamps(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        try ThaliaExchangeWriter.sync(facts, source: "theo", appFolder: folder, today: "2026-11-22", now: date(now),
                                      timeZone: vienna, stamps: .init(days: days, tasks: changed, useNow: useNow),
                                      rewriteAll: rewriteAll)
    }

    /// A device iCloud hasn't brought up to date writes the day later, but its file is older:
    /// Thalia keeps the complete one.
    @Test func aDeviceThatsBehindWritesAnOlderStamp() throws {
        var x = done("X", "Auf dem Mac erledigt", group: "22CD", at: "2026-11-22T15:00:00+01:00")
        x.modifiedAt = date("2026-11-22T15:00:02+01:00")
        var y = done("Y", "Früher erledigt", group: "22CD", at: "2026-11-22T10:00:00+01:00")
        y.modifiedAt = date("2026-11-22T10:00:01+01:00")
        let complete = temporaryFolder()
        let behind = temporaryFolder()
        try syncStamped([x, y], folder: complete, now: "2026-11-22T15:00:07+01:00")
        try syncStamped([y], folder: behind, now: "2026-11-22T17:00:00+01:00")
        #expect(try stamp(complete, "2026-11-22") == "2026-11-22T15:00:02+01:00")
        #expect(try stamp(behind, "2026-11-22") == "2026-11-22T10:00:01+01:00")
        // A group renamed later makes the day newer too.
        var renamed = groups
        renamed[2].modifiedAt = date("2026-11-22T16:00:00+01:00")
        let days = TheoExchange.dayStamps(tasks: [y], groups: renamed, today: "2026-11-22", timeZone: vienna)
        #expect(days["2026-11-22"] == date("2026-11-22T16:00:00+01:00"))
    }

    /// Reopening takes a fact away: the day is as new as the reopening, so it replaces the old file.
    @Test func aFactThatLeftTheDayIsAsNewAsThatChange() throws {
        let folder = temporaryFolder()
        var t = done("T", "Rechnung", group: "22CD", at: "2026-11-22T09:00:00+01:00")
        t.modifiedAt = date("2026-11-22T09:00:00+01:00")
        var u = done("U", "Ablage", group: "22CD", at: "2026-11-22T08:00:00+01:00")
        u.modifiedAt = date("2026-11-22T08:00:00+01:00")
        try syncStamped([t, u], folder: folder, now: "2026-11-22T09:00:05+01:00")
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T09:00:00+01:00")
        t.isDone = false
        t.modifiedAt = date("2026-11-22T11:00:00+01:00")
        try syncStamped([t, u], folder: folder, now: "2026-11-22T11:00:03+01:00", changed: ["T": date("2026-11-22T11:00:00+01:00")])
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T11:00:00+01:00")
    }

    /// Two changes in the same second: the second file is still newer.
    @Test func aChangeInTheSameSecondIsStillNewer() throws {
        let folder = temporaryFolder()
        var a = done("A", "Eins", group: "22CD", at: "2026-11-22T09:00:00+01:00")
        a.modifiedAt = date("2026-11-22T09:00:00.200+01:00")
        try syncStamped([a], folder: folder, now: "2026-11-22T09:00:00.300+01:00")
        var b = done("B", "Zwei", group: "22CD", at: "2026-11-22T09:00:00+01:00")
        b.modifiedAt = date("2026-11-22T09:00:00.700+01:00")
        try syncStamped([a, b], folder: folder, now: "2026-11-22T09:00:00.800+01:00")
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T09:00:01+01:00")
    }

    /// The repair after iCloud brought the device up to date: every day again, stamped now.
    @Test func theRepairRewritesEveryDayWithTheTimeOfWriting() throws {
        let folder = temporaryFolder()
        var a = done("A", "Eins", group: "22CD", at: "2026-11-20T09:00:00+01:00")
        a.modifiedAt = date("2026-11-20T09:00:00+01:00")
        try syncStamped([a], folder: folder, now: "2026-11-20T09:00:05+01:00")
        // Unchanged: left alone without the repair, rewritten with it.
        try syncStamped([a], folder: folder, now: "2026-11-22T08:00:00+01:00")
        #expect(try stamp(folder, "2026-11-20") == "2026-11-20T09:00:00+01:00")
        try syncStamped([a], folder: folder, now: "2026-11-22T08:00:00+01:00", useNow: true, rewriteAll: true)
        #expect(try stamp(folder, "2026-11-20") == "2026-11-22T08:00:00+01:00")
    }

    func factIDs(_ folder: URL, _ day: String) throws -> [String] {
        let data = try Data(contentsOf: BinisoftExchange.dayFileURL(appFolder: folder, day: day))
        guard case .success(let read) = ExchangeReader.dayFile(data) else { return ["unreadable"] }
        return read.file.facts.map(\.id)
    }

    /// "An Thalia liefern" switched off: the emptied days carry the time of writing, so Thalia
    /// takes them (under the old stamp it would keep its fuller copy). Switched on again, the
    /// days come back newer than the emptied ones.
    @Test func switchingOffTakesTheDaysOutOfThalia() throws {
        let folder = temporaryFolder()
        var task = done("T8", "Ablage", group: "22CD", at: "2026-11-21T09:00:00+01:00")
        task.modifiedAt = date("2026-11-21T09:00:00+01:00")
        try syncStamped([task], folder: folder, now: "2026-11-21T09:00:05+01:00")
        #expect(try stamp(folder, "2026-11-21") == "2026-11-21T09:00:00+01:00")
        try ThaliaExchangeWriter.sync([:], source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T10:00:00+01:00"), timeZone: vienna, mayEmptyAll: true,
                                      stamps: .init(days: [:], tasks: [:]))
        #expect(try stamp(folder, "2026-11-21") == "2026-11-22T10:00:00+01:00")
        #expect(try factIDs(folder, "2026-11-21") == [])
        try syncStamped([task], folder: folder, now: "2026-11-22T11:00:00+01:00")
        #expect(try factIDs(folder, "2026-11-21") == ["task-T8"])
        #expect(try stamp(folder, "2026-11-21") == "2026-11-22T10:00:01+01:00")
    }

    /// The repair stamped every day with the time of writing; a check-off made earlier arrives
    /// through iCloud afterwards: the day still gets newer than the repair's file.
    @Test func aChangeThatArrivesAfterTheRepairStillReachesThalia() throws {
        let folder = temporaryFolder()
        var a = done("A", "Eins", group: "22CD", at: "2026-11-20T09:00:00+01:00")
        a.modifiedAt = date("2026-11-20T09:00:00+01:00")
        try syncStamped([a], folder: folder, now: "2026-11-22T08:00:00+01:00", useNow: true, rewriteAll: true)
        #expect(try stamp(folder, "2026-11-20") == "2026-11-22T08:00:00+01:00")
        var b = done("B", "Zwei", group: "22CD", at: "2026-11-20T10:00:00+01:00")
        b.modifiedAt = date("2026-11-21T12:00:00+01:00")
        try syncStamped([a, b], folder: folder, now: "2026-11-22T08:05:00+01:00")
        #expect(try factIDs(folder, "2026-11-20") == ["task-A", "task-B"])
        #expect(try stamp(folder, "2026-11-20") == "2026-11-22T08:00:01+01:00")
    }

    /// The iPhone wrote the day at 10:05; the watch's check-off from 10:00 arrives later: the
    /// new file is newer, not a tie with the old one.
    @Test func aLateCheckOffFromAnotherDeviceStillWins() throws {
        let folder = temporaryFolder()
        var a = done("A", "Eins", group: "22CD", at: "2026-11-22T10:05:00+01:00")
        a.modifiedAt = date("2026-11-22T10:05:00+01:00")
        try syncStamped([a], folder: folder, now: "2026-11-22T10:05:05+01:00")
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T10:05:00+01:00")
        var b = done("B", "Zwei", group: "22CD", at: "2026-11-22T10:00:00+01:00")
        b.modifiedAt = date("2026-11-22T10:00:00+01:00")
        try syncStamped([a, b], folder: folder, now: "2026-11-22T10:10:00+01:00")
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T10:05:01+01:00")
    }

    /// Facts that left together with their tasks (a store that lost records): the day doesn't
    /// get newer, so a device that lost data doesn't take it out of Thalia.
    @Test func factsGoneWithTheirTasksDontMakeTheDayNewer() throws {
        let folder = temporaryFolder()
        var a = done("A", "Eins", group: "22CD", at: "2026-11-22T08:00:00+01:00")
        a.modifiedAt = date("2026-11-22T08:00:00+01:00")
        var b = done("B", "Zwei", group: "22CD", at: "2026-11-22T09:00:00+01:00")
        b.modifiedAt = date("2026-11-22T09:00:00+01:00")
        try syncStamped([a, b], folder: folder, now: "2026-11-22T09:00:05+01:00")
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T09:00:00+01:00")
        try syncStamped([a], folder: folder, now: "2026-11-22T10:00:00+01:00")
        #expect(try factIDs(folder, "2026-11-22") == ["task-A"])
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T08:00:00+01:00")
    }

    /// A restored backup took today's work away for good: the emptied day keeps its old stamp,
    /// so Theo sends every day again after a restore, and the repair empties it in Thalia.
    @Test func aRepairEmptiesADayARestoreTookAway() throws {
        let folder = temporaryFolder()
        var u = done("U", "Ablage", group: "22CD", at: "2026-11-20T09:00:00+01:00")
        u.modifiedAt = date("2026-11-20T09:00:00+01:00")
        var t = done("T", "Rechnung", group: "22CD", at: "2026-11-22T09:00:00+01:00")
        t.modifiedAt = date("2026-11-22T09:00:00+01:00")
        try syncStamped([u, t], folder: folder, now: "2026-11-22T09:00:05+01:00")
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T09:00:00+01:00")
        // T is gone from the store (not even in the trash).
        try syncStamped([u], folder: folder, now: "2026-11-22T11:00:00+01:00")
        #expect(try factIDs(folder, "2026-11-22") == [])
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T09:00:00+01:00")
        try syncStamped([u], folder: folder, now: "2026-11-22T12:00:00+01:00", useNow: true, rewriteAll: true)
        #expect(try factIDs(folder, "2026-11-22") == [])
        #expect(try stamp(folder, "2026-11-22") == "2026-11-22T12:00:00+01:00")
    }

    /// The main task was finished on the 20th with 2 PH; its step (finished on the 18th) gets
    /// 0,25 PH on the 22nd, so the main task's own hours leave the 20th: that day is as new as
    /// the step's change.
    @Test func aSubtaskChangedLaterMakesItsParentsDayNewer() {
        var parent = done("P", "Angebot", group: "22CD", at: "2026-11-20T15:00:00+01:00", estimate: 2, order: 1)
        parent.modifiedAt = date("2026-11-20T15:00:00+01:00")
        var step = done("S", "Entwurf", group: "22CD", at: "2026-11-18T10:00:00+01:00", estimate: 0.25, order: 2, indent: 1)
        step.modifiedAt = date("2026-11-22T09:00:00+01:00")
        let days = TheoExchange.dayStamps(tasks: [parent, step], groups: groups, today: "2026-11-22", timeZone: vienna)
        #expect(days["2026-11-20"] == date("2026-11-22T09:00:00+01:00"))
        #expect(days["2026-11-18"] == date("2026-11-22T09:00:00+01:00"))
    }

    /// A subtask finished at 23:30 and its task at 0:30: one Theo day (it starts at 4:00), so
    /// the task's own Power Hours don't count again on the next calendar day.
    @Test func workAcrossMidnightCountsOnce() throws {
        let tasks = [
            done("P", "Projekt", group: "22CD", at: "2026-11-22T00:30:00+01:00", estimate: 1, order: 1, indent: 0),
            done("S", "Schritt", group: "22CD", at: "2026-11-21T23:30:00+01:00", estimate: 0.5, order: 2, indent: 1),
        ]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna, dayStartHour: 4)
        #expect(facts["2026-11-21"]?.map(\.id).sorted() == ["ph-S", "task-S"])
        #expect(facts["2026-11-22"]?.map(\.id) == ["task-P"])
        // Calendar days alone count it once too: the step has Power Hours of its own, so the
        // task's own stay aside on any day.
        let calendarOnly = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)
        #expect(calendarOnly["2026-11-22"]?.contains { $0.id == "ph-P" } == false)
    }

    /// A task finished the day after its step (which has Power Hours of its own): the step
    /// counts on its day, the task's own 2 PH on none, as Theo's day review counts them.
    @Test func parentFinishedTheDayAfterItsStepAddsNoPowerHours() throws {
        let tasks = [
            done("P", "Projekt", group: "22CD", at: "2026-11-23T10:00:00+01:00", estimate: 2, order: 1, indent: 0),
            done("S", "Schritt", group: "22CD", at: "2026-11-22T10:00:00+01:00", estimate: 0.5, order: 2, indent: 1),
        ]
        let facts = TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-23", timeZone: vienna, dayStartHour: 4)
        #expect(facts["2026-11-23"]?.map(\.id) == ["task-P"])
        let step = try #require(facts["2026-11-22"]?.first { $0.id == "ph-S" })
        #expect(step.value == 0.5)
    }

    /// Checked off in Haushalt with 3.2 Kunden; the group was renamed, remapped or deleted later:
    /// the day still says what it was then. Nothing kept then: today's mapping counts.
    @Test func aFinishedTaskKeepsItsGroupAndCategoryFromThen() throws {
        var kept = done("K", "Ablage", group: "22CD", at: "2026-11-20T10:00:00+01:00")
        kept.doneContext = TheoExchange.DoneContext(groupID: "22CD", path: "Haushalt", category: "3.2", categoryTitle: "Kunden")
        let roundTrip = TheoExchange.DoneContext(raw: kept.doneContext?.raw)
        #expect(roundTrip == kept.doneContext)
        // The group is gone now (deleted): the task sits in no group, the fact keeps Haushalt.
        var orphan = kept
        orphan.groupID = nil
        let facts = try #require(TheoExchange.facts(tasks: [orphan], groups: groups, today: "2026-11-22", timeZone: vienna)["2026-11-20"])
        #expect(facts.first?.ref == "grp-22CD")
        #expect(facts.first?.refTitle == "Haushalt")
        #expect(facts.first?.thalia?.category == "3.2")
        // No category kept: the group's category now applies.
        var later = done("L", "Keller", group: "22CD", at: "2026-11-20T11:00:00+01:00")
        later.doneContext = TheoExchange.DoneContext(groupID: "22CD", path: "Haushalt")
        var mapped = groups
        mapped[2].category = "1.2"
        let laterFacts = try #require(TheoExchange.facts(tasks: [later], groups: mapped, today: "2026-11-22", timeZone: vienna)["2026-11-20"])
        #expect(laterFacts.first?.thalia?.category == "1.2")
        #expect(TheoExchange.doneContext(groupID: "91AB", groups: groups).category == "3.2")
        #expect(TheoExchange.doneContext(groupID: "91AB", groups: groups).path == "Arbeit/Kunden")
    }

    @Test func oldFinishedLinesWithoutIDsGiveTheSameDays() throws {
        // A group's whole history goes along for nesting; Theo leaves out the ID and the kept
        // place of lines finished before the window, and Thalia's days stay exactly the same.
        let context = TheoExchange.DoneContext(groupID: "91AB", path: "Arbeit/Kunden", category: "3.2", categoryTitle: "Kunden")
        let full = [
            TheoExchange.TaskRecord(id: "P", title: "Angebot", groupID: "91AB", isDone: false, completedAt: nil,
                                    estimate: 1, sortOrder: 1, indent: 0, idLabel: nil,
                                    modifiedAt: date("2026-11-20T09:00:00+01:00")),
            TheoExchange.TaskRecord(id: "O1", title: "Entwurf", groupID: "91AB", isDone: true,
                                    completedAt: date("2026-05-04T10:00:00+02:00"), estimate: 0.5, sortOrder: 2, indent: 1,
                                    idLabel: "KU-3", modifiedAt: date("2026-05-04T10:00:00+02:00"), doneContext: context),
            TheoExchange.TaskRecord(id: "R1", title: "Preise prüfen", groupID: "91AB", isDone: true,
                                    completedAt: date("2026-11-21T15:00:00+01:00"), estimate: 0.5, sortOrder: 3, indent: 1,
                                    idLabel: "KU-9", modifiedAt: date("2026-11-21T15:00:00+01:00"), doneContext: context),
            TheoExchange.TaskRecord(id: "O2", title: "Ablage", groupID: "91AB", isDone: true,
                                    completedAt: date("2026-04-10T08:00:00+02:00"), estimate: 0.25, sortOrder: 4, indent: 0,
                                    idLabel: "KU-1", modifiedAt: date("2026-04-10T08:00:00+02:00"), doneContext: context),
            TheoExchange.TaskRecord(id: "R2", title: "Belege sortieren", groupID: "91AB", isDone: true,
                                    completedAt: date("2026-11-22T11:00:00+01:00"), estimate: 1, sortOrder: 5, indent: 1,
                                    idLabel: "KU-12", modifiedAt: date("2026-11-22T11:00:00+01:00"), doneContext: context),
        ]
        // 64 days before the 22nd, as Theo's window.
        let cutoff = date("2026-09-19T00:00:00+02:00")
        let trimmed = full.map { task -> TheoExchange.TaskRecord in
            guard task.isDone, let completed = task.completedAt, completed < cutoff else { return task }
            var bare = task
            bare.idLabel = nil
            bare.doneContext = nil
            return bare
        }
        #expect(trimmed[1].idLabel == nil && trimmed[3].doneContext == nil)
        #expect(trimmed[2].idLabel == "KU-9")
        let before = TheoExchange.facts(tasks: full, groups: groups, today: "2026-11-22", timeZone: vienna, dayStartHour: 4)
        let after = TheoExchange.facts(tasks: trimmed, groups: groups, today: "2026-11-22", timeZone: vienna, dayStartHour: 4)
        #expect(!before.isEmpty)
        #expect(before == after)
        let titles = try #require(after["2026-11-22"]).compactMap(\.title)
        #expect(titles.contains("Belege sortieren (Arbeit/Kunden · KU-12)"))
        #expect(TheoExchange.dayStamps(tasks: full, groups: groups, today: "2026-11-22", timeZone: vienna)
                == TheoExchange.dayStamps(tasks: trimmed, groups: groups, today: "2026-11-22", timeZone: vienna))
    }

    @Test func switchedOffGroupsStillDeliverLikeTheDayReview() {
        let local = [
            TheoExchange.GroupRecord(id: "O", name: "Pausiert"),
            TheoExchange.GroupRecord(id: "OS", name: "Darunter", parentID: "O"),
        ]
        let tasks = [
            done("1", "a", group: "O", at: "2026-11-22T09:00:00+01:00"),
            done("2", "b", group: "OS", at: "2026-11-22T09:00:00+01:00"),
        ]
        let facts = TheoExchange.facts(tasks: tasks, groups: local, today: "2026-11-22", timeZone: vienna)
        #expect(facts["2026-11-22"]?.map(\.ref) == ["grp-O", "grp-OS"])
    }

    @Test func aSubgroupCanSayKeineUnderAMappedGroup() throws {
        let local = [
            TheoExchange.GroupRecord(id: "W", name: "Arbeit", category: "3.2", categoryTitle: "Kunden"),
            TheoExchange.GroupRecord(id: "WP", name: "Privat", parentID: "W", category: TheoExchange.noCategory),
            TheoExchange.GroupRecord(id: "WPX", name: "Darunter", parentID: "WP"),
        ]
        let tasks = [
            done("1", "a", group: "WP", at: "2026-11-22T09:00:00+01:00", estimate: 0.5),
            done("2", "b", group: "WPX", at: "2026-11-22T09:01:00+01:00"),
            done("3", "c", group: "W", at: "2026-11-22T09:02:00+01:00"),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: local, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        #expect(facts.filter { $0.ref != "grp-W" }.allSatisfy { $0.thalia == nil })
        #expect(facts.first { $0.id == "task-3" }?.thalia?.category == "3.2")
        #expect(TheoExchange.state(category: TheoExchange.noCategory, categoryTitle: nil, catalog: nil) == .none)
    }

    @Test func dayFilesAfterTodayAreEmptied() throws {
        // Finished at 00:30 in Vienna, then the device moved west: the task belongs to the day before.
        let folder = temporaryFolder()
        let task = done("T7", "Spät", group: "22CD", at: "2026-11-23T00:30:00+01:00")
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task], groups: groups, today: "2026-11-23", timeZone: vienna),
                                      source: "theo", appFolder: folder, today: "2026-11-23",
                                      now: date("2026-11-23T00:31:00+01:00"), timeZone: vienna)
        let newYork = TimeZone(identifier: "America/New_York")!
        try ThaliaExchangeWriter.sync(TheoExchange.facts(tasks: [task], groups: groups, today: "2026-11-22", timeZone: newYork),
                                      source: "theo", appFolder: folder, today: "2026-11-22",
                                      now: date("2026-11-22T19:00:00-05:00"), timeZone: newYork)
        func ids(_ day: String) throws -> [String] {
            let data = try Data(contentsOf: BinisoftExchange.dayFileURL(appFolder: folder, day: day))
            guard case .success(let read) = ExchangeReader.dayFile(data) else { return ["unreadable"] }
            return read.file.facts.map(\.id)
        }
        #expect(try ids("2026-11-23") == [])
        #expect(try ids("2026-11-22") == ["task-T7"])
    }

    @Test func factsAreInAFixedOrder() throws {
        let tasks = [
            done("B", "zwei", group: "22CD", at: "2026-11-22T09:00:00+01:00"),
            done("A", "eins", group: "91AB", at: "2026-11-22T09:00:00+01:00"),
            done("C", "früher", group: "22CD", at: "2026-11-22T08:00:00+01:00"),
        ]
        let facts = try #require(TheoExchange.facts(tasks: tasks, groups: groups, today: "2026-11-22", timeZone: vienna)["2026-11-22"])
        #expect(facts.map(\.id) == ["task-C", "task-A", "task-B"])
    }

    @Test func thePickerListsTheCatalogsCategoriesByGoal() throws {
        let data = try fixture("Thalia/exchange/catalog.json")
        guard case .success(let catalog) = ExchangeReader.catalog(data) else {
            Issue.record("fixture catalog not readable")
            return
        }
        let choices = TheoExchange.choices(catalog)
        #expect(choices.map { TheoExchange.label($0.goal) } == ["1 Gesundheit", "3 Arbeit", "5 Lesen"])
        #expect(choices.map { $0.categories.map(TheoExchange.label) } == [["1.2 Sport / Verein"], ["3.2 Kunden"], ["5 Lesen"]])
        #expect(TheoExchange.state(category: "3.2", categoryTitle: "Kunden", catalog: catalog) == .ok)
        #expect(TheoExchange.state(category: "3.2", categoryTitle: "Kundschaft", catalog: catalog) == .check)
        #expect(TheoExchange.state(category: "9.9", categoryTitle: "Weg", catalog: catalog) == .check)
        #expect(TheoExchange.state(category: "3.2", categoryTitle: "Kunden", catalog: nil) == .catalogMissing)
        #expect(TheoExchange.state(category: nil, categoryTitle: nil, catalog: catalog) == .none)
    }

    @Test func categoryKeysSortLikeThalia() {
        let keys = ["2", "1.10", "1.2", "1", "x"]
        #expect(keys.sorted(by: TheoExchange.keyOrder) == ["1", "1.2", "1.10", "2", "x"])
    }

    @Test func sourceJSONIsWrittenWhenGroupsChangeAndOtherwiseOnceADay() throws {
        let folder = temporaryFolder()
        let refs = TheoExchange.refs(groups: groups)
        let morning = date("2026-11-22T08:00:00+01:00")
        #expect(try ThaliaExchangeWriter.writeSource(refs: refs, appVersion: "1.1.0", source: "theo", app: "Theo",
                                                     appFolder: folder, now: morning, timeZone: vienna))
        #expect(try !ThaliaExchangeWriter.writeSource(refs: refs, appVersion: "1.1.0", source: "theo", app: "Theo",
                                                      appFolder: folder, now: date("2026-11-22T20:00:00+01:00"), timeZone: vienna))
        let renamed = TheoExchange.refs(groups: groups + [TheoExchange.GroupRecord(id: "N", name: "Neu")])
        #expect(try ThaliaExchangeWriter.writeSource(refs: renamed, appVersion: "1.1.0", source: "theo", app: "Theo",
                                                     appFolder: folder, now: date("2026-11-22T20:00:00+01:00"), timeZone: vienna))
        #expect(try ThaliaExchangeWriter.writeSource(refs: renamed, appVersion: "1.1.0", source: "theo", app: "Theo",
                                                     appFolder: folder, now: date("2026-11-23T08:00:00+01:00"), timeZone: vienna))
    }

    @Test func theCatalogIsFoundNextToTheosFolder() throws {
        let folder = temporaryFolder()
        #expect(ThaliaExchangeWriter.catalog(appFolder: folder) == nil)
        let thalia = folder.deletingLastPathComponent().appendingPathComponent("Thalia/exchange", isDirectory: true)
        try FileManager.default.createDirectory(at: thalia, withIntermediateDirectories: true)
        try fixture("Thalia/exchange/catalog.json").write(to: thalia.appendingPathComponent("catalog.json"))
        #expect(ThaliaExchangeWriter.catalog(appFolder: folder)?.categories.count == 3)
    }
}
