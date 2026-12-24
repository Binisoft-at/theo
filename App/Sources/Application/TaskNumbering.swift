import Foundation
import CoreData
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Hands out task IDs (`TaskNumbers`): a quiet pass once saves and iCloud imports have settled
/// (`StoreSettled`, before everything else that follows them) and when Theo comes to the front.
/// It gives every group without a prefix one from its name, every task without a number the
/// next one (in the order tasks were created, so tasks that existed before IDs did are numbered
/// too), settles clashes between devices, and gives the finished copies of ongoing tasks their
/// task's ID. Runs on iPhone, iPad and Mac (the watch shows the IDs it receives), only on the
/// store that syncs, and only once iCloud has delivered this device's data, so a half-filled
/// store never hands out numbers that are already taken.
///
/// The same pass tidies what two devices did to the same tasks while apart (`TaskStore+Repair`):
/// after an iCloud import, a subtask that ended up under the wrong task goes back under its own,
/// and a repeat both devices filed is kept once. Every save made here records each subtask's
/// task right away, before anything from iCloud can move it.
@MainActor
final class TaskNumbering {
    private static var shared: TaskNumbering?
    private let container: ModelContainer
    private var pending: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    /// iCloud brought changes since the last pass: check the subtasks' places.
    private var importedSinceLastRun = false
    /// A save left something to number since the last pass.
    private var owed = false
    /// The repairs are under way: their own saves mustn't record the places of subtasks they
    /// haven't reached yet (that would make the wrong place look right).
    private var repairing = false
    /// Groups saved here while an import waits to be checked: their subtasks record their task
    /// after the repairs (recording first would make a misplaced subtask look right).
    private var groupsToRecord = Set<UUID?>()
    /// When the last pass ran (nil: not yet since launch).
    private var lastRunAt: Date?
    /// When the pass that coming back to Theo booked is due (`becameActive`).
    private var activationPassAt: Date?
    /// Tasks first saved on this device since launch: numbered right away. A task that came from
    /// elsewhere (the watch, another device) waits until it has been quiet for two minutes, so the
    /// iPhone, iPad and Mac don't all number it at once, each writing its whole extras from its
    /// own copy over an edit made meanwhile.
    private var madeHere = Set<UUID>()
    /// The last pass left such a task for later: another pass once it's quiet.
    private var numbersWait = false
    private static let othersQuietFor: TimeInterval = 120
    /// Where a line sits, as far as its task goes: only a change of group, order, indent or
    /// deletion can give a subtask another task.
    private struct Place: Equatable {
        let group: UUID?
        let order: Double
        let indent: Int
        let live: Bool
    }
    /// Each line's place at its last save here, so a typed title or a check-off doesn't read the
    /// group's whole history again. Forgotten when lines move otherwise (an import, the repairs).
    private var places: [PersistentIdentifier: Place] = [:]
    /// Coming back to Theo starts a pass only after this long (or when one is owed): saves and
    /// iCloud imports start their own, and on a Mac every click into the window counts.
    private static let activationInterval: TimeInterval = 3600
    /// Titles typed with "0,5 witl" before 1.7 have had their estimate read (once per device).
    private static let witlAdoptedKey = "upkeep.witlTitlesAdopted"
    /// Appointments assigned before 1.8 have been recounted in lessons (once per device).
    private static let lessonsRecountedKey = "upkeep.calendarLessonsRecounted"

    static func start(app: AppModel) {
        guard shared == nil, !app.isSandbox, !Persistence.isDemo, Persistence.storeKind == .cloud,
              ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        shared = TaskNumbering(container: app.container)
    }

