import Foundation
import SwiftData
import TheoCore

extension TaskItem {
    /// On a task made from a calendar appointment: the appointment's key
    /// (`CalendarAssign.Event.key`), so it's made once and can be found again.
    var calendarEventKey: String? {
        get { extras["calendarEvent"] }
        set { setExtra("calendarEvent", newValue) }
    }
}

extension TaskStore {
    /// An appointment that was work: a finished task in `groupID` (nil: Quick Entry) at the end
    /// of its list, checked off when the appointment ended (so it counts on that day, in the day
    /// review and in Thalia), with its length as Power Hours and its description as notes.
    /// Nothing new when a task for the appointment exists already (another device made it).
    @discardableResult
    func addCalendarWork(_ event: CalendarAssign.Event, groupID: UUID?) -> TaskItem? {
        if let existing = liveTasks().first(where: { $0.calendarEventKey == event.key }) {
            // Assigned anew: it moves to the group now picked.
            if existing.groupID != groupID { move([existing], toGroup: groupID) }
            return nil
        }
        let group = self.group(id: groupID)
        let siblings = sectionTasks(group?.uuid)
        let task = TaskItem(title: event.shownTitle, sortOrder: (siblings.map(\.sortOrder).max() ?? 0) + 1)
        task.sortOrder += Self.tieBreaker(task.uuid)
        context.insert(task)
        task.group = group
        task.isDone = true
        task.completedAt = event.end
        task.estimate = event.powerHours
        let notes = event.taskNotes
        if !notes.isEmpty { task.notes = notes }
        task.calendarEventKey = event.key
        keepDoneContext(task, groups: liveGroups().map(\.exchangeRecord))
        return task
    }

    /// Two devices that assigned the same appointment before they synced made two tasks: the
    /// one with the lowest ID stays (both devices pick the same), the other goes to the trash.
    func removeDuplicateCalendarWork() {
        let tasks = liveTasks().filter { $0.calendarEventKey != nil }
        var changed = false
        for (_, copies) in Dictionary(grouping: tasks, by: { $0.calendarEventKey ?? "" }) where copies.count > 1 {
            let keep = copies.min { $0.uuid.uuidString < $1.uuid.uuidString }
            for copy in copies where copy !== keep {
                copy.deletedAt = Date()
                copy.touch()
                changed = true
            }
        }
        if changed { save() }
    }
}
