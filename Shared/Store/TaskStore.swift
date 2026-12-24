import Foundation
import SwiftData
import TheoCore

/// Stored order of one section, with nesting depth derived from `indent` the same way the
/// page renders it. A task's "block" is the task plus every deeper line right below it.
struct SectionLayout {
    let items: [TaskItem]
    let depths: [Int]
    /// Where each line sits, so `index`, `depth` and `block` don't search the section.
    private let positions: [ObjectIdentifier: Int]

    init(_ tasks: [TaskItem]) {
        // Equal places (two devices that added a task at the same time) sort the same way on
        // every device, so nesting doesn't differ between them. (The ID text is only made for a
        // tie, not on every comparison.)
        items = tasks.sorted { a, b in
            a.sortOrder != b.sortOrder ? a.sortOrder < b.sortOrder : a.uuid.uuidString < b.uuid.uuidString
        }
        depths = Checklist.depths(of: items)
        var positions: [ObjectIdentifier: Int] = [:]
        positions.reserveCapacity(items.count)
        for (index, item) in items.enumerated() { positions[ObjectIdentifier(item)] = index }
        self.positions = positions
    }

    func index(of task: TaskItem) -> Int? {
        positions[ObjectIdentifier(task)]
    }

    func depth(of task: TaskItem) -> Int {
        index(of: task).map { depths[$0] } ?? 0
    }

    func blockEnd(after index: Int) -> Int {
        Checklist.blockEnd(after: index, depths: depths)
    }

    func block(of task: TaskItem) -> [TaskItem] {
        guard let index = index(of: task) else { return [task] }
        return Array(items[index..<blockEnd(after: index)])
    }
}

/// All mutations go through here so ordering, nesting, timestamps and saving stay consistent.
@MainActor
struct TaskStore {
    let context: ModelContext

    // MARK: - Fetching

    func liveTasks() -> [TaskItem] {
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    // The narrower fetches below read only what a caller needs instead of the whole history
    // (years of finished lines). Their results are the same as filtering `liveTasks()`, which
    // is also what each falls back to when its fetch fails.

    /// Open lines plus those finished in the last `days` days (Theo's days): the window Today
    /// works with, which doesn't grow with the history. In stored order.
    func recentTasks(days: Int = 14) -> [TaskItem] {
        let boundary = DayBoundary.current
        let since = boundary.dayStart(byAdding: -days, to: boundary.start(of: Date()))
        let past = Date.distantPast
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && (task.isDone == false || (task.completedAt ?? past) >= since)
            },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        guard let found = try? context.fetch(descriptor) else {
            return liveTasks().filter { !$0.isDone || ($0.completedAt ?? past) >= since }
        }
        return found
    }

    /// Every open line (logs of ongoing tasks are finished, so they're not among them). In
    /// stored order.
    func openTasks() -> [TaskItem] {
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        guard let found = try? context.fetch(descriptor) else {
            return liveTasks().filter { !$0.isDone }
        }
        return found
    }

