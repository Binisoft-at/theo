import Foundation
import CoreData
import SwiftData
import WidgetKit
import TheoCore
#if os(macOS)
import AppKit
#endif

// MARK: - Building the snapshot from the store

extension WidgetSnapshot {
    /// Lines kept per page: the large widget lists as many as fit (up to 11), with one to spare.
    static let lineLimit = 12

    /// A title as long as a widget can ever show: a pasted page of text isn't copied into every
    /// snapshot (each widget decodes the whole file).
    static let titleLimit = 160

    /// Today's and tomorrow's page, from the same rules as Today: tasks planned for the day in
    /// groups that are on, ranked like Today's default ("Ranked") layout, then what Today's
    /// carry-over strip offers. During a system Focus only the groups it shows (`focus`, by
    /// default the Focus's groups as stored; nil: every group). Pure: reads the tasks, changes
    /// nothing. `includeWeek: false` leaves out "This Week" (the snapshot for the watch, which
    /// has no such widget).
    @MainActor
    static func build(tasks: [TaskItem], groups: [TaskGroup], focus: Set<UUID>? = FocusFilterState.groupIDs,
                      now: Date = Date(), boundary: DayBoundary = .current, includeWeek: Bool = true) -> WidgetSnapshot {
        let live = tasks.filter { $0.deletedAt == nil }
        let liveGroups = groups.filter { $0.deletedAt == nil }
        // Every live task by group, so each line nests under its real parent (as on Today).
        let sections = Dictionary(grouping: live, by: \.groupID)
        let active = live.activeOnly(liveGroups).focusFiltered(liveGroups, ids: focus)
        // Subtasks folded away on Today stay out here too (this device's choice).
        let stored = UserDefaults.standard.stringArray(forKey: Prefs.collapsedTasks) ?? []
        let folded = Set(stored.compactMap(UUID.init(uuidString:)))
        let today = boundary.start(of: now)
        let tomorrow = boundary.end(ofDayStarting: today)
        let todayPage = page(day: today, end: tomorrow, active: active, sections: sections, folded: folded)
        let tomorrowPage = page(day: tomorrow, end: boundary.end(ofDayStarting: tomorrow), active: active, sections: sections, folded: folded)
        var snapshot = WidgetSnapshot(generatedAt: now, today: todayPage, tomorrow: tomorrowPage)
        // The ring and the glow in the user's colour, as on Today.
        snapshot.accent = UserDefaults.standard.string(forKey: Prefs.accent)
        // Theo's figure on the widgets' empty and all-done states, or none when it's Quiet.
        snapshot.buddy = currentBuddy
        #if !os(watchOS)
        // "This Week" (iPhone, iPad, Mac; the watch has no such widget).
        if includeWeek {
            let usual = usualDayPowerHours(live, today: today, sections: sections, boundary: boundary)
            snapshot.usualPowerHours = usual
            snapshot.week = weekDays(from: today, pages: [todayPage, tomorrowPage], active: active, sections: sections, usual: usual, boundary: boundary)
        }
        #endif
        return snapshot
    }

    /// The buddy setting the widgets follow (`Prefs.buddyPresence`, synced like the accent):
    /// nil while it was never changed. Always nil on the watch, whose complications never show
    /// the figure, so its own snapshot and the iPhone's read the same.
    static var currentBuddy: String? {
        #if os(watchOS)
        return nil
        #else
        return UserDefaults.standard.string(forKey: Prefs.buddyPresence)
        #endif
    }

    /// Days in `week`: a week, and one more for when the next day has begun.
    static let weekLength = 8

    /// Today and the days after it: what's planned for each and whether it's clearly more than
    /// a usual day, as Plan shows them. Today's and tomorrow's figures come from their pages.
    @MainActor
    private static func weekDays(from today: Date, pages: [Page], active: [TaskItem], sections: [UUID?: [TaskItem]], usual: Double, boundary: DayBoundary) -> [WeekDay] {
        var days: [WeekDay] = []
        for offset in 0..<weekLength {
            let day = boundary.dayStart(byAdding: offset, to: today)
            let open: Int
            let hours: Double
            if let page = pages.first(where: { $0.dayStart == day }) {
                open = page.open
                hours = page.powerHoursLeft + page.powerHoursDone
            } else {
                let visible = active.filter { $0.isOnPage(of: day) }
                let totals = powerHours(visible, sections: sections)
                open = visible.filter { !$0.isDone }.count
                hours = totals.open + totals.done
            }
            // A day whose plan is done stays calm, as on Today: beyond usual and finished is done.
            days.append(WeekDay(dayStart: day, open: open, powerHours: hours, isOver: open > 0 && DayReview.isOverplanned(planned: hours, average: usual)))
        }
        return days
    }

