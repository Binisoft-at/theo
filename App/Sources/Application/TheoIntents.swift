import AppIntents
import CoreSpotlight
import Foundation
import SwiftData
import SwiftUI
import TheoCore
#if os(iOS)
import UIKit
#endif

// Siri, Shortcuts, Spotlight and the Action button. The intents run inside the app and use the
// one AppModel (and container) TheoApp builds at launch, also when the system starts Theo only
// to run an intent. They never open a second container: two on the same iCloud-synced store
// can duplicate or damage synced data. Without the model they ask to open Theo instead. No
// extra target, entitlement or Info.plist key is needed; Xcode extracts the intents' metadata
// at build time. Single tasks are `TaskEntity`s and groups `GroupEntity`s: Shortcuts and Siri
// can complete, plan and open a task, add to and open a group, and Spotlight finds the open
// tasks and every group (`TaskSpotlight` keeps its index current). The answers are English or
// German (`IntentText`, App/Resources/Intents.xcstrings), and so are the names Shortcuts,
// Spotlight and Settings show (titles, descriptions, parameters: `table: "Intents"`, which keeps
// the app's own English words out of it).

// MARK: - Tasks as entities

/// One task as Shortcuts, Siri and Spotlight see it: its title, ID ("SL-3") and group path.
struct TaskEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Task", table: "Intents"))
    static let defaultQuery = TaskEntityQuery()

    let id: UUID
    let title: String
    /// "Work › Admin", or "Quick Entry".
    let groupPath: String
    /// "SL-3"; empty until the numbering pass has given it one.
    let idLabel: String
    /// Its tags, without "#".
    let tags: [String]
    /// The deadline has a time of day (for the task as text: "due tomorrow at 17:00").
    let dueHasTime: Bool
    /// Tutoring hours: the task as text says "1 WITL", as Theo shows it, not "1 PH".
    let isWITL: Bool

    // What a shortcut can read from a task ("Get Details of Task"), taken when the entity is
    // made. Fine for a shortcut; "On Today's Plan" changes with the day by itself, so it never
    // goes into `indexSignature` (nor do the Power Hours, notes, tags and link below: Spotlight
    // has what it needs in `attributeSet`).

    /// The deadline (a day alone is its midnight).
    @Property(title: LocalizedStringResource("Due", table: "Intents"))
    var due: Date?
    /// "Work › Admin", or "Quick Entry".
    @Property(title: LocalizedStringResource("Group", table: "Intents"))
    var group: String
    /// 0 = none, 1 = "!", 2 = "!!", 3 = "!!!".
    @Property(title: LocalizedStringResource("Priority", table: "Intents"))
    var priority: Int
    @Property(title: LocalizedStringResource("On Today's Plan", table: "Intents"))
    var isPlannedToday: Bool
    /// The estimate in Power Hours (0,25 by default).
    @Property(title: LocalizedStringResource("Power Hours", table: "Intents"))
    var powerHours: Double
    /// The description.
    @Property(title: LocalizedStringResource("Notes", table: "Intents"))
    var notes: String
    /// Its tags, without "#" ("bills"), for a shortcut's filter.
    @Property(title: LocalizedStringResource("Tags", table: "Intents"))
    var tagNames: [String]
    /// `theo://task/<id>`: opens the task in Theo (from a note, a calendar entry, a message).
    @Property(title: LocalizedStringResource("Link", table: "Intents"))
    var link: URL?

    init(id: UUID, title: String, groupPath: String, idLabel: String, tags: [String],
         due: Date?, priority: Int, isPlannedToday: Bool,
         dueHasTime: Bool = false, powerHours: Double = 0, notes: String = "", link: URL? = nil, isWITL: Bool = false) {
        self.id = id
        self.title = title
        self.groupPath = groupPath
        self.idLabel = idLabel
        self.tags = tags
        self.dueHasTime = dueHasTime
        self.isWITL = isWITL
        self.due = due
        self.group = groupPath
        self.priority = priority
        self.isPlannedToday = isPlannedToday
        self.powerHours = powerHours
        self.notes = notes
        self.tagNames = tags
        self.link = link
    }

    /// "SL-3 · Work › Admin".
    var subtitle: String {
        Self.subtitleText(idLabel: idLabel, groupPath: groupPath)
    }

    /// `subtitle` from its parts (Spotlight's check reads it without making an entity).
    static func subtitleText(idLabel: String, groupPath: String) -> String {
        [idLabel, groupPath].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(subtitle)")
    }

    /// What Spotlight shows and searches: the title, the ID and group (also as the place it's
    /// in), the deadline and the tags ("#bills" and "bills"). Higher priorities rank a little
    /// higher among Theo's results. Notes stay out (long text bloats the index).
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet()
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription = subtitle
        attributes.containerTitle = groupPath
        attributes.dueDate = due
        attributes.keywords = ([idLabel, groupPath] + tags.map { "#" + $0 } + tags).filter { !$0.isEmpty }
        attributes.rankingHint = NSNumber(value: Double(min(max(priority, 0), 3)) / 3)
        return attributes
    }

    /// Everything Spotlight has of the task: a change re-indexes it. (The day it's planned for
    /// isn't in it, so a new day doesn't re-index every task.)
    var indexSignature: String {
        Self.signatureText(title: title, subtitle: subtitle, due: due, tags: tags, priority: priority)
    }

    /// `indexSignature` from its parts (`TaskSpotlight` compares it without making an entity).
    static func signatureText(title: String, subtitle: String, due: Date?, tags: [String], priority: Int) -> String {
        let dueKey = due.map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return [title, subtitle, dueKey, tags.joined(separator: ","), String(priority)].joined(separator: "\n")
    }
}

