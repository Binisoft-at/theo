import SwiftUI
import TheoCore

/// Renaming a tag and taking it off every task: the tag's page (⋯) and the sidebar's tag rows.
extension AppModel {
    /// Gives `old` the name typed on every task, group and saved view (a name already in use
    /// merges the two), with Undo. `follow`: the tag's page on screen goes on to the new name.
    func renameTagEverywhere(_ old: String, to typed: String, follow: Bool) {
        let from = Tags.clean(old)
        let to = Tags.clean(typed)
        guard !from.isEmpty, !to.isEmpty, from != to else { return }
        let merges = !store.tasks(taggedWith: to).isEmpty
        let change = store.replaceTag(from, with: to)
        let allTasks = replaceTagInAllTasksQuery(from, with: to)
        if follow { go(.tag(to)) }
        // Those in Recently Deleted follow too, but aren't counted.
        let what = Self.taskCount(change.tasks.filter { $0.task.deletedAt == nil }.count)
        let message = merges ? "Merged #\(from) into #\(to) · \(what)" : "Renamed #\(from) to #\(to) · \(what)"
        show(message, symbol: "number") { [weak self] in
            guard let self else { return }
            self.store.undoTagChange(change)
            if let allTasks { UserDefaults.standard.set(allTasks, forKey: Prefs.allTasksQuery) }
            // Still on the new name's page: back to the old one, which has its tasks again.
            if follow, self.showsTagPage(to) { self.go(.tag(from)) }
        }
    }

    /// Takes `tag` off every task, group and saved view, with Undo. `follow`: the tag's page is
    /// on screen and goes (it would be empty), as a deleted group's page does.
    func removeTagEverywhere(_ tag: String, follow: Bool) {
        let gone = Tags.clean(tag)
        guard !gone.isEmpty else { return }
        let change = store.replaceTag(gone, with: nil)
        let allTasks = replaceTagInAllTasksQuery(gone, with: nil)
        #if os(iOS)
        // The Lists tab's stack, also while the split view shows instead of the tabs: a window
        // narrowed later would open the removed tag's empty page (a deleted group's stack is
        // cleared the same way).
        if phonePath == NavigationPath([SidebarItem.tag(gone)]) { phonePath = NavigationPath() }
        #endif
        if follow { leaveTagPage() }
        let what = Self.taskCount(change.tasks.filter { $0.task.deletedAt == nil }.count)
        show("Removed #\(gone) from \(what)", symbol: "number") { [weak self] in
            guard let self else { return }
            self.store.undoTagChange(change)
            if let allTasks { UserDefaults.standard.set(allTasks, forKey: Prefs.allTasksQuery) }
        }
    }

    private static func taskCount(_ count: Int) -> String {
        count == 1 ? "1 task" : "\(count) tasks"
    }

    /// All Tasks' own query on this device follows the tag too. Returns what was stored before,
    /// for Undo; nil when it didn't mention the tag.
    private func replaceTagInAllTasksQuery(_ old: String, with new: String?) -> String? {
        let defaults = UserDefaults.standard
        guard let raw = defaults.string(forKey: Prefs.allTasksQuery), !raw.isEmpty else { return nil }
        var query = TaskQuery(raw: raw)
        let tags = query.tags
        guard tags.contains(where: { Tags.clean($0) == old }) else { return nil }
        let replaced: [String]
        if let new {
            replaced = Tags.renamed(tags, from: old, to: new)
        } else {
            replaced = Tags.removed(tags, old)
        }
        query.tags = replaced
        defaults.set(query.raw, forKey: Prefs.allTasksQuery)
        return raw
    }

    /// The page on screen is `tag`'s.
    private func showsTagPage(_ tag: String) -> Bool {
        #if os(iOS)
        if showsTabs {
            return phoneTab == .lists && phonePath == NavigationPath([SidebarItem.tag(tag)])
        }
        #endif
        return selection == .tag(tag)
    }

    /// A tag's page leaves the screen the way a deleted group's does: the Lists tab goes back
    /// to its list where the tab bar shows, elsewhere Today opens.
    private func leaveTagPage() {
        #if os(iOS)
        if showsTabs {
            phonePath = NavigationPath()
            selection = nil
            return
        }
        #endif
        go(.today)
    }
}

/// "Rename Tag…": the alert with the new name to type, shared by the tag's page and the
/// sidebar. The caller sets `name` (to the tag) and then `tag` to open it.
struct TagRenameAlert: ViewModifier {
    /// The tag being renamed; nil while none is.
    @Binding var tag: String?
    @Binding var name: String
    /// Whether the page on screen goes on to the new name (it's that tag's page).
    var follows: (String) -> Bool

    @Environment(AppModel.self) private var app

    func body(content: Content) -> some View {
        content
            .alert("Rename Tag", isPresented: Binding(get: { tag != nil }, set: { if !$0 { tag = nil } }), presenting: tag) { old in
                TextField("New name", text: $name)
                Button("Rename") { rename(old) }
                Button("Cancel", role: .cancel) { name = "" }
            } message: { old in
                Text("Every task with #\(old) gets the new name. A name you already use merges the two.")
            }
    }

    private func rename(_ old: String) {
        let typed = name
        name = ""
        Motion.animate(Motion.list) { app.renameTagEverywhere(old, to: typed, follow: follows(old)) }
    }
}
