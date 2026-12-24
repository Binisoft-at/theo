import Foundation
import SwiftData
import TheoCore

/// What one check-off did, so Undo can take all of it back (the watch's "Done · Undo"): the
/// task reopens with the subtasks it closed, the logs it made of ongoing lines go away again, and
/// every line's run of plans keeps the day it began. Made by `TaskStore.checkOff`.
struct CheckOffRecord {
    /// Told apart from a later check-off of the same task.
    let id = UUID()
    let task: TaskItem
    /// An ongoing task: it stays open, the check-off logged a finished copy.
    let ongoing: Bool
    /// The open subtasks it closed with it.
    let openSteps: Int
    /// The ongoing lines it logged (the task itself, or ongoing subtasks in its block), and the
    /// logs they had before.
    let logged: [TaskItem]
    let earlierLogs: Set<ObjectIdentifier>
    /// The logs it made.
    let newLogs: [TaskItem]
    /// When each line's run of plans began (checking off clears it).
    let planStarts: [(task: TaskItem, since: Date)]
}

/// What a move to another day's plan changed, so Undo can put every line of the blocks back as
/// it was: its day, when its run of plans began, and the days it was on the plan (the watch's
/// "Planned for tomorrow · Undo"). Made by `TaskStore.planRecording`.
struct PlanRecord {
    /// Told apart from a later move.
    let id = UUID()
    /// The tasks moved (each with its subtasks).
    let tasks: [TaskItem]
    /// The day they went to, as stored (`plannedDay`: midnight of that day); nil: off the plan.
    let day: Date?
    let before: [(task: TaskItem, day: Date?, since: Date?, history: [String])]
}

// The same steps as the iPhone's check-off and plan with Undo (`AppModel.check`, `AppModel.plan`),
// for the watch.
extension TaskStore {
    // MARK: Checking off with Undo

    /// Checks `task` off (as `setDone`, at `when`) and keeps what Undo needs.
    @discardableResult
    func checkOff(_ task: TaskItem, at when: Date = Date()) -> CheckOffRecord {
        let ongoing = task.isOngoing
        let steps = layout(for: task.groupID).block(of: task).dropFirst().filter { !$0.isDone && !$0.isOngoing }.count
        // An ongoing task is only logged: its subtasks stay as they are.
        let openSteps = ongoing ? 0 : steps
        let logged = ongoingLines(checkedOffWith: [task])
        let earlierLogs = Set(logs(ofLines: logged).map(ObjectIdentifier.init))
        let starts = planStarts(of: [task])
        setDone([task], true, at: when)
        let newLogs: [TaskItem] = logged.isEmpty ? [] : logs(ofLines: logged).filter { !earlierLogs.contains(ObjectIdentifier($0)) }
        return CheckOffRecord(task: task, ongoing: ongoing, openSteps: openSteps, logged: logged,
                              earlierLogs: earlierLogs, newLogs: newLogs, planStarts: starts)
    }

    /// Takes a check-off back: the task reopens (an ongoing one never closed), the logs it made
    /// go away, and each line's run of plans starts on its old day again.
    func undo(_ record: CheckOffRecord) {
        let newLogs = logs(ofLines: record.logged).filter { !record.earlierLogs.contains(ObjectIdentifier($0)) }
        if !record.ongoing { setDone([record.task], false) }
        if !newLogs.isEmpty { setDone(newLogs, false) }
        restorePlanStarts(record.planStarts)
    }

    /// The open ongoing lines a check-off of `tasks` logs: an ongoing task itself, or the
    /// ongoing subtasks in a checked-off parent's block.
    private func ongoingLines(checkedOffWith tasks: [TaskItem]) -> [TaskItem] {
        var seen = Set<ObjectIdentifier>()
        var result: [TaskItem] = []
        for task in tasks {
            let lines = task.isOngoing ? [task] : layout(for: task.groupID).block(of: task)
            for line in lines where line.isOngoing && !line.isDone && !seen.contains(ObjectIdentifier(line)) {
                seen.insert(ObjectIdentifier(line))
                result.append(line)
            }
        }
        return result
    }

    /// The finished logs of these ongoing tasks that are still there (fetched per task).
    private func logs(ofLines tasks: [TaskItem]) -> [TaskItem] {
        var seen = Set<UUID>()
        return tasks
            .filter { seen.insert($0.uuid).inserted }
            .flatMap { logs(of: $0.uuid) }
    }

    /// When each line's run of plans began, for the tasks and their subtasks: checking off
    /// clears it, so Undo puts it back and the "carried over" count doesn't restart.
    private func planStarts(of tasks: [TaskItem]) -> [(task: TaskItem, since: Date)] {
        var layouts: [UUID?: SectionLayout] = [:]
        var result: [(task: TaskItem, since: Date)] = []
        var seen = Set<ObjectIdentifier>()
        for task in tasks {
            let sectionLayout = layouts[task.groupID] ?? self.layout(for: task.groupID)
            layouts[task.groupID] = sectionLayout
            for item in sectionLayout.block(of: task) where !seen.contains(ObjectIdentifier(item)) {
                seen.insert(ObjectIdentifier(item))
                if !item.isDone, let since = item.plannedSince { result.append((task: item, since: since)) }
            }
        }
        return result
    }

    private func restorePlanStarts(_ starts: [(task: TaskItem, since: Date)]) {
        var changed = false
        for start in starts where !start.task.isDone && start.task.plannedDay != nil && start.task.plannedSince != start.since {
            start.task.plannedSince = start.since
            changed = true
        }
        if changed { save() }
    }

    // MARK: Planning with Undo

    /// Plans `tasks` (with their subtasks) for `day` (nil: off the plan), as `plan`, and keeps
    /// what each line it can touch had before. Old ongoing logs inside a block keep their day,
    /// unless one was passed in itself.
    @discardableResult
    func planRecording(_ tasks: [TaskItem], for day: Date?) -> PlanRecord {
        let passed = Set(tasks.map(ObjectIdentifier.init))
        var layouts: [UUID?: SectionLayout] = [:]
        var seen = Set<ObjectIdentifier>()
        // The days a line was on the plan, too: undone, today isn't kept as a day it was planned.
        var before: [(task: TaskItem, day: Date?, since: Date?, history: [String])] = []
        for task in tasks {
            let sectionLayout = layouts[task.groupID] ?? self.layout(for: task.groupID)
            layouts[task.groupID] = sectionLayout
            for line in sectionLayout.block(of: task) where !seen.contains(ObjectIdentifier(line)) {
                seen.insert(ObjectIdentifier(line))
                guard line.loggedFor == nil || passed.contains(ObjectIdentifier(line)) else { continue }
                before.append((task: line, day: line.plannedDay, since: line.plannedSince, history: line.plannedDays))
            }
        }
        plan(tasks, for: day)
        return PlanRecord(tasks: tasks, day: day.map { Calendar.current.startOfDay(for: $0) }, before: before)
    }

    /// Takes a move back: every line has its day, the start of its run of plans and its plan
    /// history again.
    func undo(_ record: PlanRecord) {
        for item in record.before {
            var changed = false
            if item.task.plannedDay != item.day {
                item.task.plannedDay = item.day
                changed = true
            }
            if item.task.plannedSince != item.since {
                item.task.plannedSince = item.since
                changed = true
            }
            if item.task.plannedDays != item.history {
                item.task.plannedDays = item.history
                changed = true
            }
            if changed { item.task.touch() }
        }
        save()
    }
}