extension TaskEntity {
    @MainActor
    init(_ task: TaskItem, groups: [TaskGroup], today: Date = DayBoundary.current.start(of: Date())) {
        let name = task.trimmedTitle
        var path = "Quick Entry"
        if let group = task.group, group.deletedAt == nil {
            path = GroupTree.path(of: group, in: groups)
        }
        self.init(
            id: task.uuid,
            title: name.isEmpty ? "New Task" : name,
            groupPath: path,
            idLabel: task.idLabel ?? "",
            tags: task.tags,
            due: task.dueLocal,
            priority: task.priority.rawValue,
            isPlannedToday: task.isPlanned(for: today),
            dueHasTime: task.dueHasTime,
            powerHours: task.estimate,
            notes: task.notes,
            link: TheoLink.task(task.uuid).url,
            isWITL: task.isWITL
        )
    }
}

/// A task as text, wherever a shortcut wants text of it ("Text", "Send Message", "Append to
/// Note", a model's summary): "Pay the invoice !! · due on Friday · 0,5 PH", then its notes on
/// the lines below. In the answers' language (`IntentText`).
extension TaskEntity: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (entity: TaskEntity) -> String in entity.shortcutText })
    }

    var shortcutText: String {
        var line = title
        if priority > 0 { line += " " + String(repeating: "!", count: min(priority, 3)) }
        var parts = [line]
        if let deadline = due {
            parts.append(IntentText.due(deadline, hasTime: dueHasTime, today: DayBoundary.current.start(of: Date())))
        }
        if powerHours > 0 { parts.append(PowerHours.format(powerHours, witl: isWITL)) }
        let text = IntentText.joined(parts)
        let description = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        return description.isEmpty ? text : text + "\n" + description
    }
}

/// Finds tasks by ID, by text (title, or an ID like "SL-3") and suggests today's.
struct TaskEntityQuery: EntityStringQuery {
    /// At most this many in a list to pick from.
    private static let limit = 30

    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [TaskEntity] {
        guard let app = AppModel.shared else { return [] }
        let store = app.store
        let groups = store.liveGroups()
        return identifiers.compactMap { id -> TaskEntity? in
            guard let task = store.task(id: id), task.deletedAt == nil else { return nil }
            return TaskEntity(task, groups: groups)
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [TaskEntity] {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return try await suggestedEntities() }
        guard let app = AppModel.shared else { return [] }
        let store = app.store
        let groups = store.liveGroups()
        // Only the open lines, not the whole history.
        let open = store.openTasks().filter { $0.loggedFor == nil }
        // An ID first ("SL-3", "t-57"), then the tasks the app's own search finds for the words
        // (every word, any order, accents and umlauts spelled out don't matter, tags too):
        // titles that start with what was said first, then the rest, each in page order.
        let byID = open.filter { task in
            task.idLabels.contains { $0.caseInsensitiveCompare(text) == .orderedSame }
        }
        let byTitle = open.filter { task in
            !byID.contains { $0 === task } && TaskSearch.matches(text, title: task.title, tags: task.tags)
        }
        let start = TaskSearch.fold(text)
        let first = byTitle.filter { TaskSearch.fold($0.trimmedTitle).hasPrefix(start) }
        let rest = byTitle.filter { !TaskSearch.fold($0.trimmedTitle).hasPrefix(start) }
        return (byID + first + rest).prefix(Self.limit).map { TaskEntity($0, groups: groups) }
    }

    /// Today's open plan in page order, then the other open tasks with a deadline, soonest first.
    @MainActor
    func suggestedEntities() async throws -> [TaskEntity] {
        guard let app = AppModel.shared else { return [] }
        let today = DayBoundary.current.start(of: Date())
        let store = app.store
        let groups = store.liveGroups()
        let open = store.openTasks().filter { $0.loggedFor == nil }.activeOnly(groups)
        let planned = open.filter { $0.isPlanned(for: today) }.sorted(by: Sections.pageOrder(groups))
        let dated = open
            .filter { $0.dueLocal != nil && !$0.isPlanned(for: today) }
            .sorted { ($0.dueLocal ?? .distantFuture) < ($1.dueLocal ?? .distantFuture) }
        return (planned + dated).prefix(Self.limit).map { TaskEntity($0, groups: groups, today: today) }
    }
}

// MARK: - Groups as entities

/// One group as Shortcuts, Siri and Spotlight see it: "Add a task to Work in Theo", the Group
/// in Add Task, Open Group, and the group's page in Spotlight.
struct GroupEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Group", table: "Intents"))
    static let defaultQuery = GroupEntityQuery()

    let id: UUID
    let name: String
    /// "Work › Clients"; the name alone for a group at the top level.
    let path: String
    /// The group's SF Symbol.
    let symbol: String

    var displayRepresentation: DisplayRepresentation {
        if path == name {
            return DisplayRepresentation(title: "\(name)", image: .init(systemName: symbol))
        }
        return DisplayRepresentation(title: "\(name)", subtitle: "\(path)", image: .init(systemName: symbol))
    }

    /// Spotlight finds a group by its name and the groups it sits in.
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet()
        attributes.title = name
        attributes.displayName = name
        attributes.contentDescription = path == name ? String(localized: "Group in Theo", table: "Intents") : path
        attributes.keywords = path == name ? [name] : [name, path]
        return attributes
    }

    /// Everything Spotlight has of the group: a change re-indexes it.
    var indexSignature: String {
        [name, path, symbol].joined(separator: "\n")
    }
}

extension GroupEntity {
    @MainActor
    init(_ group: TaskGroup, groups: [TaskGroup]) {
        self.init(id: group.uuid, name: group.displayName, path: GroupTree.path(of: group, in: groups), symbol: group.symbol)
    }
}

