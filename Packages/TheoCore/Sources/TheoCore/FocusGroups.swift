import Foundation

/// A system Focus (Work, say) can have Theo show only some groups: Settings → Focus → the Focus →
/// Add Filter → Theo. These rules decide which groups that is, which reminders come through and
/// how Today names the filter. The same on iPhone, iPad and Mac (the watch has no filter).
public enum FocusGroups {
    /// One group of the tree: its ID and the group it sits in (nil at the top level).
    public struct Node: Equatable, Sendable {
        public var id: UUID
        public var parent: UUID?

        public init(id: UUID, parent: UUID?) {
            self.id = id
            self.parent = parent
        }
    }

    /// What a reminder of a task outside any group (Quick Entry) carries: no Focus's groups
    /// match it, so it stays quiet while a Focus shows only some groups.
    public static let noGroup = "theo-no-group"

    /// The groups a Focus shows: the chosen ones that still exist, with every group inside them
    /// at any depth. nil shows everything: no Focus filters Theo, it names no group, or none of
    /// its groups is left (a page that's suddenly empty for no visible reason would only puzzle).
    public static func shown(chosen: Set<UUID>?, in groups: [Node]) -> Set<UUID>? {
        guard let chosen, !chosen.isEmpty else { return nil }
        var result = chosen.intersection(groups.map { $0.id })
        guard !result.isEmpty else { return nil }
        var children: [UUID: [UUID]] = [:]
        for group in groups {
            guard let parent = group.parent, parent != group.id else { continue }
            children[parent, default: []].append(group.id)
        }
        var frontier = Array(result)
        while let id = frontier.popLast() {
            for child in children[id] ?? [] where !result.contains(child) {
                result.insert(child)
                frontier.append(child)
            }
        }
        return result
    }

    /// Each group's parent, for `criteria(forGroup:parents:)` (read once per rebuild).
    public static func parents(_ groups: [Node]) -> [UUID: UUID] {
        var result: [UUID: UUID] = [:]
        for group in groups {
            guard let parent = group.parent, parent != group.id else { continue }
            result[group.id] = parent
        }
        return result
    }

    /// What a task's reminder carries for the Focus filter (its notification's filter
    /// criteria): the task's group and every group that one sits in, separated by spaces, so a
    /// Focus that shows "Work" lets the reminders of "Work › Clients" through too. A task outside
    /// any group carries `noGroup`.
    public static func criteria(forGroup id: UUID?, parents: [UUID: UUID]) -> String {
        guard let id else { return noGroup }
        var chain = [id]
        var seen: Set<UUID> = [id]
        var current = id
        while let parent = parents[current], !seen.contains(parent) {
            chain.append(parent)
            seen.insert(parent)
            current = parent
        }
        return chain.map { $0.uuidString }.joined(separator: " ")
    }

    /// Whether a notification with `criteria` comes through a Focus that shows `chosen`, as the
    /// filter's notification rule decides it: one without criteria (the morning summary, the
    /// focus timer) always does, a reminder when it names one of the chosen groups.
    public static func letsThrough(_ criteria: String?, chosen: Set<UUID>) -> Bool {
        guard let criteria, !criteria.isEmpty else { return true }
        return chosen.contains { criteria.contains($0.uuidString) }
    }

    /// The chosen groups as Today names them, in sidebar order: "Work", "Work, Clients",
    /// "Work +2". Empty without names.
    public static func label(_ names: [String]) -> String {
        guard let first = names.first else { return "" }
        if names.count <= 2 { return names.joined(separator: ", ") }
        return first + " +" + String(names.count - 1)
    }
}