    /// The Power Hours a usual day gets done, as Plan's "A usual day" counts them
    /// (`PlanView.usualDay`): the seven days before today, the days with something done.
    @MainActor
    private static func usualDayPowerHours(_ live: [TaskItem], today: Date, sections: [UUID?: [TaskItem]], boundary: DayBoundary) -> Double {
        let weekStart = boundary.dayStart(byAdding: -7, to: today)
        var byDay: [Date: [TaskItem]] = [:]
        for task in live where task.isDone {
            guard let finishedAt = task.completedAt, finishedAt >= weekStart, finishedAt < today else { continue }
            byDay[boundary.start(of: finishedAt), default: []].append(task)
        }
        let days = byDay.map { entry in
            DayReview.Day(start: entry.key, powerHours: powerHours(entry.value, sections: sections).done, done: entry.value.count)
        }
        return DayReview.activeAverage(days)
    }

    @MainActor
    private static func page(day: Date, end: Date, active: [TaskItem], sections: [UUID?: [TaskItem]], folded: Set<UUID>) -> Page {
        // Today's page: planned for the day and open, or finished during it.
        let visible = active.filter { $0.isOnPage(of: day) }
        let openCount = visible.filter { !$0.isDone }.count
        let totals = powerHours(visible, sections: sections)
        let openActive = active.filter { !$0.isDone }
        let overdue = openActive.filter { task in
            guard let due = task.dueLocal else { return false }
            return DateText.dayDelta(due, today: day) < 0
        }.count

        var lines: [Line] = []
        let ranked = rankedOpen(visible, sections: sections, day: day, folded: folded)
        for item in ranked.lines where lines.count < lineLimit {
            lines.append(line(for: item.task, depth: item.depth, planned: true, hours: item.hours, sums: item.sums))
        }
        // Open steps folded away on Today: the widgets offer no ring that would close them
        // unseen, neither on the line they're folded under nor on the lines that one sits under
        // (checking a task off closes its whole block). An ongoing task's ring only logs it and
        // leaves its steps open, so it keeps its ring. The carry-over lines below get the same
        // treatment, as they're listed without their steps.
        for index in lines.indices where ranked.foldedParents.contains(lines[index].id) {
            var depth = lines[index].depth + 1
            for above in stride(from: index, through: 0, by: -1) where lines[above].depth < depth {
                if !lines[above].isOngoing { lines[above].hidesSteps = true }
                depth = lines[above].depth
            }
        }
        // Today's carry-over strip: left open on an earlier day's plan, or due without a plan.
        let carry = CarryOver.compute(open: openActive, dayStart: day, sections: sections)
        var layouts: [UUID?: SectionLayout] = [:]
        for task in carry.leftOver + carry.dueUnplanned where lines.count < lineLimit {
            var entry = line(for: task, depth: 0, planned: false)
            // Listed without its steps: no ring that would close open ones unseen (an ongoing
            // task's ring only logs it).
            if !task.isOngoing {
                let layout = layouts[task.groupID] ?? SectionLayout(sections[task.groupID] ?? [task])
                layouts[task.groupID] = layout
                if layout.block(of: task).dropFirst().contains(where: { !$0.isDone && $0.loggedFor == nil }) {
                    entry.hidesSteps = true
                }
            }
            lines.append(entry)
        }
        return Page(
            dayStart: day,
            dayEnd: end,
            open: openCount,
            done: visible.count - openCount,
            // On the day's plan at any point: a finished step moved on with its open task stays.
            plannedDone: visible.filter { $0.isDone && $0.wasPlanned(on: day) }.count,
            waiting: carry.leftOver.count + carry.dueUnplanned.count,
            folded: ranked.folded,
            powerHoursLeft: totals.open,
            powerHoursDone: totals.done,
            overdue: overdue,
            lines: lines
        )
    }

    /// One task as a widget lists it (also for `WidgetLists`). `hours`: the Power Hours beside
    /// it as Today's row shows them (a parent's open total, none for its own set aside); its
    /// own estimate without. `sums`: that figure is the open total of its block (Today's "Σ").
    @MainActor
    fileprivate static func line(for task: TaskItem, depth: Int, planned: Bool, hours: Double? = nil, sums: Bool = false) -> Line {
        let group: TaskGroup? = task.groupID == nil ? nil : task.group
        let title = String(task.trimmedTitle.prefix(titleLimit))
        return Line(
            id: task.uuid,
            title: title.isEmpty ? "New Task" : title,
            due: task.dueLocal,
            dueHasTime: task.dueHasTime,
            priority: task.priority.rawValue,
            groupName: group?.displayName,
            groupColor: group?.colorName,
            groupSymbol: group?.symbol,
            powerHours: hours ?? task.estimate,
            isOngoing: task.isOngoing,
            isPlanned: planned,
            depth: depth,
            loggedAt: task.isOngoing ? task.lastDoneAt : nil,
            sumsSteps: sums ? true : nil
        )
    }

    // MARK: Today's ranking (mirrors PageBuilder.rankedRows, which only the apps have)

    private struct RankedLine {
        let task: TaskItem
        let depth: Int
        /// The Power Hours beside it, as Today's row shows them (`PowerHours.lineHours`).
        var hours: Double = 0
        /// Those are the open total of its block (Today's "Σ").
        var sums = false
    }