/// Finds groups by name or path, and suggests the groups that are on, in sidebar order. Siri
/// learns the suggested ones' names for "Add a task to <group> in Theo" (see
/// `TaskSpotlight`, which tells it when they change).
struct GroupEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [GroupEntity] {
        guard let app = AppModel.shared else { return [] }
        let groups = app.store.liveGroups()
        return identifiers.compactMap { id -> GroupEntity? in
            guard let group = groups.first(where: { $0.uuid == id }) else { return nil }
            return GroupEntity(group, groups: groups)
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [GroupEntity] {
        let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return try await suggestedEntities() }
        guard let app = AppModel.shared else { return [] }
        let groups = app.store.liveGroups()
        let ordered = GroupTree.ordered(groups).map { $0.group }
        // Names first ("Work"), then groups inside a match ("Work › Clients"), by the rule of the
        // app's own search (every word, any order, accents don't matter).
        let byName = ordered.filter { TaskSearch.matches(text, title: $0.displayName) }
        let byPath = ordered.filter { group in
            !byName.contains { $0 === group } && TaskSearch.matches(text, title: GroupTree.path(of: group, in: groups))
        }
        return (byName + byPath).map { GroupEntity($0, groups: groups) }
    }

    @MainActor
    func suggestedEntities() async throws -> [GroupEntity] {
        guard let app = AppModel.shared else { return [] }
        let groups = app.store.liveGroups()
        return GroupTree.ordered(groups.activeOnly).map { GroupEntity($0.group, groups: groups) }
    }
}

// MARK: - Pages

/// The pages Siri and Shortcuts can open ("Open Plan in Theo"). The names are German on a German
/// device (the Intents table); the English names, which the app shows, and other German words
/// are synonyms, so "Öffne Upcoming in Theo" and "Öffne Übersicht in Theo" find their pages too.
enum TheoPage: String, AppEnum {
    case today
    case plan
    case upcoming
    case priority
    case matrix
    case overview
    case mail
    case buddy
    case allTasks
    case history

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: LocalizedStringResource("Page", table: "Intents"))
    static let caseDisplayRepresentations: [TheoPage: DisplayRepresentation] = [
        .today: DisplayRepresentation(title: LocalizedStringResource("Today", table: "Intents"), image: .init(systemName: "sun.max.fill"), synonyms: ["Today", "Heute"]),
        .plan: DisplayRepresentation(title: LocalizedStringResource("Plan", table: "Intents"), image: .init(systemName: "calendar.badge.plus"), synonyms: ["Plan", "Planung"]),
        .upcoming: DisplayRepresentation(title: LocalizedStringResource("Upcoming", table: "Intents"), image: .init(systemName: "calendar"), synonyms: ["Upcoming", "Demnächst", "Bald"]),
        .priority: DisplayRepresentation(title: LocalizedStringResource("Priority", table: "Intents"), image: .init(systemName: "exclamationmark.3"), synonyms: ["Priority", "Priorität", "Prioritäten"]),
        .matrix: DisplayRepresentation(title: "Matrix", image: .init(systemName: "square.grid.3x3.fill"), synonyms: ["Eisenhower-Matrix"]),
        .overview: DisplayRepresentation(title: LocalizedStringResource("Overview", table: "Intents"), image: .init(systemName: "chart.pie.fill"), synonyms: ["Overview", "Überblick", "Übersicht"]),
        .mail: DisplayRepresentation(title: LocalizedStringResource("Mail", table: "Intents"), image: .init(systemName: "envelope.fill"), synonyms: ["Mail", "Mails", "E-Mail", "E-Mails", "Post"]),
        .buddy: DisplayRepresentation(title: LocalizedStringResource("Buddy", table: "Intents"), image: .init(systemName: "sparkles"), synonyms: ["Buddy", "Theo's Take", "Theos Einschätzung", "Einschätzung"]),
        .allTasks: DisplayRepresentation(title: LocalizedStringResource("All Tasks", table: "Intents"), image: .init(systemName: "tray.full.fill"), synonyms: ["All Tasks", "Alle Aufgaben"]),
        .history: DisplayRepresentation(title: LocalizedStringResource("History", table: "Intents"), image: .init(systemName: "clock.arrow.circlepath"), synonyms: ["History", "Verlauf"]),
    ]

    /// The page in the sidebar (and its `theo://` link).
    var item: SidebarItem {
        switch self {
        case .today: .today
        case .plan: .plan
        case .upcoming: .upcoming
        case .priority: .priority
        case .matrix: .matrix
        case .overview: .overview
        case .mail: .mail
        case .buddy: .buddy
        case .allTasks: .allTasks
        case .history: .history
        }
    }
}

// MARK: - Intents for one task

/// The task an intent was given, still there; or a friendly error.
@MainActor
private func theoTask(_ entity: TaskEntity, in app: AppModel) throws -> TaskItem {
    guard let task = app.store.task(id: entity.id), task.deletedAt == nil else { throw TheoIntentError.taskGone }
    return task
}

/// The task's title as an answer names it (the picked entity's when the title was cleared).
@MainActor
private func spokenTitle(_ task: TaskItem, entity: TaskEntity) -> String {
    task.trimmedTitle.isEmpty ? entity.title : task.trimmedTitle
}

