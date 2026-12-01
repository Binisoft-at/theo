import Foundation
import CoreData
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Hands out task IDs (`TaskNumbers`): a quiet pass shortly after every save, after each iCloud
/// import and when Theo comes to the front. It gives every group without a prefix one from its
/// name, every task without a number the next one (in the order tasks were created, so tasks
/// that existed before IDs did are numbered too), settles clashes between devices, and gives the
/// finished copies of ongoing tasks their task's ID. Runs on iPhone, iPad and Mac (the watch
/// shows the IDs it receives), only on the store that syncs, and only once iCloud has delivered
/// this device's data, so a half-filled store never hands out numbers that are already taken.
@MainActor
final class TaskNumbering {
    private static var shared: TaskNumbering?
    private let container: ModelContainer
    private var pending: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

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
                self.scheduleSoon()
            }
        })
        observers.append(center.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil,
                                            queue: .main) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil else { return }
            MainActor.assumeIsolated { self?.scheduleSoon() }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSoon() }
        })
        #elseif os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSoon() }
        })
        #endif
        scheduleSoon(after: 3)
    }

    private func scheduleSoon(after seconds: Double = 1) {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.run()
        }
    }

    /// One pass; saves only when something changed (that save starts one more pass, which then
    /// finds nothing to do).
    private func run() {
        // Wait for iCloud's first delivery on this device (set by the Thalia exchange's watcher).
        guard UserDefaults.standard.bool(forKey: ThaliaSettings.importSeenKey) else { return }
        let context = container.mainContext
        let groups = (try? context.fetch(FetchDescriptor<TaskGroup>())) ?? []
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>())) ?? []
        var changed = false

        // Prefixes for groups that have none yet, oldest group first, never two alike.
        var taken = Set(groups.compactMap(\.idPrefix))
        for group in groups.sorted(by: { ($0.createdAt, $0.uuid.uuidString) < ($1.createdAt, $1.uuid.uuidString) })
            where group.idPrefix == nil && group.deletedAt == nil {
            let prefix = TaskNumbers.defaultPrefix(for: group.displayName, taken: taken)
            group.idPrefix = prefix
            taken.insert(prefix)
            changed = true
        }

        // Numbers for tasks (the finished copies of ongoing tasks and the finished parts split off
        // with a stand take their task's, below).
        let counted = tasks.filter { $0.loggedFor == nil && $0.partOf == nil }
        let records = counted.map { task in
            TaskNumbers.Record(id: task.uuid.uuidString, createdAt: task.createdAt, groupID: task.group?.uuid.uuidString,
                               number: task.number, groupNumber: task.groupNumber)
        }
        let byID = Dictionary(counted.map { ($0.uuid.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        for change in TaskNumbers.assign(records) {
            guard let task = byID[change.id] else { continue }
            if let number = change.number { task.number = number }
            if let groupNumber = change.groupNumber { task.groupNumber = groupNumber }
            changed = true
        }
        let byUUID = Dictionary(counted.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        for log in tasks where log.loggedFor != nil || log.partOf != nil {
            guard let original = (log.loggedFor ?? log.partOf).flatMap({ byUUID[$0] }) else { continue }
            if log.number != original.number {
                log.number = original.number
                changed = true
            }
            if log.groupNumber != original.groupNumber {
                log.groupNumber = original.groupNumber
                changed = true
            }
        }
        // Only extras change, quietly: no `touch()`, so nothing looks edited.
        if changed { try? context.save() }
    }
}
