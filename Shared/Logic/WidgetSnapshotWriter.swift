import Foundation
import CoreData
import SwiftData
import WidgetKit
import TheoCore

// MARK: - Building the snapshot from the store

extension WidgetSnapshot {
    /// Lines kept per page: the large widget lists 8, with some to spare.
    static let lineLimit = 10

    /// Today's and tomorrow's page, from the same rules as Today: tasks planned for the day in
    /// groups that are on, ranked like Today's default ("Ranked") layout, then what Today's
    /// carry-over strip offers. Pure: reads the tasks, changes nothing.
    @MainActor
    static func build(tasks: [TaskItem], groups: [TaskGroup], now: Date = Date(), boundary: DayBoundary = .current) -> WidgetSnapshot {
        let live = tasks.filter { $0.deletedAt == nil }
        let liveGroups = groups.filter { $0.deletedAt == nil }
        // Every live task by group, so each line nests under its real parent (as on Today).
        let sections = Dictionary(grouping: live, by: \.groupID)
        let active = live.activeOnly(liveGroups)
        // Subtasks folded away on Today stay out here too (this device's choice).
        let stored = UserDefaults.standard.stringArray(forKey: Prefs.collapsedTasks) ?? []
        let folded = Set(stored.compactMap(UUID.init(uuidString:)))
        let today = boundary.start(of: now)
        let tomorrow = boundary.end(ofDayStarting: today)
        let todayPage = page(day: today, end: tomorrow, active: active, sections: sections, folded: folded)
        let tomorrowPage = page(day: tomorrow, end: boundary.end(ofDayStarting: tomorrow), active: active, sections: sections, folded: folded)
        return WidgetSnapshot(generatedAt: now, today: todayPage, tomorrow: tomorrowPage)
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
            lines.append(line(for: item.task, depth: item.depth, planned: true))
        }
        // Today's carry-over strip: left open on an earlier day's plan, or due without a plan.
        let carry = CarryOver.compute(open: openActive, dayStart: day, sections: sections)
        for task in carry.leftOver + carry.dueUnplanned where lines.count < lineLimit {
            lines.append(line(for: task, depth: 0, planned: false))
        }
        return Page(
            dayStart: day,
            dayEnd: end,
            open: openCount,
            done: visible.count - openCount,
            plannedDone: visible.filter { $0.isDone && $0.isPlanned(for: day) }.count,
            waiting: carry.leftOver.count + carry.dueUnplanned.count,
            folded: ranked.folded,
            powerHoursLeft: totals.open,
            powerHoursDone: totals.done,
            overdue: overdue,
            lines: lines
        )
    }

    @MainActor
    private static func line(for task: TaskItem, depth: Int, planned: Bool) -> Line {
        let group: TaskGroup? = task.groupID == nil ? nil : task.group
        let title = task.trimmedTitle
        return Line(
            id: task.uuid,
            title: title.isEmpty ? "New Task" : title,
            due: task.dueLocal,
            dueHasTime: task.dueHasTime,
            priority: task.priority.rawValue,
            groupName: group?.displayName,
            groupColor: group?.colorName,
            groupSymbol: group?.symbol,
            powerHours: task.estimate,
            isOngoing: task.isOngoing,
            isPlanned: planned,
            depth: depth
        )
    }

    // MARK: Today's ranking (mirrors PageBuilder.rankedRows, which only the apps have)

    private struct RankedLine {
        let task: TaskItem
        let depth: Int
    }

    /// A top-level line with the lines nested under it.
    private struct RankedBlock {
        let score: Double
        let done: Bool
        let groupOrder: Double
        let order: Double
        var lines: [RankedLine]
    }

    /// The open lines in Today's order: each group nested and ranked on its own (subtasks stay
    /// with their parents), then the top-level blocks merged by score, open ones first; equal
    /// scores keep group order, then manual order. `folded`: the open subtasks left out under
    /// folded parents, so "+N more" counts only lines that really didn't fit.
    @MainActor
    private static func rankedOpen(_ visible: [TaskItem], sections: [UUID?: [TaskItem]], day: Date, folded: Set<UUID>) -> (lines: [RankedLine], folded: Int) {
        var blocks: [RankedBlock] = []
        var hidden = 0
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
                        lines: []
                    )
                }
                current?.lines.append(RankedLine(task: task, depth: depth))
                // A folded parent hides its subtasks (an ongoing task's old logs aren't subtasks).
                let hasSubtasks = ordered[(index + 1)..<end].contains { $0.item.task.loggedFor == nil }
                if hasSubtasks && folded.contains(task.uuid) {
                    hidden += ordered[(index + 1)..<end].filter { !$0.item.task.isDone && $0.item.task.loggedFor == nil }.count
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
            return a.order < b.order
        }
        // Finished lines are left out; an open line that sat under one moves up a level instead
        // of looking like a step of the line above it (as on the watch).
        var open: [RankedLine] = []
        for block in blocks {
            var ancestors: [(depth: Int, open: Bool)] = []
            for line in block.lines {
                while let last = ancestors.last, last.depth >= line.depth { ancestors.removeLast() }
                let isOpen = !line.task.isDone
                if isOpen { open.append(RankedLine(task: line.task, depth: ancestors.filter(\.open).count)) }
                ancestors.append((depth: line.depth, open: isOpen))
            }
        }
        return (open, hidden)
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
        let shown = Set(tasks.map(\.uuid))
        let depths = Checklist.visibleDepths(ordered: ordered) { shown.contains(ordered[$0].uuid) }
        var placed: [UUID: Int] = [:]
        for index in ordered.indices {
            if let depth = depths[index] { placed[ordered[index].uuid] = depth }
        }
        // A line missing from the full section: keep the stored nesting rather than guess.
        guard tasks.allSatisfy({ placed[$0.uuid] != nil }) else { return stored }
        return tasks.map { SnapshotLine(task: $0, indent: placed[$0.uuid] ?? $0.indent) }
    }
}