/// "Complete Task": checks a task off (an ongoing one is logged and stays).
struct CompleteTaskIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Complete Task", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Checks off a task in Theo. An ongoing task is logged and stays on your list.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which task?", table: "Intents")))
    var task: TaskEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Complete \(\.$task)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = try theoModel()
        app.refreshDay()
        let item = try theoTask(task, in: app)
        let name = spokenTitle(item, entity: task)
        guard !item.isDone else {
            let message = String(localized: "“\(name)” is already done.", table: "Intents")
            return .result(dialog: "\(message)")
        }
        let ongoing = item.isOngoing
        app.store.setDone([item], true)
        app.reminders?.cancelSnooze(taskID: item.uuid)
        #if os(iOS)
        IntentBackgroundHold.begin()
        #endif
        let message = ongoing
            ? String(localized: "Logged “\(name)”. It stays on your list.", table: "Intents")
            : String(localized: "Checked off “\(name)”.", table: "Intents")
        return .result(dialog: "\(message)")
    }
}

/// "Plan Task for Today": puts a task (with its subtasks) on today's plan.
struct PlanTaskForTodayIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Plan Task for Today", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Puts a task on today's plan in Theo.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which task?", table: "Intents")))
    var task: TaskEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Plan \(\.$task) for today")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = try theoModel()
        app.refreshDay()
        let message = try PlanTaskIntent.plan(task, on: app.dayStart, app: app)
        return .result(dialog: "\(message)")
    }
}

/// "Plan Task": puts a task (with its subtasks) on the plan of any day from today on, e.g. in a
/// Sunday-evening shortcut that plans the week.
struct PlanTaskIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Plan Task", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Puts a task on the plan of a day in Theo: today or a later day.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which task?", table: "Intents")))
    var task: TaskEntity

    @Parameter(title: LocalizedStringResource("Day", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("For which day?", table: "Intents")))
    var day: Date

    static var parameterSummary: some ParameterSummary {
        Summary("Plan \(\.$task) for \(\.$day)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = try theoModel()
        app.refreshDay()
        let start = DayBoundary.current.start(ofPicked: day)
        guard start >= app.dayStart else { throw TheoIntentError.dayIsOver }
        let message = try Self.plan(task, on: start, app: app)
        return .result(dialog: "\(message)")
    }

    /// Plans the task for the logical day starting at `start` (today or later) and says so.
    @MainActor
    static func plan(_ entity: TaskEntity, on start: Date, app: AppModel) throws -> String {
        let item = try theoTask(entity, in: app)
        let name = spokenTitle(item, entity: entity)
        guard !item.isDone else {
            return String(localized: "“\(name)” is already done.", table: "Intents")
        }
        if !item.isPlanned(for: start) {
            app.store.plan([item], for: start)
            #if os(iOS)
            IntentBackgroundHold.begin()
            #endif
        }
        switch DateText.dayDelta(start, today: app.dayStart) {
        case 0:
            return String(localized: "“\(name)” is on today's plan.", table: "Intents")
        case 1:
            return String(localized: "“\(name)” is on tomorrow's plan.", table: "Intents")
        default:
            let day = IntentText.planDay(start)
            return String(localized: "“\(name)” is planned for \(day).", table: "Intents")
        }
    }
}

/// "Open Task": Theo with the task's details (Spotlight uses it for a tapped task too).
struct OpenTaskIntent: OpenIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Open Task", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Opens a task in Theo and shows its details.", table: "Intents"))

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which task?", table: "Intents")))
    var target: TaskEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let app = AppModel.shared else { return .result() }
        #if os(macOS)
        // The window (reopened when it was closed) with the task selected.
        app.openLink(WidgetLinks.task(target.id))
        #else
        app.refreshDay()
        if let task = app.store.task(id: target.id), task.deletedAt == nil {
            app.presentFromOutside(task)
        } else {
            app.go(.today)
        }
        #endif
        return .result()
    }
}

// MARK: - Pages and groups

/// "Open Page": Theo on Today, Plan, Upcoming, Priority, Matrix, Overview, Mail, Buddy, All Tasks
/// or History.
struct OpenPageIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Open Page", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Opens Theo on a page: Today, Plan, Upcoming, Priority, Matrix, Overview, Mail, Buddy, All Tasks or History.", table: "Intents"))
    static let openAppWhenRun: Bool = true

    @Parameter(title: LocalizedStringResource("Page", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which page?", table: "Intents")))
    var page: TheoPage

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$page)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        // Like the page's link (theo://plan): on the Mac also the window, reopened if closed.
        guard let app = AppModel.shared, let url = page.item.link.url else { return .result() }
        app.openLink(url)
        return .result()
    }
}

/// "Open Group": the group's page (Spotlight uses it for a tapped group too). Today when the
/// group was deleted since.
struct OpenGroupIntent: OpenIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Open Group", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Opens a group's page in Theo.", table: "Intents"))

    @Parameter(title: LocalizedStringResource("Group", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which group?", table: "Intents")))
    var target: GroupEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let app = AppModel.shared, let url = TheoLink.group(target.id).url else { return .result() }
        app.openLink(url)
        return .result()
    }
}

// MARK: - Adding tasks

