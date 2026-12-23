import Foundation

/// Groups can sit inside other groups (subgroups). Helpers that walk that tree.
enum GroupTree {
    /// Whether `a` comes before `b` among its siblings. Equal places (two devices that added or
    /// moved groups at the same time) are told apart by the groups' IDs, so every device shows
    /// them in the same order. (The ID text is only made for a tie.)
    static func precedes(_ a: TaskGroup, _ b: TaskGroup) -> Bool {
        a.sortOrder != b.sortOrder ? a.sortOrder < b.sortOrder : a.uuid.uuidString < b.uuid.uuidString
    }

    /// Groups in page order, each subgroup right after its parent, with its nesting level.
    /// Groups whose parent is gone (or that form a loop) are shown at the top level.
    static func ordered(_ groups: [TaskGroup]) -> [(group: TaskGroup, level: Int)] {
        let ids = Set(groups.map(\.uuid))
        let sorted = groups.sorted(by: precedes)
        var children: [UUID?: [TaskGroup]] = [:]
        for group in sorted {
            let parent = group.parentUUID.flatMap { ids.contains($0) && $0 != group.uuid ? $0 : nil }
            children[parent, default: []].append(group)
        }
        var result: [(group: TaskGroup, level: Int)] = []
        var visited = Set<UUID>()
        func visit(_ parent: UUID?, level: Int) {
            for group in children[parent] ?? [] where !visited.contains(group.uuid) {
                visited.insert(group.uuid)
                result.append((group, level))
                visit(group.uuid, level: level + 1)
            }
        }
        visit(nil, level: 0)
        for group in sorted where !visited.contains(group.uuid) {
            visited.insert(group.uuid)
            result.append((group, 0))
            visit(group.uuid, level: 1)
        }
        return result
    }

    /// Every group inside `id`, at any depth.
    static func descendants(of id: UUID, in groups: [TaskGroup]) -> [TaskGroup] {
        var result: [TaskGroup] = []
        var frontier: Set<UUID> = [id]
        var seen: Set<UUID> = [id]
        while !frontier.isEmpty {
            let next = groups.filter { group in
                guard let parent = group.parentUUID else { return false }
                return frontier.contains(parent) && !seen.contains(group.uuid)
            }
            result += next
            frontier = Set(next.map(\.uuid))
            seen.formUnion(frontier)
        }
        return result
    }

    /// A project's progress: its tasks and those of its subgroups that aren't switched off,
    /// without the finished copies of ongoing tasks. The same on iPhone, iPad, Mac and the watch,
    /// whatever page shows it.
    static func progress(of group: TaskGroup, in groups: [TaskGroup]) -> (done: Int, total: Int) {
        var members = [group]
        var frontier: Set<UUID> = [group.uuid]
        var seen: Set<UUID> = [group.uuid]
        while !frontier.isEmpty {
            let next = groups.filter { candidate in
                guard let parent = candidate.parentUUID, candidate.deletedAt == nil, candidate.isActive else { return false }
                return frontier.contains(parent) && !seen.contains(candidate.uuid)
            }
            members += next
            frontier = Set(next.map(\.uuid))
            seen.formUnion(frontier)
        }
        var done = 0
        var total = 0
        for member in members {
            for task in member.liveTasks where task.loggedFor == nil {
                total += 1
                if task.isDone { done += 1 }
            }
        }
        return (done, total)
    }

    /// Groups that are switched off, together with every group inside them.
    static func inactiveIDs(_ groups: [TaskGroup]) -> Set<UUID> {
        var result = Set<UUID>()
        for group in groups where !group.isActive && !result.contains(group.uuid) {
            result.insert(group.uuid)
            for child in descendants(of: group.uuid, in: groups) { result.insert(child.uuid) }
        }
        return result
    }

    /// Off itself, or inside a group that is.
    static func isOff(_ group: TaskGroup, in groups: [TaskGroup]) -> Bool {
        inactiveIDs(groups).contains(group.uuid)
    }

    /// "Work › Clients".
    static func path(of group: TaskGroup, in groups: [TaskGroup]) -> String {
        var names = [group.displayName]
        var current = group
        var seen: Set<UUID> = [group.uuid]
        while let parentID = current.parentUUID, !seen.contains(parentID), let parent = groups.first(where: { $0.uuid == parentID }) {
            names.insert(parent.displayName, at: 0)
            seen.insert(parentID)
            current = parent
        }
        return names.joined(separator: " › ")
    }
}

extension Array where Element == TaskItem {
    /// Leaves out tasks whose group (or a group it sits in) is switched off.
    func activeOnly(_ groups: [TaskGroup]) -> [TaskItem] {
        let off = GroupTree.inactiveIDs(groups)
        guard !off.isEmpty else { return self }
        return filter { task in task.groupID.map { !off.contains($0) } ?? true }
    }
}

extension Array where Element == TaskGroup {
    /// Groups that are on (and not inside a group that's off).
    var activeOnly: [TaskGroup] {
        let off = GroupTree.inactiveIDs(self)
        guard !off.isEmpty else { return self }
        return filter { !off.contains($0.uuid) }
    }
}

extension GroupTree {
    /// What deleting a group says: "“Work” has 4 open tasks. The 37 finished there stay in
    /// History. Undo brings it all back, …" (finished copies of ongoing tasks aren't counted).
    static func deleteMessage(for group: TaskGroup) -> String {
        let tasks = group.liveTasks.filter { $0.loggedFor == nil }
        let open = tasks.filter { !$0.isDone }.count
        let done = tasks.count - open
        var text = "“\(group.displayName)” has \(open) open task\(open == 1 ? "" : "s")."
        if done > 0 { text += " The \(done) finished there stay in History and count as before." }
        text += " Undo brings it all back, and Recently Deleted keeps the group for 30 days."
        return text
    }
}