    /// A top-level line with the lines nested under it.
    private struct RankedBlock {
        let score: Double
        let done: Bool
        let groupOrder: Double
        let order: Double
        /// Last resort for equal everything (two groups with the same place): the same order
        /// as Today's (`PageBuilder.rankedRows`), whatever order the dictionary hands them out in.
        let tieBreak: String
        var lines: [RankedLine]
    }

    /// The open lines in Today's order: each group nested and ranked on its own (subtasks stay
    /// with their parents), then the top-level blocks merged by score, open ones first; equal
    /// scores keep group order, then manual order. `folded`: the open subtasks left out under
    /// folded parents, so "+N more" counts only lines that really didn't fit. `foldedParents`:
    /// the parents whose open subtasks are left out that way.
    @MainActor
    private static func rankedOpen(_ visible: [TaskItem], sections: [UUID?: [TaskItem]], day: Date, folded: Set<UUID>) -> (lines: [RankedLine], folded: Int, foldedParents: Set<UUID>) {
        var blocks: [RankedBlock] = []
        var hidden = 0
        var foldedParents = Set<UUID>()
        for section in Dictionary(grouping: visible, by: \.groupID).values {
            let ordered = Checklist.displayOrder(displayLines(section, sections: sections), showCompleted: true, rank: { line in
                line.task.matrixScore(today: day)
            })
            let depths = ordered.map(\.depth)
            var current: RankedBlock?
            var index = 0
            while index < ordered.count {
                let task = ordered[index].item.task
                let depth = ordered[index].depth
                let end = Checklist.blockEnd(after: index, depths: depths)
                if depth == 0 {
                    if let current { blocks.append(current) }
                    current = RankedBlock(
                        score: task.matrixScore(today: day),
                        done: task.isDone,
                        groupOrder: groupOrder(of: task),
                        order: task.sortOrder,
                        tieBreak: (task.groupID?.uuidString ?? "") + task.uuid.uuidString,
                        lines: []
                    )
                }
                // Beside it what Today's row shows: a parent's open total, else its own Power
                // Hours unless a step's set them aside (as the header's totals count them).
                // Indents relative to this line, an ongoing task's old logs left out, as on Today.
                let children: [SnapshotLine] = ordered[(index + 1)..<end]
                    .filter { $0.item.task.loggedFor == nil }
                    .map { SnapshotLine(task: $0.item.task, indent: $0.depth - depth, setAside: $0.item.setAside) }
                let setAside = ordered[index].item.setAside
                let blockOpen: Double = children.isEmpty ? 0
                    : PowerHours.total([SnapshotLine(task: task, indent: 0, setAside: setAside)] + children, where: { !$0.isDone })
                let hours = PowerHours.lineHours(blockOpen: blockOpen, ownSetAside: setAside, own: task.estimate)
                current?.lines.append(RankedLine(task: task, depth: depth, hours: hours, sums: blockOpen > 0))
                // A folded parent hides its subtasks (an ongoing task's old logs aren't subtasks).
                let hasSubtasks = ordered[(index + 1)..<end].contains { $0.item.task.loggedFor == nil }
                if hasSubtasks && folded.contains(task.uuid) {
                    let hiddenOpen = ordered[(index + 1)..<end].filter { !$0.item.task.isDone && $0.item.task.loggedFor == nil }.count
                    hidden += hiddenOpen
                    if hiddenOpen > 0 { foldedParents.insert(task.uuid) }
                    index = end
                } else {
                    index += 1
                }
            }
            if let current { blocks.append(current) }
        }
        blocks.sort { a, b in
            if a.done != b.done { return !a.done }
            if abs(a.score - b.score) > 1e-9 { return a.score > b.score }
            if a.groupOrder != b.groupOrder { return a.groupOrder < b.groupOrder }
            if a.order != b.order { return a.order < b.order }
            return a.tieBreak < b.tieBreak
        }
        // Finished lines are left out; an open line that sat under one moves up a level instead
        // of looking like a step of the line above it (as on the watch).
        var open: [RankedLine] = []
        for block in blocks {
            var ancestors: [(depth: Int, open: Bool)] = []
            for line in block.lines {
                while let last = ancestors.last, last.depth >= line.depth { ancestors.removeLast() }
                let isOpen = !line.task.isDone
                if isOpen { open.append(RankedLine(task: line.task, depth: ancestors.filter(\.open).count, hours: line.hours, sums: line.sums)) }
                ancestors.append((depth: line.depth, open: isOpen))
            }
        }
        return (open, hidden, foldedParents)
    }

    @MainActor
    private static func groupOrder(of task: TaskItem) -> Double {
        guard let group = task.group, group.deletedAt == nil else { return -.infinity }
        return group.sortOrder
    }

    /// Planned and finished Power Hours, totalled per group so nesting is read as on Today.
    @MainActor
    private static func powerHours(_ tasks: [TaskItem], sections: [UUID?: [TaskItem]]) -> (open: Double, done: Double) {
        var open = 0.0
        var done = 0.0
        for section in Dictionary(grouping: tasks, by: \.groupID).values {
            let lines = displayLines(section, sections: sections)
            open += PowerHours.total(lines, where: { !$0.isDone })
            done += PowerHours.total(lines, where: { $0.isDone })
        }
        return (open, done)
    }