/// Adds one task, understood like a line typed into the composer:
/// "Call Anna tomorrow 5pm !! @Work #calls". "@Work" in the words wins over the Group.
struct AddTaskIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Add Task", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Adds a task to Theo. Understands !!, dates, #tags, @groups, PH and repeats.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("What's the task?", table: "Intents")))
    var text: String

    /// Where it goes unless the words name a group ("@Work"); none: Quick Entry.
    @Parameter(title: LocalizedStringResource("Group", table: "Intents"))
    var group: GroupEntity?

    /// Also when it's due on a later day (otherwise it goes on today's plan unless it is).
    @Parameter(title: LocalizedStringResource("Plan for Today", table: "Intents"), default: false)
    var planForToday: Bool

    /// A deadline from a shortcut (a calendar event's start, a reminder's date); a date in the
    /// words wins. Midnight means the day alone.
    @Parameter(title: LocalizedStringResource("Due", table: "Intents"))
    var due: Date?

    /// A description from a shortcut (an event's notes, a mail's text), after one typed with
    /// " // " or brought by more lines.
    @Parameter(title: LocalizedStringResource("Notes", table: "Intents"))
    var notes: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to \(\.$group)") {
            \.$planForToday
            \.$due
            \.$notes
        }
    }

    /// The new task goes back to the shortcut, for Start Focus, Plan Task or Open Task next.
    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> & ProvidesDialog & ShowsSnippetIntent {
        let added = try Self.add(text: text, groupID: group?.id, planForToday: planForToday, due: due, notes: notes)
        // The card comes from its own intent, so it can be drawn again after its Undo.
        return .result(value: added.entity, dialog: added.dialog,
                       snippetIntent: AddedTaskSnippetIntent(taskID: added.taskID.uuidString))
    }

    /// What adding said, the task the card shows (`AddedTaskSnippetIntent`) and the task as the
    /// shortcut gets it back.
    struct Added {
        let dialog: IntentDialog
        let taskID: UUID
        let entity: TaskEntity
    }

    /// Adds the task the words describe: in the group they name ("@Work"), else in `groupID`'s
    /// (when it's still there), else in Quick Entry. Shared by Add Task and Add Task to Group.
    /// `due` and `notes` come from a shortcut's fields (Add Task only).
    @MainActor
    static func add(text: String, groupID: UUID?, planForToday: Bool,
                    due: Date? = nil, notes: String? = nil) throws -> Added {
        let app = try theoModel()
        app.refreshDay()
        let today = app.dayStart
        // Text shared from another app can run over several lines: the first one is the
        // task, the others become its description, so nothing is lost.
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard let first = lines.first else { throw TheoIntentError.nothingToAdd }
        let store = app.store
        let groups = store.liveGroups()
        let refs = groups.map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
        var entry = QuickParser.parse(first, groups: refs, now: today)
        guard !entry.title.isEmpty else { throw TheoIntentError.nothingToAdd }
        let more = lines.dropFirst().joined(separator: "\n")
        if !more.isEmpty {
            entry.notes = entry.notes.isEmpty ? more : entry.notes + "\n" + more
        }
        // The shortcut's Due, unless the words have a date: a time of day other than midnight
        // is kept, midnight means the day alone (as a typed "Friday").
        if entry.due == nil, let due {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: due)
            entry.dueHasTime = (parts.hour ?? 0) != 0 || (parts.minute ?? 0) != 0
            entry.due = entry.dueHasTime ? due : Calendar.current.startOfDay(for: due)
        }
        // The shortcut's Notes after what the words brought.
        if let extra = notes?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
            entry.notes = entry.notes.isEmpty ? extra : entry.notes + "\n" + extra
        }
        let placement = NewTaskPlacement(rawValue: UserDefaults.standard.string(forKey: Prefs.newTaskPlacement) ?? "") ?? .bottom
        // During a system Focus that shows only some groups, a task without a group goes to its
        // first group, as on Today, Plan and the menu bar panel: in Quick Entry it would be hidden
        // at once. "@Group" in the words still wins.
        let focusHome: UUID? = groupID != nil || FocusFilterState.shown(app.focusFilterShown, in: groups) == nil
            ? nil
            : FocusFilterState.chosenGroups(app.focusFilterIDs, in: groups.activeOnly).first?.uuid
        // The store gives a repeat without a date its first date (today), as everywhere else,
        // and files the task in the group the words name before `defaultGroupID`.
        let task = store.addTask(entry, defaultGroupID: groupID ?? focusHome, placement: placement)
        // As everywhere else: on today's plan unless it's due on a later day.
        // "plan Monday" in the words put it on Monday's plan already.
        if entry.plannedDay == nil, planForToday || CaptureSummary.plansToday(due: task.dueLocal, today: today) {
            store.plan([task], for: today)
        }

        #if os(iOS)
        // Siri may have started Theo in the background just for this, and iOS suspends it as
        // soon as the answer is back: keep it running a little longer, so the new task reaches
        // iCloud (the Mac shows it) and a timed task gets its reminder (scheduled a second
        // after the save). Siri answers right away.
        IntentBackgroundHold.begin()
        #endif

        return Added(dialog: dialog(for: task, groups: groups, today: today), taskID: task.uuid,
                     entity: TaskEntity(task, groups: groups, today: today))
    }

    /// Siri says "Added “Call the bank” to Work" on a screen, where the card shows the rest, and
    /// everything without one: "… · due tomorrow at 17:00 · repeats every Monday · on today's plan".
    @MainActor
    private static func dialog(for task: TaskItem, groups: [TaskGroup], today: Date) -> IntentDialog {
        let title = task.trimmedTitle
        let place = task.group.map { GroupTree.path(of: $0, in: groups) } ?? String(localized: "Quick Entry", table: "Intents")
        var parts = [String(localized: "Added “\(title)” to \(place)", table: "Intents")]
        if let due = task.dueLocal {
            parts.append(IntentText.due(due, hasTime: task.dueHasTime, today: today))
        }
        if let recurrence = task.recurrence {
            let rule = IntentText.repeats(recurrence, firstDue: task.dueLocal)
            parts.append(String(localized: "repeats \(rule)", table: "Intents"))
        }
        if task.isOngoing { parts.append(String(localized: "ongoing", table: "Intents")) }
        if task.isPlanned(for: today) {
            parts.append(String(localized: "on today's plan", table: "Intents"))
        } else if let planned = task.plannedDayLocal, planned > today {
            let day = IntentText.day(planned, hasTime: false, today: today)
            parts.append(String(localized: "planned for \(day)", table: "Intents"))
        }
        let full = IntentText.joined(parts)
        let short = String(localized: "Added “\(title)” to \(place).", table: "Intents")
        return IntentDialog(full: "\(full)", supporting: "\(short)")
    }

    /// The card: the group's symbol and colour, the title and what was read from the words, with
    /// Undo when `undoTaskID` is given, or, once `removed`, that it was taken back.
    /// (Also drawn by `SnippetGallery` for the screenshots, without Undo.)
    @MainActor
    static func snippet(for task: TaskItem, groups: [TaskGroup], today: Date,
                        undoTaskID: String? = nil, removed: Bool = false) -> AddedTaskSnippet {
        let group = task.group.flatMap { $0.deletedAt == nil ? $0 : nil }
        // In the answers' language (`IntentText`): German beside a German answer.
        var chips: [SnippetChip] = []
        if let due = task.dueLocal {
            let day = IntentText.day(due, hasTime: task.dueHasTime, today: today)
            chips.append(SnippetChip(text: IntentText.capitalizedFirst(day),
                                     symbol: "calendar", tint: WidgetStyle.dueColor(due, day: today)))
        }
        if task.isPlanned(for: today) {
            chips.append(SnippetChip(text: String(localized: "Today's plan", table: "Intents"), symbol: "sun.max.fill", tint: WidgetTint.today))
        } else if let planned = task.plannedDayLocal, planned > today {
            let day = IntentText.day(planned, hasTime: false, today: today)
            chips.append(SnippetChip(text: String(localized: "Plan: \(day)", table: "Intents"),
                                     symbol: "calendar.badge.checkmark", tint: WidgetTint.planned))
        }
        if let recurrence = task.recurrence {
            let rule = IntentText.repeats(recurrence, firstDue: task.dueLocal)
            chips.append(SnippetChip(text: IntentText.capitalizedFirst(rule), symbol: "repeat", tint: WidgetTint.planned))
        }
        if task.isOngoing {
            chips.append(SnippetChip(text: String(localized: "Ongoing", table: "Intents"), symbol: "infinity", tint: WidgetTint.ongoing))
        }
        if task.estimate > 0 {
            chips.append(SnippetChip(text: PowerHours.format(task.estimate, witl: task.isWITL),
                                     symbol: "timer", tint: WidgetTint.powerHours))
        }
        return AddedTaskSnippet(
            title: task.trimmedTitle,
            priority: task.priority.rawValue,
            place: group.map { GroupTree.path(of: $0, in: groups) } ?? String(localized: "Quick Entry", table: "Intents"),
            symbol: group?.symbol ?? "tray.and.arrow.down.fill",
            color: WidgetStyle.groupColor(group?.colorName),
            chips: chips,
            undoTaskID: undoTaskID,
            removed: removed
        )
    }
}

