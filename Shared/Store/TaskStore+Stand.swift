import Foundation
import SwiftData
import TheoCore

extension TaskStore {
    /// Records where `task` was left (`TaskStand`). With Power Hours done, that part is split off
    /// as a finished task right above it, at its level: named after what was done, checked off
    /// now, with those Power Hours, planned like the task (so it counts on today's plan, in the
    /// day review and in Thalia) and carrying the task's ID. `powerHoursOpen` becomes the task's
    /// new estimate (estimates change as work goes on). Returns the finished part, if any.
    @discardableResult
    func recordStand(_ task: TaskItem, worked: String, open: String, powerHoursDone: Double,
                     powerHoursOpen: Double?, now: Date = Date()) -> TaskItem? {
        let worked = worked.trimmingCharacters(in: .whitespacesAndNewlines)
        let open = open.trimmingCharacters(in: .whitespacesAndNewlines)
        var entry = StandEntry(at: now, worked: worked, open: open, powerHoursDone: max(0, powerHoursDone),
                               powerHoursOpen: powerHoursOpen.map { max(0, $0) })
        entry.focusSeconds = task.focusSeconds
        guard !entry.isEmpty || powerHoursOpen != nil else { return nil }
        var part: TaskItem?
        if entry.powerHoursDone > 0 {
            let layout = self.layout(for: task.groupID)
            let index = layout.index(of: task)
            let lower = index.flatMap { $0 > 0 ? layout.items[$0 - 1].sortOrder : nil }
            let depth = index.map { layout.depths[$0] } ?? task.indent
            let finished = TaskItem(title: TaskStand.partTitle(task: task.title, worked: worked),
                                    sortOrder: midpoint(lower, task.sortOrder), indent: depth)
            context.insert(finished)
            finished.group = task.group?.deletedAt == nil ? task.group : nil
            finished.isDone = true
            finished.completedAt = now
            finished.estimate = entry.powerHoursDone
            if task.isWITL { finished.isWITL = true }
            finished.priorityRaw = task.priorityRaw
            finished.importance = task.importance
            finished.urgency = task.urgency
            finished.tagsRaw = task.tagsRaw
            finished.plannedDay = task.plannedDay
            finished.partOf = task.uuid
            keepDoneContext(finished, groups: liveGroups().map(\.exchangeRecord))
            finished.number = task.number
            finished.groupNumber = task.groupNumber
            if !open.isEmpty { finished.notes = "Still open: " + open }
            part = finished
        }
        var entries = task.standEntries
        entries.append(entry)
        task.standEntries = entries
        if let powerHoursOpen = entry.powerHoursOpen { task.estimate = powerHoursOpen }
        task.touch()
        normalizeIfNeeded(groupID: task.groupID)
        save()
        return part
    }

    /// Takes a stand back (Undo): its entry goes, a finished part it split off is deleted and the
    /// task gets its estimate back.
    func undoStand(_ task: TaskItem, entryID: String, part: TaskItem?, estimate: Double) {
        task.standEntries = task.standEntries.filter { $0.id != entryID }
        task.estimate = estimate
        task.touch()
        if let part {
            part.deletedAt = Date()
            part.touch()
        }
        save()
    }

    /// Open tasks with a stand, in a group and its subgroups (nil: every group), most recent
    /// stand first.
    func tasksWithStand(in groupIDs: Set<UUID?>? = nil) -> [TaskItem] {
        liveTasks()
            .filter { $0.hasStand && !$0.isDone && (groupIDs?.contains($0.groupID) ?? true) }
            .sorted { ($0.standEntries.last?.at ?? .distantPast) > ($1.standEntries.last?.at ?? .distantPast) }
    }
}
