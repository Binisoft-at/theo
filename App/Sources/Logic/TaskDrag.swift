import SwiftUI
import TheoCore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

extension UTType {
    /// Theo's own drag of task lines (declared in Info.plist), read only inside the app.
    static let theoTasks = UTType(exportedAs: "at.binisoft.theo.tasks")
}

/// What a dragged task line carries. Inside Theo (sidebar, Plan, the day strip) it names the
/// tasks; dropped in any other app (Notes, Mail, Messages) it's the lines' text, as Copy gives
/// it (`TaskClipboard`), instead of an internal code.
struct TaskDragItem: Codable, Transferable, Sendable {
    var ids: [UUID]
    var text: String

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .theoTasks)
        ProxyRepresentation(exporting: { (item: TaskDragItem) -> String in item.text })
    }

    /// The text the drop handlers read: "theo-task:" and the ids (see `TaskDrag.payload`).
    var payload: String { TaskDrag.payload(ids) }
}

/// What a sidebar row takes when something is dropped on it: Theo's own task lines, or text from
/// another app (a sentence from Mail, a list from Notes, a line from Safari). Theo's own lines
/// come first, so a drag of tasks never arrives as their text.
enum SidebarDropItem: Transferable, Sendable {
    case tasks(TaskDragItem)
    case text(String)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(exporting: { (item: SidebarDropItem) -> TaskDragItem in
            switch item {
            case .tasks(let drag): return drag
            case .text(let text): return TaskDragItem(ids: [], text: text)
            }
        }, importing: { (drag: TaskDragItem) -> SidebarDropItem in
            .tasks(drag)
        })
        ProxyRepresentation(exporting: { (item: SidebarDropItem) -> String in
            switch item {
            case .tasks(let drag): return drag.text
            case .text(let text): return text
            }
        }, importing: { (text: String) -> SidebarDropItem in
            .text(text)
        })
    }
}

/// Dragging task lines out of a list onto the sidebar (Mac and iPad). Inside the app the drag
/// names the tasks ("theo-task:" and their ids, separated by commas, see `TaskDragItem`).
/// Text from other apps names no task: it becomes new tasks (`dropText`).
enum TaskDrag {
    static let prefix = "theo-task:"
    /// The most lines dropped text turns into tasks, so a whole page dropped by mistake stays
    /// manageable (the toast says when there was more).
    static let maxDroppedLines = 20

    /// The text a drag of these tasks carries.
    static func payload(_ ids: [UUID]) -> String {
        prefix + ids.map(\.uuidString).joined(separator: ",")
    }

    /// The tasks named by dropped texts, in order and each once (a Mac drag of several selected
    /// lines brings one text per line, each naming the whole selection).
    static func ids(in texts: [String]) -> [UUID] {
        var seen = Set<UUID>()
        var found: [UUID] = []
        for text in texts where text.hasPrefix(prefix) {
            for part in text.dropFirst(prefix.count).split(separator: ",") {
                let trimmed = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
                guard let id = UUID(uuidString: trimmed), !seen.contains(id) else { continue }
                seen.insert(id)
                found.append(id)
            }
        }
        return found
    }

    /// What a list row hands to the system when it's dragged: the tasks for drops inside Theo,
    /// `text` (their lines) for other apps.
    static func itemProvider(for ids: [UUID], text: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.register(TaskDragItem(ids: ids, text: text))
        return provider
    }

    /// The drop handlers' texts for dropped items.
    static func payloads(_ items: [TaskDragItem]) -> [String] {
        items.map(\.payload)
    }

    /// Lines of these tasks as text (`TaskClipboard`): depths as listed (from `baseDepth` when
    /// given), finished ones marked.
    @MainActor
    static func text(_ tasks: [(task: TaskItem, depth: Int)], baseDepth: Int? = nil) -> String {
        TaskClipboard.text(tasks.map { entry in
            TaskClipboard.Line(title: entry.task.trimmedTitle, depth: entry.depth, isDone: entry.task.isDone,
                               priority: entry.task.priority, tags: entry.task.tags)
        }, baseDepth: baseDepth)
    }

