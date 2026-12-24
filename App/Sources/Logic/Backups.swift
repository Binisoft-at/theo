import Foundation
import SwiftData
import TheoCore
#if os(macOS)
import AppKit
#endif

/// Daily safety copies of everything, on top of iCloud: a JSON file per day (kept in steps:
/// every day for a month, a week for half a year, a month for two years) in Theo's Documents folder. On iPhone that's Files → On My iPhone → Theo → Backups
/// (and part of the phone's own iCloud backup); on the Mac, "Show in Finder" in Settings. Any
/// copy can be shared, and restored, which replaces everything after saving one more copy of
/// what's there now.
@MainActor
@Observable
final class BackupManager {
    static let keep = 30
    private static let lastKey = "backups.last"

    private let container: ModelContainer
    private let enabled: Bool
    /// Newest first.
    private(set) var files: [URL] = []
    private(set) var lastBackup: Date?
    private(set) var lastError: String?
    /// When the last automatic backup failed: the next try waits 30 minutes, instead of
    /// encoding everything again on every 30-second tick.
    @ObservationIgnored private var lastAutomaticFailure: Date?
    /// An automatic backup is being written in the background.
    @ObservationIgnored private var writing = false

    init(container: ModelContainer, enabled: Bool) {
        self.container = container
        self.enabled = enabled
        lastBackup = UserDefaults.standard.object(forKey: Self.lastKey) as? Date
        if enabled { refreshList() }
    }

