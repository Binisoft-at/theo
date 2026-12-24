import Foundation
import SwiftData
import TheoCore

/// What renaming or removing a tag changed: the values from before, for Undo.
struct TagChange {
    var tasks: [(task: TaskItem, tagsRaw: String)] = []
    var groups: [(group: TaskGroup, tagsRaw: String)] = []
    var views: [(view: SavedView, queryRaw: String)] = []
}

/// A tag renamed, merged into another one or removed, on every task that has it at once.
extension TaskStore {
    /// Every live task carrying `tag`, open and finished. Only lines whose tags mention it are
    /// read, then checked properly. In stored order.
    func tasks(taggedWith tag: String) -> [TaskItem] {
        let key = Tags.clean(tag)
        guard !key.isEmpty else { return [] }
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && task.tagsRaw.localizedStandardContains(key)
            },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        let candidates = (try? context.fetch(descriptor)) ?? liveTasks()
        return candidates.filter { $0.tags.contains(key) }
    }

    /// Gives `old` the name `new` on every task (finished ones too, so History and the tag's
    /// page stay together), in every group's tags for new tasks and in every saved view. A name
    /// already in use merges the two. With `new` nil the tag goes from all of them. Returns what
    /// was there before, for `undoTagChange`.
    func replaceTag(_ old: String, with new: String?) -> TagChange {
        let from = Tags.clean(old)
        var change = TagChange()
        guard !from.isEmpty else { return change }
        func replaced(_ tags: [String]) -> [String] {
            guard let new else { return Tags.removed(tags, from) }
            return Tags.renamed(tags, from: from, to: new)
        }
        func mentions(_ tags: [String]) -> Bool {
            tags.contains { Tags.clean($0) == from }
        }
        for task in tasks(taggedWith: from) {
            let before = task.tagsRaw
            task.tags = replaced(task.tags)
            guard task.tagsRaw != before else { continue }
            task.touch()
            change.tasks.append((task: task, tagsRaw: before))
        }
        for group in liveGroups() {
            let tags = group.traitTagsRaw.split(separator: ",").map(String.init).filter { !$0.isEmpty }
            guard mentions(tags) else { continue }
            let before = group.traitTagsRaw
            group.traitTagsRaw = replaced(tags).joined(separator: ",")
            guard group.traitTagsRaw != before else { continue }
            group.touch()
            change.groups.append((group: group, tagsRaw: before))
        }
        for view in liveViews() {
            var query = view.query
            guard mentions(query.tags) else { continue }
            let tags = replaced(query.tags)
            // Removed, a view of only this tag ("Save as View" on its page) would turn into one of
            // every task under the old name: it keeps the tag, and shows nothing until a task has it.
            if new == nil && tags.isEmpty { continue }
            let before = view.queryRaw
            query.tags = tags
            view.query = query
            view.touch()
            change.views.append((view: view, queryRaw: before))
        }
        save()
        return change
    }

    /// Puts back what `replaceTag` changed.
    func undoTagChange(_ change: TagChange) {
        for item in change.tasks {
            item.task.tagsRaw = item.tagsRaw
            item.task.touch()
        }
        for item in change.groups {
            item.group.traitTagsRaw = item.tagsRaw
            item.group.touch()
        }
        for item in change.views {
            item.view.queryRaw = item.queryRaw
            item.view.touch()
        }
        save()
    }
}