    private init(container: ModelContainer) {
        self.container = container
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let saved = note.object as? ModelContext, saved.container === self.container else { return }
                for id in Self.savedIdentifiers(note, [.insertedIdentifiers]) {
                    if let task = saved.model(for: id) as? TaskItem { self.madeHere.insert(task.uuid) }
                }
                if !self.repairing { self.recordParents(after: note, in: saved) }
                // A title typed or a box ticked changes no number: only new tasks, new groups and
                // tasks moved to another group need the pass (or an import, which sets its flag).
                if Self.needsNumbers(after: note, in: saved) { self.owed = true }
            }
        })
        // An import can bring numbers that clash (`CloudImports`).
        observers.append(CloudImports.observe(in: container) { [weak self] in
            self?.importedSinceLastRun = true
            self?.places = [:]
        })
        // The pass itself runs once saves and imports have settled (`StoreSettled`), first of
        // all, so the widgets, Spotlight and reminders that follow see what it hands out.
        observers.append(StoreSettled.observe(.upkeep, in: container) { [weak self] _ in self?.storeSettled() })
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        #elseif os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        #endif
        // The safety pass for a launch without an iCloud import: the launch's own import runs
        // the pass when it settles (and cancels this one), so it doesn't run twice.
        scheduleSoon(after: 45)
    }

    /// Theo came to the front: a pass when one is owed (an import or subtasks still to record),
    /// or, later, when none ran yet since launch or the last one is an hour old (an import
    /// coming meanwhile runs it sooner and cancels this one).
    private func becameActive() {
        let now = Date()
        let stale = now.timeIntervalSince(lastRunAt ?? .distantPast) > Self.activationInterval
        if importedSinceLastRun || !groupsToRecord.isEmpty {
            scheduleSoon()
        } else if stale {
            // Booked once: coming back again meanwhile (every click into a Mac's window) doesn't
            // push it further out.
            if let booked = activationPassAt, booked > now { return }
            activationPassAt = now.addingTimeInterval(20)
            scheduleSoon(after: 20)
        }
    }

    /// Saves and imports have settled: a pass now when one is owed (an import, something to
    /// number, subtasks still to record).
    private func storeSettled() {
        guard owed || importedSinceLastRun || !groupsToRecord.isEmpty else { return }
        pending?.cancel()
        pending = nil
        run()
    }

    private func scheduleSoon(after seconds: Double = 1) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    private static func savedIdentifiers(_ note: Notification, _ keys: [ModelContext.NotificationKey]) -> [PersistentIdentifier] {
        var ids: [PersistentIdentifier] = []
        for key in keys {
            ids += (note.userInfo?[key.rawValue] as? [PersistentIdentifier]) ?? []
        }
        return ids
    }

    /// Whether a save left something to number: a task without a number or without one in its
    /// (new) group, or a group without a prefix.
    private static func needsNumbers(after note: Notification, in context: ModelContext) -> Bool {
        for id in savedIdentifiers(note, [.insertedIdentifiers, .updatedIdentifiers]) {
            if let task = context.model(for: id) as? TaskItem {
                guard task.deletedAt == nil else { continue }
                if task.number == nil || task.groupNumber?.groupID != task.group?.uuid.uuidString { return true }
            } else if let group = context.model(for: id) as? TaskGroup, group.idPrefix == nil, group.deletedAt == nil {
                return true
            }
        }
        return false
    }

    /// A save made on this device: the subtasks of the groups it touched record their task,
    /// right away (a later iCloud import mustn't be mistaken for what was done here). Only those
    /// groups are fetched, not the whole history, and only for lines whose place changed (a line
    /// seen for the first time counts as changed; the group a line left is looked at too).
    private func recordParents(after note: Notification, in context: ModelContext) {
        guard UserDefaults.standard.bool(forKey: TaskStore.parentsRecordedKey) else { return }
        let ids = Self.savedIdentifiers(note, [.insertedIdentifiers, .updatedIdentifiers])
        guard !ids.isEmpty else { return }
        var groupIDs = Set<UUID?>()
        for id in ids {
            guard let task = context.model(for: id) as? TaskItem else { continue }
            let place = Place(group: task.groupID, order: task.sortOrder, indent: task.indent, live: task.deletedAt == nil)
            let before = places.updateValue(place, forKey: id)
            guard before != place else { continue }
            groupIDs.insert(task.groupID)
            if let before, before.group != place.group { groupIDs.insert(before.group) }
        }
        guard !groupIDs.isEmpty else { return }
        if importedSinceLastRun {
            // iCloud brought changes the pass hasn't checked yet: record after the repairs (the
            // pass runs once this save has settled). A line moved here recorded its own task in
            // the move's save already (`TaskStore.recordMovedParents`), so the repairs keep it.
            groupsToRecord.formUnion(groupIDs)
            return
        }
        let store = TaskStore(context: context)
        let tasks = groupIDs.flatMap { store.sectionTasks($0) }
        let changed = Self.quietly(context) { store.recordParents(in: tasks) }
        if changed { try? context.save() }
    }

    /// Upkeep writes stay out of Undo: ⌘Z (or a shake) undoes what the user did, not a number or
    /// a repair handed out in between.
    private static func quietly<T>(_ context: ModelContext, _ work: () -> T) -> T {
        TaskStore(context: context).withoutUndo(work)
    }

    /// One pass; saves only when something changed (that save starts one more pass, which then
    /// finds nothing to do).
    private func run() {
        owed = false
        // Wait for iCloud's first delivery on this device (set by the Thalia exchange's watcher).
        guard UserDefaults.standard.bool(forKey: ThaliaSettings.importSeenKey) else { return }
        let context = container.mainContext
        let changed = Self.quietly(context) { upkeep(context) }
        // Only extras change, quietly: no `touch()`, so nothing looks edited.
        if changed { try? context.save() }
        lastRunAt = Date()
        // The repairs moved lines without recording where (their saves skip that).
        places = [:]
        // A task from elsewhere waits to be numbered: once it has been quiet long enough.
        if numbersWait {
            numbersWait = false
            scheduleSoon(after: Self.othersQuietFor + 5)
        }
    }

    private func upkeep(_ context: ModelContext) -> Bool {
        let store = TaskStore(context: context)
        var changed = false
        // Every task read once for the whole pass (the repairs only change fields, so the same
        // rows serve the numbering below); only the one-time passes, which may add rows, read again.
        let oneTimeDue = !UserDefaults.standard.bool(forKey: Self.witlAdoptedKey)
            || !UserDefaults.standard.bool(forKey: Self.lessonsRecountedKey)
        let everyTask = (try? context.fetch(FetchDescriptor<TaskItem>(sortBy: [SortDescriptor(\TaskItem.sortOrder)]))) ?? []
        // After an import: the live tasks (in stored order, as `liveTasks()`) for the repairs.
        let live: [TaskItem] = importedSinceLastRun ? everyTask.filter { $0.deletedAt == nil } : []
        if !UserDefaults.standard.bool(forKey: TaskStore.parentsRecordedKey) {
            // The first time: what's there now is the starting point.
            changed = store.recordParents(in: store.liveTasks()) || changed
            UserDefaults.standard.set(true, forKey: TaskStore.parentsRecordedKey)
        } else if importedSinceLastRun {
            repairing = true
            changed = store.repairParents(in: live) || changed
            repairing = false
        }
        if importedSinceLastRun {
            repairing = true
            changed = store.mergeDuplicateRepeats(in: live) || changed
            // Two devices that assigned the same appointment: whichever synced last, keep one.
            changed = store.removeDuplicateCalendarWork(in: live, saving: false) || changed
            // Two devices that added a mail suggestion before they synced: one "Mails" group,
            // one task per mail.
            changed = store.removeDuplicateMailGroups(in: live, saving: false) || changed
            repairing = false
        }
        importedSinceLastRun = false
        if !groupsToRecord.isEmpty {
            let tasks = groupsToRecord.flatMap { store.sectionTasks($0) }
            groupsToRecord = []
            changed = store.recordParents(in: tasks) || changed
        }
        if !UserDefaults.standard.bool(forKey: Self.witlAdoptedKey) {
            changed = store.adoptWrittenWITL() || changed
            UserDefaults.standard.set(true, forKey: Self.witlAdoptedKey)
        }
        if !UserDefaults.standard.bool(forKey: Self.lessonsRecountedKey) {
            changed = store.recountCalendarWork() || changed
            UserDefaults.standard.set(true, forKey: Self.lessonsRecountedKey)
        }
        let groups = (try? context.fetch(FetchDescriptor<TaskGroup>())) ?? []
        let tasks = oneTimeDue ? ((try? context.fetch(FetchDescriptor<TaskItem>())) ?? []) : everyTask

        // Prefixes for groups that have none yet, oldest group first, never two alike.
        var taken = Set(groups.compactMap(\.idPrefix))
        for group in groups.sorted(by: { ($0.createdAt, $0.uuid.uuidString) < ($1.createdAt, $1.uuid.uuidString) })
            where group.idPrefix == nil && group.deletedAt == nil {
            let prefix = TaskNumbers.defaultPrefix(for: group.displayName, taken: taken)
            group.idPrefix = prefix
            taken.insert(prefix)
            changed = true
        }
        // Two live groups with the same prefix (typed, or made on two devices while apart) or one
        // with the Theo-wide "T": the older keeps it, the newer gets a fresh one, alike everywhere.
        let liveGroups = groups.filter { $0.deletedAt == nil }
        let holders = liveGroups.map { group in
            TaskNumbers.PrefixHolder(id: group.uuid.uuidString, createdAt: group.createdAt,
                                     name: group.displayName, prefix: group.idPrefix)
        }
        let settled = TaskNumbers.settlePrefixes(holders, alsoTaken: Set(groups.filter { $0.deletedAt != nil }.compactMap(\.idPrefix)))
        for group in liveGroups {
            guard let prefix = settled[group.uuid.uuidString], prefix != group.idPrefix else { continue }
            group.idPrefix = prefix
            changed = true
        }

        // Numbers for tasks (the finished copies of ongoing tasks and the finished parts split off
        // with a stand take their task's, below).
        var counted: [(task: TaskItem, record: TaskNumbers.Record)] = []
        var copies: [(task: TaskItem, of: UUID)] = []
        let now = Date()
        let quietSince = now.addingTimeInterval(-Self.othersQuietFor)
        // A change stamped further ahead than that (a device whose clock runs fast) doesn't hold
        // the task back, or a pass would come every two minutes until that time.
        let stampedAhead = now.addingTimeInterval(Self.othersQuietFor)
        for task in tasks {
            if let original = task.loggedFor ?? task.partOf {
                copies.append((task, original))
                continue
            }
            // Made elsewhere and still changing: numbered in a later pass (see `madeHere`).
            if task.number == nil, !madeHere.contains(task.uuid), task.modifiedAt > quietSince, task.modifiedAt < stampedAhead {
                numbersWait = true
                continue
            }
            counted.append((task, TaskNumbers.Record(
                id: task.uuid.uuidString, createdAt: task.createdAt, groupID: task.group?.uuid.uuidString,
                number: task.number, groupNumber: task.groupNumber
            )))
        }
        let byID = Dictionary(counted.map { ($0.record.id, $0.task) }, uniquingKeysWith: { first, _ in first })
        for change in TaskNumbers.assign(counted.map(\.record)) {
            guard let task = byID[change.id] else { continue }
            if let number = change.number { task.number = number }
            if let groupNumber = change.groupNumber { task.groupNumber = groupNumber }
            changed = true
        }
        let byUUID = Dictionary(counted.map { ($0.task.uuid, $0.task) }, uniquingKeysWith: { first, _ in first })
        for (log, originalID) in copies {
            guard let original = byUUID[originalID] else { continue }
            if log.number != original.number {
                log.number = original.number
                changed = true
            }
            if log.groupNumber != original.groupNumber {
                log.groupNumber = original.groupNumber
                changed = true
            }
        }
        return changed
    }
}