    /// One group's lines with the depth Today gives them: a subtask whose parent isn't on the
    /// page stands at the top level instead of under the line before it.
    @MainActor
    private static func displayLines(_ tasks: [TaskItem], sections: [UUID?: [TaskItem]]) -> [SnapshotLine] {
        let stored = tasks.map { SnapshotLine(task: $0, indent: $0.indent) }
        guard let first = tasks.first, let full = sections[first.groupID] else { return stored }
        let sectionID = first.groupID
        guard tasks.allSatisfy({ $0.groupID == sectionID }) else { return stored }
        let ordered = full.inManualOrder()
        // A task whose subtasks have Power Hours (open or finished) doesn't count its own, as on Today.
        let aside = PowerHours.ownEstimateSetAside(ordered)
        let asideIDs = Set(ordered.indices.filter { aside[$0] }.map { ordered[$0].uuid })
        let shown = Set(tasks.map(\.uuid))
        let depths = Checklist.visibleDepths(ordered: ordered) { shown.contains(ordered[$0].uuid) }
        var placed: [UUID: Int] = [:]
        for index in ordered.indices {
            if let depth = depths[index] { placed[ordered[index].uuid] = depth }
        }
        // A line missing from the full section: keep the stored nesting rather than guess.
        guard tasks.allSatisfy({ placed[$0.uuid] != nil }) else { return stored }
        return tasks.map { SnapshotLine(task: $0, indent: placed[$0.uuid] ?? $0.indent, setAside: asideIDs.contains($0.uuid)) }
    }
}

#if os(iOS) || os(macOS)
// MARK: - The groups' lists (the "List" widget)

extension WidgetLists {
    /// Every live group in the sidebar's order (subgroups after their parent), each with the
    /// open tasks its page lists: its own, then those of its subgroups that are on, each ranked
    /// and nested as on the page. Groups switched off are listed too: the widget shows the group
    /// it was set to. Pure: reads, changes nothing.
    @MainActor
    static func build(tasks: [TaskItem], groups: [TaskGroup], now: Date = Date(), boundary: DayBoundary = .current) -> WidgetLists {
        let liveGroups = groups.filter { $0.deletedAt == nil }
        let byGroup = Dictionary(grouping: tasks.filter { $0.deletedAt == nil && $0.groupID != nil }, by: \.groupID)
        let ordered = GroupTree.ordered(liveGroups).map(\.group)
        let today = boundary.start(of: now)
        var items: [Item] = []
        for group in ordered.prefix(groupLimit) {
            // As the group's page (SmartPages): its own tasks, then each subgroup's, leaving out
            // subgroups switched off (the group itself shows, on or off).
            var members = [group]
            let inside = Set(GroupTree.descendants(of: group.uuid, in: liveGroups).map(\.uuid))
            if !inside.isEmpty {
                let offBelow = GroupTree.inactiveIDs(liveGroups.filter { $0.uuid != group.uuid })
                members += ordered.filter { inside.contains($0.uuid) && !offBelow.contains($0.uuid) }
            }
            var open = 0
            var lines: [WidgetSnapshot.Line] = []
            for member in members {
                // The whole section in its own order (finished lines too), so each open line
                // nests under its nearest open ancestor: one under a finished parent moves up a
                // level. Then ranked by importance and urgency, as on the page.
                let section = (byGroup[member.uuid] ?? []).inManualOrder()
                let depths = Checklist.visibleDepths(ordered: section) { index in
                    !section[index].isDone && section[index].loggedFor == nil
                }
                let openLines: [SnapshotLine] = section.indices.compactMap { index in
                    depths[index].map { SnapshotLine(task: section[index], indent: $0) }
                }
                let ranked = Checklist.displayOrder(openLines, showCompleted: false, rank: { line in
                    line.task.matrixScore(today: today)
                })
                for entry in ranked {
                    open += 1
                    if lines.count < lineLimit {
                        lines.append(WidgetSnapshot.line(for: entry.item.task, depth: min(entry.depth, 2), planned: true))
                    }
                }
            }
            items.append(Item(
                id: group.uuid,
                name: group.displayName,
                path: GroupTree.path(of: group, in: liveGroups),
                color: group.colorName,
                symbol: group.symbol,
                open: open,
                lines: lines
            ))
        }
        var result = WidgetLists(generatedAt: now, lists: items)
        result.accent = UserDefaults.standard.string(forKey: Prefs.accent)
        result.buddy = WidgetSnapshot.currentBuddy
        return result
    }
}
#endif

/// A task with the indent it has on the page.
private struct SnapshotLine: ChecklistItem, Estimated {
    let task: TaskItem
    let indent: Int
    /// Its own Power Hours don't count: a subtask has some (`PowerHours.ownEstimateSetAside`).
    var setAside = false

    var sortOrder: Double { task.sortOrder }
    var isDone: Bool { task.isDone }
    var completedAt: Date? { task.completedAt }
    var estimate: Double { setAside ? 0 : task.estimate }
    var tieKey: String { task.uuid.uuidString }
}