    static var folder: URL? {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return nil }
        return documents.appendingPathComponent("Backups", isDirectory: true)
    }

    private var store: TaskStore { TaskStore(context: container.mainContext) }

    /// Why a backup wasn't written.
    enum Problem: LocalizedError {
        /// Theo runs on a temporary in-memory store: there's nothing safe to copy, and a restore
        /// wouldn't be kept.
        case storeNotOpen
        /// Nothing to copy (a new device before iCloud has delivered anything): an empty file
        /// would push a good one out, and restoring it would empty every device.
        case empty
        /// iCloud hasn't brought this device's data yet: a restore now would come back doubled
        /// once it does.
        case iCloudLoading
        /// The file picked to restore from isn't a Theo backup (its name).
        case notABackup(String)
        /// Not signed in to iCloud: iCloud never delivers, and once signed in again the
        /// account's tasks would come on top of the restored ones.
        case signedOut
        /// The daily backup is being written in the background right now: a restore waits for it.
        case busy

        var errorDescription: String? {
            switch self {
            case .storeNotOpen: "Theo couldn't open your tasks, so backups and restores are paused. Quit and reopen Theo."
            case .empty: "Skipped an empty backup: there were no tasks or groups to copy. Empty backups can't be restored either."
            case .iCloudLoading: "iCloud is still loading your tasks on this device. Restore once it's done (Settings shows when it last synced), so nothing comes back twice."
            case .notABackup(let name): "“\(name)” isn't a Theo backup. Pick a file named “Theo Backup …”."
            case .signedOut: "Sign in to iCloud first: restored while signed out, the backup's tasks would come in a second time once you sign in."
            case .busy: "A backup is being written right now. Try again in a moment."
            }
        }
    }

    /// Once a day, quietly: at launch, when the app comes back (iPhone) or becomes active (Mac),
    /// and when a new day starts while it's open. A cheap date check when nothing is due.
    /// The copy is taken, turned into JSON and written in the background, so launch and the
    /// first look of the day don't wait for it: what's not saved yet is saved first, then a
    /// context of its own reads the saved data.
    func backUpIfDue() {
        guard enabled, !writing, Persistence.storeKind != .memory, let folder = Self.folder else { return }
        let now = Date()
        if let lastBackup, now.timeIntervalSince(lastBackup) < 20 * 3600 { return }
        if let lastAutomaticFailure, now.timeIntervalSince(lastAutomaticFailure) < 30 * 60 { return }
        if container.mainContext.hasChanges { store.save() }
        writing = true
        let source = container
        Task.detached(priority: .utility) {
            // Read only, and only here: none of its tasks or groups leave this closure.
            let backup = Self.snapshot(in: ModelContext(source), at: now)
            guard !(backup.tasks.isEmpty && backup.groups.isEmpty) else {
                await MainActor.run { self.skippedEmpty(at: now) }
                return
            }
            let result = Result { try Self.write(backup, to: folder, at: now) }
            await MainActor.run { self.finishAutomatic(result, at: now) }
        }
    }

    /// Nothing to copy: no empty file, and the next try in 30 minutes.
    private func skippedEmpty(at now: Date) {
        writing = false
        lastError = Problem.empty.errorDescription
        lastAutomaticFailure = now
    }

    private func finishAutomatic(_ result: Result<URL, Error>, at now: Date) {
        writing = false
        switch result {
        case .success:
            lastBackup = now
            UserDefaults.standard.set(now, forKey: Self.lastKey)
            lastAutomaticFailure = nil
            lastError = nil
            refreshList()
        case .failure(let error):
            lastAutomaticFailure = now
            lastError = error.localizedDescription
        }
    }

    /// Writes one backup file (never over another one) and lets go of the expired ones.
    nonisolated private static func write(_ backup: Backup, to folder: URL, at now: Date) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Two backups in the same minute (one right before a restore) never overwrite each other.
        var url = folder.appendingPathComponent(Backup.fileName(for: now))
        var copy = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(Backup.fileName(for: now).replacingOccurrences(of: ".json", with: " \(copy).json"))
            copy += 1
        }
        try backup.encoded().write(to: url, options: .atomic)
        prune(folder)
        return url
    }

    @discardableResult
    func backUpNow() throws -> URL {
        guard Persistence.storeKind != .memory else {
            lastError = Problem.storeNotOpen.errorDescription
            throw Problem.storeNotOpen
        }
        guard let folder = Self.folder else { throw CocoaError(.fileNoSuchFile) }
        do {
            let now = Date()
            let backup = snapshot(at: now)
            if backup.tasks.isEmpty && backup.groups.isEmpty {
                throw Problem.empty
            }
            let url = try Self.write(backup, to: folder, at: now)
            lastBackup = now
            UserDefaults.standard.set(now, forKey: Self.lastKey)
            refreshList()
            lastError = nil
            return url
        } catch {
            lastError = error.localizedDescription
            throw error
        }
    }

    /// Whether the folder already holds at least one backup file.
    private static func hasBackups(in folder: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.contains { $0.hasPrefix("Theo Backup ") && $0.hasSuffix(".json") }
    }

    func refreshList() {
        guard let folder = Self.folder,
              let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
            files = []
            return
        }
        files = names.filter { $0.hasPrefix("Theo Backup ") && $0.hasSuffix(".json") }
            .sorted(by: >)
            .map { folder.appendingPathComponent($0) }
    }

    nonisolated private static func prune(_ folder: URL) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in Backup.expiredTiered(names, now: Date()) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    #if os(macOS)
    func revealInFinder() {
        guard let folder = Self.folder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([files.first ?? folder])
    }
    #endif

    // MARK: - Snapshot and restore

    func snapshot(at date: Date = Date()) -> Backup {
        Self.snapshot(in: container.mainContext, at: date)
    }

    /// Every live group, task and saved view of `context`, in stored order (as `liveGroups()`,
    /// `liveTasks()` and `liveViews()` read them). Uses only `context`, so the daily backup can
    /// read from a context of its own off the main thread.
    nonisolated private static func snapshot(in context: ModelContext, at date: Date) -> Backup {
        let groupDescriptor = FetchDescriptor<TaskGroup>(
            predicate: #Predicate<TaskGroup> { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\TaskGroup.sortOrder)]
        )
        let taskDescriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        let viewDescriptor = FetchDescriptor<SavedView>(
            predicate: #Predicate<SavedView> { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\SavedView.sortOrder)]
        )
        let liveGroups = (try? context.fetch(groupDescriptor)) ?? []
        let groups = liveGroups.map { group in
            Backup.Group(
                uuid: group.uuid, name: group.name, symbol: group.symbol, colorName: group.colorName, sortOrder: group.sortOrder,
                isCollapsed: group.isCollapsed, isProject: group.isProject, notes: group.notes, dueDate: group.dueDate,
                createdAt: group.createdAt, parentUUID: group.parentUUID, isActive: group.isActive,
                traitImportance: group.traitImportance, traitEstimate: group.traitEstimate, traitTagsRaw: group.traitTagsRaw,
                traitDueDays: group.traitDueDays, extrasRaw: group.extrasRaw
            )
        }
        let tasks = ((try? context.fetch(taskDescriptor)) ?? []).map { task in
            Backup.Task(
                uuid: task.uuid, title: task.title, notes: task.notes, isDone: task.isDone, completedAt: task.completedAt,
                createdAt: task.createdAt, sortOrder: task.sortOrder, indent: task.indent, priorityRaw: task.priorityRaw,
                dueDate: task.dueDate, dueHasTime: task.dueHasTime, deferredUntil: task.deferredUntil, tagsRaw: task.tagsRaw,
                groupUUID: task.group?.deletedAt == nil ? task.group?.uuid : nil, estimate: task.estimate,
                focusSeconds: task.focusSeconds, urgency: task.urgency, importance: task.importance, plannedDay: task.plannedDay,
                recurrenceRaw: task.recurrenceRaw, remindersRaw: task.remindersRaw,
                traitProposalGroupID: task.traitProposalGroupID, extrasRaw: task.extrasRaw
            )
        }
        // The groups read above stay loaded until here, so each task's group is the one already
        // in hand, not read again from the store while another change may be rewriting it.
        withExtendedLifetime(liveGroups) {}
        let views = ((try? context.fetch(viewDescriptor)) ?? []).map { view in
            Backup.View(uuid: view.uuid, name: view.name, symbol: view.symbol, colorName: view.colorName,
                        sortOrder: view.sortOrder, isFavorite: view.isFavorite, queryRaw: view.queryRaw, createdAt: view.createdAt)
        }
        return Backup(createdAt: date, groups: groups, tasks: tasks, views: views)
    }

    /// Replaces everything with `backup`, after one more backup of what's there now. Returns
    /// how many tasks came back. Recently Deleted stays as it is (it isn't in backups): what's
    /// there can still be brought back for its 30 days, on every device.
    @discardableResult
    func restore(_ backup: Backup) throws -> Int {
        // Restoring into the temporary in-memory store would look fine and then vanish on quit.
        guard Persistence.storeKind != .memory else { throw Problem.storeNotOpen }
        // The daily backup reads from its own context in the background: a restore now could be
        // read halfway, or its safety copy overwritten by that file (same minute, same name).
        guard !writing else { throw Problem.busy }
        // An empty backup would empty every device.
        guard !(backup.tasks.isEmpty && backup.groups.isEmpty) else { throw Problem.empty }
        // Before iCloud's first delivery the records it brings would come on top of the restored ones.
        if Persistence.storeKind == .cloud, !UserDefaults.standard.bool(forKey: ThaliaSettings.importSeenKey) {
            throw Problem.iCloudLoading
        }
        if enabled {
            do {
                try backUpNow()
            } catch Problem.empty {
                // Nothing there now, so nothing to keep before replacing it.
                lastError = nil
            }
        }
        let context = container.mainContext
        // Out with the current data for good (it's in the backup just made), so no two records
        // share an ID. Recently Deleted stays, except what the backup brings back.
        let backupTaskIDs = Set(backup.tasks.map(\.uuid))
        let backupGroupIDs = Set(backup.groups.map(\.uuid))
        let backupViewIDs = Set(backup.views.map(\.uuid))
        var keptInTrash: [(task: TaskItem, groupID: UUID)] = []
        for task in (try? context.fetch(FetchDescriptor<TaskItem>())) ?? [] {
            if task.deletedAt == nil || backupTaskIDs.contains(task.uuid) {
                context.delete(task)
            } else if let groupID = task.group?.uuid {
                keptInTrash.append((task, groupID))
            }
        }
        var removedGroupIDs = Set<UUID>()
        for group in (try? context.fetch(FetchDescriptor<TaskGroup>())) ?? []
            where group.deletedAt == nil || backupGroupIDs.contains(group.uuid) {
            removedGroupIDs.insert(group.uuid)
            context.delete(group)
        }
        for view in (try? context.fetch(FetchDescriptor<SavedView>())) ?? []
            where view.deletedAt == nil || backupViewIDs.contains(view.uuid) { context.delete(view) }
        var groupsByID: [UUID: TaskGroup] = [:]
        for item in backup.groups {
            let group = TaskGroup(name: item.name, symbol: item.symbol, sortOrder: item.sortOrder)
            group.uuid = item.uuid
            group.colorName = item.colorName
            group.isCollapsed = item.isCollapsed
            group.isProject = item.isProject
            group.notes = item.notes
            group.dueDate = item.dueDate
            group.createdAt = item.createdAt
            group.parentUUID = item.parentUUID
            group.isActive = item.isActive
            group.traitImportance = item.traitImportance
            group.traitEstimate = item.traitEstimate
            group.traitTagsRaw = item.traitTagsRaw
            group.traitDueDays = item.traitDueDays
            group.extrasRaw = item.extrasRaw
            context.insert(group)
            groupsByID[item.uuid] = group
        }
        // What stays in Recently Deleted keeps its group: brought back later, it goes there,
        // not to Quick Entry.
        for entry in keptInTrash where removedGroupIDs.contains(entry.groupID) {
            entry.task.group = groupsByID[entry.groupID]
        }
        for item in backup.tasks {
            let task = TaskItem(title: item.title, sortOrder: item.sortOrder, indent: item.indent)
            task.uuid = item.uuid
            context.insert(task)
            task.notes = item.notes
            task.isDone = item.isDone
            task.completedAt = item.completedAt
            task.createdAt = item.createdAt
            task.priorityRaw = item.priorityRaw
            task.dueDate = item.dueDate
            task.dueHasTime = item.dueHasTime
            task.deferredUntil = item.deferredUntil
            task.tagsRaw = item.tagsRaw
            task.group = item.groupUUID.flatMap { groupsByID[$0] }
            task.estimate = item.estimate
            task.focusSeconds = item.focusSeconds
            task.urgency = item.urgency
            task.importance = item.importance
            task.plannedDay = item.plannedDay
            task.recurrenceRaw = item.recurrenceRaw
            task.remindersRaw = item.remindersRaw
            task.traitProposalGroupID = item.traitProposalGroupID
            task.extrasRaw = item.extrasRaw
        }
        for item in backup.views {
            let view = SavedView(name: item.name, query: TaskQuery(raw: item.queryRaw), sortOrder: item.sortOrder)
            view.uuid = item.uuid
            view.symbol = item.symbol
            view.colorName = item.colorName
            view.isFavorite = item.isFavorite
            view.queryRaw = item.queryRaw
            view.createdAt = item.createdAt
            context.insert(view)
        }
        do {
            try context.save()
        } catch {
            // Nothing half done: what was there stays.
            context.rollback()
            throw error
        }
        // A day whose work all came after the backup is now empty, and the removed tasks are gone
        // for good, so it would keep its old stamp and Thalia its copy. This device is up to date
        // (see above): every day again with the time of writing (nothing without the exchange).
        ThaliaBridge.resendAll()
        return backup.tasks.count
    }

    func restore(from url: URL) throws -> Int {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let backup: Backup
        do {
            backup = try Backup.decode(data)
        } catch is DecodingError {
            // Some other JSON file: plain words instead of the decoder's.
            throw Problem.notABackup(url.lastPathComponent)
        }
        return try restore(backup)
    }
}
