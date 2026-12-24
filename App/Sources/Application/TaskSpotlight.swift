import AppIntents
import CoreData
import CoreSpotlight
import Foundation
import SwiftData
import TheoCore

/// Keeps Spotlight's index of open tasks and groups current: every open task is indexed as a
/// `TaskEntity` (title, ID, group path, deadline, tags), every group as a `GroupEntity`, so
/// Spotlight finds them and a tap opens them (`OpenTaskIntent`, `OpenGroupIntent`). Once saves
/// (here or synced from another device) have settled, only what changed is sent: new and
/// changed tasks and groups are indexed, finished and deleted ones leave the index. What was
/// indexed is remembered in Application Support, so a later launch sends only changes too.
/// The same pass tells Siri the group names for "Add a task to <group> in Theo" when they
/// change. Started once by `TheoApp`; never for the demo data or a store that couldn't be opened.
@MainActor
final class TaskSpotlight {
    private static var shared: TaskSpotlight?
    /// Theo's own index (Apple recommends a named one over the default).
    private static let indexName = "TheoTasks"

    private let container: ModelContainer
    private let index = CSSearchableIndex(name: TaskSpotlight.indexName)
    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?
    /// The run in progress: an index takes one change at a time.
    private var running: Task<Void, Never>?
    /// Task → what Spotlight has for it (`TaskEntity.indexSignature`).
    private var indexed: [UUID: String]
    /// Group → what Spotlight has for it (`GroupEntity.indexSignature`).
    private var indexedGroups: [UUID: String]
    /// The group names Siri last learnt (`updateShortcutGroups`); nil until it's told in this run.
    private var shortcutGroups: String?
    /// false until something was indexed on this device (or the record of it is lost): then
    /// the index is cleared once before everything is indexed again.
    private var hasRecord: Bool
    /// Spotlight asks for everything again when it lost its index (a system update, a rebuild).
    private let reindexer = SpotlightReindexer()

    static func start(app: AppModel) {
        guard shared == nil, !app.isSandbox, !Persistence.isDemo, Persistence.storeKind != .memory,
              CSSearchableIndex.isIndexingAvailable() else { return }
        shared = TaskSpotlight(container: app.container)
    }