// MARK: - Writing it

/// What the widgets show besides the tasks: "New day starts at", the subtasks folded on this
/// device, the accent, the buddy setting and the groups a system Focus shows. Compared as
/// stored (no sorting), so the check that runs on every change of any setting stays cheap.
private struct WidgetSettingsInputs: Equatable {
    var startHour: Int
    var folded: [String]
    var accent: String?
    /// Theo's figure on the widgets, or none (`WidgetSnapshot.buddy`).
    var buddy: String?
    /// The groups a system Focus shows (`FocusFilterState`): the widgets follow a Focus.
    var focusGroups: [String]

    static var current: WidgetSettingsInputs {
        let defaults = UserDefaults.standard
        return WidgetSettingsInputs(
            startHour: DayBoundary.storedStartHour,
            folded: defaults.stringArray(forKey: Prefs.collapsedTasks) ?? [],
            accent: defaults.string(forKey: Prefs.accent),
            buddy: WidgetSnapshot.currentBuddy,
            focusGroups: defaults.stringArray(forKey: FocusFilterState.key) ?? []
        )
    }
}

/// Keeps the widgets' snapshot current: rebuilt once saves (here or synced from another
/// device) have settled (`StoreSettled`), when the day-start setting, the folded subtasks, the
/// accent or a Focus's groups change, when the next logical day starts, when the time zone
/// changes and (on the Mac) when it wakes. It's written only when something the widgets show
/// changed, and then the
/// widgets reload. The iPhone/iPad/Mac app starts it through `WidgetBridge`, the watch app in
/// `TheoWatchApp`; both also call it when they come to the front or leave.
///
/// It reads only what Today reads: open tasks and those finished in the last two weeks, not the
/// whole history.
///
/// On iPhone, iPad and Mac it also checks off what was checked off in a widget meanwhile
/// (`WidgetCheckOffs`) before every build, and as soon as a widget says so.
@MainActor
final class WidgetSnapshotWriter {
    /// Post this to have the snapshot rebuilt and written right away (a widget's check-off that
    /// ran inside the app: the widget reloads as soon as the intent returns).
    static let refreshRequest = Notification.Name("TheoWidgetSnapshotRefresh")

    /// Told after a snapshot built here was written: the iPhone hands it on to the watch's face
    /// (`PhoneWatchLink`); the watch notes that its face shows its own again (`WatchPhoneLink`).
    static var didWrite: (@MainActor (WidgetSnapshot) -> Void)?

    /// Asked before a snapshot built here is written; true leaves the file as it is. The watch
    /// keeps what the iPhone sent while it knows more than the watch's own copy of the tasks
    /// (`WatchPhoneLink`), so a stale rebuild never replaces it.
    static var shouldYield: (@MainActor (WidgetSnapshot) -> Bool)?

    /// The groups the pages show during a Focus, "Show All" included: the iPhone/iPad/Mac app
    /// hands in `AppModel.focusFilterShown` (`WidgetBridge`), so the widgets list what Today
    /// lists. nil (the watch): the Focus's groups as stored.
    static var focusGroups: (@MainActor () -> Set<UUID>?)?

    /// How long a burst of saves gets to settle before a rebuild. Longer on the watch: its
    /// complications aren't visible while Theo is open there, and it writes anyway as it goes
    /// to the background (`flushIfPending()`).
    private static var settleDelay: Double {
        #if os(watchOS)
        return 10
        #else
        return 2
        #endif
    }

    private let container: ModelContainer
    private var pending: Task<Void, Never>?
    private var dayChange: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// What the widgets have (read back from the file at launch), so nothing is written twice.
    private var written: WidgetSnapshot?
    #if os(iOS) || os(macOS)
    /// The groups' lists the "List" widget has, likewise.
    private var writtenLists: WidgetLists?
    #endif
    /// The settings the last build used; a change rebuilds.
    private var appliedSettings: WidgetSettingsInputs
    /// When an iCloud account switch was last announced (`StoreReset`), and how long after it
    /// an empty store still means the old account's tasks have left (not a new device).
    private var accountResetAt: Date?
    private static let accountResetWindow: TimeInterval = 15 * 60
    #if os(macOS)
    /// The Mac looks for widget check-offs now and then, in case their signal didn't arrive.
    private var checkOffPoll: Task<Void, Never>?
    /// When this Theo started or the Mac last woke, and whether iCloud has delivered since. The
    /// Mac's desktop widgets note a check-off while Theo is quit, and nothing reaches iCloud
    /// until Theo runs; out of sleep the store may be hours old too. A check-off is applied once
    /// the first delivery is in (at most 45 seconds after the start or the wake,
    /// `WidgetCheckOffWait`), so a task logged or finished on another device meanwhile isn't
    /// checked off a second time.
    private var launchedAt = Date()
    private var importedSinceLaunch = false
    #endif

