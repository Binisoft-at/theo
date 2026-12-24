import Foundation
import SwiftData
import TheoCore

/// iPhone / iPad / Mac only: drag-and-drop on the flat page list and importing from Notes.
extension TaskStore {
    /// Applies a drag-and-drop from the flat page list. `rows` is the list *after* the move.
    func drop(task: TaskItem, at newIndex: Int, in rows: [ListRow], defaultGroupID: UUID? = nil) {
        var targetKind: SectionKind?
        var i = newIndex - 1
        while i >= 0 {
            if case .header(let info) = rows[i] {
                targetKind = info.kind
                break
            }
            i -= 1
        }
        if let targetKind, !targetKind.acceptsTasks { return }
        // Pages without headings drop into the page's own group, or (a list across groups)
        // keep the task in its own group: never into Quick Entry by accident.
        let targetGroupID: UUID?
        if let targetKind {
            targetGroupID = targetKind.groupID
        } else {
            targetGroupID = defaultGroupID ?? task.groupID
        }

        let source = layout(for: task.groupID)
        let block = source.block(of: task)
        let blockIDs = Set(block.map(ObjectIdentifier.init))
        let rootDepth = source.depth(of: task)

        // Neighbours from another group (a list across groups) say nothing about the stored
        // order or nesting in the target group, so they're skipped.
        var previous: (task: TaskItem, depth: Int)?
        var j = newIndex - 1
        while j >= 0 {
            if case .header = rows[j] { break }
            if case .task(let t, let d, _) = rows[j], !blockIDs.contains(ObjectIdentifier(t)), !t.isDone, t.groupID == targetGroupID {
                previous = (t, d)
                break
            }
            j -= 1
        }
        var next: (task: TaskItem, depth: Int)?
        var k = newIndex + 1
        while k < rows.count {
            if case .header = rows[k] { break }
            if case .task(let t, let d, _) = rows[k], !blockIDs.contains(ObjectIdentifier(t)), !t.isDone, t.groupID == targetGroupID {
                next = (t, d)
                break
            }
            k += 1
        }

        let targetTasks = sectionTasks(targetGroupID).filter { !blockIDs.contains(ObjectIdentifier($0)) }
        var lower: Double?
        var upper: Double?
        // Dropped right under a task without becoming its subtask: after that task's whole block
        // (also the subtasks this page doesn't show: done or folded ones), so they stay its own.
        let becomesSubtask = previous.map { previous in next.map { min($0.depth, previous.depth + 1) > previous.depth } ?? false } ?? false
        let targetLayout = SectionLayout(targetTasks)
        if let previous, !becomesSubtask, var p = targetLayout.index(of: previous.task) {
            // Coming out of a block (less deep than the line above, or at the very end): after
            // the whole block of the line it lines up with, so that block keeps its other
            // subtasks (finished, folded, or ranked lower on the page) instead of handing them
            // to the dropped line.
            let landing = next.map { min($0.depth, previous.depth + 1) } ?? 0
            var levelsUp = previous.depth - landing
            while levelsUp > 0 {
                let depth = targetLayout.depths[p]
                guard depth > 0, let parent = (0..<p).reversed().first(where: { targetLayout.depths[$0] < depth }) else { break }
                p = parent
                levelsUp -= 1
            }
            let end = targetLayout.blockEnd(after: p)
            lower = targetLayout.items[end - 1].sortOrder
            upper = end < targetLayout.items.count ? targetLayout.items[end].sortOrder : nil
        } else if let previous {
            lower = previous.task.sortOrder
            upper = targetTasks.first(where: { $0.sortOrder > previous.task.sortOrder })?.sortOrder
        } else if let next {
            upper = next.task.sortOrder
            lower = targetTasks.last(where: { $0.sortOrder < next.task.sortOrder })?.sortOrder
        } else {
            lower = targetTasks.last?.sortOrder
        }

        // Adopt the indentation of the line below (bounded by the line above).
        var newRootDepth = 0
        if let next {
            newRootDepth = min(next.depth, (previous?.depth ?? -1) + 1)
        }
        _ = rootDepth
        let target = group(id: targetGroupID)
        for item in block {
            item.indent = max(0, source.depth(of: item) - rootDepth + newRootDepth)
            let changed = item.groupID != target?.uuid
            item.group = target
            if changed {
                // Finished lines keep what they were done with (estimate, tags, deadline).
                if item.isDone {
                    item.traitProposalGroupID = nil
                } else {
                    applyTraits(to: item, propose: true)
                }
            }
        }
        assignOrders(block, lower: lower, upper: upper)
        normalizeIfNeeded(groupID: targetGroupID)
        recordMovedParents([task])
        save()
    }

    /// Applies a heading drag from the flat page list. `rows` is the list *after* the move.
    func drop(group: TaskGroup, at newIndex: Int, in rows: [ListRow]) {
        var previous: TaskGroup?
        var i = newIndex - 1
        while i >= 0 {
            if case .header(let info) = rows[i] {
                if case .group(let g) = info.kind, g !== group { previous = g }
                break
            }
            i -= 1
        }
        var next: TaskGroup?
        var k = newIndex + 1
        while k < rows.count {
            if case .header(let info) = rows[k], case .group(let g) = info.kind, g !== group {
                next = g
                break
            }
            k += 1
        }
        let others = liveGroups().filter { $0 !== group }
        let lower = previous?.sortOrder
        let upper = next?.sortOrder ?? (previous == nil ? others.first?.sortOrder : nil)
        group.sortOrder = midpoint(lower, upper)
        group.touch()
        save()
    }

