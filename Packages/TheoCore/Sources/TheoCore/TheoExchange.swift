import Foundation

/// Theo's side of the Binisoft exchange (format v1, `ExchangeFormat.swift`): what Theo tells Thalia.
///
/// - `task.done`: every finished task (subtasks and the logged copies of ongoing tasks too), on the
///   calendar day it was finished in the device's time zone.
/// - `ph`: the Power Hours of every finished task that has some, counted like the day review
///   (`PowerHours.total`): when a subtask (finished that day, another day or not yet) has its own
///   estimate, the line above it doesn't count again.
/// - Each fact names its group (`ref` "grp-<uuid>", `refTitle` "Work/Clients") and, when the group
///   (or, unless it chose "Keine", a group it sits in) is mapped to a Thalia category, carries `thalia`.
/// - Finished tasks of switched-off groups count too, as in the day review.
///
/// Built from plain values, so the rules run and are tested anywhere (also on Linux); the app turns
/// its synced store into these values. Never in demo or in-memory stores, never on the watch.
public enum TheoExchange {
    /// The folder in the App Group ("Theo") and, lower-cased, the source id ("theo").
    public static let appName = "Theo"
    public static let source = BinisoftExchange.sourceID(appName)
    /// Tasks without a group.
    public static let noGroupRef = "ohne-gruppe"
    /// As Theo calls it (tasks without a group are in Quick Entry).
    public static let noGroupTitle = "Quick Entry (ohne Gruppe)"
    /// Where a group keeps its Thalia category (its synced extras).
    public static let categoryKey = "thalia.category"
    public static let categoryTitleKey = "thalia.categoryTitle"
    /// A subgroup's explicit "Keine": no category, and none taken from the groups it sits in.
    public static let noCategory = "-"

    /// The switch "An Thalia liefern" (synced through iCloud's key-value store): iCloud's value
    /// wins, then this device's copy of it. With neither (a new install, or an update from a
    /// version that never stored it) it's on, but not known yet: a new device waits a moment for
    /// iCloud before it delivers, so it can't send what another device switched off.
    public static func deliverSwitch(cloud: Bool?, local: Bool?) -> (isOn: Bool, isKnown: Bool) {
        if let cloud { return (cloud, true) }
        return (local ?? true, local != nil)
    }

    /// A group as the exchange needs it.
    public struct GroupRecord: Equatable, Sendable {
        /// The group's synced id (its UUID).
        public var id: String
        public var name: String
        public var parentID: String?
        /// The Thalia category chosen for this group ("3.2"); nil or empty: none of its own (a
        /// subgroup then takes its group's); `TheoExchange.noCategory`: none at all.
        public var category: String?
        public var categoryTitle: String?
        /// When the group last changed (name, category, place), for the day files' stamp.
        public var modifiedAt: Date?

        public init(id: String, name: String, parentID: String? = nil,
                    category: String? = nil, categoryTitle: String? = nil, modifiedAt: Date? = nil) {
            self.id = id
            self.name = name
            self.parentID = parentID
            self.category = category
            self.categoryTitle = categoryTitle
            self.modifiedAt = modifiedAt
        }

        /// "Keine" chosen explicitly: no category, not even its group's.
        public var choseNone: Bool { category?.trimmingCharacters(in: .whitespaces) == noCategory }

        /// Its own Thalia category, if one is chosen.
        public var hint: ExchangeThaliaHint? {
            guard let key = category?.trimmingCharacters(in: .whitespaces), !key.isEmpty, key != noCategory else { return nil }
            let title = categoryTitle?.trimmingCharacters(in: .whitespaces)
            return ExchangeThaliaHint(category: key, categoryTitle: (title?.isEmpty ?? true) ? nil : title)
        }
    }

    /// A task as the exchange needs it: the finished ones become facts, the others (of the same
    /// groups) say how the finished ones nest.
    public struct TaskRecord: Equatable, Sendable, ChecklistItem, Estimated {
        /// The task's synced id (its UUID).
        public var id: String
        public var title: String
        /// nil: no group.
        public var groupID: String?
        public var isDone: Bool
        public var completedAt: Date?
        /// Power Hours.
        public var estimate: Double
        public var sortOrder: Double
        public var indent: Int
        /// The task's ID as Theo shows it ("SL-12", "T-57").
        public var idLabel: String?
        /// When the task last changed, for the day files' stamp.
        public var modifiedAt: Date?
        /// Where it was finished, kept from the moment it was checked off (`DoneContext`), so
        /// deleting, moving or remapping its group later doesn't rewrite past days in Thalia.
        public var doneContext: DoneContext?
        public var tieKey: String { id }