    init(container: ModelContainer) {
        self.container = container
        written = WidgetSnapshot.load()
        #if os(iOS) || os(macOS)
        writtenLists = WidgetLists.load()
        #endif
        appliedSettings = WidgetSettingsInputs.current
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: WidgetSnapshotWriter.refreshRequest, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.writeNow() }
        })
        // Signed out of iCloud or into another account: the old account's tasks don't stay on
        // the widgets.
        observers.append(center.addObserver(forName: StoreReset.notification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearIfEmpty() }
        })
        #if os(iOS) || os(macOS)
        listenForWidgetCheckOffs()
        #endif
        #if os(macOS)
        observers.append(CloudImports.observe(in: container) { [weak self] in self?.importFinished() })
        #endif
        // Every save of Theo's store, from any part of the app (lists, the Mac's Quick Add
        // panel, Siri and Shortcuts, notification actions, which change nothing on screen, so
        // activation alone wouldn't catch them), and every iCloud import
        // (`CloudImports`), once they've settled (`StoreSettled`, together with Spotlight,
        // reminders and the rest). Not the tour's practice store.
        observers.append(StoreSettled.observe(.widgets, in: container) { [weak self] _ in self?.storeSettled() })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.appliedSettings != WidgetSettingsInputs.current else { return }
                self.scheduleSoon()
            }
        })
        // Travel (the days begin at another moment) and midnight, which a sleeping timer can
        // miss.
        for name in [Notification.Name.NSSystemTimeZoneDidChange, Notification.Name.NSCalendarDayChanged] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSoon(after: 1) }
            })
        }
        #if os(macOS)
        // A Mac that slept past the start of the new day shows it as soon as it wakes. A widget's
        // check-off waits for iCloud's next delivery again, as at the start (`launchedAt`).
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.launchedAt = Date()
                self.importedSinceLaunch = false
                self.scheduleSoon(after: 2)
            }
        })
        #endif
        #if os(watchOS)
        // The watch launches often: today's snapshot already on disk is kept.
        refreshIfStale()
        #else
        scheduleSoon()
        #endif
    }

    /// What's on disk still describes the current day, with today's settings.
    private var isWrittenCurrent: Bool {
        guard let written else { return false }
        let now = Date()
        return written.today.dayEnd > now
            && written.today.dayStart == DayBoundary.current.start(of: now)
            && written.accent == UserDefaults.standard.string(forKey: Prefs.accent)
            && written.buddy == WidgetSnapshot.currentBuddy
    }

    /// Coming back to the front (the watch on every wrist raise): saves and imports already
    /// schedule a rebuild, so only a new day (or no snapshot yet) needs one here.
    func refreshIfStale() {
        guard pending == nil, !isWrittenCurrent else { return }
        scheduleSoon(after: 0.5)
    }

    /// Writes now only if a rebuild is waiting (a save or an import that hasn't settled yet,
    /// here or in `StoreSettled`) or what's on disk is out of date (a new day). The watch calls
    /// it as it goes to the background and after a background wake that brought nothing,
    /// instead of rebuilding every time.
    func flushIfPending() {
        guard pending != nil || StoreSettled.isSettling(container) || !isWrittenCurrent else { return }
        writeNow()
    }

    /// Saves and imports have settled: rebuilt now; on the watch after its longer pause (its
    /// complications aren't visible while Theo is open there).
    private func storeSettled() {
        #if os(watchOS)
        scheduleSoon()
        #else
        writeNow()
        #endif
    }

    /// Rebuilds once a burst of saves has settled (by default 2 seconds, on the watch 10).
    func scheduleSoon(after seconds: Double? = nil) {
        let delay = seconds ?? Self.settleDelay
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    /// Rebuilds right away, e.g. as Theo goes to the background (it may be suspended next).
    func writeNow() {
        pending?.cancel()
        pending = nil
        #if os(macOS)
        // A widget's check-off from while Theo was quit waits for iCloud's first delivery (see
        // `launchedAt`). Nothing is written meanwhile: the widgets keep the extension's own
        // edit, which a snapshot of the store as it is would undo.
        if WidgetCheckOffWait.waits(hasPending: WidgetCheckOffs.hasPending, syncs: Persistence.storeKind == .cloud,
                                    imported: importedSinceLaunch, since: launchedAt, now: Date()) {
            scheduleSoon(after: 3)
            return
        }
        #endif
        #if os(iOS) || os(macOS)
        applyWidgetCheckOffs()
        #endif
        appliedSettings = WidgetSettingsInputs.current
        let store = TaskStore(context: container.mainContext)
        let tasks = pageTasks()
        let groups = store.liveGroups()
        // An empty store is a new or reinstalled device before iCloud has delivered anything:
        // the widgets keep what they show instead of "Nothing planned". Not for a while after an
        // account switch: then the old account's tasks have left, also when iCloud took them
        // away only after `clearIfEmpty()` looked.
        if tasks.isEmpty && groups.isEmpty && !hasAnyTask() {
            if let accountResetAt, Date().timeIntervalSince(accountResetAt) < Self.accountResetWindow {
                removeFiles()
            }
            return
        }
        let focus: Set<UUID>?
        if let hook = Self.focusGroups { focus = hook() } else { focus = FocusFilterState.groupIDs }
        let snapshot = WidgetSnapshot.build(tasks: tasks, groups: groups, focus: focus)
        refreshAtNextDay(snapshot.today.dayEnd)
        #if os(iOS) || os(macOS)
        writeLists(tasks: tasks, groups: groups)
        #endif
        if let written, written.hasSameContent(as: snapshot) {
            #if os(iOS)
            // The widgets' day can stay the same during a Focus while another group changed: the
            // watch, which shows every group, still hears of it (`PhoneWatchLink.send` drops repeats).
            if focus != nil, let didWrite = Self.didWrite {
                didWrite(WidgetSnapshot.build(tasks: tasks, groups: groups, focus: nil, includeWeek: false))
            }
            #endif
            return
        }
        if let shouldYield = Self.shouldYield, shouldYield(snapshot) { return }
        let dayStartMoved = written.map { $0.today.dayStart != snapshot.today.dayStart } ?? false
        do {
            try snapshot.write()
            written = snapshot
            Self.reloadSnapshotWidgets()
            #if os(iOS) || os(macOS)
            // The List widget reads the day's start from here ("New day starts at"), its tasks
            // from its own file: a new start has to reach it too.
            if dayStartMoved { WidgetCenter.shared.reloadTimelines(ofKind: WidgetLists.widgetKind) }
            #endif
            // The watch follows no Focus (its own snapshot shows every group): it gets the
            // whole day, so its face doesn't switch between the two.
            if let didWrite = Self.didWrite {
                didWrite(focus == nil ? snapshot : WidgetSnapshot.build(tasks: tasks, groups: groups, focus: nil, includeWeek: false))
            }
        } catch {
            print("Theo: widget snapshot not written: \(error)")
        }
    }

    /// Writes a snapshot made elsewhere (on the watch: the one the iPhone just sent) and reloads
    /// the widgets; from then on it's what new builds are compared with. Returns false when
    /// nothing was written: the file already says the same, or it couldn't be written.
    @discardableResult
    func writeReceived(_ snapshot: WidgetSnapshot) -> Bool {
        if let written, written.hasSameContent(as: snapshot) { return false }
        do {
            try snapshot.write()
            written = snapshot
            Self.reloadSnapshotWidgets()
            return true
        } catch {
            print("Theo: received widget snapshot not written: \(error)")
            return false
        }
    }

    /// Reloads the widgets that read the snapshot. On iPhone, iPad and Mac only those, by kind:
    /// the "List" widget reads its own file and is reloaded when that changes (`writeLists`),
    /// so every configured List widget isn't redrawn for nothing (each reload also counts
    /// against the widgets' daily allowance). The watch has only snapshot widgets.
    private static func reloadSnapshotWidgets() {
        #if os(watchOS)
        WidgetCenter.shared.reloadAllTimelines()
        #else
        for kind in [WidgetLinks.todayKind, WidgetLinks.powerHoursKind, WidgetLinks.weekKind] {
            WidgetCenter.shared.reloadTimelines(ofKind: kind)
        }
        #endif
    }

    /// After the iCloud account changed (`StoreReset`): an empty store means the old account's
    /// tasks have left this device, so the widgets go back to "Open Theo" instead of listing
    /// them; otherwise they're rebuilt from what's there now. (A new or reinstalled device is
    /// empty before its first delivery too, but no switch is announced then: its widgets keep
    /// what they show, see `writeNow()`.)
    func clearIfEmpty() {
        accountResetAt = Date()
        let store = TaskStore(context: container.mainContext)
        guard store.liveGroups().isEmpty, !hasAnyTask() else {
            writeNow()
            return
        }
        pending?.cancel()
        pending = nil
        removeFiles()
    }

    /// Deletes the widgets' files, so they show "Open Theo"; reloads them only when there was
    /// something to delete.
    private func removeFiles() {
        var files = [WidgetSnapshot.fileURL]
        #if os(iOS) || os(macOS)
        files.append(WidgetLists.fileURL)
        writtenLists = nil
        #endif
        written = nil
        let manager = FileManager.default
        let existing = files.compactMap { $0 }.filter { manager.fileExists(atPath: $0.path) }
        for url in existing {
            try? manager.removeItem(at: url)
        }
        if !existing.isEmpty { WidgetCenter.shared.reloadAllTimelines() }
    }

    #if os(iOS) || os(macOS)
    /// The "List" widget's file, written (and that widget reloaded) only when a group's open
    /// tasks, a name, colour or symbol, or the accent changed.
    private func writeLists(tasks: [TaskItem], groups: [TaskGroup]) {
        let lists = WidgetLists.build(tasks: tasks, groups: groups)
        if let writtenLists, writtenLists.hasSameContent(as: lists) { return }
        do {
            try lists.write()
            writtenLists = lists
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetLists.widgetKind)
        } catch {
            print("Theo: widget lists not written: \(error)")
        }
    }
    #endif

    /// What Today reads (TodayView): the open tasks and those finished in the last two weeks.
    /// Enough for today's and tomorrow's page, the carry-over and the nesting, and it doesn't
    /// grow with years of finished tasks.
    private func pageTasks() -> [TaskItem] {
        let boundary = DayBoundary.current
        let since = boundary.dayStart(byAdding: -14, to: boundary.start(of: Date()))
        let past = Date.distantPast
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { task in
            task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
        }, sortBy: [SortDescriptor(\TaskItem.sortOrder)])
        return (try? container.mainContext.fetch(descriptor)) ?? []
    }

    /// Any task at all, also one finished long ago (only asked when the window is empty).
    private func hasAnyTask() -> Bool {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil })
        descriptor.fetchLimit = 1
        return ((try? container.mainContext.fetchCount(descriptor)) ?? 0) > 0
    }

    /// A Mac (or an iPhone that keeps Theo running) sees the new day without being touched.
    private func refreshAtNextDay(_ dayEnd: Date) {
        dayChange?.cancel()
        let seconds = max(60, dayEnd.timeIntervalSinceNow + 5)
        dayChange = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    #if os(iOS) || os(macOS)
    // MARK: Checked off in a widget

    /// Checks off what a widget noted (only Theo itself opens the store). An ongoing task
    /// logged since then (or just before: a second tap), here or on another device, isn't logged
    /// twice; a task finished or deleted meanwhile is left alone.
    private func applyWidgetCheckOffs() {
        let entries = WidgetCheckOffs.pending()
        guard !entries.isEmpty else { return }
        let store = TaskStore(context: container.mainContext)
        // Each at the moment it was checked off in the widget (History and the day it counts
        // for), not when Theo got to it.
        store.withoutUndo {
            for entry in entries.sorted(by: { $0.at < $1.at }) {
                guard let task = store.task(id: entry.id), task.deletedAt == nil, !task.isDone else { continue }
                if task.isOngoing, let last = task.lastDoneAt,
                   last >= entry.at.addingTimeInterval(-WidgetCheckOffs.repeatTapWindow) { continue }
                store.setDone([task], true, at: entry.at)
            }
        }
        WidgetCheckOffs.remove(Set(entries.map(\.id)))
        // The widget already changed the files itself: write the real ones in any case.
        written = nil
        writtenLists = nil
    }

    #if os(macOS)
    /// An iCloud import finished. The first since the start or the wake ends the wait for a
    /// widget's check-offs (`launchedAt`) a second later, once it's merged into the main
    /// context, so no poll or activation in between checks one off on the tasks as they were.
    private func importFinished() {
        guard !importedSinceLaunch else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self, !self.importedSinceLaunch else { return }
            self.importedSinceLaunch = true
            if WidgetCheckOffs.hasPending { self.scheduleSoon(after: 0) }
        }
    }
    #endif

    /// A widget's check-off reaches a running Theo at once (a Darwin notification, which works
    /// across the app and its extension), and the Mac also looks every half minute.
    private func listenForWidgetCheckOffs() {
        guard let name = WidgetCheckOffs.darwinName else { return }
        // The writer lives as long as the app: the pointer stays valid.
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            theoWidgetCheckOffSignal,
            name as CFString,
            nil,
            .deliverImmediately
        )
        #if os(macOS)
        checkOffPoll = Task { [weak self] in
            while !Task.isCancelled {
                // With leeway, so the Mac can group this wakeup with others.
                try? await Task.sleep(for: .seconds(30), tolerance: .seconds(3))
                guard let self else { return }
                if WidgetCheckOffs.hasPending { self.scheduleSoon(after: 0) }
            }
        }
        #endif
    }
    #endif
}

