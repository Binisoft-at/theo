import Foundation
import TheoCore

/// The groups a system Focus shows in Theo (Settings → Focus → the Focus → Add Filter → Theo).
/// The filter (`TheoFocusFilter`, iPhone, iPad and Mac) writes them here whenever a Focus with
/// Theo's filter turns on, changes or turns off; Today, Plan, the menu bar panel, "What's Left
/// Today" and the widgets read them. Kept on this device only, as each device runs its own
/// Focus. The watch builds this file too, but nothing writes it there, so it never filters.
enum FocusFilterState {
    static let key = "focusFilter.groups"

    /// The chosen groups; nil while no Focus filters Theo (and in the screenshot demo, whose
    /// groups are other ones).
    static var groupIDs: Set<UUID>? {
        guard !Persistence.isDemo, let stored = UserDefaults.standard.stringArray(forKey: key) else { return nil }
        let ids = Set(stored.compactMap { UUID(uuidString: $0) })
        return ids.isEmpty ? nil : ids
    }

    /// Remembers the Focus's groups (nil or none: no filter). Returns whether they changed.
    @discardableResult
    static func set(_ ids: [UUID]?) -> Bool {
        let defaults = UserDefaults.standard
        let stored = Set((ids ?? []).map { $0.uuidString }).sorted()
        guard stored != (defaults.stringArray(forKey: key) ?? []) else { return false }
        if stored.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(stored, forKey: key)
        }
        return true
    }

    /// The groups a page shows for `ids`: those chosen that still exist, with every group inside
    /// them. nil: every group (no filter, or none of its groups is left).
    static func shown(_ ids: Set<UUID>?, in groups: [TaskGroup]) -> Set<UUID>? {
        guard let ids, !ids.isEmpty else { return nil }
        return FocusGroups.shown(chosen: ids, in: groups.map { $0.focusNode })
    }

    /// The chosen groups among `groups`, in sidebar order.
    static func chosenGroups(_ ids: Set<UUID>?, in groups: [TaskGroup]) -> [TaskGroup] {
        guard let ids, !ids.isEmpty else { return [] }
        return GroupTree.ordered(groups).map { $0.group }.filter { ids.contains($0.uuid) }
    }

    /// "Work", "Work, Errands" or "Work +2": the chosen groups that still exist, in sidebar
    /// order, for Today's note. nil when the filter shows every group.
    static func label(_ ids: Set<UUID>?, in groups: [TaskGroup]) -> String? {
        let names = chosenGroups(ids, in: groups).map { $0.displayName }
        return names.isEmpty ? nil : FocusGroups.label(names)
    }
}

extension TaskGroup {
    /// The group in the Focus filter's tree.
    var focusNode: FocusGroups.Node {
        FocusGroups.Node(id: uuid, parent: parentUUID)
    }
}

extension Array where Element == TaskItem {
    /// Only the tasks of the groups a Focus shows (`FocusFilterState.shown`), Quick Entry's left
    /// out too; every task when `shown` is nil. Applied after `activeOnly(_:)`, which it never
    /// replaces: reminders and the other lists keep their own rules.
    func focusFiltered(to shown: Set<UUID>?) -> [TaskItem] {
        guard let shown else { return self }
        return filter { task in
            guard let id = task.groupID else { return false }
            return shown.contains(id)
        }
    }

    /// The same, from the Focus's chosen groups (`ids` nil: every task).
    func focusFiltered(_ groups: [TaskGroup], ids: Set<UUID>?) -> [TaskItem] {
        focusFiltered(to: FocusFilterState.shown(ids, in: groups))
    }
}