/// A task with the indent it has on the page.
private struct SnapshotLine: ChecklistItem, Estimated {
    let task: TaskItem
    let indent: Int

    var sortOrder: Double { task.sortOrder }
    var isDone: Bool { task.isDone }
    var completedAt: Date? { task.completedAt }
    var estimate: Double { task.estimate }
    var tieKey: String { task.uuid.uuidString }
}

// MARK: - Writing it

/// Keeps the widgets' snapshot current: rebuilt shortly after every save (here or synced from
/// another device), when the day-start setting or the folded subtasks change, and when the next
/// logical day starts. It's written only when something the widgets show changed, and then the
/// widgets reload. The iPhone/iPad/Mac app starts it through `WidgetBridge`, the watch app in
/// `TheoWatchApp`; both also call it when they come to the front or leave.
///
/// On iPhone, iPad and Mac it also checks off what was checked off in a widget meanwhile
/// (`WidgetCheckOffs`) before every build, and as soon as a widget says so.
@MainActor
final class WidgetSnapshotWriter {
    /// Post this to have the snapshot rebuilt and written right away (a widget's check-off that
    /// ran inside the app: the widget reloads as soon as the intent returns).
    static let refreshRequest = Notification.Name("TheoWidgetSnapshotRefresh")

    private let container: ModelContainer
    private var pending: Task<Void, Never>?
    private var dayChange: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// What the widgets have (read back from the file at launch), so nothing is written twice.
    private var written: WidgetSnapshot?
    /// The settings the last build used; a change rebuilds.
    private var appliedSettings: String
    #if os(macOS)
    /// The Mac looks for widget check-offs now and then, in case their signal didn't arrive.
    private var checkOffPoll: Task<Void, Never>?
    #endif

    init(container: ModelContainer) {
        self.container = container
        written = WidgetSnapshot.load()
        appliedSettings = WidgetSnapshotWriter.settingsSignature
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: WidgetSnapshotWriter.refreshRequest, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.writeNow() }
        })
        #if os(iOS) || os(macOS)
        listenForWidgetCheckOffs()
        #endif
        // Every save of Theo's store, from any part of the app: lists, the Mac's Quick Add
        // panel, Siri and Shortcuts, notification actions (which change nothing on screen, so
        // activation alone wouldn't catch them). Not the tour's practice store.
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let saved = note.object as? ModelContext, saved.container === container else { return }
                self?.scheduleSoon()
            }
        })
        observers.append(CloudImports.observe { [weak self] in self?.scheduleSoon() })
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.appliedSettings != WidgetSnapshotWriter.settingsSignature else { return }
                self.scheduleSoon()
            }
        })
        scheduleSoon()
    }

    /// "New day starts at" and the folded subtasks: both change what the widgets list.
    private static var settingsSignature: String {
        let folded = UserDefaults.standard.stringArray(forKey: Prefs.collapsedTasks) ?? []
        return String(DayBoundary.storedStartHour) + "|" + folded.sorted().joined(separator: ",")
    }

    /// Coming back to the front (the watch on every wrist raise): saves and imports already
    /// schedule a rebuild, so only a new day (or no snapshot yet) needs one here.
    func refreshIfStale() {
        guard pending == nil else { return }
        if let written, written.today.dayEnd > Date() { return }
        scheduleSoon(after: 0.5)
    }

    /// Rebuilds once a burst of saves has settled.
    func scheduleSoon(after seconds: Double = 2) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    /// Rebuilds right away, e.g. as Theo goes to the background (it may be suspended next).
    func writeNow() {
        pending?.cancel()
        pending = nil
        #if os(iOS) || os(macOS)
        applyWidgetCheckOffs()
        #endif
        appliedSettings = Self.settingsSignature
        let store = TaskStore(context: container.mainContext)
        let tasks = store.liveTasks()
        let groups = store.liveGroups()
        // An empty store is a new or reinstalled device before iCloud has delivered anything:
        // the widgets keep what they show instead of "Nothing planned".
        if tasks.isEmpty && groups.isEmpty { return }
        let snapshot = WidgetSnapshot.build(tasks: tasks, groups: groups)
        refreshAtNextDay(snapshot.today.dayEnd)
        if let written, written.hasSameContent(as: snapshot) { return }
        do {
            try snapshot.write()
            written = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            print("Theo: widget snapshot not written: \(error)")
        }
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
    /// logged since then, here or on another device, isn't logged twice; a task finished or
    /// deleted meanwhile is left alone.
    private func applyWidgetCheckOffs() {
        let entries = WidgetCheckOffs.pending()
        guard !entries.isEmpty else { return }
        let store = TaskStore(context: container.mainContext)
        // Each at the moment it was checked off in the widget (History and the day it counts
        // for), not when Theo got to it.
        store.withoutUndo {
            for entry in entries.sorted(by: { $0.at < $1.at }) {
                guard let task = store.task(id: entry.id), task.deletedAt == nil, !task.isDone else { continue }
                if task.isOngoing, let last = task.lastDoneAt, last >= entry.at { continue }
                store.setDone([task], true, at: entry.at)
            }
        }
        WidgetCheckOffs.remove(Set(entries.map(\.id)))
        // The widget already changed the file itself: write the real snapshot in any case.
        written = nil
    }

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
                try? await Task.sleep(for: .seconds(30))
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
    static func observe(_ action: @escaping @MainActor () -> Void) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil,
                                               queue: .main) { note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            MainActor.assumeIsolated { action() }
        }
    }
}