/// "Add a task to Work in Theo": the group is part of the phrase, so Siri only asks for the
/// task. "@Home" in the words still wins, as everywhere.
struct AddTaskToGroupIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Add Task to Group", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Adds a task to a group in Theo. Understands !!, dates, #tags, PH and repeats.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Group", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("Which group?", table: "Intents")))
    var group: GroupEntity

    @Parameter(title: LocalizedStringResource("Task", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("What's the task?", table: "Intents")))
    var text: String

    /// Also when it's due on a later day (otherwise it goes on today's plan unless it is).
    @Parameter(title: LocalizedStringResource("Plan for Today", table: "Intents"), default: false)
    var planForToday: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$text) to \(\.$group)") {
            \.$planForToday
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<TaskEntity> & ProvidesDialog & ShowsSnippetIntent {
        // Deleted since Siri learnt its name: nothing goes to Quick Entry unasked.
        guard let app = AppModel.shared else { throw TheoIntentError.notRunning }
        guard app.store.group(id: group.id) != nil else { throw TheoIntentError.groupGone }
        let added = try AddTaskIntent.add(text: text, groupID: group.id, planForToday: planForToday)
        return .result(value: added.entity, dialog: added.dialog,
                       snippetIntent: AddedTaskSnippetIntent(taskID: added.taskID.uuidString))
    }
}

/// Opens Theo with the cursor in the composer (the Action button's "Theo → Quick Entry").
struct OpenQuickEntryIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Quick Entry", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Opens Theo with the cursor in the new-task field.", table: "Intents"))
    static let openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let app = AppModel.shared else {
            // RootView asks for the composer as soon as the window is active.
            QuickActions.pendingQuickEntry = true
            return .result()
        }
        #if os(macOS)
        // Theo may be running with no window (only the menu bar icon).
        MainWindow.reopen()
        #elseif os(iOS)
        // Still on its way to the front: RootView asks again once the scene is active. Only
        // then, so a flag left behind can't pop the keyboard up on a later return to Theo.
        if UIApplication.shared.applicationState != .active {
            QuickActions.pendingQuickEntry = true
        }
        #endif
        // A new task from outside Theo is for today, not a day Today was stepped to earlier,
        // and a sheet left open closes first.
        app.commandTarget.stepToday(by: 0)
        app.commandTarget.requestQuickEntryFromOutside()
        return .result()
    }
}

// MARK: - Today