        public init(id: String, title: String, groupID: String?, isDone: Bool, completedAt: Date?,
                    estimate: Double = 0, sortOrder: Double = 0, indent: Int = 0, idLabel: String? = nil,
                    modifiedAt: Date? = nil, doneContext: DoneContext? = nil) {
            self.id = id
            self.modifiedAt = modifiedAt
            self.doneContext = doneContext
            self.title = title
            self.idLabel = idLabel
            self.groupID = groupID
            self.isDone = isDone
            self.completedAt = completedAt
            self.estimate = estimate
            self.sortOrder = sortOrder
            self.indent = indent
        }
    }

    /// A finished task's group as it was when it was checked off.
    public struct DoneContext: Equatable, Sendable, Codable {
        /// The group's id, nil: no group.
        public var groupID: String?
        /// "Arbeit/Kunden" then.
        public var path: String
        /// The Thalia category its group carried then (own or inherited), nil: none then (a
        /// category chosen later still applies, so mapping a group fixes its past days).
        public var category: String?
        public var categoryTitle: String?

        public init(groupID: String?, path: String, category: String? = nil, categoryTitle: String? = nil) {
            self.groupID = groupID
            self.path = path
            self.category = category
            self.categoryTitle = categoryTitle
        }

        /// As stored in a task's extras.
        public var raw: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return (try? encoder.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }

        public init?(raw: String?) {
            guard let raw, let data = raw.data(using: .utf8),
                  let value = try? JSONDecoder().decode(DoneContext.self, from: data) else { return nil }
            self = value
        }
    }

    /// Key in a task's synced extras.
    public static let doneContextKey = "doneCtx"

    /// The context to keep for a task checked off now in `groupID`.
    public static func doneContext(groupID: String?, groups: [GroupRecord]) -> DoneContext {
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard let groupID, byID[groupID] != nil else { return DoneContext(groupID: nil, path: noGroupTitle) }
        let hint = hint(for: groupID, in: byID)
        return DoneContext(groupID: groupID, path: path(of: groupID, in: byID), category: hint?.category,
                           categoryTitle: hint?.categoryTitle)
    }

    public static func groupRef(_ id: String) -> String { "grp-" + id }

    /// "Arbeit/Kunden": the group's name after those of the groups it sits in.
    public static func path(of id: String, in groups: [String: GroupRecord]) -> String {
        guard let group = groups[id] else { return noGroupTitle }
        var names = [displayName(group)]
        var seen: Set<String> = [id]
        var current = group
        while let parent = current.parentID, !seen.contains(parent), let next = groups[parent] {
            names.insert(displayName(next), at: 0)
            seen.insert(parent)
            current = next
        }
        return names.joined(separator: "/")
    }

    /// The Thalia category a group's facts carry: its own, else that of the nearest group it sits
    /// in, unless "Keine" was chosen on the way.
    public static func hint(for id: String, in groups: [String: GroupRecord]) -> ExchangeThaliaHint? {
        var seen: Set<String> = []
        var current = groups[id]
        while let group = current, !seen.contains(group.id) {
            if group.choseNone { return nil }
            if let hint = group.hint { return hint }
            seen.insert(group.id)
            current = group.parentID.flatMap { groups[$0] }
        }
        return nil
    }

    /// The day (in `timeZone`) a finished task counts on, if it's within the last `keepDays` days.
    static func factDay(_ task: TaskRecord, oldest: String, today: String, timeZone: TimeZone) -> String? {
        guard task.isDone, let completed = task.completedAt else { return nil }
        let day = ExchangeDate.day(completed, timeZone: timeZone)
        guard day >= oldest, day <= today else { return nil }
        return day
    }

    /// The section a task is in: its group's id, or "" for no group (or a group that's gone).
    static func sectionKey(_ task: TaskRecord, groups: [String: GroupRecord]) -> String {
        guard let groupID = task.groupID, groups[groupID] != nil else { return "" }
        return groupID
    }