#if os(iOS) || os(macOS)
/// The Darwin notification's callback: a plain function, as C calls it (a closure written in
/// the writer would belong to the main actor). Hands over to the writer on the main thread.
private func theoWidgetCheckOffSignal(
    _ center: CFNotificationCenter?,
    _ observer: UnsafeMutableRawPointer?,
    _ name: CFNotificationName?,
    _ object: UnsafeRawPointer?,
    _ userInfo: CFDictionary?
) {
    guard let observer else { return }
    let writer = Unmanaged<WidgetSnapshotWriter>.fromOpaque(observer).takeUnretainedValue()
    Task { @MainActor in
        writer.scheduleSoon(after: 0.2)
    }
}
#endif

/// iCloud brought other devices' changes (an import that finished). Unlike
/// `.NSPersistentStoreRemoteChange`, which also fires for this app's own saves and iCloud's
/// bookkeeping after them, so whatever follows saves would run twice.
enum CloudImports {
    /// Every import that finished, also one that brought nothing.
    static func observe(_ action: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil,
                                               queue: .main) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            MainActor.assumeIsolated { action() }
        }
    }

    /// Every finished import into `container`'s store, for the followers of the store (task
    /// numbers and repairs, widgets, Spotlight, reminders, the calendar and Thalia). Kept as its
    /// own entry so a later, device-tested check of whether an import brought anything has one
    /// place to go; for now every import counts, as before.
    @MainActor
    static func observe(in container: ModelContainer, _ action: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        observe(action)
    }
}