/// "7 open today · 3,5 PH left · next: Pay the invoice", read out by Siri, with Today's card
/// (the widget's ring and the next tasks, each with a check circle) on a screen.
struct TodaySummaryIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("What's Left Today", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Tells you how many tasks on today's plan are still open, the Power Hours left and what's next.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let app = try theoModel()
        app.refreshDay()
        let today = app.dayStart
        let store = app.store
        let groups = store.liveGroups()
        // Only open tasks count here (today's plan and what's left over), not the history.
        let tasks = store.openTasks()
        // What Today shows: tasks planned for today, outside switched-off groups and, during a
        // system Focus, in the groups it shows.
        let focus = app.focusFilterShown
        let live = tasks.activeOnly(groups).focusFiltered(groups, ids: focus)
        let open = live.filter { !$0.isDone && $0.isPlanned(for: today) }
        let earlier = live.filter { $0.isLeftOver(before: today) }.count

        var parts: [String] = []
        if open.isEmpty {
            parts.append(String(localized: "Nothing open on today's plan", table: "Intents"))
        } else {
            let count = open.count.formatted()
            parts.append(String(localized: "\(count) open today", table: "Intents"))
            let left = PageBuilder.estimateTotals(open).open
            if left > 0 {
                let hours = PowerHours.spokenAmount(left)
                parts.append(String(localized: "\(hours) left", table: "Intents"))
            }
        }
        // On a screen Siri says only this much: the card lists the tasks.
        let short = IntentText.joined(parts)
        if let next = Self.topRanked(open, groups: groups, today: today) {
            let title = next.trimmedTitle
            parts.append(String(localized: "next: \(title)", table: "Intents"))
        }
        // Left open on an earlier day's plan: said out loud, so nothing waits unnoticed.
        if earlier == 1 {
            parts.append(String(localized: "1 still open from an earlier day", table: "Intents"))
        } else if earlier > 1 {
            let count = earlier.formatted()
            parts.append(String(localized: "\(count) still open from earlier days", table: "Intents"))
        }
        let full = IntentText.joined(parts)
        // The card comes from its own intent, so it can be drawn again after a task on it is
        // checked off.
        return .result(dialog: IntentDialog(full: "\(full)", supporting: "\(short)"), snippetIntent: TodaySnippetIntent())
    }

    /// The open task ranked first: highest matrix score; equal scores keep page order, as in Today.
    @MainActor
    private static func topRanked(_ tasks: [TaskItem], groups: [TaskGroup], today: Date) -> TaskItem? {
        var best: TaskItem?
        var bestScore = -Double.infinity
        for task in tasks.sorted(by: Sections.pageOrder(groups)) where !task.trimmedTitle.isEmpty {
            let score = task.matrixScore(today: today)
            if score > bestScore {
                best = task
                bestScore = score
            }
        }
        return best
    }
}

/// "Get Today's Tasks": the open tasks on today's plan in Today's order (subtasks after their
/// parents), for a shortcut: a morning note, a message, or a model's summary of the day.
struct GetTodayTasksIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Get Today's Tasks", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Gives the open tasks on today's plan in Theo, in the order Today shows them.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[TaskEntity]> {
        let app = try theoModel()
        app.refreshDay()
        return .result(value: Self.planned(on: app.dayStart, group: nil, app: app))
    }

    /// The open tasks on the plan of the logical day starting at `day`, ranked as Today ranks
    /// them (as of that day) and nested by their real parents; with `group`, only those in it
    /// and its subgroups. Also for Get Planned Tasks.
    @MainActor
    static func planned(on day: Date, group: UUID?, app: AppModel) -> [TaskEntity] {
        let store = app.store
        let groups = store.liveGroups()
        let tasks = store.liveTasks()
        var onPlan = tasks.activeOnly(groups).filter { !$0.isDone && $0.loggedFor == nil && $0.isPlanned(for: day) }
        if let group {
            let ids = Set([group] + GroupTree.descendants(of: group, in: groups).map(\.uuid))
            onPlan = onPlan.filter { task in task.groupID.map { ids.contains($0) } ?? false }
        } else {
            // During a system Focus, the groups it shows, as Today and What's Left Today count
            // them (a group asked for by name is given whole).
            onPlan = onPlan.focusFiltered(groups, ids: app.focusFilterShown)
        }
        guard !onPlan.isEmpty else { return [] }
        // Ranked like Today, nested by the real parents.
        var options = PageBuilder.Options()
        options.rankDay = day
        options.fullSections = Dictionary(grouping: tasks, by: \.groupID)
        let ordered = PageBuilder.rankedRows(onPlan, options: options).compactMap { row -> TaskItem? in
            guard case .task(let task, _, _) = row, !task.isDone else { return nil }
            return task
        }
        return ordered.map { TaskEntity($0, groups: groups, today: app.dayStart) }
    }
}

/// "Get Planned Tasks": the open tasks on a day's plan (today or a later day), in Today's order,
/// optionally of one group: an evening shortcut that sends tomorrow's plan, a Sunday one that
/// lists Monday's. No App Shortcut of its own (there are ten already); Shortcuts lists it.
struct GetPlannedTasksIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Get Planned Tasks", table: "Intents")
    static let description = IntentDescription(LocalizedStringResource("Gives the open tasks on a day's plan in Theo, today or a later day, in the order Today shows them; optionally only those of one group.", table: "Intents"))
    static let openAppWhenRun: Bool = false

    @Parameter(title: LocalizedStringResource("Day", table: "Intents"), requestValueDialog: IntentDialog(LocalizedStringResource("For which day?", table: "Intents")))
    var day: Date

    /// Only the tasks in this group and its subgroups; none: every group.
    @Parameter(title: LocalizedStringResource("Group", table: "Intents"))
    var group: GroupEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Get tasks planned for \(\.$day)") {
            \.$group
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[TaskEntity]> {
        let app = try theoModel()
        app.refreshDay()
        let start = DayBoundary.current.start(ofPicked: day)
        guard start >= app.dayStart else { throw TheoIntentError.dayIsOver }
        return .result(value: GetTodayTasksIntent.planned(on: start, group: group?.id, app: app))
    }
}

// MARK: - Siri phrases

