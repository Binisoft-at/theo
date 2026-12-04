import Foundation
import SwiftData
import TheoCore

/// Repairs for what two devices can do to the same tasks while apart, run after iCloud brings
/// the other device's changes (see `TaskNumbering`, which runs them with the IDs).
extension TaskStore {
    /// On a repeat's next occurrence: the task it was filed for.
    static let repeatOfKey = "repeatOf"
    /// On a subtask: the task it belongs to ("parent" in its extras), so a subtask added on one
    /// device while its task was moved on another finds its way back.
    static let parentKey = "parent"

    /// Two devices that checked off the same repeating task before syncing each filed the next
    /// occurrence: the extra copies (same task, same day, still open, unchanged) go, with their
    /// subtasks. The one the finished task points to stays. Returns whether something changed.
    @discardableResult
    func mergeDuplicateRepeats(in tasks: [TaskItem]) -> Bool {
        let calendar = Calendar.current
        var groups: [String: [TaskItem]] = [:]
        for task in tasks where task.deletedAt == nil && !task.isDone {
            guard let original = task.extras[Self.repeatOfKey] else { continue }
            let day = task.dueLocal.map { calendar.startOfDay(for: $0).timeIntervalSince1970 } ?? 0
            groups[original + "|" + String(day) + "|" + task.title, default: []].append(task)
        }
        let byUUID = Dictionary(tasks.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        for copies in groups.values where copies.count > 1 {
            let originalID = copies.first?.extras[Self.repeatOfKey].flatMap(UUID.init(uuidString:))
            let pointed = originalID.flatMap { byUUID[$0]?.nextCopyID }
            let keep = copies.first { $0.uuid == pointed }
                ?? copies.min { ($0.createdAt, $0.uuid.uuidString) < ($1.createdAt, $1.uuid.uuidString) }
            let extra = copies.filter { $0 !== keep }
            guard !extra.isEmpty else { continue }
            _ = delete(extra)
            changed = true
        }
        return changed
    }

    /// Records each subtask's task (`parentKey`), quietly: only what differs is written, and a
    /// top-level task carries nothing. Returns whether something changed.
    @discardableResult
    func recordParents(in tasks: [TaskItem]) -> Bool {
        var changed = false
        for section in Dictionary(grouping: tasks.filter { $0.deletedAt == nil }, by: \.groupID).values {
            let layout = SectionLayout(section)
            let parents = Checklist.parents(depths: layout.depths)
            for (index, task) in layout.items.enumerated() {
                let parent = parents[index].map { layout.items[$0].uuid.uuidString }
                if task.extras[Self.parentKey] != parent {
                    task.setExtra(Self.parentKey, parent)
                    changed = true
                }
            }
        }
        return changed
    }

    /// After iCloud brought another device's changes: a subtask that no longer sits under the
    /// task it was added to (that task was moved, reordered or filed in another group meanwhile)
    /// goes back under it, as its last subtask. One whose task was deleted becomes a task of its
    /// own after the group's block it ended up in, instead of hanging under a stranger. At most
    /// `limit` repairs per pass. Returns whether something changed.
    @discardableResult
    func repairParents(limit: Int = 40) -> Bool {
        var changed = false
        for _ in 0..<limit {
            guard repairOneParent() else { break }
            changed = true
        }
        return changed
    }

    private func repairOneParent() -> Bool {
        let live = liveTasks()
        let byUUID = Dictionary(live.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        for section in Dictionary(grouping: live, by: \.groupID).values {
            let layout = SectionLayout(section)
            let parents = Checklist.parents(depths: layout.depths)
            for (index, task) in layout.items.enumerated() {
                guard let stored = task.extras[Self.parentKey].flatMap(UUID.init(uuidString:)) else { continue }
                let actual = parents[index].map { layout.items[$0].uuid }
                guard actual != stored else { continue }
                if let parent = byUUID[stored], parent !== task, !layout.block(of: task).contains(where: { $0 === parent }) {
                    if parent.groupID != task.groupID { move([task], toGroup: parent.groupID) }
                    makeSubtask(task, of: parent)
                    // Moved where it belongs: what it records is right again.
                    if parentOf(task) == stored { return true }
                    task.setExtra(Self.parentKey, parentOf(task)?.uuidString)
                    return true
                }
                if byUUID[stored] == nil {
                    liftToTopLevel(task)
                    task.setExtra(Self.parentKey, nil)
                    return true
                }
            }
        }
        return false
    }

    /// The task a line sits under now, nil at the top level.
    func parentOf(_ task: TaskItem) -> UUID? {
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task) else { return nil }
        return Checklist.parents(depths: layout.depths)[index].map { layout.items[$0].uuid }
    }

    /// Makes a line (with its subtasks) a task of its own, right after the block of the
    /// top-level task it sits in, so it doesn't take that block's later lines as subtasks.
    func liftToTopLevel(_ task: TaskItem) {
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task), layout.depths[index] > 0 else { return }
        var root = index
        while root > 0 && layout.depths[root] > 0 { root -= 1 }
        let end = layout.blockEnd(after: root)
        let block = layout.block(of: task)
        let base = layout.depths[index]
        for item in block { item.indent = layout.depth(of: item) - base }
        let blockIDs = Set(block.map(ObjectIdentifier.init))
        let before = layout.items[..<end].last { !blockIDs.contains(ObjectIdentifier($0)) }
        let after = end < layout.items.count ? layout.items[end].sortOrder : nil
        assignOrders(block, lower: before?.sortOrder, upper: after)
        normalizeIfNeeded(groupID: task.groupID)
        save()
    }
}
