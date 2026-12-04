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

/// Dragging task lines out of a list onto the sidebar (Mac and iPad). Inside the app the drag
/// names the tasks ("theo-task:" and their ids, separated by commas, see `TaskDragItem`).
/// Text without that start (an ordinary text drag) names no task, so dropping it on the
/// sidebar does nothing.
enum TaskDrag {
    static let prefix = "theo-task:"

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

    /// Lines of these tasks as text (`TaskClipboard`): depths as listed, finished ones marked.
    @MainActor
    static func text(_ tasks: [(task: TaskItem, depth: Int)]) -> String {
        TaskClipboard.text(tasks.map { entry in
            TaskClipboard.Line(title: entry.task.trimmedTitle, depth: entry.depth, isDone: entry.task.isDone,
                               priority: entry.task.priority, tags: entry.task.tags)
        })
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
            withAnimation(.snappy) { app.plan(open, for: app.dayStart) }
            return true
        case .plan:
            let tomorrow = DayBoundary.current.dayStart(byAdding: 1, to: app.dayStart)
            let open = openTasks(tasks, notPlannedFor: tomorrow)
            guard !open.isEmpty else { return false }
            withAnimation(.snappy) { app.deferToTomorrow(open) }
            return true
        default:
            return false
        }
    }

    @MainActor
    private static func move(_ tasks: [TaskItem], to groupID: UUID?, app: AppModel) -> Bool {
        let moving = tasks.filter { $0.groupID != groupID }
        guard !moving.isEmpty else { return false }
        withAnimation(.snappy) { app.move(moving, toGroup: groupID) }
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
}