    // MARK: - Inline shortcuts

    /// "!!", "#tag", "0,5PH" (or "0,5 witl"), "∞" (or "laufend", "ongoing", "andauernd") and " // description"
    /// typed into a line take effect once you leave the line, like in the composer. The marks
    /// set a matching importance, so the line ranks the way it looks. Of the dates only those
    /// that say what they are: "plan Monday" / "Montag einplanen" (the plan day) and "bis
    /// Freitag" / "until Friday" / "deadline 15.12." (the deadline); a day alone and repeats stay
    /// as typed, since an inline line has no preview of what would be understood.
    func applyInlineShortcuts(_ task: TaskItem) {
        reopenParentIfNeeded(task)
        guard task.deletedAt == nil, Self.mayHaveInlineShortcuts(task.title) else { return }
        let today = DayBoundary.current.start(of: Date())
        let parsed = QuickParser.parse(task.title, groups: [], options: [.priority, .tags, .estimate, .ongoing, .plans, .markedDates], now: today)
        let found = parsed.priority != .normal || !parsed.tags.isEmpty || parsed.estimate != nil || parsed.ongoing || !parsed.notes.isEmpty
            || parsed.plannedDay != nil || parsed.due != nil
        guard !parsed.title.isEmpty, found else { return }
        task.title = parsed.title
        if let due = parsed.due {
            task.dueDate = due
            task.dueHasTime = parsed.dueHasTime
        }
        if parsed.priority != .normal {
            task.importance = Matrix.importance(for: parsed.priority, current: task.importance)
            task.priority = parsed.priority
        }
        if !parsed.tags.isEmpty { task.tags = task.tags + parsed.tags }
        if let estimate = parsed.estimate {
            task.estimate = estimate
            task.isWITL = parsed.witl
        }
        if parsed.ongoing { task.isOngoing = true }
        if !parsed.notes.isEmpty { task.notes = task.notes.isEmpty ? parsed.notes : task.notes + "\n" + parsed.notes }
        task.touch()
        save()
        if let day = parsed.plannedDay { plan([task], for: day) }
    }

    /// Lines typed with "0,5 witl" before Theo knew the word still carry it as text: their
    /// estimate is read from it and marked as tutoring hours, as typing it now would. Only the
    /// estimate: other marks left in a title stay as they are. True when something changed.
    func adoptWrittenWITL() -> Bool {
        var changed = false
        for task in liveTasks() where task.title.range(of: "witl", options: .caseInsensitive) != nil {
            let parsed = QuickParser.parse(task.title, groups: [], options: [.estimate])
            guard parsed.witl, let estimate = parsed.estimate, !parsed.title.isEmpty, parsed.notes.isEmpty,
                  parsed.title != task.title else { continue }
            task.title = parsed.title
            task.estimate = estimate
            task.isWITL = true
            task.touch()
            changed = true
        }
        return changed
    }

    /// A cheap check before parsing: does the title hold anything `applyInlineShortcuts` reads?
    private static func mayHaveInlineShortcuts(_ title: String) -> Bool {
        if title.contains("!") || title.contains("#") || title.contains(" // ") || title.contains("∞") { return true }
        if PowerHours.mentionsEstimate(title) { return true }
        return title.range(of: #"\b(?:laufend|ongoing|andauernd|plan|planen|einplanen|geplant|eingeplant|bis|until|till|by|due|before|spätestens|vor|zum|deadline|fällig|frist)\b"#,
                           options: [.regularExpression, .caseInsensitive]) != nil
    }

    // MARK: - Import