    /// Each task with every line nested under it (folded and finished ones too), as Copy and
    /// Cut take them: the task at its depth as given, the lines below at theirs under it, each
    /// line once. `heads` are the tasks that start a block (a selected step under a selected
    /// task goes with that task's block).
    @MainActor
    static func blocks(_ tasks: [(task: TaskItem, depth: Int)], store: TaskStore) -> (lines: [(task: TaskItem, depth: Int)], heads: [TaskItem]) {
        var layouts: [UUID?: SectionLayout] = [:]
        var seen = Set<ObjectIdentifier>()
        var lines: [(task: TaskItem, depth: Int)] = []
        var heads: [TaskItem] = []
        for entry in tasks where !seen.contains(ObjectIdentifier(entry.task)) {
            let layout = layouts[entry.task.groupID] ?? store.layout(for: entry.task.groupID)
            layouts[entry.task.groupID] = layout
            heads.append(entry.task)
            let base = layout.depth(of: entry.task)
            for item in layout.block(of: entry.task) where !seen.contains(ObjectIdentifier(item)) {
                seen.insert(ObjectIdentifier(item))
                lines.append((item, entry.depth + max(0, layout.depth(of: item) - base)))
            }
        }
        return (lines, heads)
    }

    /// Lines can be dragged out where the sidebar sits next to the list: on the Mac and iPad.
    /// The iPhone's lists stay as they were.
    @MainActor
    static var isAvailable: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad
        #else
        return true
        #endif
    }

    /// Tasks dropped on a sidebar row: a group (or subgroup) or Quick Entry files them there,
    /// Today plans them for today and Plan for tomorrow. Each brings its subtasks, and the
    /// toast offers Undo. Tasks already there are left alone. False when nothing changed or
    /// the row takes no tasks.
    @MainActor
    static func drop(_ texts: [String], on item: SidebarItem, app: AppModel) -> Bool {
        let store = app.store
        let tasks = ids(in: texts).compactMap { store.task(id: $0) }.filter { $0.deletedAt == nil }
        guard !tasks.isEmpty else { return false }
        switch item {
        case .group(let groupID):
            return move(tasks, to: groupID, app: app)
        case .quickEntry:
            return move(tasks, to: nil, app: app)
        case .today:
            let open = openTasks(tasks, notPlannedFor: app.dayStart)
            guard !open.isEmpty else { return false }
            Motion.animate(Motion.list) { app.plan(open, for: app.dayStart) }
            return true
        case .plan:
            let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: app.dayStart)
            let open = openTasks(tasks, notPlannedFor: tomorrow)
            guard !open.isEmpty else { return false }
            Motion.animate(Motion.list) { app.deferToTomorrow(open) }
            return true
        default:
            return false
        }
    }

    /// Text dropped on a sidebar row: each line becomes a task (a list's indented lines its
    /// subtasks, ticked-off ones left out, list marks dropped), read the way the bottom bar reads
    /// it. A group or Quick Entry files them there; Today plans them for today and Plan for
    /// tomorrow, in Quick Entry unless the text names a group ("@Work"). The toast says how many,
    /// with Undo. False when there's nothing to add or the row takes no tasks.
    @MainActor
    static func dropText(_ text: String, on item: SidebarItem, app: AppModel) -> Bool {
        let store = app.store
        let groupID: UUID?
        var day: Date?
        let place: String
        switch item {
        case .group(let id):
            guard let group = store.group(id: id) else { return false }
            groupID = id
            place = "to “\(group.displayName)”"
        case .quickEntry:
            groupID = nil
            place = "to Quick Entry"
        case .today:
            groupID = nil
            day = app.dayStart
            place = "for today"
        case .plan:
            groupID = nil
            day = DayBoundary.current.dayStart(byAdding: 1, to: app.dayStart)
            place = "for tomorrow"
        default:
            return false
        }
        // The row it was dropped on decides the group; on Today and Plan the text may name one.
        let filesInRow = day == nil
        let (lines, cut) = Composer.openLines(text, limit: maxDroppedLines)
        guard !lines.isEmpty else { return false }
        let refs = GroupTree.ordered(store.liveGroups()).map { item in
            QuickParser.GroupRef(id: item.group.uuid, name: item.group.displayName, parentID: item.group.parentUUID)
        }
        let placement = NewTaskPlacement(rawValue: UserDefaults.standard.string(forKey: Prefs.newTaskPlacement) ?? "") ?? .bottom
        // "Top of Section" puts each task above the one before: a list goes in last line first,
        // so it still reads in its order (a list with subtasks goes in as it is).
        let flipped = lines.count > 1 && placement == .top && lines.allSatisfy { $0.level == 0 }
        let ordered: [Composer.Line] = flipped ? Array(lines.reversed()) : lines
        var parents: [TaskItem] = []
        var created: [TaskItem] = []
        var toPlan: [TaskItem] = []
        Motion.animate(Motion.list) {
            // One save for the whole drop.
            store.holdingSaves {
                for line in ordered {
                    var entry = QuickParser.parseListLine(line.title, groups: refs, now: app.dayStart)
                    guard !entry.title.isEmpty else { continue }
                    let task: TaskItem
                    if line.level > 0, line.level <= parents.count {
                        task = store.addSubtask(entry, to: parents[line.level - 1])
                    } else {
                        if filesInRow { entry.groupID = groupID }
                        task = store.addTask(entry, defaultGroupID: groupID, placement: placement)
                        // "plan Monday" in the text put it there already.
                        if day != nil, entry.plannedDay == nil { toPlan.append(task) }
                    }
                    parents = Array(parents.prefix(line.level)) + [task]
                    created.append(task)
                }
                // Each with its subtasks.
                if let day, !toPlan.isEmpty { store.plan(toPlan, for: day) }
            }
        }
        let added = created
        guard !added.isEmpty else { return false }
        let what = added.count == 1 ? "“\(added[0].trimmedTitle)”" : "\(added.count) tasks"
        let message = "Added \(what) \(place)" + (cut ? " (the first \(maxDroppedLines) lines)" : "")
        app.show(message, symbol: "plus.circle.fill") {
            Motion.animate(Motion.list) { store.purge(added) }
        }
        return true
    }

    @MainActor
    private static func move(_ tasks: [TaskItem], to groupID: UUID?, app: AppModel) -> Bool {
        let moving = tasks.filter { $0.groupID != groupID }
        guard !moving.isEmpty else { return false }
        Motion.animate(Motion.list) { app.move(moving, toGroup: groupID) }
        return true
    }

    /// The open tasks that aren't on that day's plan yet.
    private static func openTasks(_ tasks: [TaskItem], notPlannedFor day: Date) -> [TaskItem] {
        tasks.filter { !$0.isDone && !$0.isPlanned(for: day) }
    }
}

