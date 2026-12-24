import Foundation
import SwiftData
import TheoCore

// Tasks made from mail suggestions (the Mail page, iPhone, iPad and Mac). Only the links live
// here, so the watch shows such tasks like any other: reading mail and Claude stay in the app.

extension TaskItem {
    /// On a task made from a mail: `MailKey.hash` of the mail's key (16 hex digits, the same on
    /// every device), so a suggestion is added once and the mail can be found again.
    var mailKey: String? {
        get { extras["mail"] }
        set { setExtra("mail", newValue) }
    }

    /// Where "Open email" goes for that task: the message in Gmail, or the account's webmail.
    var mailURL: String? {
        get { extras["mailURL"] }
        set { setExtra("mailURL", newValue) }
    }
}

extension TaskGroup {
    /// The group mail suggestions are added to ("Mails"), still found when it's renamed.
    var isMailGroup: Bool {
        get { extras["mailGroup"] == "1" }
        set { setExtra("mailGroup", newValue ? "1" : nil) }
    }
}

extension TaskStore {
    static let mailGroupName = "Mails"

    /// The top-level group mail suggestions go to: the oldest marked one, else a top-level group
    /// named "Mails" (marked from then on), else, with `creating`, a new one. Made only when the
    /// first suggestion is added, so devices that never add one never make one.
    func mailGroup(creating: Bool) -> TaskGroup? {
        let groups = liveGroups()
        if let kept = groups.filter(\.isMailGroup).min(by: Self.olderGroup) { return kept }
        let refs = groups.map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
        if let ref = GroupNames.existing(named: Self.mailGroupName, in: refs), ref.parentID == nil, let found = group(id: ref.id) {
            found.isMailGroup = true
            found.touch()
            save()
            return found
        }
        guard creating else { return nil }
        let made = addGroup(name: Self.mailGroupName, symbol: "envelope", color: .blue)
        made.isMailGroup = true
        save()
        return made
    }

    /// The live task made from the mail with this key hash (`TaskItem.mailKey`), open or done;
    /// of two (two devices added it before they synced) the one the repair keeps.
    func task(withMailKey key: String) -> TaskItem? {
        guard !key.isEmpty else { return nil }
        // Only lines whose extras mention the key are read, then checked properly.
        let descriptor = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { task in
                task.deletedAt == nil && task.extrasRaw.localizedStandardContains(key)
            }
        )
        let candidates = (try? context.fetch(descriptor)) ?? liveTasks()
        return candidates.filter { $0.deletedAt == nil && $0.mailKey == key }.min { $0.uuid.uuidString < $1.uuid.uuidString }
    }

    /// Two devices that added their first suggestion before they synced made two "Mails" groups:
    /// the oldest stays (every device picks the same), the others' tasks and subgroups move into
    /// it and they go to the trash. Two devices that added the same suggestion made two tasks:
    /// the one with the lowest ID stays, the other goes to the trash. `given`: the live tasks,
    /// when the caller has them already. `saving: false`: the caller saves. True when something
    /// changed.
    @discardableResult
    func removeDuplicateMailGroups(in given: [TaskItem]? = nil, saving: Bool = true) -> Bool {
        var changed = false
        let groups = liveGroups()
        let marked = groups.filter(\.isMailGroup)
        if marked.count > 1, let keep = marked.min(by: Self.olderGroup) {
            let now = Date()
            for other in marked where other !== keep {
                let tasks = sectionTasks(other.uuid)
                if !tasks.isEmpty { move(tasks, toGroup: keep.uuid) }
                for child in groups where child.parentUUID == other.uuid {
                    child.parentUUID = keep.uuid
                    child.touch()
                }
                other.deletedAt = now
                other.touch()
                changed = true
            }
        }
        let tasks = (given ?? liveTasks()).filter { $0.deletedAt == nil && $0.mailKey != nil }
        for (_, copies) in Dictionary(grouping: tasks, by: { $0.mailKey ?? "" }) where copies.count > 1 {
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

    /// The order the repair keeps groups in: created first, then by ID.
    private static func olderGroup(_ a: TaskGroup, _ b: TaskGroup) -> Bool {
        (a.createdAt, a.uuid.uuidString) < (b.createdAt, b.uuid.uuidString)
    }
}