    /// Creates groups and tasks from pasted Apple Notes / Markdown checklist text. `#` headings
    /// are groups, `##` headings subgroups inside the group above, and so on. Estimates
    /// ("(0,25PH)"), exact deadlines ("📅 2026-11-04") and written ones ("bis 23.12."),
    /// priorities and tags are picked up (`NotesImport.parseOptions`). Returns how many tasks
    /// came in and how many were left out as already there (with the lines under them).
    @discardableResult
    func importLines(_ lines: [NotesImport.Line], skipDone: Bool) -> (created: Int, alreadyThere: Int) {
        func lookupKey(_ parent: UUID?, _ name: String) -> String {
            (parent?.uuidString ?? "-") + "/" + name.lowercased()
        }
        let groupsThere = liveGroups()
        var groupsByKey: [String: TaskGroup] = [:]
        for group in groupsThere { groupsByKey[lookupKey(group.parentUUID, group.displayName)] = group }
        // The open top-level tasks already there, by group and title: a top-level line with the
        // same title is the same note imported again. A step with that title somewhere in the
        // group doesn't keep a new task from coming in, nor do a finished task or an ongoing
        // task's logged copy.
        var existingTitles = Set<String>()
        let sections: [UUID?] = [nil] + groupsThere.map { Optional($0.uuid) }
        for id in sections {
            let layout = self.layout(for: id)
            for (index, task) in layout.items.enumerated() where layout.depths[index] == 0 && !task.isDone && task.loggedFor == nil {
                existingTitles.insert((id?.uuidString ?? "-") + "|" + TaskSearch.fold(task.trimmedTitle))
            }
        }
        let today = DayBoundary.current.start(of: Date())
        var alreadyThere = 0
        // The line left out is already there: what's under it is too.
        var skippingDuplicate = false
        var headings: [TaskGroup] = []
        var skippedBelow: Int?
        var currentGroup: TaskGroup?
        var orders: [UUID?: Double] = [:]
        func nextOrder(_ id: UUID?) -> Double {
            if let value = orders[id] {
                orders[id] = value + 1
                return value + 1
            }
            let start = (sectionTasks(id).map(\.sortOrder).max() ?? 0) + 1
            orders[id] = start
            return start
        }
        var created = 0
        var lastTask: TaskItem?
        // A note under a line that was left out goes with it, never to the task or group above.
        var droppingNotes = false
        for line in lines {
            if line.isNote {
                if droppingNotes { continue }
                if let lastTask {
                    lastTask.notes = lastTask.notes.isEmpty ? line.title : lastTask.notes + "\n" + line.title
                } else if let currentGroup {
                    currentGroup.notes = currentGroup.notes.isEmpty ? line.title : currentGroup.notes + "\n" + line.title
                }
                continue
            }
            if line.isHeading {
                lastTask = nil
                skippedBelow = nil
                droppingNotes = false
                let name = line.title.lowercased()
                if line.level <= 1 && (name == "quick entry" || name == "quick" || name == "inbox") {
                    currentGroup = nil
                    headings = []
                    continue
                }
                let level = max(1, min(line.level, headings.count + 1))
                let parent = level > 1 ? headings[level - 2] : nil
                let group: TaskGroup
                if let existing = groupsByKey[lookupKey(parent?.uuid, line.title)] {
                    group = existing
                } else {
                    group = addGroup(name: line.title, symbol: "list.bullet", color: TheoColor.forTag(name), parent: parent?.uuid)
                    groupsByKey[lookupKey(parent?.uuid, line.title)] = group
                }
                headings = Array(headings.prefix(level - 1)) + [group]
                currentGroup = group
                continue
            }
            // A line left out takes its subtasks with it. (Import passes `NotesImport.kept`
            // lines: there a finished line is already gone and its open subtasks stay.)
            if let skippedBelow, line.indent > skippedBelow {
                droppingNotes = true
                if skippingDuplicate { alreadyThere += 1 }
                continue
            }
            skippedBelow = nil
            skippingDuplicate = false
            if skipDone && line.done {
                skippedBelow = line.indent
                droppingNotes = true
                continue
            }
            let parsed = NotesImport.read(line.title, now: today)
            // Already there (the same note imported twice): left out, with what's under it.
            let groupKey = currentGroup?.uuid.uuidString ?? "-"
            var titleKeys = [groupKey + "|" + TaskSearch.fold(parsed.title.trimmingCharacters(in: .whitespaces))]
            // Imported before 1.23, a written deadline stayed in the title ("Steuer bis 20.12.").
            if line.indent == 0, parsed.dueText != nil {
                let older = QuickParser.parse(line.title, groups: [], options: NotesImport.parseOptions.subtracting(.markedDates), now: today)
                titleKeys.append(groupKey + "|" + TaskSearch.fold(older.title.trimmingCharacters(in: .whitespaces)))
            }
            if line.indent == 0, titleKeys.contains(where: { existingTitles.contains($0) }) {
                skippedBelow = line.indent
                skippingDuplicate = true
                droppingNotes = true
                alreadyThere += 1
                continue
            }
            let task = TaskItem(title: parsed.title, sortOrder: nextOrder(currentGroup?.uuid), indent: line.indent)
            context.insert(task)
            task.group = currentGroup
            task.priority = parsed.priority
            task.tags = parsed.tags
            // Every open line gets the default Power Hours, subtasks too. A ticked one brings
            // none, also when typed (it's finished today here): today's hours, the Day Review
            // and Thalia don't count old work again.
            task.estimate = line.done ? 0 : (parsed.estimate ?? PowerHours.defaultForNewTasks)
            if parsed.witl, parsed.estimate != nil, !line.done { task.isWITL = true }
            if parsed.ongoing { task.isOngoing = true }
            if !parsed.notes.isEmpty { task.notes = parsed.notes }
            lastTask = task
            droppingNotes = false
            task.importance = Matrix.importance(for: parsed.priority, current: Matrix.defaultImportance)
            task.dueDate = parsed.due
            task.dueHasTime = parsed.dueHasTime
            if !line.done { applyTraits(to: task, values: Self.typedValues(parsed, task), propose: false) }
            if line.done {
                task.isDone = true
                task.completedAt = Date()
            }
            created += 1
        }
        save()
        return (created, alreadyThere)
    }
}