/// Copy (⌘C, Copy in a task's menu) and paste of task lines through the system clipboard.
enum TaskClipboardBridge {
    /// Puts these tasks on the clipboard as lines (`TaskClipboard`): Notes, Mail or a Theo list
    /// takes them as text. The toast says how many.
    @MainActor
    static func copy(_ tasks: [(task: TaskItem, depth: Int)], app: AppModel) {
        let text = TaskDrag.text(tasks)
        guard !text.isEmpty else { return }
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        app.show(tasks.count == 1 ? "Copied" : "Copied \(tasks.count) lines", symbol: "doc.on.doc")
    }

    /// Puts the task's link (`theo://task/<id>`) on the clipboard: pasted in Notes, Mail or a
    /// calendar entry, a click on it opens the task in Theo. Rich-text places get the task's
    /// title as the link, plain-text ones the address.
    @MainActor
    static func copyLink(_ task: TaskItem, app: AppModel) {
        guard let url = TheoLink.task(task.uuid).url else { return }
        #if os(iOS)
        // One item: Notes and Mail take the title as the link, plain-text places the address.
        var item: [String: Any] = [
            UTType.url.identifier: url,
            UTType.utf8PlainText.identifier: url.absoluteString,
        ]
        let linked = NSAttributedString(string: task.trimmedTitle.isEmpty ? "Task" : task.trimmedTitle, attributes: [.link: url])
        if let rtf = try? linked.data(from: NSRange(location: 0, length: linked.length),
                                      documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            item[UTType.rtf.identifier] = rtf
        }
        UIPasteboard.general.items = [item]
        #else
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let title = task.trimmedTitle.isEmpty ? "Task" : task.trimmedTitle
        let linked = NSAttributedString(string: title, attributes: [.link: url])
        if let rtf = try? linked.data(from: NSRange(location: 0, length: linked.length),
                                      documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pasteboard.setData(rtf, forType: .rtf)
        }
        pasteboard.setString(url.absoluteString, forType: .string)
        #endif
        app.show("Link copied", symbol: "link")
    }
}