/// The phrases Siri understands and the actions Spotlight and the Shortcuts app offer
/// without any setup. Every phrase has to name the app; a phrase can name one entity or enum
/// parameter (a group, a page), never free text. The German phrases are in
/// App/Resources/AppShortcuts.xcstrings, under each shortcut's first phrase (written there with
/// `${applicationName}` and `${group}`); a phrase changed here needs its entry there changed
/// too. The short titles' German is in the Intents table. At most 10 App Shortcuts.
struct TheoShortcuts: AppShortcutsProvider {
    /// Theo's warm orange for its actions in Shortcuts and Spotlight.
    static let shortcutTileColor: ShortcutTileColor = .orange

    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddTaskIntent(),
            phrases: [
                "Add a task to \(.applicationName)",
                "New \(.applicationName) task",
                "Add to \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Add Task", table: "Intents"),
            systemImageName: "plus.circle"
        )
        AppShortcut(
            intent: AddTaskToGroupIntent(),
            phrases: [
                "Add a task to \(\.$group) in \(.applicationName)",
                "New \(\.$group) task in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Add to Group", table: "Intents"),
            systemImageName: "folder.badge.plus"
        )
        AppShortcut(
            intent: TodaySummaryIntent(),
            phrases: [
                "What's left in \(.applicationName)",
                "\(.applicationName) today",
            ],
            shortTitle: LocalizedStringResource("What's Left Today", table: "Intents"),
            systemImageName: "sun.max"
        )
        AppShortcut(
            intent: OpenQuickEntryIntent(),
            phrases: [
                "Quick entry in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Quick Entry", table: "Intents"),
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: CompleteTaskIntent(),
            phrases: [
                "Complete a task in \(.applicationName)",
                "Check off a task in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Complete Task", table: "Intents"),
            systemImageName: "checkmark.circle"
        )
        AppShortcut(
            intent: PlanTaskForTodayIntent(),
            phrases: [
                "Plan a task for today in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Plan for Today", table: "Intents"),
            systemImageName: "calendar.badge.plus"
        )
        AppShortcut(
            intent: OpenPageIntent(),
            phrases: [
                "Open \(\.$page) in \(.applicationName)",
                "Show \(\.$page) in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Open Page", table: "Intents"),
            systemImageName: "rectangle.stack"
        )
        AppShortcut(
            intent: OpenTaskIntent(),
            phrases: [
                "Open a task in \(.applicationName)",
                "Show a task in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Open Task", table: "Intents"),
            systemImageName: "arrow.up.forward.app"
        )
        AppShortcut(
            intent: StartFocusIntent(),
            phrases: [
                "Start focus in \(.applicationName)",
                "Focus with \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Start Focus", table: "Intents"),
            systemImageName: "scope"
        )
        AppShortcut(
            intent: StopFocusIntent(),
            phrases: [
                "Stop focus in \(.applicationName)",
            ],
            shortTitle: LocalizedStringResource("Stop Focus", table: "Intents"),
            systemImageName: "stop.circle"
        )
    }
}

/// What Siri or Shortcuts says when an intent can't run.
enum TheoIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// The app model isn't there (it is created when Theo launches).
    case notRunning
    case nothingToAdd
    /// The store fell back to memory: anything added would be gone after a restart.
    case storageUnavailable
    /// The task was deleted (here or on another device) since it was picked.
    case taskGone
    /// The group was deleted (here or on another device) since it was picked.
    case groupGone
    /// Plan Task was given a day before today.
    case dayIsOver

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notRunning:
            LocalizedStringResource("Open Theo once, then try again.", table: "Intents")
        case .nothingToAdd:
            LocalizedStringResource("There's no task to add. Say or type it, for example “Call Anna tomorrow at 5”.", table: "Intents")
        case .storageUnavailable:
            LocalizedStringResource("Theo couldn't open your tasks, so nothing would be kept. Open Theo to see what's wrong.", table: "Intents")
        case .taskGone:
            LocalizedStringResource("That task isn't in Theo any more.", table: "Intents")
        case .groupGone:
            LocalizedStringResource("That group isn't in Theo any more.", table: "Intents")
        case .dayIsOver:
            LocalizedStringResource("That day is over. Pick today or a later day.", table: "Intents")
        }
    }
}

/// The app's one model, or a friendly error. Never builds a second container. Also used by the
/// focus timer's intents (FocusIntents.swift).
@MainActor
func theoModel() throws -> AppModel {
    guard let app = AppModel.shared else { throw TheoIntentError.notRunning }
    if Persistence.storeKind == .memory && !Persistence.isDemo { throw TheoIntentError.storageUnavailable }
    return app
}

#if os(iOS)
/// More running time after an intent saved something (like after a reminder's banner action):
/// a few seconds for the reminder rebuild to start (it runs a second after the save and takes
/// its own time), then until iCloud has taken the change, twenty seconds at most, well inside
/// the time iOS allows. Another add within that time starts it again. Also used by the widgets'
/// check-off button (`CheckOffTaskFromWidgetIntent`).
@MainActor
enum IntentBackgroundHold {
    private static var work: UIBackgroundTaskIdentifier = .invalid
    private static var timer: Task<Void, Never>?

    static func begin() {
        if work == .invalid {
            work = UIApplication.shared.beginBackgroundTask(withName: "Theo Siri task") {
                MainActor.assumeIsolated { IntentBackgroundHold.end() }
            }
        }
        timer?.cancel()
        timer = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            _ = await AppModel.shared?.sync.waitForUpload(timeout: 17)
            guard !Task.isCancelled else { return }
            IntentBackgroundHold.end()
        }
    }

    private static func end() {
        timer?.cancel()
        timer = nil
        guard work != .invalid else { return }
        UIApplication.shared.endBackgroundTask(work)
        work = .invalid
    }
}
#endif
