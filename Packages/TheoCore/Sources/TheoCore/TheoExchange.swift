import Foundation

/// Theo's side of the Binisoft exchange (format v1, `ExchangeFormat.swift`): what Theo tells Thalia.
///
/// - `task.done`: every finished task (subtasks and the logged copies of ongoing tasks too), on the
///   calendar day it was finished in the device's time zone.
/// - `ph`: the Power Hours of every finished task that has some, counted like the day review
///   (`PowerHours.total`): when a subtask finished the same day has its own estimate, the line above
///   it doesn't count again.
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
    public static let noGroupTitle = "Ohne Gruppe"
    /// Where a group keeps its Thalia category (its synced extras).
    public static let categoryKey = "thalia.category"
    public static let categoryTitleKey = "thalia.categoryTitle"
    /// A subgroup's explicit "Keine": no category, and none taken from the groups it sits in.
    public static let noCategory = "-"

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

        public init(id: String, title: String, groupID: String?, isDone: Bool, completedAt: Date?,
                    estimate: Double = 0, sortOrder: Double = 0, indent: Int = 0, idLabel: String? = nil,
                    modifiedAt: Date? = nil) {
            self.id = id
            self.modifiedAt = modifiedAt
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
    }

    /// The facts of the last `BinisoftExchange.keepDays` days up to `today` ("2026-11-22"), by day.
    /// Days without facts are missing from the result. `tasks`: the finished ones and every other
    /// task of their groups, so a subtask whose task isn't finished that day stands on its own (as
    /// on Today) instead of under the finished line before it.
    public static func facts(tasks: [TaskRecord], groups: [GroupRecord], today: String,
                             timeZone: TimeZone = .current) -> [String: [ExchangeFact]] {
        guard let oldest = BinisoftExchange.day(today, adding: -BinisoftExchange.keepDays) else { return [:] }
        let byID = Dictionary(groups.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Every task by section, in manual order, and the finished ones by day and section.
        var sectionsAll: [String: [TaskRecord]] = [:]
        var finished: [String: [String: Set<String>]] = [:]
        for task in tasks {
            let key = sectionKey(task, groups: byID)
            sectionsAll[key, default: []].append(task)
            if let day = factDay(task, oldest: oldest, today: today, timeZone: timeZone) {
                finished[day, default: [:]][key, default: []].insert(task.id)
            }
        }
        for key in sectionsAll.keys {
            sectionsAll[key]?.sort { ($0.sortOrder, $0.id) < ($1.sortOrder, $1.id) }
        }
        var result: [String: [ExchangeFact]] = [:]
        for (day, sections) in finished {
            var facts: [ExchangeFact] = []
            for (key, ids) in sections {
                let ref = key.isEmpty ? noGroupRef : groupRef(key)
                let refTitle = key.isEmpty ? noGroupTitle : path(of: key, in: byID)
                let thalia = key.isEmpty ? nil : hint(for: key, in: byID)
                // Nesting as the group has it, with the lines not finished that day left out.
                let all = sectionsAll[key] ?? []
                let depths = Checklist.visibleDepths(ordered: all) { ids.contains(all[$0].id) }
                let shown = all.indices.compactMap { index in depths[index].map { DayLine(task: all[index], indent: $0) } }
                let counts = PowerHours.countsOwnEstimate(shown)
                let lines = shown.map(\.task)
                for (index, task) in lines.enumerated() {
                    let at = task.completedAt.map { ExchangeDate.string($0, timeZone: timeZone) }
                    let title = factTitle(task, group: key.isEmpty ? nil : refTitle)
                    facts.append(ExchangeFact(id: "task-" + task.id, kind: ExchangeKind.taskDone.rawValue, ref: ref,
                                              refTitle: refTitle, title: title.isEmpty ? nil : title, at: at,
                                              origin: .app, thalia: thalia))
                    if counts[index] {
                        facts.append(ExchangeFact(id: "ph-" + task.id, kind: ExchangeKind.powerHours.rawValue, ref: ref,
                                                  refTitle: refTitle, title: title.isEmpty ? nil : title,
                                                  value: task.estimate, unit: "PH", at: at, origin: .app, thalia: thalia))
                    }
                }
            }
            result[day] = ordered(facts)
        }
        return result
    }

    /// For every day with facts, the newest change behind them: the latest `modifiedAt` of the
    /// day's finished tasks and of their groups (and the groups those sit in). A device that's
    /// behind (iCloud hasn't brought everything yet) knows older changes only, so its files
    /// carry older stamps and lose against complete ones in Thalia (newest stamp wins).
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

    /// Every group Bini can pick in Thalia, plus "Ohne Gruppe", for `source.json`.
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
