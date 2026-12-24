import Foundation

/// What Theo's widgets and complications show: today's page in numbers and its next tasks.
/// The apps write it into the shared App Group (`<group>/Theo/widget-snapshot.json`, see
/// `WidgetSnapshotWriter`); the widget extensions only read it. The task store itself stays
/// in Theo's own container. Foundation only: this file is also built into the extensions.
///
/// It carries tomorrow's page too, which the widgets switch to when the next logical day
/// starts, so they're right in the morning even when Theo hasn't run since the evening.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// Bumped when the format changes; widgets ignore a file with another version.
    static let currentVersion = 1

    /// One task as a widget lists it.
    struct Line: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var title: String
        var due: Date?
        var dueHasTime: Bool
        /// 0 = none, 1 = "!", 2 = "!!", 3 = "!!!".
        var priority: Int
        /// The group's name; nil for Quick Entry.
        var groupName: String?
        /// The group's colour (`TheoColor` raw value, e.g. "blue" or "graphite").
        var groupColor: String?
        /// The group's SF Symbol.
        var groupSymbol: String?
        /// Its estimate in Power Hours; 0 = none.
        var powerHours: Double
        var isOngoing: Bool
        /// On this page's plan. False for what an earlier day left open and what's due without
        /// a plan (Today's carry-over strip), listed after the planned lines.
        var isPlanned: Bool
        /// Nesting on the page: 0 = top level, 1 = subtask, ...
        var depth: Int
        /// When an ongoing task was last checked off (logged; it stays open): its ring shows a
        /// check while that was on the widget's day. nil for other tasks, and in older files.
        var loggedAt: Date? = nil
        /// Open steps under it aren't listed: it, or one of its steps, is folded on Today on this
        /// device, or it is a carry-over line ("Not on today's plan"), which is listed without
        /// its steps. The widgets show the steps mark in its ring's place, as checking it off
        /// would close them unseen. nil for other lines (an ongoing task too: its ring only logs
        /// it), and in older files.
        var hidesSteps: Bool? = nil
        /// Its figure is the open total of its block (Today's "Σ"). nil for other lines and in
        /// older files.
        var sumsSteps: Bool? = nil
    }

    /// One logical day's page.
    struct Page: Codable, Equatable, Sendable {
        /// Start of the logical day (the "New day starts at" hour).
        var dayStart: Date
        /// When the next logical day starts.
        var dayEnd: Date
        /// Open tasks planned for the day (Today's count).
        var open: Int
        /// Tasks finished during the day.
        var done: Int
        /// Of those, the ones that were planned for the day (nil in older snapshots: `done`).
        var plannedDone: Int?
        /// Open tasks left from an earlier day's plan or due without a plan (Today's carry-over).
        var waiting: Int?
        /// Open planned subtasks under parents folded on Today: counted in `open`, never listed
        /// (nil in older snapshots: none).
        var folded: Int?
        var powerHoursLeft: Double
        var powerHoursDone: Double
        /// Open tasks (in groups that are on) whose deadline is before the day.
        var overdue: Int
        /// Open planned tasks ranked like Today, then the carry-over ones; at most `lineLimit`.
        var lines: [Line]
    }

    /// One day of the days ahead, for the "This Week" widget.
    struct WeekDay: Codable, Equatable, Sendable {
        /// Start of the logical day.
        var dayStart: Date
        /// Open tasks planned for the day.
        var open: Int
        /// Power Hours planned for the day (on today, with what's already done).
        var powerHours: Double
        /// Clearly more than a usual day gets done (Plan's "More than a usual day"; worked out
        /// by Theo, as the extensions don't have its rules).
        var isOver: Bool
    }

    var version: Int = WidgetSnapshot.currentVersion
    var generatedAt: Date
    var today: Page
    var tomorrow: Page
    /// The accent chosen in Settings (`AccentChoice` raw value, e.g. "theo" or "blue"); nil is
    /// Theo Blue (the standard), and what older snapshots have. The extensions can't read Theo's settings,
    /// so the widgets learn it from here.
    var accent: String? = nil
    /// How present Theo's buddy is on the device that wrote it (`BuddyPresence` raw value:
    /// "full", "compact" or "quiet"); nil is the standard, and what older snapshots and the
    /// watch have. The widgets leave the figure out when it's "quiet".
    var buddy: String? = nil
    /// Today and the days after it (one more than a week, so the widget still shows seven once
    /// the next day has begun). nil in older snapshots and on the watch, which has no such widget.
    var week: [WeekDay]? = nil
    /// The Power Hours a usual day gets done (Plan's "A usual day"); 0 until there's enough
    /// history, nil where `week` is.
    var usualPowerHours: Double? = nil

    /// The page to show at `date`: today's, tomorrow's once the next day has begun, or nil
    /// once that has passed too (Theo hasn't written anything since).
    func page(at date: Date) -> Page? {
        if date < today.dayEnd { return today }
        if date < tomorrow.dayEnd { return tomorrow }
        return nil
    }

    /// Everything but the time it was made: an unchanged snapshot isn't written again.
    func hasSameContent(as other: WidgetSnapshot) -> Bool {
        version == other.version && today == other.today && tomorrow == other.tomorrow && accent == other.accent
            && buddy == other.buddy && week == other.week && usualPowerHours == other.usualPowerHours
    }
}