    /// Whether there is any live task at all, without fetching them.
    func hasLiveTasks() -> Bool {
        var descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil })
        descriptor.fetchLimit = 1
        guard let count = try? context.fetchCount(descriptor) else { return !liveTasks().isEmpty }
        return count > 0
    }

    /// The live tasks with these IDs, in one fetch rather than one per ID. In stored order.
    func liveTasks(withIDs ids: [UUID]) -> [TaskItem] {
        guard !ids.isEmpty else { return [] }
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && ids.contains(task.uuid)
            },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        guard let found = try? context.fetch(descriptor) else {
            let wanted = Set(ids)
            return liveTasks().filter { wanted.contains($0.uuid) }
        }
        return found
    }

    /// The finished copies checking off the ongoing task `id` logged that are still there, in
    /// stored order. Only lines whose extras mention the task are read (a copy keeps the task
    /// in `loggedFor`), then checked properly.
    func logs(of id: UUID) -> [TaskItem] {
        let key = id.uuidString
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && task.isDone == true && task.extrasRaw.localizedStandardContains(key)
            },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        let candidates = (try? context.fetch(descriptor)) ?? liveTasks().filter { $0.isDone }
        return candidates.filter { $0.loggedFor == id }
    }

    func liveGroups() -> [TaskGroup] {
        let descriptor = FetchDescriptor<TaskGroup>(
            predicate: #Predicate<TaskGroup> { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\TaskGroup.sortOrder)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    func group(id: UUID?) -> TaskGroup? {
        guard let id else { return nil }
        let descriptor = FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.uuid == id })
        guard let group = (try? context.fetch(descriptor))?.first, group.deletedAt == nil else { return nil }
        return group
    }

    func task(id: UUID) -> TaskItem? {
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.uuid == id })
        return (try? context.fetch(descriptor))?.first
    }

    /// Changes Theo makes by itself (upkeep at a new day, a widget's check-off, numbers) stay
    /// out of Undo: ⌘Z and shake-to-undo take back what the user did, not those.
    func withoutUndo<T>(_ work: () -> T) -> T {
        guard let undo = context.undoManager else { return work() }
        context.processPendingChanges()
        undo.disableUndoRegistration()
        defer {
            context.processPendingChanges()
            undo.enableUndoRegistration()
        }
        return work()
    }

    /// One section's live tasks, in stored order. A group's are fetched on their own, not
    /// picked out of everything (with the history, that's most of the work of every tap); Quick
    /// Entry gets its own fetch too.
    func sectionTasks(_ groupID: UUID?) -> [TaskItem] {
        guard let groupID else {
            // Lines without a group, and the finished lines a deleted group left behind (they
            // show under Quick Entry and belong to its order).
            let descriptor = FetchDescriptor<TaskItem>(
                predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group == nil },
                sortBy: [SortDescriptor(\TaskItem.sortOrder)]
            )
            let goneGroups = FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.deletedAt != nil })
            guard var found = try? context.fetch(descriptor), let gone = try? context.fetch(goneGroups) else {
                return liveTasks().filter { $0.groupID == nil }
            }
            for group in gone { found += (group.tasks ?? []).filter { $0.deletedAt == nil } }
            return found.filter { $0.groupID == nil }.sorted { $0.sortOrder < $1.sortOrder }
        }
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group?.uuid == groupID },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        return ((try? context.fetch(descriptor)) ?? []).filter { $0.groupID == groupID }
    }

    func layout(for groupID: UUID?) -> SectionLayout {
        SectionLayout(sectionTasks(groupID))
    }

    // MARK: - Creating

    @discardableResult
    func addTask(_ entry: ParsedEntry, defaultGroupID: UUID?, placement: NewTaskPlacement) -> TaskItem {
        // Something that repeats needs a first date, however it was added.
        let entry = entry.withFirstOccurrence(today: DayBoundary.current.start(of: Date()))
        let group = self.group(id: entry.groupID ?? defaultGroupID)
        let siblings = sectionTasks(group?.uuid)
        let order: Double
        switch placement {
        case .bottom: order = (siblings.map(\.sortOrder).max() ?? 0) + 1
        case .top: order = (siblings.map(\.sortOrder).min() ?? 0) - 1
        }
        let task = TaskItem(title: entry.title, sortOrder: order)
        // A place of its own even when another device added one at the same end before syncing.
        task.sortOrder += (placement == .bottom ? 1 : -1) * Self.tieBreaker(task.uuid)
        context.insert(task)
        task.group = group
        task.priority = entry.priority
        task.dueDate = entry.due
        task.dueHasTime = entry.dueHasTime
        task.tags = entry.tags
        task.estimate = entry.estimate ?? PowerHours.defaultForNewTasks
        if entry.witl, entry.estimate != nil { task.isWITL = true }
        task.recurrence = entry.recurrence
        task.repeatAnchorDay = entry.recurrence == nil ? nil : entry.repeatDay
        task.importance = Matrix.importance(for: entry.priority, current: Matrix.defaultImportance)
        if entry.ongoing { task.isOngoing = true }
        if !entry.notes.isEmpty { task.notes = entry.notes }
        applyTraits(to: task, values: Self.typedValues(entry, task), propose: false)
        applyTypedReminder(entry, to: task)
        save()
        // "plan Monday": on that day's plan (the callers' own "on today's plan" then leaves it).
        if let day = entry.plannedDay { plan([task], for: day) }
        return task
    }

    /// "erinnere mich 30 min vorher", "remind me", "mit Erinnerung" typed with a date: the
    /// reminder is set. A deadline without a time gets one that can remind (the next full hour
    /// today, 9:00 on other days), since a reminder needs a time.
    func applyTypedReminder(_ entry: ParsedEntry, to task: TaskItem) {
        guard let offsets = entry.reminderOffsets, !offsets.isEmpty, let due = task.dueDate else { return }
        if !task.dueHasTime {
            task.dueDate = DeadlineTime.suggested(for: due, today: DayBoundary.current.start(of: Date()), now: Date())
            task.dueHasTime = true
        }
        task.reminderOffsets = Array(Set(task.reminderOffsets + offsets)).sorted(by: >)
    }

    /// Keeps the group (and its Thalia category) a task is checked off in, so a later delete,
    /// move or remap of the group doesn't rewrite past days.
    func keepDoneContext(_ task: TaskItem, groups: [TheoExchange.GroupRecord]) {
        let context = TheoExchange.doneContext(groupID: task.groupID?.uuidString, groups: groups)
        task.setExtra(TheoExchange.doneContextKey, context.raw)
    }

    /// A line that got a title under a finished task: the task is open again (there's work left).
    func reopenParentIfNeeded(_ task: TaskItem) {
        guard !task.isDone, task.deletedAt == nil, !task.trimmedTitle.isEmpty else { return }
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task), let parentIndex = Checklist.parents(depths: layout.depths)[index] else { return }
        let parent = layout.items[parentIndex]
        guard parent.isDone, parent.loggedFor == nil else { return }
        parent.isDone = false
        parent.completedAt = nil
        parent.touch()
        save()
    }

    /// A small fraction from the task's own ID (0 ..< 0.01), so two tasks given the same place
    /// on two devices still differ.
    static func tieBreaker(_ id: UUID) -> Double {
        let bytes = id.uuid
        return (Double(bytes.14) * 256 + Double(bytes.15)) / 65_536 * 0.01
    }

    /// An empty line at the top or bottom of a section, ready for inline editing.
    func newBlankTask(in groupID: UUID?, placement: NewTaskPlacement) -> TaskItem {
        addTask(ParsedEntry(title: ""), defaultGroupID: groupID, placement: placement)
    }

    /// Return key inside a task: a new line directly below, at the same level.
    func insertTask(after task: TaskItem, title: String = "") -> TaskItem {
        // The line right after it as the page shows it; sharing its place, both get room first
        // (else the new line could sort above the one Return was pressed in).
        var layout = self.layout(for: task.groupID)
        if let index = layout.index(of: task), index + 1 < layout.items.count,
           layout.items[index + 1].sortOrder - task.sortOrder < Self.tightGap {
            normalizeIfNeeded(groupID: task.groupID)
            layout = self.layout(for: task.groupID)
        }
        let next = layout.index(of: task).flatMap { $0 + 1 < layout.items.count ? layout.items[$0 + 1] : nil }
        let order = next.map { (task.sortOrder + $0.sortOrder) / 2 } ?? task.sortOrder + 1
        let new = TaskItem(title: title, sortOrder: order, indent: task.indent)
        context.insert(new)
        new.group = task.group?.deletedAt == nil ? task.group : nil
        new.importance = Matrix.defaultImportance
        new.estimate = PowerHours.defaultForNewTasks
        new.plannedDay = task.plannedDay
        if task.plannedDay != nil { new.plannedSince = task.plannedSince }
        applyTraits(to: new, propose: false)
        normalizeIfNeeded(groupID: task.groupID)
        save()
        return new
    }

    /// A new line after `task` and its subtasks, at the same level (inserting between lines).
    func insertSibling(after task: TaskItem, title: String = "") -> TaskItem {
        var layout = self.layout(for: task.groupID)
        guard var index = layout.index(of: task) else { return insertTask(after: task, title: title) }
        var end = layout.blockEnd(after: index)
        // Neighbours sharing a place leave no room between them: give them some first.
        if end < layout.items.count, layout.items[end].sortOrder - layout.items[end - 1].sortOrder < Self.tightGap {
            normalizeIfNeeded(groupID: task.groupID)
            layout = self.layout(for: task.groupID)
            guard let moved = layout.index(of: task) else { return insertTask(after: task, title: title) }
            index = moved
            end = layout.blockEnd(after: index)
        }
        let upper = end < layout.items.count ? layout.items[end].sortOrder : nil
        let new = TaskItem(title: title, sortOrder: midpoint(layout.items[end - 1].sortOrder, upper), indent: layout.depths[index])
        context.insert(new)
        new.group = task.group?.deletedAt == nil ? task.group : nil
        new.importance = Matrix.defaultImportance
        new.estimate = PowerHours.defaultForNewTasks
        new.plannedDay = task.plannedDay
        if task.plannedDay != nil { new.plannedSince = task.plannedSince }
        applyTraits(to: new, propose: false)
        normalizeIfNeeded(groupID: task.groupID)
        save()
        return new
    }

    /// A new subtask of `parent`: the last one, right after its existing subtasks, or with
    /// `first` the first one, right under the parent. Adding work under a finished task reopens it.
    @discardableResult
    func addSubtask(_ entry: ParsedEntry, to parent: TaskItem, first: Bool = false) -> TaskItem {
        let entry = entry.withFirstOccurrence(today: DayBoundary.current.start(of: Date()))
        let layout = self.layout(for: parent.groupID)
        guard let index = layout.index(of: parent) else {
            return addTask(entry, defaultGroupID: parent.groupID, placement: .bottom)
        }
        let order: Double
        if first {
            let next = index + 1 < layout.items.count ? layout.items[index + 1].sortOrder : nil
            order = midpoint(parent.sortOrder, next)
        } else {
            let end = layout.blockEnd(after: index)
            let upper = end < layout.items.count ? layout.items[end].sortOrder : nil
            order = midpoint(layout.items[end - 1].sortOrder, upper)
        }
        let task = TaskItem(title: entry.title, sortOrder: order, indent: layout.depths[index] + 1)
        context.insert(task)
        task.group = parent.group?.deletedAt == nil ? parent.group : nil
        task.priority = entry.priority
        task.dueDate = entry.due
        task.dueHasTime = entry.dueHasTime
        task.tags = entry.tags
        task.estimate = entry.estimate ?? PowerHours.defaultForNewTasks
        if entry.witl, entry.estimate != nil { task.isWITL = true }
        task.recurrence = entry.recurrence
        task.repeatAnchorDay = entry.recurrence == nil ? nil : entry.repeatDay
        task.importance = Matrix.importance(for: entry.priority, current: Matrix.defaultImportance)
        task.plannedDay = parent.plannedDay
        if parent.plannedDay != nil { task.plannedSince = parent.plannedSince }
        if entry.ongoing { task.isOngoing = true }
        if !entry.notes.isEmpty { task.notes = entry.notes }
        applyTraits(to: task, values: Self.typedValues(entry, task), propose: false)
        applyTypedReminder(entry, to: task)
        // Real work under a finished task reopens it; an empty line waiting to be typed into
        // doesn't (it reopens it once it gets a title, `reopenParentIfNeeded`).
        if parent.isDone, !entry.title.trimmingCharacters(in: .whitespaces).isEmpty {
            parent.isDone = false
            parent.completedAt = nil
            parent.touch()
        }
        normalizeIfNeeded(groupID: parent.groupID)
        save()
        if let day = entry.plannedDay { plan([task], for: day) }
        return task
    }

    /// A copy right after the task's block, with its own fresh, open subtasks (the original
    /// keeps its own).
    func duplicate(_ task: TaskItem) {
        let copy = insertSibling(after: task, title: task.title)
        copy.notes = task.notes
        copy.priorityRaw = task.priorityRaw
        copy.importance = task.importance
        copy.estimate = task.estimate
        if task.isWITL { copy.isWITL = true }
        copy.dueDate = task.dueDate
        copy.dueHasTime = task.dueHasTime
        copy.tagsRaw = task.tagsRaw
        copy.recurrenceRaw = task.recurrenceRaw
        copy.repeatAnchorDay = task.repeatAnchorDay
        copy.remindersRaw = task.remindersRaw
        if task.isOngoing { copy.isOngoing = true }
        recreateChecklist(from: task, under: copy)
        save()
    }

    /// Gives `copy` fresh, open lines for the subtasks of `original`: same titles, notes,
    /// estimates, marks and tags, no dates, repeats or focus time, at the same relative depth.
    /// So a repeating or duplicated checklist keeps its steps and the original keeps its own.
    private func recreateChecklist(from original: TaskItem, under copy: TaskItem) {
        let source = layout(for: original.groupID)
        guard let start = source.index(of: original) else { return }
        let end = source.blockEnd(after: start)
        guard end > start + 1 else { return }
        let target = layout(for: copy.groupID)
        guard let copyIndex = target.index(of: copy) else { return }
        let copyDepth = target.depths[copyIndex]
        let upper = target.items.first(where: { $0.sortOrder > copy.sortOrder })?.sortOrder
        var children: [TaskItem] = []
        for index in (start + 1)..<end {
            let line = source.items[index]
            guard line.deletedAt == nil, line.loggedFor == nil else { continue }
            let depth = copyDepth + source.depths[index] - source.depths[start]
            let child = TaskItem(title: line.title, sortOrder: copy.sortOrder, indent: depth)
            context.insert(child)
            child.group = copy.group
            child.notes = line.notes
            child.estimate = line.estimate
            if line.isWITL { child.isWITL = true }
            child.priorityRaw = line.priorityRaw
            child.importance = line.importance
            child.tagsRaw = line.tagsRaw
            if line.isOngoing { child.isOngoing = true }
            // Whose step it is: two devices' copies land at the same place and their steps mix.
            child.setExtra(Self.stepOfKey, copy.uuid.uuidString)
            child.plannedDay = copy.plannedDay
            if copy.plannedDay != nil { child.plannedSince = copy.plannedSince }
            children.append(child)
        }
        guard !children.isEmpty else { return }
        assignOrders(children, lower: copy.sortOrder, upper: upper)
        normalizeIfNeeded(groupID: copy.groupID)
    }

    // MARK: - Completing

    func toggle(_ task: TaskItem) {
        setDone([task], !task.isDone)
    }

    /// Checks tasks off or reopens them. Checking off a parent closes its open subtasks and
    /// remembers that, a repeating task files its next occurrence, an ongoing one is logged.
    /// Reopening undoes what the check did: the subtasks it closed open again and a next
    /// occurrence nobody has changed yet is taken back (the task gets its repeat back), and so
    /// are the logs of ongoing subtasks it made. `at`: when it was checked off (a widget's
    /// check-off is applied later, at its own time).
    func setDone(_ tasks: [TaskItem], _ done: Bool, at when: Date = Date()) {
        let now = min(when, Date())
        var touched = Set<ObjectIdentifier>()
        var logs: [ObjectIdentifier: TaskItem] = [:]
        let exchangeGroups = done ? liveGroups().map(\.exchangeRecord) : []
        func apply(_ task: TaskItem) {
            guard !touched.contains(ObjectIdentifier(task)) else { return }
            touched.insert(ObjectIdentifier(task))
            // An ongoing task is never finished: checking it off logs a finished copy.
            if done && task.isOngoing && !task.isDone {
                logs[ObjectIdentifier(task)] = logOngoing(task, at: now)
                return
            }
            // Unchecking a logged copy takes the log back (once).
            if !done && task.isDone, let original = task.loggedFor {
                if task.deletedAt == nil { unlog(task, original: original) }
                return
            }
            guard task.isDone != done else { return }
            task.isDone = done
            task.completedAt = done ? now : nil
            if done {
                task.deferredUntil = nil
                task.plannedSince = nil
                keepDoneContext(task, groups: exchangeGroups)
            } else {
                task.doneWith = nil
                task.setExtra(TheoExchange.doneContextKey, nil)
            }
            task.touch()
        }
        // Parents before their subtasks (a selection comes in any order): a repeating subtask
        // finished with its parent is handled once, and its next occurrence, made while the
        // parent's block is checked off, isn't checked off with it.
        for task in tasks.inManualOrder() {
            let wasDone = task.isDone
            if done && task.isOngoing {
                apply(task)
                continue
            }
            let parentRepeats = task.recurrence != nil
            apply(task)
            if done {
                // Completing a parent completes its subtasks, like checking off a whole block.
                var repeatingSteps: [TaskItem] = []
                for child in layout(for: task.groupID).block(of: task).dropFirst() {
                    let wasOpen = !child.isDone && !child.isOngoing
                    let repeats = wasOpen && child.recurrence != nil
                    let logsHere = child.isOngoing && !child.isDone && !touched.contains(ObjectIdentifier(child))
                    apply(child)
                    if wasOpen && child.isDone { child.doneWith = task.uuid }
                    // The log an ongoing subtask got goes away again when the parent reopens.
                    if logsHere, let log = logs[ObjectIdentifier(child)] { log.doneWith = task.uuid }
                    if repeats && child.isDone { repeatingSteps.append(child) }
                }
                if !wasDone { scheduleNextOccurrence(of: task, now: now) }
                // A repeating subtask keeps repeating after its (non-repeating) parent is done:
                // its next occurrence goes right after the parent, at the parent's level.
                // (A repeating parent brings its steps back itself.)
                if !parentRepeats {
                    for step in repeatingSteps { scheduleNextOccurrence(of: step, now: now, after: task) }
                }
            } else if wasDone && task.loggedFor == nil {
                for child in layout(for: task.groupID).block(of: task).dropFirst() where child.isDone && child.doneWith == task.uuid {
                    apply(child)
                    takeBackNextCopy(of: child, at: now)
                }
                for log in sectionTasks(task.groupID) where log.isDone && log.doneWith == task.uuid {
                    if let original = log.loggedFor { unlog(log, original: original) }
                }
                takeBackNextCopy(of: task, at: now)
            }
        }
        save()
    }

    /// Start of the logical day after the one `now` is in, as a calendar midnight (the form
    /// deadlines without a time and planned days are stored in).
    private func logicalTomorrow(after now: Date) -> Date {
        let boundary = DayBoundary.current
        return Calendar.current.startOfDay(for: boundary.dayStart(byAdding: 1, to: boundary.start(of: now)))
    }

    /// Checking off an ongoing task: a finished copy goes to the end of its section (it counts
    /// in History and the day review, Power Hours and focus time included) and the task stays
    /// open. With a repeat whose day has come, its deadline moves to the next occurrence and it's
    /// planned for that day, so it comes back on its own. Otherwise, planned for that day or
    /// earlier, it comes off the plan: the copy shows there as done.
    @discardableResult
    private func logOngoing(_ task: TaskItem, at now: Date) -> TaskItem {
        let order = (sectionTasks(task.groupID).map(\.sortOrder).max() ?? 0) + 1
        let log = TaskItem(title: task.title, sortOrder: order)
        // Its own place even when another device logged one at the end before syncing.
        log.sortOrder += Self.tieBreaker(log.uuid)
        context.insert(log)
        log.group = task.group?.deletedAt == nil ? task.group : nil
        log.isDone = true
        log.completedAt = now
        log.estimate = task.estimate
        if task.isWITL { log.isWITL = true }
        log.focusSeconds = task.focusSeconds
        log.importance = task.importance
        log.priorityRaw = task.priorityRaw
        log.tagsRaw = task.tagsRaw
        log.plannedDay = task.plannedDay
        log.loggedFor = task.uuid
        keepDoneContext(log, groups: liveGroups().map(\.exchangeRecord))
        task.focusSeconds = 0
        task.lastDoneAt = now
        let calendar = Calendar.current
        let tomorrow = logicalTomorrow(after: now)
        if let recurrence = task.recurrence, let stored = task.dueDate, let due = task.dueLocal, due < tomorrow {
            // A second log on the same day doesn't push it further: the deadline is ahead then.
            // (A whole-day deadline counts on the day it is here, also after a trip.)
            log.prevDue = stored
            let anchor = recurrence.keepsDayOfMonth ? (task.repeatAnchorDay ?? calendar.component(.day, from: due)) : nil
            let next = recurrence.nextOccurrence(after: due, notBefore: tomorrow, anchorDay: anchor, calendar: calendar)
            task.dueDate = next
            task.repeatAnchorDay = anchor
            task.plannedDay = calendar.startOfDay(for: next)
            task.plannedSince = task.plannedDay
        } else if let planned = task.plannedDayLocal,
                  planned <= calendar.startOfDay(for: DayBoundary.current.start(of: now)) {
            // Planned for Theo's today or earlier (after midnight but before the day starts,
            // that's still yesterday: a plan for tomorrow stays).
            task.plannedDay = nil
            task.plannedSince = nil
        }
        task.touch()
        return log
    }

    /// Takes a log back: the copy goes away and the ongoing task is planned again where it was.
    /// When the log moved a repeating deadline on (and no later log followed), that deadline
    /// comes back too.
    private func unlog(_ log: TaskItem, original id: UUID) {
        if let original = task(id: id), original.deletedAt == nil {
            original.focusSeconds += log.focusSeconds
            let others = logs(of: id).filter { $0 !== log }
            let isLatest = !others.contains { ($0.completedAt ?? .distantPast) > (log.completedAt ?? .distantPast) }
            if let prevDue = log.prevDue, isLatest {
                original.dueDate = prevDue
                original.plannedDay = log.plannedDay
                original.plannedSince = log.plannedDay
            } else if original.plannedDay == nil, let planned = log.plannedDay {
                original.plannedDay = planned
                if original.plannedSince == nil { original.plannedSince = planned }
            }
            original.lastDoneAt = others.compactMap(\.completedAt).max()
            original.touch()
        }
        log.deletedAt = Date()
        log.touch()
    }

    /// Turns tasks into ongoing ones (or back).
    func setOngoing(_ tasks: [TaskItem], _ ongoing: Bool) {
        for task in tasks where task.isOngoing != ongoing {
            task.isOngoing = ongoing
            if ongoing && task.isDone {
                task.isDone = false
                task.completedAt = nil
            }
            task.touch()
        }
        save()
    }

    /// Completing a repeating task files its next occurrence right after it (after its
    /// subtasks), planned for that day, with fresh open steps. The finished one stays in History
    /// with its own checked-off steps and without the repeat, and remembers the copy so
    /// reopening it can take the copy back. Without a deadline the repeat counts from today; an
    /// overdue one catches up to tomorrow at the earliest, never to a day already past.
    private func scheduleNextOccurrence(of task: TaskItem, now: Date, after place: TaskItem? = nil) {
        guard let recurrence = task.recurrence else { return }
        let calendar = Calendar.current
        let base = task.dueLocal ?? calendar.startOfDay(for: DayBoundary.current.start(of: now))
        let anchor = recurrence.keepsDayOfMonth ? (task.repeatAnchorDay ?? calendar.component(.day, from: base)) : nil
        let next = recurrence.nextOccurrence(after: base, notBefore: logicalTomorrow(after: now), anchorDay: anchor, calendar: calendar)
        let copy = place == nil ? (takePlace(of: task) ?? insertSibling(after: task, title: task.title))
            : insertSibling(after: place ?? task, title: task.title)
        // Two devices checking it off before they sync each file a copy: they find each other by this.
        copy.setExtra(Self.repeatOfKey, task.uuid.uuidString)
        copy.notes = task.notes
        copy.priorityRaw = task.priorityRaw
        copy.tagsRaw = task.tagsRaw
        copy.estimate = task.estimate
        if task.isWITL { copy.isWITL = true }
        copy.urgency = task.urgency
        copy.importance = task.importance
        copy.recurrenceRaw = task.recurrenceRaw
        copy.remindersRaw = task.remindersRaw
        copy.dueDate = next
        copy.dueHasTime = task.dueHasTime
        copy.repeatAnchorDay = anchor
        // A repeat is planned for its day on its own.
        copy.plannedDay = calendar.startOfDay(for: next)
        copy.plannedSince = copy.plannedDay
        recreateChecklist(from: task, under: copy)
        task.recurrenceRaw = ""
        task.nextCopyID = copy.uuid
    }

    /// The next occurrence of a top-level repeating task takes its place in the list, and the
    /// finished one (with its steps) moves to the end of the section: the copy doesn't squeeze
    /// into ever smaller gaps, which made a daily repeat renumber its whole group every few
    /// weeks (and sync every line of it). Subtasks keep the old way (nil).
    private func takePlace(of task: TaskItem) -> TaskItem? {
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task), layout.depths[index] == 0 else { return nil }
        let slot = task.sortOrder
        let block = layout.block(of: task)
        let last = layout.items.last?.sortOrder ?? slot
        assignOrders(block, lower: last, upper: nil)
        let copy = TaskItem(title: task.title, sortOrder: slot, indent: 0)
        context.insert(copy)
        copy.group = task.group?.deletedAt == nil ? task.group : nil
        copy.importance = Matrix.defaultImportance
        copy.estimate = PowerHours.defaultForNewTasks
        applyTraits(to: copy, propose: false)
        return copy
    }

    /// Reopening a repeating task takes back the next occurrence its check filed, as long as
    /// nobody has changed that copy (judged by what it says, not by timestamps: the Mac's
    /// inspector edits without touching them). The task gets its repeat back. A changed copy
    /// stays, and so does the task as it is.
    private func takeBackNextCopy(of task: TaskItem, at now: Date) {
        guard let id = task.nextCopyID else { return }
        task.nextCopyID = nil
        guard let copy = self.task(id: id), copy.deletedAt == nil, !copy.isDone,
              copy.groupID == task.groupID,
              copy.title == task.title, copy.notes == task.notes,
              copy.estimate == task.estimate, copy.priorityRaw == task.priorityRaw,
              copy.importance == task.importance, copy.tagsRaw == task.tagsRaw else { return }
        let copyBlock = layout(for: copy.groupID).block(of: copy)
        let copySteps = copyBlock.dropFirst().filter { $0.loggedFor == nil }
        let ownSteps = layout(for: task.groupID).block(of: task).dropFirst().filter { $0.loggedFor == nil }
        guard copySteps.allSatisfy({ !$0.isDone }), copySteps.map(\.title) == ownSteps.map(\.title) else { return }
        let slot = copy.sortOrder
        let copyWasTopLevel = layout(for: copy.groupID).depth(of: copy) == 0
        for item in copyBlock {
            item.deletedAt = now
            item.touch()
        }
        task.recurrenceRaw = copy.recurrenceRaw
        task.repeatAnchorDay = copy.repeatAnchorDay
        // Back to the place the copy had taken (`takePlace`).
        let ownLayout = layout(for: task.groupID)
        if copyWasTopLevel, ownLayout.depth(of: task) == 0 {
            let ownBlock = ownLayout.block(of: task)
            let ownIDs = Set(ownBlock.map(ObjectIdentifier.init))
            let others = ownLayout.items.filter { !ownIDs.contains(ObjectIdentifier($0)) && $0.deletedAt == nil }
            let lower = others.filter { $0.sortOrder < slot }.map(\.sortOrder).max()
            let upper = others.filter { $0.sortOrder >= slot }.map(\.sortOrder).min()
            assignOrders(ownBlock, lower: lower, upper: upper)
        }
    }

    // MARK: - Deleting

    /// Soft delete (with subtasks). Returns everything that was deleted, for Undo.
    @discardableResult
    func delete(_ tasks: [TaskItem]) -> [TaskItem] {
        let now = Date()
        var deleted: [TaskItem] = []
        var seen = Set<ObjectIdentifier>()
        for task in tasks {
            for item in layout(for: task.groupID).block(of: task) where !seen.contains(ObjectIdentifier(item)) {
                seen.insert(ObjectIdentifier(item))
                item.deletedAt = now
                item.touch()
                deleted.append(item)
            }
        }
        save()
        return deleted
    }

    /// Lines whose group is still deleted come back to Quick Entry: after its own lines, one
    /// former group after another, each block starting at the top level, so none lands inside
    /// (or takes in the steps of) a Quick Entry task.
    func restore(_ tasks: [TaskItem]) {
        var homeless: [UUID: [TaskItem]] = [:]
        for task in tasks {
            let deletedAt = task.deletedAt
            task.deletedAt = nil
            if let group = task.group, let gone = group.deletedAt {
                // Deleted with its group or before it, the line still has a place in the
                // group's order. (A finished line the group left in Quick Entry and deleted
                // there since already has one in Quick Entry's.)
                if let deletedAt, deletedAt.timeIntervalSince(gone) < 2 {
                    homeless[group.uuid, default: []].append(task)
                }
                task.group = nil
                task.formerPlace = nil
            }
            task.touch()
        }
        if !homeless.isEmpty {
            let moving = Set(homeless.values.joined().map(ObjectIdentifier.init))
            var lower = sectionTasks(nil).filter { !moving.contains(ObjectIdentifier($0)) }.map(\.sortOrder).max()
            for key in homeless.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
                let layout = SectionLayout(homeless[key] ?? [])
                for (index, item) in layout.items.enumerated() where item.indent != layout.depths[index] {
                    item.indent = layout.depths[index]
                }
                assignOrders(layout.items, lower: lower, upper: nil)
                lower = layout.items.last?.sortOrder
            }
        }
        save()
    }

    /// Recently Deleted's Restore: each task comes back with the lines of its block that went
    /// with it in the same delete (same moment, same group), so a parent gets its steps back.
    /// A line whose parent stays deleted comes back at its closest remaining level instead of
    /// under whatever line now sits above it. Logs of ongoing tasks come back on their own.
    func restoreWithBlock(_ tasks: [TaskItem]) {
        let deleted = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt != nil }))) ?? []
        let requested = Set(tasks.map(ObjectIdentifier.init))
        var restoring: [TaskItem] = []
        var seen = Set<ObjectIdentifier>()
        for task in tasks.sorted(by: { $0.sortOrder < $1.sortOrder }) {
            guard let deletedAt = task.deletedAt, !seen.contains(ObjectIdentifier(task)) else { continue }
            guard task.loggedFor == nil else {
                seen.insert(ObjectIdentifier(task))
                restoring.append(task)
                continue
            }
            let groupUUID = task.group?.uuid
            let together = deleted.filter { other in
                guard let otherDeleted = other.deletedAt, other.loggedFor == nil else { return false }
                return other.group?.uuid == groupUUID && abs(otherDeleted.timeIntervalSince(deletedAt)) < 1
            }
            let togetherIDs = Set(together.map(ObjectIdentifier.init))
            // The section as it was: what's still there plus what went in the same delete.
            let sectionIsLive = task.group == nil || task.group?.deletedAt == nil
            let layout = SectionLayout((sectionIsLive ? sectionTasks(task.groupID) : []) + together)
            guard let index = layout.index(of: task) else { continue }
            var ancestors: [Int] = []
            var level = layout.depths[index]
            var j = index - 1
            while j >= 0 && level > 0 {
                if layout.depths[j] < level {
                    ancestors.append(j)
                    level = layout.depths[j]
                }
                j -= 1
            }
            // A parent picked as well brings this line back with its own block.
            if ancestors.contains(where: { requested.contains(ObjectIdentifier(layout.items[$0])) }) { continue }
            let keptParent = ancestors.first { !togetherIDs.contains(ObjectIdentifier(layout.items[$0])) }
            let shift = layout.depths[index] - (keptParent.map { layout.depths[$0] + 1 } ?? 0)
            for i in index..<layout.blockEnd(after: index) {
                let item = layout.items[i]
                guard togetherIDs.contains(ObjectIdentifier(item)), !seen.contains(ObjectIdentifier(item)) else { continue }
                seen.insert(ObjectIdentifier(item))
                if shift > 0 { item.indent = max(0, layout.depths[i] - shift) }
                restoring.append(item)
            }
        }
        restore(restoring)
    }

    func purge(_ tasks: [TaskItem]) {
        for task in tasks { context.delete(task) }
        save()
    }

    func purge(_ groups: [TaskGroup]) {
        for group in groups {
            for task in group.tasks ?? [] where task.deletedAt != nil { context.delete(task) }
            context.delete(group)
        }
        save()
    }

    /// Lines that were created inline but never got any text disappear silently. They are
    /// soft-deleted (safe while a list still references them) and purged on next launch.
    /// Only a line that is truly empty: no text, no subtasks, no deadline, repeat or reminder,
    /// not finished. A parent whose title was cleared stays (its subtasks would otherwise slip
    /// under the line above, and it wouldn't be in Recently Deleted).
    func discardIfEmpty(_ task: TaskItem) {
        guard isDisposable(task) else { return }
        task.deletedAt = Date()
        task.touch()
        save()
    }

    /// An empty line nothing else depends on (see `discardIfEmpty`).
    func isDisposable(_ task: TaskItem) -> Bool {
        guard task.trimmedTitle.isEmpty, task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              task.deletedAt == nil, !task.isDone, task.dueDate == nil, task.recurrenceRaw.isEmpty,
              task.remindersRaw.isEmpty, task.loggedFor == nil, !task.isOngoing else { return false }
        return layout(for: task.groupID).block(of: task).count <= 1
    }

    /// Empty lines left behind (a page left while a new line was still empty, a paste or a +
    /// that made one): gone at launch and when a new day starts, once they're a few minutes old,
    /// so they don't count Power Hours or rings.
    /// `sparing`: lines still in use (the one being typed in, the one Details shows).
    /// Returns the lines it put away.
    @discardableResult
    func discardStaleEmptyLines(now: Date = Date(), sparing: Set<UUID> = []) -> Set<UUID> {
        let cutoff = now.addingTimeInterval(-10 * 60)
        // Only open lines without a deadline can be empty ones (see `isDisposable`): the
        // finished history isn't read for this, at launch or at a new day.
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && task.isDone == false && task.dueDate == nil && task.createdAt < cutoff
            },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        let lines = (try? context.fetch(descriptor)) ?? liveTasks()
        let candidates = lines.filter { $0.trimmedTitle.isEmpty && $0.createdAt < cutoff && !sparing.contains($0.uuid) }
        var discarded = Set<UUID>()
        for task in candidates where isDisposable(task) {
            task.deletedAt = now
            task.touch()
            discarded.insert(task.uuid)
        }
        if !discarded.isEmpty { save() }
        return discarded
    }

    /// A blank line in the trash: nothing in it worth keeping for 30 days.
    private static func isBlankTrash(_ task: TaskItem) -> Bool {
        task.trimmedTitle.isEmpty && task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && task.dueDate == nil && task.recurrenceRaw.isEmpty && task.remindersRaw.isEmpty
            && !task.isDone && task.loggedFor == nil && !task.isOngoing
    }

    /// Hard-deletes items that have been in Recently Deleted for more than 30 days (and blank
    /// lines thrown away over ten minutes ago), after clearing away stale empty lines. Those put away in
    /// this same pass stay in the trash until the next one (a list may still show them), and a
    /// blank line deleted together with others (a subtask of a deleted task) stays with them, so
    /// putting the task back brings it back whole.
    func purgeExpired(now: Date = Date(), sparing: Set<UUID> = []) {
        let justDiscarded = discardStaleEmptyLines(now: now, sparing: sparing)
        let cutoff = now.addingTimeInterval(-30 * 86_400)
        // This pass can come while Theo is in use (once iCloud has delivered, `AppModel`), not
        // only at launch: a blank line thrown away in the last few minutes may still be taken
        // back (the Undo toast, ⌘Z, a shake), so it goes at a later pass.
        let recently = now.addingTimeInterval(-10 * 60)
        let tasks = (try? context.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt != nil }))) ?? []
        let groups = (try? context.fetch(FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.deletedAt != nil }))) ?? []
        var deletedTogether: [String: Int] = [:]
        func batchKey(_ task: TaskItem) -> String {
            (task.groupID?.uuidString ?? "-") + "@" + String(Int((task.deletedAt ?? now).timeIntervalSinceReferenceDate))
        }
        // Only lines worth keeping count: several blank lines put away at once still go.
        for task in tasks where !Self.isBlankTrash(task) { deletedTogether[batchKey(task), default: 0] += 1 }
        var changed = false
        for task in tasks {
            let expired = (task.deletedAt ?? now) < cutoff
            let blank = Self.isBlankTrash(task) && (task.deletedAt ?? now) < recently
                && !justDiscarded.contains(task.uuid) && deletedTogether[batchKey(task)] == nil
            guard expired || blank else { continue }
            context.delete(task)
            changed = true
        }
        for group in groups where (group.deletedAt ?? now) < cutoff {
            context.delete(group)
            changed = true
        }
        if changed { save() }
    }

    // MARK: - Attributes

    /// The marks and importance move together: a mark sets a matching importance level.
    func setPriority(_ tasks: [TaskItem], _ priority: Priority) {
        for task in tasks {
            task.importance = Matrix.importance(for: priority, current: task.importance)
            task.priority = priority
            task.touch()
        }
        save()
    }

    /// Importance (0.1...1); the priority marks follow it.
    func setImportance(_ tasks: [TaskItem], _ importance: Double) {
        for task in tasks {
            task.importance = min(1, max(0.1, importance))
            task.priority = Matrix.priority(forImportance: task.importance)
            task.touch()
        }
        save()
    }

    /// Moves the deadline to `days` from today, keeping its time of day; nil clears it (a
    /// deadline beyond the matrix's two weeks stays).
    func setDueDay(_ task: TaskItem, days: Int?, today: Date) {
        let calendar = Calendar.current
        let before = task.dueDate
        defer {
            // A deadline moved by hand is the new day a monthly repeat keeps.
            if task.dueDate != before { task.repeatAnchorDay = nil }
        }
        guard let days else {
            if let due = task.dueLocal, (Matrix.daysUntil(due, today: today) ?? 0) <= Matrix.horizonDays {
                task.dueDate = nil
                task.dueHasTime = false
            }
            return
        }
        let day = calendar.date(byAdding: .day, value: days, to: calendar.startOfDay(for: today)) ?? today
        if task.dueHasTime, let due = task.dueDate {
            let time = calendar.dateComponents([.hour, .minute], from: due)
            task.dueDate = calendar.date(bySettingHour: time.hour ?? 9, minute: time.minute ?? 0, second: 0, of: day)
        } else {
            task.dueDate = day
            task.dueHasTime = false
        }
    }

    /// Where it was dropped on the matrix: deadline in days (nil = no date) and importance level.
    func placeOnMatrix(_ task: TaskItem, days: Int?, level: Int, today: Date) {
        setDueDay(task, days: days, today: today)
        task.importance = Matrix.importance(forLevel: level)
        task.priority = Matrix.priority(forImportance: task.importance)
        task.touch()
        save()
    }

    /// Takes over a ranking position (importance plus urgency, as from `Matrix.between`).
    func applyRank(_ task: TaskItem, importance: Double, urgency: Double, today: Date) {
        if task.dueDate == nil || urgency > 0 { setDueDay(task, days: Matrix.days(forUrgency: urgency), today: today) }
        task.importance = min(1, max(0.1, importance))
        task.priority = Matrix.priority(forImportance: task.importance)
        task.touch()
        save()
    }

    /// After dragging a task between two others: only its importance changes, just enough to
    /// rank between them. Its deadline stays. Two neighbours that rank the same are told apart
    /// by their group's order and then their stored order, so the task also takes the stored
    /// place between them (`settleTie`): a drop between two equal tasks stays there instead of
    /// gliding back. Returns false when it can't rank there (its deadline ranks it higher or
    /// lower than any importance can make up for).
    @discardableResult
    func rank(_ task: TaskItem, between above: TaskItem?, and below: TaskItem?, today: Date) -> Bool {
        let scoreAbove = above?.matrixScore(today: today)
        let scoreBelow = below?.matrixScore(today: today)
        let target: Double
        switch (scoreAbove, scoreBelow) {
        case let (a?, b?): target = (a + b) / 2
        case let (a?, nil): target = a - 0.03
        case let (nil, b?): target = b + 0.03
        case (nil, nil): return true
        }
        setImportance([task], Matrix.importance(toReach: target, urgency: task.matrixPosition(today: today).urgency))
        let score = task.matrixScore(today: today)
        if let a = scoreAbove, let b = scoreBelow, abs(a - b) < 1e-9, abs(score - a) < 1e-9 {
            return settleTie(task, above: above, below: below)
        }
        let fitsUnderAbove = scoreAbove.map { score <= $0 + 1e-9 } ?? true
        let fitsOverBelow = scoreBelow.map { score >= $0 - 1e-9 } ?? true
        return fitsUnderAbove && fitsOverBelow
    }

    /// A task now ranks the same as both its new neighbours: it takes the stored place right
    /// before the one below (or right after the one above) when that one is a top-level task of
    /// its own group, which puts it between them in every ranked list. Returns false when
    /// neither is (then the groups' order decides).
    @discardableResult
    func settleTie(_ task: TaskItem, above: TaskItem?, below: TaskItem?) -> Bool {
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task), layout.depths[index] == 0 else { return false }
        let block = layout.block(of: task)
        let blockIDs = Set(block.map(ObjectIdentifier.init))
        func topLevelIndex(_ other: TaskItem?) -> Int? {
            guard let other, other.groupID == task.groupID, !blockIDs.contains(ObjectIdentifier(other)),
                  let found = layout.index(of: other), layout.depths[found] == 0 else { return nil }
            return found
        }
        if let belowIndex = topLevelIndex(below) {
            // Already right before it.
            if index < belowIndex, layout.blockEnd(after: index) == belowIndex { return true }
            var lowerIndex = belowIndex - 1
            while lowerIndex >= 0, blockIDs.contains(ObjectIdentifier(layout.items[lowerIndex])) { lowerIndex -= 1 }
            assignOrders(block, lower: lowerIndex >= 0 ? layout.items[lowerIndex].sortOrder : nil, upper: layout.items[belowIndex].sortOrder)
        } else if let aboveIndex = topLevelIndex(above) {
            let end = layout.blockEnd(after: aboveIndex)
            if end == index { return true }
            var upperIndex = end
            while upperIndex < layout.items.count, blockIDs.contains(ObjectIdentifier(layout.items[upperIndex])) { upperIndex += 1 }
            assignOrders(block, lower: layout.items[end - 1].sortOrder,
                         upper: upperIndex < layout.items.count ? layout.items[upperIndex].sortOrder : nil)
        } else {
            return false
        }
        normalizeIfNeeded(groupID: task.groupID)
        save()
        return true
    }

    /// Moves deadlines `days` after today (keeping the time), e.g. to push something overdue.
    func postpone(_ tasks: [TaskItem], days: Int, today: Date) {
        for task in tasks {
            setDueDay(task, days: days, today: today)
            task.touch()
        }
        save()
    }

    /// Plans tasks (with their subtasks) for a day; nil takes them off any plan.
    func plan(_ tasks: [TaskItem], for day: Date?) {
        let key = day.map { Calendar.current.startOfDay(for: $0) }
        // Only days that have begun go into the plan history: a plan for a later day that's
        // moved again before it comes was never that day's plan.
        let today = Calendar.current.startOfDay(for: DayBoundary.current.start(of: Date()))
        var seen = Set<ObjectIdentifier>()
        for task in tasks {
            for item in layout(for: task.groupID).block(of: task) where !seen.contains(ObjectIdentifier(item)) {
                seen.insert(ObjectIdentifier(item))
                // Old ongoing logs can still sit inside a parent's block: they keep the day they
                // were logged on, so History and the Day Review don't move.
                guard item === task || item.loggedFor == nil else { continue }
                guard item.plannedDay != key else { continue }
                // Moving it to another day (carrying it over, Tomorrow) keeps the day its run of
                // plans began; a fresh plan starts one. The day it leaves stays in its plan history.
                if let key {
                    if !item.isDone && (item.plannedDay == nil || item.plannedSince == nil) { item.plannedSince = key }
                    // (Read as a day here: one planned in another time zone is still that day.)
                    if let previous = item.plannedDayLocal, previous <= today { item.notePlanned(previous) }
                    if key <= today { item.notePlanned(key) }
                } else {
                    item.plannedSince = nil
                }
                item.plannedDay = key
                item.touch()
            }
        }
        save()
    }

    /// One-time: open tasks from before the default Power Hours get it too (finished ones keep
    /// what they had, so past days don't change).
    func applyDefaultEstimateOnce() {
        let key = "defaultEstimateApplied"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let value = PowerHours.defaultForNewTasks
        if value > 0 {
            for task in liveTasks() where !task.isDone && task.estimate <= 0 {
                task.estimate = value
            }
            save()
        }
        UserDefaults.standard.set(true, forKey: key)
    }

    /// One-time: older tasks only had priority marks; give them a matching importance. Also
    /// runs the later one-time repairs (AppModel calls this at every launch).
    func syncImportanceWithPriority() {
        runOneTimeRepairs()
        let key = "importanceFromPriority"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        for task in liveTasks() where task.priority != .normal && Matrix.priority(forImportance: task.importance) != task.priority {
            task.importance = Matrix.importance(for: task.priority, current: task.importance)
        }
        save()
        UserDefaults.standard.set(true, forKey: key)
    }

    /// Repairs, once per device, what older versions left behind: tasks whose marks ("!!"
    /// typed into a line, Duplicate) disagree with their importance get the importance the marks
    /// stand for, and open repeating tasks without a deadline (added by paste, the menu bar or
    /// the Watch) get today as their first date, so checking them off files the next one.
    func runOneTimeRepairs() {
        let defaults = UserDefaults.standard
        let importanceKey = "importanceFromPriority2"
        let firstDateKey = "repeatFirstDate"
        let fixImportance = !defaults.bool(forKey: importanceKey)
        let fixFirstDate = !defaults.bool(forKey: firstDateKey)
        guard fixImportance || fixFirstDate else { return }
        let today = Calendar.current.startOfDay(for: DayBoundary.current.start(of: Date()))
        for task in liveTasks() {
            if fixImportance && Matrix.priority(forImportance: task.importance) != task.priority {
                task.importance = Matrix.importance(for: task.priority, current: task.importance)
            }
            if fixFirstDate && !task.isDone && task.dueDate == nil && task.recurrence != nil {
                task.dueDate = today
                task.dueHasTime = false
            }
        }
        save()
        defaults.set(true, forKey: importanceKey)
        defaults.set(true, forKey: firstDateKey)
    }

    func setEstimate(_ tasks: [TaskItem], _ powerHours: Double) {
        for task in tasks {
            task.estimate = max(0, powerHours)
            task.touch()
        }
        save()
    }

    /// Marks tasks' Power Hours as done during tutoring (WITL) or as focus hours.
    func setWITL(_ tasks: [TaskItem], _ on: Bool) {
        for task in tasks where task.isWITL != on {
            task.isWITL = on
            task.touch()
        }
        save()
    }

    /// Sets how tasks repeat. Something that repeats needs a first date: without a deadline
    /// it gets today.
    func setRecurrence(_ tasks: [TaskItem], _ recurrence: Recurrence?) {
        let today = Calendar.current.startOfDay(for: DayBoundary.current.start(of: Date()))
        for task in tasks {
            if task.recurrence != recurrence { task.repeatAnchorDay = nil }
            task.recurrence = recurrence
            if recurrence != nil && task.dueDate == nil {
                task.dueDate = today
                task.dueHasTime = false
            }
            task.touch()
        }
        save()
    }

    func setReminders(_ task: TaskItem, _ offsets: [Int]) {
        task.reminderOffsets = offsets
        task.touch()
        save()
    }

    func addFocusTime(_ task: TaskItem, seconds: Double) {
        guard seconds > 0 else { return }
        task.focusSeconds += seconds
        task.touch()
        save()
    }

    func cyclePriority(_ task: TaskItem) {
        let next = Priority(rawValue: (task.priority.rawValue + 1) % 4) ?? .normal
        setPriority([task], next)
    }

    /// Sets the deadline. `keepTime`: a day without a time (the quick buttons: Tomorrow, Next
    /// Week ...) keeps the time a deadline already has, and so its reminders. No deadline also
    /// ends a repeat (it would have no day to repeat from, and nowhere to be seen or changed).
    func setDue(_ tasks: [TaskItem], _ date: Date?, hasTime: Bool = false, keepTime: Bool = true) {
        let calendar = Calendar.current
        for task in tasks {
            var due = date.map { hasTime ? $0 : calendar.startOfDay(for: $0) }
            var timed = date == nil ? false : hasTime
            if keepTime, !hasTime, let day = due, task.dueHasTime, let old = task.dueDate {
                let time = calendar.dateComponents([.hour, .minute], from: old)
                due = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? day
                timed = true
            }
            // A deadline moved by hand is the new day a monthly repeat keeps.
            if task.dueDate != due { task.repeatAnchorDay = nil }
            if due == nil, !task.recurrenceRaw.isEmpty { task.recurrenceRaw = "" }
            task.dueDate = due
            task.dueHasTime = timed
            task.touch()
        }
        save()
    }

    /// Hides tasks from Today until the given logical day starts (the old way of putting a
    /// task off; "Tomorrow" now plans it for tomorrow instead).
    func deferTasks(_ tasks: [TaskItem], until dayStart: Date?) {
        for task in tasks {
            task.deferredUntil = dayStart
            task.touch()
        }
        save()
    }

    func setTags(_ task: TaskItem, _ tags: [String]) {
        task.tags = tags
        task.touch()
        save()
    }

    func addTag(_ tasks: [TaskItem], _ tag: String) {
        for task in tasks {
            task.tags = task.tags + [tag]
            task.touch()
        }
        save()
    }

    // MARK: - Starting over

    /// "Replace open tasks" before an import: the open tasks go to Recently Deleted (kept there
    /// for 30 days). Finished tasks (History, the day review, Thalia's hours) and the groups
    /// themselves (colours, icons, traits, Thalia categories, favourites) stay, also those
    /// nothing is imported into; the import files into the groups by name. Returns what was
    /// removed, for Undo.
    @discardableResult
    func clearEverything() -> (tasks: [TaskItem], groups: [TaskGroup]) {
        let now = Date()
        let tasks = liveTasks().filter { !$0.isDone }
        for task in tasks {
            task.deletedAt = now
            task.touch()
        }
        save()
        return (tasks, [])
    }

    /// Groups that hold no task anymore (in themselves or a subgroup) go to Recently Deleted,
    /// except `keeping`. Returns them, for Undo.
    func removeEmptyGroups(keeping: Set<UUID> = []) -> [TaskGroup] {
        let groups = liveGroups()
        let used = Set(liveTasks().compactMap(\.groupID))
        var holding: Set<UUID> = []
        for group in groups where used.contains(group.uuid) {
            var current: TaskGroup? = group
            var seen: Set<UUID> = []
            while let check = current, !seen.contains(check.uuid) {
                holding.insert(check.uuid)
                seen.insert(check.uuid)
                current = check.parentUUID.flatMap { id in groups.first { $0.uuid == id } }
            }
        }
        let now = Date()
        let empty = groups.filter { !holding.contains($0.uuid) && !keeping.contains($0.uuid) }
        for group in empty {
            group.deletedAt = now
            group.touch()
        }
        if !empty.isEmpty { save() }
        return empty
    }

    func undoClear(_ cleared: (tasks: [TaskItem], groups: [TaskGroup])) {
        for group in cleared.groups {
            group.deletedAt = nil
            group.touch()
        }
        for task in cleared.tasks {
            task.deletedAt = nil
            task.touch()
        }
        save()
    }

    // MARK: - Group traits

    /// A group's traits, with what it inherits from the groups it sits in.
    func traits(of group: TaskGroup?) -> GroupTraits {
        guard let group else { return GroupTraits() }
        var result = group.ownTraits
        var seen: Set<UUID> = [group.uuid]
        var current = group
        while let parentID = current.parentUUID, !seen.contains(parentID), let parent = self.group(id: parentID) {
            result = result.inheriting(from: parent.ownTraits)
            seen.insert(parentID)
            current = parent
        }
        return result
    }

    /// What a task has of its own (a default importance or estimate counts as nothing).
    func traitValues(of task: TaskItem, today: Date) -> GroupTraits.TaskValues {
        GroupTraits.TaskValues(
            importance: abs(task.importance - Matrix.defaultImportance) < 0.001 ? nil : task.importance,
            estimate: task.estimate <= 0 || abs(task.estimate - PowerHours.defaultForNewTasks) < 0.001 ? nil : task.estimate,
            tags: task.tags,
            hasDeadline: task.dueDate != nil,
            dueDays: Matrix.daysUntil(task.dueLocal, today: today)
        )
    }

    /// What was typed for a new task (anything not typed is open for the group's traits).
    static func typedValues(_ entry: ParsedEntry, _ task: TaskItem) -> GroupTraits.TaskValues {
        GroupTraits.TaskValues(
            importance: entry.priority != .normal ? task.importance : nil,
            estimate: entry.estimate,
            tags: task.tags,
            hasDeadline: entry.due != nil,
            dueDays: nil
        )
    }

    /// Gives a task its group's traits where it has nothing of its own. With `propose`, traits
    /// that differ from its own values become a proposal it shows; nothing is overwritten.
    func applyTraits(to task: TaskItem, values: GroupTraits.TaskValues? = nil, propose: Bool) {
        let today = DayBoundary.current.start(of: Date())
        let traits = self.traits(of: task.group)
        guard !traits.isEmpty else {
            task.traitProposalGroupID = nil
            return
        }
        let plan = traits.plan(for: values ?? traitValues(of: task, today: today))
        apply(plan.apply, to: task, today: today)
        if propose {
            task.traitProposalGroupID = plan.propose.isEmpty ? nil : task.groupID
        }
    }

    private func apply(_ traits: GroupTraits, to task: TaskItem, today: Date) {
        if let importance = traits.importance {
            task.importance = min(1, max(0.1, importance))
            task.priority = Matrix.priority(forImportance: task.importance)
        }
        if let estimate = traits.estimate { task.estimate = max(0, estimate) }
        if !traits.tags.isEmpty {
            var tags = task.tags
            for tag in traits.tags where !tags.contains(tag) { tags.append(tag) }
            task.tags = tags
        }
        if let days = traits.dueDays { setDueDay(task, days: days, today: today) }
    }

    /// What a task still offers from the group it was moved to, recomputed each time so it
    /// disappears once the values match. nil = nothing to offer.
    func traitProposal(for task: TaskItem) -> (group: TaskGroup, traits: GroupTraits)? {
        guard let id = task.traitProposalGroupID, !task.isDone, let group = task.group, group.uuid == id,
              group.deletedAt == nil else { return nil }
        let today = DayBoundary.current.start(of: Date())
        let proposal = traits(of: group).plan(for: traitValues(of: task, today: today)).propose
        return proposal.isEmpty ? nil : (group, proposal)
    }

    /// Takes over some (or all) of a proposal.
    func acceptProposal(_ task: TaskItem, _ traits: GroupTraits) {
        apply(traits, to: task, today: DayBoundary.current.start(of: Date()))
        if traitProposal(for: task) == nil { task.traitProposalGroupID = nil }
        task.touch()
        save()
    }

    func dismissProposal(_ task: TaskItem) {
        task.traitProposalGroupID = nil
        task.touch()
        save()
    }

    /// Switches a group (with its subgroups) on or off.
    func setActive(_ group: TaskGroup, _ active: Bool) {
        group.isActive = active
        group.touch()
        save()
    }

    // MARK: - Moving between groups

    /// Files tasks (with their subtasks) at the bottom of another group.
    func move(_ tasks: [TaskItem], toGroup groupID: UUID?) {
        let target = group(id: groupID)
        // Tasks already in that group stay where they are (with their subtasks).
        let tasks = tasks.filter { $0.groupID != target?.uuid }
        guard !tasks.isEmpty else { return }
        var next = (sectionTasks(target?.uuid).map(\.sortOrder).max() ?? 0) + 1
        var seen = Set<ObjectIdentifier>()
        // The lines that start a moved block: they're tasks of their own there now.
        var heads: [TaskItem] = []
        for task in tasks.inManualOrder() where !seen.contains(ObjectIdentifier(task)) {
            heads.append(task)
            let source = layout(for: task.groupID)
            let rootDepth = source.depth(of: task)
            for item in source.block(of: task) where !seen.contains(ObjectIdentifier(item)) {
                seen.insert(ObjectIdentifier(item))
                item.indent = max(0, source.depth(of: item) - rootDepth)
                let changed = item.groupID != target?.uuid
                item.group = target
                item.sortOrder = next
                if changed {
                    // Finished lines keep what they were done with (estimate, tags, deadline).
                    if item.isDone {
                        item.traitProposalGroupID = nil
                    } else {
                        applyTraits(to: item, propose: true)
                    }
                }
                item.touch()
                next += 1
            }
        }
        // They're tasks of their own there now (`recordMovedParents`, without reading the group
        // again): a repair after an iCloud import doesn't take them back to their old task.
        if UserDefaults.standard.bool(forKey: Self.parentsRecordedKey) {
            for head in heads { head.setExtra(Self.parentKey, nil) }
        }
        save()
    }

    // MARK: - Reordering (priority by position)

    enum Direction { case up, down }

    /// Swaps a task (with its subtasks) with the neighbouring open sibling.
    func move(_ task: TaskItem, _ direction: Direction) {
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task) else { return }
        let depth = layout.depths[index]
        let block = Array(layout.items[index..<layout.blockEnd(after: index)])
        let blockIDs = Set(block.map(ObjectIdentifier.init))

        // Sibling candidates: same depth, same parent, not completed.
        func parentIndex(of i: Int) -> Int? {
            var j = i - 1
            while j >= 0 {
                if layout.depths[j] < layout.depths[i] { return j }
                j -= 1
            }
            return nil
        }
        let parent = parentIndex(of: index)
        let siblings = layout.items.indices.filter { i in
            layout.depths[i] == depth && parentIndex(of: i) == parent && !layout.items[i].isDone && !blockIDs.contains(ObjectIdentifier(layout.items[i]))
        }
        let remaining = layout.items.filter { !blockIDs.contains(ObjectIdentifier($0)) }

        switch direction {
        case .up:
            guard let siblingIndex = siblings.last(where: { $0 < index }) else { return }
            let sibling = layout.items[siblingIndex]
            let lower = remaining.last(where: { $0.sortOrder < sibling.sortOrder })?.sortOrder
            assignOrders(block, lower: lower, upper: sibling.sortOrder)
        case .down:
            guard let siblingIndex = siblings.first(where: { $0 > index }) else { return }
            let siblingBlockLast = layout.items[layout.blockEnd(after: siblingIndex) - 1]
            let upper = remaining.first(where: { $0.sortOrder > siblingBlockLast.sortOrder })?.sortOrder
            assignOrders(block, lower: siblingBlockLast.sortOrder, upper: upper)
        }
        normalizeIfNeeded(groupID: task.groupID)
        save()
    }

    func moveToEdge(_ task: TaskItem, top: Bool) {
        let layout = self.layout(for: task.groupID)
        let rootDepth = layout.depth(of: task)
        let block = layout.block(of: task)
        let blockIDs = Set(block.map(ObjectIdentifier.init))
        if rootDepth > 0, let index = layout.index(of: task) {
            // A subtask moves to the top or bottom of its parent's subtasks and stays the parent's.
            var p = index - 1
            while p >= 0 && layout.depths[p] >= rootDepth { p -= 1 }
            guard p >= 0 else { return }
            let parentEnd = layout.blockEnd(after: p)
            let after = parentEnd < layout.items.count ? layout.items[parentEnd].sortOrder : nil
            let siblings = layout.items[(p + 1)..<parentEnd].filter { !blockIDs.contains(ObjectIdentifier($0)) }
            if top {
                assignOrders(block, lower: layout.items[p].sortOrder, upper: siblings.first?.sortOrder ?? after)
            } else {
                assignOrders(block, lower: siblings.last?.sortOrder ?? layout.items[p].sortOrder, upper: after)
            }
            normalizeIfNeeded(groupID: task.groupID)
            save()
            return
        }
        let remaining = layout.items.filter { !blockIDs.contains(ObjectIdentifier($0)) }
        for item in block {
            item.indent = max(0, layout.depth(of: item) - rootDepth)
        }
        if top {
            assignOrders(block, lower: nil, upper: remaining.first?.sortOrder)
        } else {
            assignOrders(block, lower: remaining.last?.sortOrder, upper: nil)
        }
        save()
    }

    /// Tucks a task (with its subtasks) under `parent`, the line shown above it, as its last
    /// subtask. Used by swipe right, which follows what's on screen rather than stored order.
    func makeSubtask(_ task: TaskItem, of parent: TaskItem) {
        guard task !== parent, task.groupID == parent.groupID else { return }
        let layout = self.layout(for: task.groupID)
        guard let taskIndex = layout.index(of: task), layout.index(of: parent) != nil else { return }
        let block = layout.block(of: task)
        guard !block.contains(where: { $0 === parent }) else { return }
        let blockIDs = Set(block.map(ObjectIdentifier.init))
        let remaining = SectionLayout(layout.items.filter { !blockIDs.contains(ObjectIdentifier($0)) })
        guard let parentIndex = remaining.index(of: parent) else { return }
        let parentDepth = remaining.depths[parentIndex]
        guard parentDepth < 4 else { return }
        let end = remaining.blockEnd(after: parentIndex)
        let lower = remaining.items[end - 1].sortOrder
        let upper = end < remaining.items.count ? remaining.items[end].sortOrder : nil
        let taskDepth = layout.depths[taskIndex]
        for item in block {
            item.indent = parentDepth + 1 + (layout.depth(of: item) - taskDepth)
        }
        assignOrders(block, lower: lower, upper: upper)
        if parent.isDone && !task.isDone {
            parent.isDone = false
            parent.completedAt = nil
            parent.touch()
        }
        normalizeIfNeeded(groupID: task.groupID)
        recordMovedParents([task])
        save()
    }

    /// Indent (+1) or outdent (-1) a task together with its subtasks.
    func indent(_ task: TaskItem, by delta: Int) {
        let layout = self.layout(for: task.groupID)
        guard let index = layout.index(of: task) else { return }
        let depth = layout.depths[index]
        let block = Array(layout.items[index..<layout.blockEnd(after: index)])
        let blockIDs = Set(block.map(ObjectIdentifier.init))

        if delta > 0 {
            // New parent: the closest earlier open line at the same depth.
            var j = index - 1
            var parent: TaskItem?
            while j >= 0 {
                if layout.depths[j] < depth { break }
                if layout.depths[j] == depth, !layout.items[j].isDone || task.isDone {
                    parent = layout.items[j]
                    break
                }
                j -= 1
            }
            guard let parent, depth < 4 else { return }
            // Re-attach directly below the parent's existing subtasks, so completed lines
            // sitting in between can't capture it.
            let remaining = layout.items.filter { !blockIDs.contains(ObjectIdentifier($0)) }
            let remainingLayout = SectionLayout(remaining)
            let parentBlock = remainingLayout.block(of: parent)
            let anchor = parentBlock.last ?? parent
            let upper = remaining.first(where: { $0.sortOrder > anchor.sortOrder })?.sortOrder
            for item in block {
                item.indent = layout.depth(of: item) + 1
            }
            assignOrders(block, lower: anchor.sortOrder, upper: upper)
        } else {
            guard depth > 0 else { return }
            for item in block {
                item.indent = max(0, layout.depth(of: item) - 1)
                item.touch()
            }
            // Out from under its parent: after the parent's whole block, so the subtasks that
            // came after it stay the parent's instead of becoming its own.
            var p = index - 1
            while p >= 0 && layout.depths[p] >= depth { p -= 1 }
            if p >= 0 {
                let parentEnd = layout.blockEnd(after: p)
                if parentEnd > index + block.count {
                    let anchor = layout.items[parentEnd - 1]
                    let upper = parentEnd < layout.items.count ? layout.items[parentEnd].sortOrder : nil
                    assignOrders(block, lower: anchor.sortOrder, upper: upper)
                }
            }
        }
        normalizeIfNeeded(groupID: task.groupID)
        recordMovedParents([task])
        save()
    }

    // MARK: - Groups

    @discardableResult
    func addGroup(name: String, symbol: String = "list.bullet", color: TheoColor = .blue, isProject: Bool = false, parent: UUID? = nil) -> TaskGroup {
        let order = (liveGroups().map(\.sortOrder).max() ?? 0) + 1
        let group = TaskGroup(name: name, symbol: symbol, color: color, sortOrder: order)
        // Two devices adding a group at the same time give them different places (by a tiny
        // fraction from the group's ID), so both show the two groups in the same order.
        group.sortOrder = order + Self.tieBreaker(group.uuid)
        group.isProject = isProject
        group.parentUUID = parent
        context.insert(group)
        save()
        return group
    }

    /// Moves a group inside another one (a subgroup), or to the top level with nil.
    func setParent(_ group: TaskGroup, _ parentID: UUID?) {
        guard parentID != group.uuid, group.parentUUID != parentID else { return }
        if let parentID, GroupTree.descendants(of: group.uuid, in: liveGroups()).contains(where: { $0.uuid == parentID }) { return }
        group.parentUUID = parentID
        group.touch()
        save()
    }

    func reorderGroups(_ groups: [TaskGroup]) {
        for (index, group) in groups.enumerated() where group.sortOrder != Double(index) {
            group.sortOrder = Double(index)
            group.touch()
        }
        save()
    }

    /// Deletes a group. Subgroups move up a level and remember where they were. Its open tasks
    /// go too (or, with `keepTasks`, to Quick Entry with their subtasks, remembering their
    /// group); what was finished in it stays with it, so History, the day review, the streak
    /// and Thalia's past days keep it. `restoreGroup` (Undo, Recently Deleted) puts it all back.
    func deleteGroup(_ group: TaskGroup, keepTasks: Bool) {
        let now = Date()
        // Subgroups move up a level instead of disappearing with their parent.
        for child in liveGroups() where child.parentUUID == group.uuid {
            child.parentUUID = group.parentUUID
            child.formerParent = group.uuid
            child.touch()
        }
        let source = layout(for: group.uuid)
        // Where each line stood, so Undo puts the group back as it was.
        for (index, task) in source.items.enumerated() {
            task.formerPlace = (order: task.sortOrder, indent: source.depths[index])
        }
        let open = source.items.filter { !$0.isDone }
        if keepTasks {
            // Finished subtasks travel with their open parent and come back with it too.
            move(open, toGroup: nil)
            for task in source.items where task.group !== group { task.formerGroup = group.uuid }
        } else {
            for task in open {
                task.deletedAt = now
                task.touch()
            }
        }
        // The finished lines that stay show under Quick Entry meanwhile: after its lines and
        // nested only under each other, so none lands inside a Quick Entry task.
        let stays = Set(source.items.filter { $0.isDone && $0.group === group }.map(ObjectIdentifier.init))
        if !stays.isEmpty {
            let depths = Checklist.visibleDepths(ordered: source.items) { stays.contains(ObjectIdentifier(source.items[$0])) }
            var next = (sectionTasks(nil).map(\.sortOrder).max() ?? 0) + 1
            for (index, task) in source.items.enumerated() where stays.contains(ObjectIdentifier(task)) {
                task.sortOrder = next
                task.indent = depths[index] ?? 0
                task.touch()
                next += 1
            }
        }
        group.deletedAt = now
        group.touch()
        save()
    }

    /// Undo of a group delete, and Recently Deleted's Restore: the group comes back with the
    /// tasks deleted along with it, the tasks "Keep Tasks" moved out, and its subgroups.
    func restoreGroup(_ group: TaskGroup) {
        if let deletedAt = group.deletedAt {
            for task in group.tasks ?? [] {
                if let taskDeleted = task.deletedAt, abs(taskDeleted.timeIntervalSince(deletedAt)) < 2 {
                    task.deletedAt = nil
                    task.touch()
                }
            }
        }
        group.deletedAt = nil
        group.touch()
        // Tasks a "Keep Tasks" delete filed under Quick Entry go back; ones moved elsewhere
        // since stay where they are.
        var members = group.liveTasks
        var returning: [TaskItem] = []
        for task in liveTasks() where task.formerGroup == group.uuid {
            task.formerGroup = nil
            task.touch()
            guard task.groupID == nil else {
                task.formerPlace = nil
                continue
            }
            task.group = group
            task.traitProposalGroupID = nil
            returning.append(task)
            if !members.contains(where: { $0 === task }) { members.append(task) }
        }
        // Every line where it stood before the delete; one coming back without a remembered
        // place (deleted by an older version) goes at the end, in the order it has.
        let unplaced = returning.filter { $0.formerPlace == nil }.sorted { $0.sortOrder < $1.sortOrder }
        let settled = members.filter { task in !unplaced.contains { $0 === task } }
        for task in settled {
            guard let place = task.formerPlace else { continue }
            task.sortOrder = place.order
            task.indent = place.indent
            task.formerPlace = nil
            task.touch()
        }
        var next = (settled.map(\.sortOrder).max() ?? 0) + 1
        for task in unplaced {
            task.sortOrder = next
            task.touch()
            next += 1
        }
        // Subgroups it had nest in it again, unless they were moved somewhere else since.
        for child in liveGroups() where child.formerParent == group.uuid && child !== group {
            if child.parentUUID == group.parentUUID { child.parentUUID = group.uuid }
            child.formerParent = nil
            child.touch()
        }
        save()
    }

    func setCollapsed(_ group: TaskGroup, _ collapsed: Bool) {
        group.isCollapsed = collapsed
        group.touch()
        save()
    }

    // MARK: - Helpers

    func midpoint(_ lower: Double?, _ upper: Double?) -> Double {
        switch (lower, upper) {
        case let (l?, u?): (l + u) / 2
        case let (l?, nil): l + 1
        case let (nil, u?): u - 1
        case (nil, nil): 0
        }
    }

    /// Spreads a contiguous block evenly between two neighbours.
    func assignOrders(_ block: [TaskItem], lower: Double?, upper: Double?) {
        let n = Double(block.count)
        let lo: Double
        let hi: Double
        switch (lower, upper) {
        case let (l?, u?):
            lo = l
            hi = u
        case let (l?, nil):
            lo = l
            hi = l + n + 1
        case let (nil, u?):
            lo = u - n - 1
            hi = u
        case (nil, nil):
            lo = 0
            hi = n + 1
        }
        for (offset, item) in block.enumerated() {
            item.sortOrder = lo + (hi - lo) * Double(offset + 1) / (n + 1)
            item.touch()
        }
    }

    /// Renumbers a section when repeated midpoint inserts make gaps too small.
    func normalizeIfNeeded(groupID: UUID?) {
        // In the order the page shows (equal places by ID), so respacing changes no nesting.
        let items = SectionLayout(sectionTasks(groupID)).items
        guard items.count > 1 else { return }
        var index = 1
        while index < items.count {
            guard items[index].sortOrder - items[index - 1].sortOrder < Self.tightGap else {
                index += 1
                continue
            }
            // Only the lines around the tight spot get new places, as few as leave them a
            // thousandth apart: the rest of the section keeps its own (every line renumbered
            // would mean the whole group to sync, and two devices doing it at once mix them up).
            var lower = index - 2
            var upper = index + 1
            while lower >= 0, upper < items.count,
                  items[upper].sortOrder - items[lower].sortOrder < Double(upper - lower) * 0.001 {
                lower -= 1
                upper += 1
            }
            let low = lower >= 0 ? items[lower].sortOrder : nil
            let high = upper < items.count ? items[upper].sortOrder : nil
            let block = Array(items[(lower + 1)..<min(upper, items.count)])
            let n = Double(block.count)
            let start = low ?? ((high ?? n + 1) - n - 1)
            let end = high ?? (start + n + 1)
            for (offset, item) in block.enumerated() {
                item.sortOrder = start + (end - start) * Double(offset + 1) / (n + 1)
            }
            index = upper + 1
        }
    }

    /// Lines closer than this count as sharing a place.
    static let tightGap = 0.000_001

    /// Saves the context. A failure is posted as "TheoSaveFailed" (with `message`) so the app
    /// can say so instead of losing changes silently. Inside `holdingSaves` it waits for the end.
    func save() {
        let key = ObjectIdentifier(context)
        if let waiting = Self.heldSaves[key] {
            if !waiting { Self.heldSaves[key] = true }
            return
        }
        do {
            try context.save()
        } catch {
            print("Theo: save failed: \(error)")
            NotificationCenter.default.post(
                name: Notification.Name("TheoSaveFailed"),
                object: nil,
                userInfo: ["message": error.localizedDescription]
            )
        }
    }

    /// Per context: true once a save was asked for while saves are held. (A store is made
    /// afresh for each use, `app.store`; the context is what they share.)
    private static var heldSaves: [ObjectIdentifier: Bool] = [:]

    /// Runs `body` with one save at its end instead of one per change: a long pasted list adds
    /// hundreds of lines, each of which would save on its own. Fetches inside still see the
    /// unsaved lines. Not for anything that has to reach iCloud before it returns.
    @discardableResult
    func holdingSaves<T>(_ body: () -> T) -> T {
        let key = ObjectIdentifier(context)
        let outer = Self.heldSaves[key] == nil
        if outer { Self.heldSaves[key] = false }
        defer {
            if outer {
                let waiting = Self.heldSaves[key] ?? false
                Self.heldSaves[key] = nil
                if waiting { save() }
            }
        }
        return body()
    }
}