    private init(container: ModelContainer) {
        self.container = container
        let record = Self.loadRecord()
        indexed = record?.tasks ?? [:]
        indexedGroups = record?.groups ?? [:]
        // Once a week everything is sent again anyway, in case Spotlight dropped it unasked.
        hasRecord = record != nil && Self.recordAge < 7 * 86_400
        index.indexDelegate = reindexer
        // Saves here and iCloud imports, once they've settled (`StoreSettled`, right after the
        // widgets).
        observers.append(StoreSettled.observe(.spotlight, in: container) { [weak self] _ in self?.scheduleSoon(after: 0) })
        // Signed out of iCloud or into another account: the old account's tasks leave the index.
        observers.append(NotificationCenter.default.addObserver(forName: StoreReset.notification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSoon(after: 0.5) }
        })
        // After the launch's own work.
        scheduleSoon(after: 8)
    }

    /// Updates the index once a burst of saves has settled.
    func scheduleSoon(after seconds: Double = 3) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            let previous = self.running
            let run = Task { @MainActor [weak self] in
                await previous?.value
                await self?.update()
            }
            self.running = run
            await run.value
        }
    }

    private func update() async {
        let store = TaskStore(context: container.mainContext)
        let groups = store.liveGroups()
        let open = store.openTasks().filter { $0.loggedFor == nil }
        var current: [UUID: String] = [:]
        var changed: [TaskEntity] = []
        // Each group's path once, not once per task.
        var paths: [ObjectIdentifier: String] = [:]
        for group in groups { paths[ObjectIdentifier(group)] = GroupTree.path(of: group, in: groups) }
        for task in open {
            // The signature read from the task as `TaskEntity(task, groups:)` would make it, so
            // only a task that changed is made into an entity.
            let name = task.trimmedTitle
            var path = "Quick Entry"
            if let group = task.group, group.deletedAt == nil {
                path = paths[ObjectIdentifier(group)] ?? GroupTree.path(of: group, in: groups)
            }
            let signature = TaskEntity.signatureText(
                title: name.isEmpty ? "New Task" : name,
                subtitle: TaskEntity.subtitleText(idLabel: task.idLabel ?? "", groupPath: path),
                due: task.dueLocal, tags: task.tags, priority: task.priority.rawValue
            )
            current[task.uuid] = signature
            if !hasRecord || indexed[task.uuid] != signature { changed.append(TaskEntity(task, groups: groups)) }
        }
        let gone = indexed.keys.filter { current[$0] == nil }
        // Every group, also those switched off: its page opens from Spotlight.
        var currentGroups: [UUID: String] = [:]
        var changedGroups: [GroupEntity] = []
        for group in groups {
            let entity = GroupEntity(group, groups: groups)
            currentGroups[entity.id] = entity.indexSignature
            if !hasRecord || indexedGroups[entity.id] != entity.indexSignature { changedGroups.append(entity) }
        }
        let goneGroups = indexedGroups.keys.filter { currentGroups[$0] == nil }
        updateShortcutGroups(groups)
        let nothingNew = changed.isEmpty && gone.isEmpty && changedGroups.isEmpty && goneGroups.isEmpty
        guard !hasRecord || !nothingNew else { return }
        do {
            if !hasRecord {
                try await index.deleteAppEntities(ofType: TaskEntity.self)
                try await index.deleteAppEntities(ofType: GroupEntity.self)
            } else {
                if !gone.isEmpty {
                    try await index.deleteAppEntities(identifiedBy: gone, ofType: TaskEntity.self)
                }
                if !goneGroups.isEmpty {
                    try await index.deleteAppEntities(identifiedBy: goneGroups, ofType: GroupEntity.self)
                }
            }
            if !changed.isEmpty {
                try await index.indexAppEntities(changed, priority: 1)
            }
            if !changedGroups.isEmpty {
                try await index.indexAppEntities(changedGroups, priority: 1)
            }
            indexed = current
            indexedGroups = currentGroups
            hasRecord = true
            Self.saveRecord(tasks: current, groups: currentGroups)
        } catch {
            print("Theo: Spotlight index not updated: \(error.localizedDescription)")
        }
    }

    /// Siri learns the names of the groups that are on (`GroupEntityQuery.suggestedEntities`) for
    /// "Add a task to <group> in Theo": once per run, then whenever one is added, renamed,
    /// switched off or removed.
    private func updateShortcutGroups(_ groups: [TaskGroup]) {
        let names = GroupTree.ordered(groups.activeOnly).map { $0.group.displayName }.joined(separator: "\n")
        guard names != shortcutGroups else { return }
        shortcutGroups = names
        TheoShortcuts.updateAppShortcutParameters()
    }

    /// Everything again: Spotlight lost what it had.
    fileprivate static func reindexAll() {
        guard let shared else { return }
        shared.hasRecord = false
        shared.scheduleSoon(after: 1)
    }

    // MARK: The record of what was indexed

    /// Seconds since the record was last written (a large number without one).
    private static var recordAge: TimeInterval {
        guard let url = recordURL,
              let written = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        else { return .greatestFiniteMagnitude }
        return Date().timeIntervalSince(written)
    }

    private static var recordURL: URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return base
            .appendingPathComponent("Theo", isDirectory: true)
            .appendingPathComponent("spotlight-tasks.json", isDirectory: false)
    }

    /// Groups' keys in the record start with this (tasks' are their bare IDs, as before).
    private static let groupKeyPrefix = "g:"

    private static func loadRecord() -> (tasks: [UUID: String], groups: [UUID: String])? {
        guard let url = recordURL, let data = try? Data(contentsOf: url),
              let stored = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        var tasks: [UUID: String] = [:]
        var groups: [UUID: String] = [:]
        for (key, value) in stored {
            if key.hasPrefix(groupKeyPrefix) {
                if let id = UUID(uuidString: String(key.dropFirst(groupKeyPrefix.count))) { groups[id] = value }
            } else if let id = UUID(uuidString: key) {
                tasks[id] = value
            }
        }
        return (tasks: tasks, groups: groups)
    }

    private static func saveRecord(tasks: [UUID: String], groups: [UUID: String]) {
        guard let url = recordURL else { return }
        var stored: [String: String] = [:]
        for (id, value) in tasks { stored[id.uuidString] = value }
        for (id, value) in groups { stored[groupKeyPrefix + id.uuidString] = value }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(stored).write(to: url, options: .atomic)
        } catch {
            print("Theo: Spotlight record not saved: \(error.localizedDescription)")
        }
    }
}

/// Spotlight's request to index again, answered by sending every open task and every group (on
/// the main actor, where the store lives).
private final class SpotlightReindexer: NSObject, CSSearchableIndexDelegate {
    func searchableIndex(_ searchableIndex: CSSearchableIndex,
                         reindexAllSearchableItemsWithAcknowledgementHandler acknowledgementHandler: @escaping () -> Void) {
        Task { @MainActor in TaskSpotlight.reindexAll() }
        acknowledgementHandler()
    }

    func searchableIndex(_ searchableIndex: CSSearchableIndex, reindexSearchableItemsWithIdentifiers identifiers: [String],
                         acknowledgementHandler: @escaping () -> Void) {
        Task { @MainActor in TaskSpotlight.reindexAll() }
        acknowledgementHandler()
    }
}
