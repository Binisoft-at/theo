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
    /// review and in Thalia), counted in lessons as Power Hours, with its description as notes.
    /// Nothing new when a task for the appointment exists already (another device made it).
    /// `existing` (`calendarWorkByKey()`) and `groups` (the live groups' records): read once by
    /// a caller that adds several, instead of once per appointment.
    @discardableResult
    func addCalendarWork(_ event: CalendarAssign.Event, groupID: UUID?, existing: [String: TaskItem]? = nil,
                         groups: [TheoExchange.GroupRecord]? = nil) -> TaskItem? {
        let found: TaskItem?
        if let existing {
            found = existing[event.key]
        } else {
            found = liveTasks().first(where: { $0.calendarEventKey == event.key })
        }
        if let found {
            // Assigned anew: it moves to the group now picked.
            if found.groupID != groupID { move([found], toGroup: groupID) }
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
        keepDoneContext(task, groups: groups ?? liveGroups().map(\.exchangeRecord))
        return task
    }

    /// The live tasks made from appointments, by the appointment's key (the first in stored
    /// order, the one `addCalendarWork` finds on its own).
    func calendarWorkByKey() -> [String: TaskItem] {
        var byKey: [String: TaskItem] = [:]
        for task in liveTasks() {
            guard let key = task.calendarEventKey, byKey[key] == nil else { continue }
            byKey[key] = task
        }
        return byKey
    }

    /// Before 1.8 an appointment counted by the hour (100 minutes: 1,67 PH); lessons count now
    /// (100 minutes: 2 PH). Tasks made then whose Power Hours weren't changed since are
    /// recounted. True when something changed.
    func recountCalendarWork() -> Bool {
        var changed = false
        for task in liveTasks() {
            guard let key = task.calendarEventKey, let end = task.completedAt,
                  let lessons = CalendarAssign.recounted(key: key, end: end, estimate: task.estimate) else { continue }
            task.estimate = lessons
            task.touch()
            changed = true
        }
        return changed
    }

    /// Two devices that assigned the same appointment before they synced made two tasks: the
    /// one with the lowest ID stays (both devices pick the same), the other goes to the trash.
    /// `saving: false`: the caller saves (and gets told whether anything changed). `given`: the
    /// live tasks, when the caller has them already (any it trashed meanwhile are left out).
    @discardableResult
    func removeDuplicateCalendarWork(in given: [TaskItem]? = nil, saving: Bool = true) -> Bool {
        let tasks = (given ?? liveTasks()).filter { $0.deletedAt == nil && $0.calendarEventKey != nil }
        var changed = false
        for (_, copies) in Dictionary(grouping: tasks, by: { $0.calendarEventKey ?? "" }) where copies.count > 1 {
            let keep = copies.min { $0.uuid.uuidString < $1.uuid.uuidString }
            for copy in copies where copy !== keep {
                copy.deletedAt = Date()
                copy.touch()
                changed = true
            }
        }
        if changed && saving { save() }
        return changed
    }
}