    /// A finished line with the depth it has among the day's finished lines of its group.
    private struct DayLine: ChecklistItem, Estimated {
        let task: TaskRecord
        let indent: Int
        var sortOrder: Double { task.sortOrder }
        var isDone: Bool { task.isDone }
        var completedAt: Date? { task.completedAt }
        var estimate: Double { task.estimate }
        var tieKey: String { task.id }
    }

    /// The facts of the last `BinisoftExchange.keepDays` days up to `today` ("2026-11-22"), by day.
    /// Days without facts are missing from the result. `tasks`: the finished ones and every other
    /// task of their groups, so a subtask whose task isn't finished that day stands on its own (as
    /// on Today) instead of under the finished line before it.
    ///
    /// Facts go on the calendar day they were finished (Thalia's rule), but whether a line's own
    /// Power Hours count is decided per Theo day (`dayStartHour`, 4 by default in Theo), as in
    /// Theo's day review: a subtask finished at 23:30 and its task at 0:30 belong to one Theo
    /// day, so the task's estimate isn't counted a second time on the next calendar day.
    /// A task finished with a kept `doneContext` keeps the group, path and category it had then.
    public static func facts(tasks: [TaskRecord], groups: [GroupRecord], today: String,
                             timeZone: TimeZone = .current, dayStartHour: Int = 0) -> [String: [ExchangeFact]] {
        guard let oldest = BinisoftExchange.day(today, adding: -BinisoftExchange.keepDays) else { return [:] }
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let boundary = DayBoundary(startHour: dayStartHour, calendar: calendar)
        // Every task by section, in manual order; the finished ones by Theo day and section.
        var sectionsAll: [String: [TaskRecord]] = [:]
        var byTheoDay: [Date: [String: Set<String>]] = [:]
        var finished: [(task: TaskRecord, day: String, key: String)] = []
        for task in tasks {
            let key = sectionKey(task, groups: byID)
            sectionsAll[key, default: []].append(task)
            if let day = factDay(task, oldest: oldest, today: today, timeZone: timeZone), let completed = task.completedAt {
                finished.append((task, day, key))
                byTheoDay[boundary.start(of: completed), default: [:]][key, default: []].insert(task.id)
            }
        }
        for key in sectionsAll.keys {
            sectionsAll[key]?.sort { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
        }
        // Whose own Power Hours count: nesting as the group has it, with the lines not finished
        // that (Theo) day left out.
        var counting: Set<String> = []
        for sections in byTheoDay.values {
            for (key, ids) in sections {
                let all = sectionsAll[key] ?? []
                let depths = Checklist.visibleDepths(ordered: all) { ids.contains(all[$0].id) }
                let shown = all.indices.compactMap { index in depths[index].map { DayLine(task: all[index], indent: $0) } }
                for (line, counts) in zip(shown, PowerHours.countsOwnEstimate(shown)) where counts {
                    counting.insert(line.task.id)
                }
            }
        }
        // A line whose subtask has Power Hours of its own (finished on any day, or still open)
        // never counts its own: the subtasks are the plan, as in Theo's day review.
        for all in sectionsAll.values {
            let lines = all.map { DayLine(task: $0, indent: $0.indent) }
            for (line, aside) in zip(lines, PowerHours.ownEstimateSetAside(lines)) where aside {
                counting.remove(line.task.id)
            }
        }
        var result: [String: [ExchangeFact]] = [:]
        for item in finished {
            let task = item.task
            let place = factPlace(task, key: item.key, groups: byID)
            let at = task.completedAt.map { ExchangeDate.string($0, timeZone: timeZone) }
            let title = factTitle(task, group: place.ref == noGroupRef ? nil : place.refTitle)
            result[item.day, default: []].append(ExchangeFact(id: "task-" + task.id, kind: ExchangeKind.taskDone.rawValue,
                                                              ref: place.ref, refTitle: place.refTitle,
                                                              title: title.isEmpty ? nil : title, at: at,
                                                              origin: .app, thalia: place.thalia))
            if counting.contains(task.id) {
                result[item.day, default: []].append(ExchangeFact(id: "ph-" + task.id, kind: ExchangeKind.powerHours.rawValue,
                                                                  ref: place.ref, refTitle: place.refTitle,
                                                                  title: title.isEmpty ? nil : title,
                                                                  value: task.estimate, unit: "PH", at: at, origin: .app,
                                                                  thalia: place.thalia))
            }
        }
        for day in result.keys { result[day] = ordered(result[day] ?? []) }
        return result
    }

    /// The group a fact names: the one kept when the task was checked off, else its group now.
    /// A category kept then wins; none kept then takes the group's category now (so mapping a
    /// group later counts its past days too).
    static func factPlace(_ task: TaskRecord, key: String, groups byID: [String: GroupRecord])
        -> (ref: String, refTitle: String, thalia: ExchangeThaliaHint?) {
        let currentHint = key.isEmpty ? nil : hint(for: key, in: byID)
        guard let kept = task.doneContext else {
            return (key.isEmpty ? noGroupRef : groupRef(key), key.isEmpty ? noGroupTitle : path(of: key, in: byID), currentHint)
        }
        guard let groupID = kept.groupID else { return (noGroupRef, noGroupTitle, nil) }
        let keptHint = kept.category.flatMap { category -> ExchangeThaliaHint? in
            category.isEmpty || category == noCategory ? nil : ExchangeThaliaHint(category: category, categoryTitle: kept.categoryTitle)
        }
        // The group as it is now gives a category when none was kept (if the group still exists).
        let laterHint = byID[groupID] != nil ? hint(for: groupID, in: byID) : nil
        return (groupRef(groupID), kept.path.isEmpty ? noGroupTitle : kept.path, keptHint ?? laterHint)
    }

    /// For every day with facts, the newest change behind them: the latest `modifiedAt` of the
    /// day's finished tasks, of the lines nested under them and of their groups (and the groups
    /// those sit in). A device that's behind (iCloud hasn't brought everything yet) knows older
    /// changes only, so its files carry older stamps and lose against complete ones in Thalia
    /// (newest stamp wins).
    public static func dayStamps(tasks: [TaskRecord], groups: [GroupRecord], today: String,
                                 timeZone: TimeZone = .current) -> [String: Date] {
        guard let oldest = BinisoftExchange.day(today, adding: -BinisoftExchange.keepDays) else { return [:] }
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var stamps: [String: Date] = [:]
        func note(_ date: Date?, _ day: String) {
            guard let date else { return }
            stamps[day] = max(stamps[day] ?? date, date)
        }
        for task in tasks {
            guard let day = factDay(task, oldest: oldest, today: today, timeZone: timeZone) else { continue }
            note(task.modifiedAt, day)
            var seen: Set<String> = []
            var group = task.groupID.flatMap { byID[$0] }
            while let current = group, !seen.contains(current.id) {
                note(current.modifiedAt, day)
                seen.insert(current.id)
                group = current.parentID.flatMap { byID[$0] }
            }
        }
        // A line's own Power Hours can leave its day because a line in its block changed later
        // (an estimate set on a subtask, a line moved or restored under it): that change makes
        // the day newer too.
        var sections: [String: [TaskRecord]] = [:]
        for task in tasks { sections[sectionKey(task, groups: byID), default: []].append(task) }
        for all in sections.values {
            let ordered = all.sorted { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
            let depths = Checklist.depths(of: ordered)
            for index in ordered.indices {
                guard let day = factDay(ordered[index], oldest: oldest, today: today, timeZone: timeZone) else { continue }
                let end = Checklist.blockEnd(after: index, depths: depths)
                for inner in ordered[(index + 1)..<end] { note(inner.modifiedAt, day) }
            }
        }
        return stamps
    }

    /// The task a fact is about ("task-<id>", "ph-<id>").
    public static func taskID(ofFact id: String) -> String? {
        for prefix in ["task-", "ph-"] where id.hasPrefix(prefix) {
            return String(id.dropFirst(prefix.count))
        }
        return nil
    }

    /// What Thalia shows for a task: its title, then the Theo group it belonged to and its ID
    /// ("Rechnung schreiben (Arbeit/Kunden · SL-12)"), so the group is there with the task.
    public static func factTitle(_ task: TaskRecord, group: String?) -> String {
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let context = [group, task.idLabel].compactMap { $0?.isEmpty == false ? $0 : nil }
        guard !context.isEmpty else { return title }
        let suffix = "(" + context.joined(separator: " · ") + ")"
        return title.isEmpty ? suffix : title + " " + suffix
    }

    /// The fixed order of a day's facts, the same on every device: by `at`, then `id`.
    public static func ordered(_ facts: [ExchangeFact]) -> [ExchangeFact] {
        facts.sorted { ($0.at ?? "", $0.id) < ($1.at ?? "", $1.id) }
    }

    /// Every group Bini can pick in Thalia, plus Quick Entry ("Quick Entry (ohne Gruppe)"), for `source.json`.
    public static func refs(groups: [GroupRecord]) -> [ExchangeRef] {
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let refs = groups.map { ExchangeRef(id: groupRef($0.id), title: path(of: $0.id, in: byID), kind: "group") }
            .sorted { ($0.title.lowercased(), $0.id) < ($1.title.lowercased(), $1.id) }
        return refs + [ExchangeRef(id: noGroupRef, title: noGroupTitle, kind: "group")]
    }

    private static func displayName(_ group: GroupRecord) -> String {
        let trimmed = group.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }
}

// MARK: - Thalia's catalog in Theo

extension TheoExchange {
    /// One goal of Thalia's catalog with its categories, as the picker lists them.
    public struct CategoryChoices: Equatable, Sendable {
        public var goal: ExchangeCatalog.GoalEntry
        public var categories: [ExchangeCatalog.CategoryEntry]
    }

    /// The categories of the catalog (of its current segment) by goal, both in Thalia's numbering
    /// ("1.2" before "1.10"). A category whose goal isn't listed gets a goal of its own.
    public static func choices(_ catalog: ExchangeCatalog) -> [CategoryChoices] {
        let segment = catalog.segment?.id
        let categories = catalog.categories.filter { category in
            guard let segment, let own = category.segment else { return true }
            return own == segment
        }
        var goals = catalog.goals
        for category in categories where !goals.contains(where: { $0.key == category.goal }) {
            goals.append(ExchangeCatalog.GoalEntry(key: category.goal, title: ""))
        }
        return goals.sorted { keyOrder($0.key, $1.key) }.compactMap { goal in
            let own = categories.filter { $0.goal == goal.key }.sorted { keyOrder($0.key, $1.key) }
            return own.isEmpty ? nil : CategoryChoices(goal: goal, categories: own)
        }
    }

    /// "3.2 Kunden".
    public static func label(_ category: ExchangeCatalog.CategoryEntry) -> String {
        category.title.isEmpty ? category.key : category.key + " " + category.title
    }

    /// "3 Arbeit".
    public static func label(_ goal: ExchangeCatalog.GoalEntry) -> String {
        goal.title.isEmpty ? goal.key : goal.key + " " + goal.title
    }

    /// How a group's chosen category stands against the catalog on this device.
    public enum MappingState: Equatable, Sendable {
        /// Nothing chosen.
        case none
        /// Chosen and found under the same title.
        case ok
        /// Chosen, but there's no catalog on this device (Thalia wasn't opened here yet).
        case catalogMissing
        /// Chosen, but the catalog no longer has it or calls it something else.
        case check
    }

    public static func state(category: String?, categoryTitle: String?, catalog: ExchangeCatalog?) -> MappingState {
        guard let key = category?.trimmingCharacters(in: .whitespaces), !key.isEmpty, key != noCategory else { return .none }
        guard let catalog else { return .catalogMissing }
        guard let found = choices(catalog).flatMap(\.categories).first(where: { $0.key == key }) else { return .check }
        if let title = categoryTitle?.trimmingCharacters(in: .whitespaces), !title.isEmpty, title != found.title {
            return .check
        }
        return .ok
    }

    /// Thalia's numbering: "1.2" < "1.10" < "2"; anything else after, by text.
    static func keyOrder(_ a: String, _ b: String) -> Bool {
        let left = a.split(separator: ".").map { Int($0) }
        let right = b.split(separator: ".").map { Int($0) }
        for (x, y) in zip(left, right) {
            switch (x, y) {
            case let (x?, y?) where x != y: return x < y
            case (nil, _?): return false
            case (_?, nil): return true
            default: continue
            }
        }
        if left.count != right.count { return left.count < right.count }
        return a < b
    }
}
