import SwiftUI
import TheoCore

struct WatchRow: Identifiable {
    let task: TaskItem
    let depth: Int
    var id: UUID { task.uuid }
}

struct WatchSection: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let color: Color
    let rows: [WatchRow]
}

/// Builds the wrist version of the daily page from the same rules as iPhone and Mac.
enum WatchPage {
    /// A task with the depth it has on the page.
    private struct PageLine: ChecklistItem {
        let task: TaskItem
        let indent: Int
        var sortOrder: Double { task.sortOrder }
        var isDone: Bool { task.isDone }
        var completedAt: Date? { task.completedAt }
    }

    /// The page's tasks of one group nested as the whole group has them (as on iPhone and Mac):
    /// a subtask whose task isn't on the page stands on its own, not under another task.
    private static func nested(_ shown: [TaskItem], full: [TaskItem]) -> [PageLine] {
        let ordered = full.sorted { ($0.sortOrder, $0.uuid.uuidString) < ($1.sortOrder, $1.uuid.uuidString) }
        let ids = Set(shown.map(\.uuid))
        let depths = Checklist.visibleDepths(ordered: ordered) { ids.contains(ordered[$0].uuid) }
        let lines = ordered.indices.compactMap { index in depths[index].map { PageLine(task: ordered[index], indent: $0) } }
        // A line missing from the group's list: keep the stored nesting rather than guess.
        guard lines.count == shown.count else { return shown.map { PageLine(task: $0, indent: $0.indent) } }
        return lines
    }

    /// Open tasks per section (Quick Entry, then groups in page order), nested like the page.
    /// Empty sections are left out to save space. `all`: every live task, for the nesting.
    static func sections(_ page: [TaskItem], all: [TaskItem], groups: [TaskGroup], dayStart: Date) -> [WatchSection] {
        let full = Dictionary(grouping: all, by: \.groupID)
        return Sections.byGroup(page, groups: groups).compactMap { section -> WatchSection? in
            let groupID = section.tasks.first?.groupID
            let lines = nested(section.tasks, full: full[groupID] ?? section.tasks)
            let rows = Checklist.displayOrder(lines, showCompleted: true, rank: { $0.task.matrixScore(today: dayStart) })
                .filter { !$0.item.task.isDone }
                .map { WatchRow(task: $0.item.task, depth: $0.depth) }
            guard !rows.isEmpty else { return nil }
            return WatchSection(id: section.key, title: section.title, symbol: section.symbol, color: section.color, rows: rows)
        }
    }

    /// Everything finished on this page, most recent first.
    static func completed(_ page: [TaskItem]) -> [TaskItem] {
        page.filter(\.isDone).sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
    }

    /// All rows of one group page: open tasks (also ones planned for a later day), then the ones
    /// finished today.
    static func groupRows(_ tasks: [TaskItem], groupID: UUID?, dayStart: Date) -> [WatchRow] {
        let items = tasks.filter { $0.groupID == groupID && (!$0.isDone || $0.isOnPage(of: dayStart)) }
        return Checklist.displayOrder(items, showCompleted: true).map { WatchRow(task: $0.item, depth: $0.depth) }
    }
}

struct WatchSectionHeader: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(color)
        }
    }
}