// MARK: - The file in the App Group

extension WidgetSnapshot {
    /// The group is shared by several Binisoft apps, so Theo keeps its files in a folder.
    static let folderName = "Theo"
    static let fileName = "widget-snapshot.json"

    /// The App Group from Info.plist (`SharedAppGroup`, set from Config/Base.xcconfig).
    static var appGroup: String? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "SharedAppGroup") as? String,
              !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    /// nil when the App Group isn't available (unsigned simulator builds).
    static var fileURL: URL? {
        guard let group = appGroup,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else { return nil }
        return container
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// The snapshot last written, if there is one in the current format.
    static func load() -> WidgetSnapshot? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> WidgetSnapshot? {
        guard let snapshot = try? JSONDecoder().decode(WidgetSnapshot.self, from: data),
              snapshot.version == currentVersion else { return nil }
        return snapshot
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    enum WriteError: Error {
        case noAppGroup
    }

    /// Writes the file in one go (a widget never reads half of it).
    func write() throws {
        guard let url = Self.fileURL else { throw WriteError.noAppGroup }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }
}

// MARK: - Checked off in a widget

extension WidgetSnapshot {
    /// The snapshot as the widgets show it right after a task was checked off there, until
    /// Theo has written the real one: the task's line (with the subtasks listed under it)
    /// leaves the page and the counts follow. nil when no page lists the task.
    func checkingOff(_ id: UUID) -> WidgetSnapshot? {
        let todayPage = Self.page(today, checkingOff: id)
        let tomorrowPage = Self.page(tomorrow, checkingOff: id)
        guard todayPage != nil || tomorrowPage != nil else { return nil }
        var copy = self
        if let todayPage { copy.today = todayPage }
        if let tomorrowPage { copy.tomorrow = tomorrowPage }
        // "This Week" counts the day's open tasks too (its Power Hours, done and left
        // together, stay as they are).
        if var week = copy.week {
            for index in week.indices {
                if week[index].dayStart == copy.today.dayStart {
                    week[index].open = copy.today.open
                } else if week[index].dayStart == copy.tomorrow.dayStart {
                    week[index].open = copy.tomorrow.open
                }
            }
            copy.week = week
        }
        return copy
    }

    private static func page(_ page: Page, checkingOff id: UUID) -> Page? {
        guard let index = page.lines.firstIndex(where: { $0.id == id }) else { return nil }
        let line = page.lines[index]
        var end = index + 1
        while end < page.lines.count, page.lines[end].depth > line.depth, page.lines[end].isPlanned == line.isPlanned {
            end += 1
        }
        let removed = Array(page.lines[index..<end])
        var result = page
        result.lines.removeSubrange(index..<end)
        if line.isPlanned {
            result.open = max(0, page.open - removed.count)
            result.plannedDone = (page.plannedDone ?? page.done) + removed.count
        } else {
            result.waiting = max(0, (page.waiting ?? 0) - removed.count)
        }
        result.done = page.done + removed.count
        // As Theo totals them: a line's own estimate counts unless a subtask below it has one.
        var hours = 0.0
        for (offset, item) in removed.enumerated() where item.powerHours > 0 {
            let below = removed[(offset + 1)...].prefix { $0.depth > item.depth }
            if !below.contains(where: { $0.powerHours > 0 }) { hours += item.powerHours }
        }
        if line.isPlanned {
            result.powerHoursLeft = max(0, page.powerHoursLeft - hours)
        }
        result.powerHoursDone = page.powerHoursDone + hours
        return result
    }
}

// MARK: - The watch's focus timer on its face

/// A focus timer running on the watch, for the watch's Today complication: the face and the
/// Smart Stack count it down while Theo isn't on screen (the timer itself lives in the watch
/// app, `WatchFocusSession`). A file of its own in the App Group (`<group>/Theo/watch-focus.json`),
/// so the snapshot stays as it is: the watch app writes it whenever the timer starts, pauses,
/// goes on or gets more time, and removes it when the timer ends; the watch's widget extension
/// reads it. Only the watch has one.
struct FocusOnFace: Codable, Equatable, Sendable {
    var title: String
    /// When the running stretch ends.
    var end: Date
    /// The whole session's length in seconds: the ring's full circle.
    var total: TimeInterval
    /// Time left while paused; nil while it runs.
    var pausedRemaining: TimeInterval?

    static let fileName = "watch-focus.json"
    /// The watch's Today complication, reloaded whenever this file changes (`WidgetLinks.todayKind`,
    /// which the watch app doesn't see).
    static let widgetKind = "TheoToday"

    static var fileURL: URL? {
        WidgetSnapshot.fileURL?
            .deletingLastPathComponent()
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// The timer last written, if one runs or is paused.
    static func load() -> FocusOnFace? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FocusOnFace.self, from: data)
    }

    /// Writes the file in one go (the complication never reads half of it); nil removes it.
    static func write(_ focus: FocusOnFace?) {
        guard let url = fileURL else { return }
        if let focus, let data = try? JSONEncoder().encode(focus) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

#if os(iOS) || os(macOS)
/// Every group's open tasks, for the "List" widget (iPhone, iPad, Mac), which shows the group
/// chosen in Edit Widget. A file of its own in the App Group (`<group>/Theo/widget-lists.json`),
/// so Today's snapshot, which every other widget reads, stays small. Written by
/// `WidgetSnapshotWriter`, read by the widget extension, which can't open the task store.
struct WidgetLists: Codable, Equatable, Sendable {
    /// Bumped when the format changes; the widget ignores a file with another version.
    static let currentVersion = 1
    static let fileName = "widget-lists.json"
    /// The widget's kind, reloaded whenever this file changes.
    static let widgetKind = "TheoList"
    /// Groups kept, in the sidebar's order.
    static let groupLimit = 40
    /// Lines kept per group: the large widget lists as many as fit (up to 11), with one to spare.
    static let lineLimit = 12

    /// One group.
    struct Item: Codable, Equatable, Identifiable, Sendable {
        var id: UUID
        var name: String
        /// "Work › Clients" for a subgroup; the name for a top-level group.
        var path: String
        /// The group's colour (`TheoColor` raw value).
        var color: String?
        /// The group's SF Symbol.
        var symbol: String?
        /// Open tasks on the group's page: its own and those of its subgroups that are on (an
        /// ongoing task once; its finished copies aren't counted).
        var open: Int
        /// Those tasks as the page lists them (ranked, nested; the subgroups' after the
        /// group's own), at most `lineLimit`.
        var lines: [WidgetSnapshot.Line]
    }

    var version: Int = WidgetLists.currentVersion
    var generatedAt: Date
    var lists: [Item]
    /// The accent chosen in Settings, as in `WidgetSnapshot.accent`.
    var accent: String? = nil
    /// How present Theo's buddy is, as in `WidgetSnapshot.buddy`.
    var buddy: String? = nil

    func list(id: UUID) -> Item? {
        lists.first { $0.id == id }
    }

    /// Everything but the time it was made: an unchanged file isn't written again.
    func hasSameContent(as other: WidgetLists) -> Bool {
        version == other.version && lists == other.lists && accent == other.accent && buddy == other.buddy
    }

    /// The lists right after a task was checked off in a widget, until Theo has written the
    /// real ones: its line and the subtasks listed under it leave its group. An ongoing task
    /// stays, as in Theo, and shows as logged now. nil when no list shows the task.
    func checkingOff(_ id: UUID, at date: Date = Date()) -> WidgetLists? {
        var changed = false
        var copy = self
        for index in copy.lists.indices {
            let lines = copy.lists[index].lines
            guard let start = lines.firstIndex(where: { $0.id == id }) else { continue }
            // An ongoing task never finishes: Theo logs a finished copy and it stays in its group.
            if lines[start].isOngoing {
                copy.lists[index].lines[start].loggedAt = date
                changed = true
                continue
            }
            var end = start + 1
            while end < lines.count, lines[end].depth > lines[start].depth { end += 1 }
            copy.lists[index].lines.removeSubrange(start..<end)
            copy.lists[index].open = max(0, copy.lists[index].open - (end - start))
            changed = true
        }
        return changed ? copy : nil
    }

    // MARK: The file in the App Group

    static var fileURL: URL? {
        WidgetSnapshot.fileURL?
            .deletingLastPathComponent()
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// The lists last written, if there are some in the current format.
    static func load() -> WidgetLists? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> WidgetLists? {
        guard let lists = try? JSONDecoder().decode(WidgetLists.self, from: data),
              lists.version == currentVersion else { return nil }
        return lists
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// Writes the file in one go (the widget never reads half of it).
    func write() throws {
        guard let url = Self.fileURL else { throw WidgetSnapshot.WriteError.noAppGroup }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }
}

/// Tasks checked off in a Home Screen or desktop widget that Theo hasn't applied yet. A widget
/// never opens the task store (two processes on one iCloud-synced store can damage it), so its
/// button notes the task here, in the App Group (`<group>/Theo/widget-checkoffs.json`), and
/// Theo checks it off as soon as it runs: at once when it's running (it hears `notifyApp()`),
/// otherwise when it starts or comes to the front (`WidgetSnapshotWriter`). On iPhone and iPad
/// the button normally runs inside Theo itself and checks the task off right away; this queue
/// is the fallback there.
enum WidgetCheckOffs {
    struct Entry: Codable, Equatable, Sendable {
        var id: UUID
        /// When it was checked off (an ongoing task logged since isn't logged twice).
        var at: Date
    }

    /// An ongoing task stays in the widget after a tap (logged, not finished): a second tap this
    /// soon after it was logged is taken for the same one, not as another log.
    static let repeatTapWindow: TimeInterval = 15

    static let fileName = "widget-checkoffs.json"

    static var fileURL: URL? {
        WidgetSnapshot.fileURL?
            .deletingLastPathComponent()
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// A quick look (no reading) for the app's checks.
    static var hasPending: Bool {
        guard let url = fileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    static func pending() -> [Entry] {
        guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else { return [] }
        var entries: [Entry] = []
        coordinate(url, writing: false) { url in
            entries = read(url)
        }
        return entries
    }

    static func add(_ id: UUID, at date: Date = Date()) {
        guard let url = fileURL else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        coordinate(url, writing: true) { url in
            var entries = read(url).filter { $0.id != id }
            entries.append(Entry(id: id, at: date))
            write(entries, to: url)
        }
    }

    /// Takes applied entries away; the file goes once it's empty.
    static func remove(_ ids: Set<UUID>) {
        guard !ids.isEmpty, let url = fileURL, FileManager.default.fileExists(atPath: url.path) else { return }
        coordinate(url, writing: true) { url in
            write(read(url).filter { !ids.contains($0.id) }, to: url)
        }
    }

    private static func read(_ url: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }

    private static func write(_ entries: [Entry], to url: URL) {
        if entries.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else if let data = try? JSONEncoder().encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// One process at a time: the widget adds while the app takes away.
    private static func coordinate(_ url: URL, writing: Bool, _ body: (URL) -> Void) {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var error: NSError?
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &error, byAccessor: body)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &error, byAccessor: body)
        }
        if let error {
            print("Theo: widget check-offs: \(error.localizedDescription)")
        }
    }

    /// The Darwin notification a running Theo listens for. Named after the App Group, which
    /// sandboxed apps and their extensions may use for this.
    static var darwinName: String? {
        WidgetSnapshot.appGroup.map { $0 + ".theo.widget-checkoff" }
    }

    /// Tells a running Theo that something was checked off in a widget.
    static func notifyApp() {
        guard let name = darwinName else { return }
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(name as CFString),
            nil,
            nil,
            true
        )
    }
}
#endif

#if os(iOS)
/// Whether Theo's focus timer is there (focusing or on a break, paused or not), for the Focus
/// Timer control in Control Center, on the Lock Screen and the Action button
/// (`StartFocusControl`), which shows it as on or off. The timer itself is kept in Theo's own
/// settings, which the widget extension can't read, so Theo writes this small file into the App
/// Group (`<group>/Theo/focus-state.json`) whenever it changes (`FocusControlBridge`).
struct FocusControlState: Codable, Equatable, Sendable {
    static let fileName = "focus-state.json"

    var isRunning: Bool

    static var fileURL: URL? {
        WidgetSnapshot.fileURL?
            .deletingLastPathComponent()
            .appendingPathComponent(fileName, isDirectory: false)
    }

    /// What Theo last wrote; nil before it has written anything.
    static func load() -> FocusControlState? {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(FocusControlState.self, from: data)
    }

    /// Writes the file in one go (the control never reads half of it).
    func write() throws {
        guard let url = Self.fileURL else { throw WidgetSnapshot.WriteError.noAppGroup }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}
#endif
