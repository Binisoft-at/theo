import SwiftUI
import SwiftData
import TheoCore

/// Every open task with a stand, by group (one group with its subgroups, or all of them): its
/// ID and title, where it was left (what was worked on, what's still open), how many stands and
/// how many Power Hours were booked on it so far. A tap opens the task's stand.
struct StandOverviewView: View {
    /// nil: every group.
    let groupID: UUID?

    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
    private var openTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var shown: TaskItem?

    private struct Block: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let color: Color
        let tasks: [TaskItem]
        var powerHours: Double { tasks.reduce(0) { $0 + TaskStand.summary($1.standEntries).powerHoursDone } }
    }

    /// Groups in page order (Quick Entry first), each with its tasks, latest stand first.
    private var blocks: [Block] {
        var scope: Set<UUID?>?
        if let groupID {
            scope = Set(([groupID] + GroupTree.descendants(of: groupID, in: groups).map(\.uuid)).map { Optional($0) })
        }
        let withStand = openTasks.filter { $0.hasStand && (scope?.contains($0.groupID) ?? true) }
        let byGroup = Dictionary(grouping: withStand, by: \.groupID)
        func latest(_ task: TaskItem) -> Date { task.standEntries.last?.at ?? .distantPast }
        var result: [Block] = []
        if let quick = byGroup[nil], !quick.isEmpty {
            result.append(Block(id: "quick", title: String(localized: "Quick Entry"), symbol: "tray.and.arrow.down.fill",
                                color: .secondary, tasks: quick.sorted { latest($0) > latest($1) }))
        }
        for (group, _) in GroupTree.ordered(groups) {
            guard let tasks = byGroup[group.uuid], !tasks.isEmpty else { continue }
            result.append(Block(id: group.uuid.uuidString, title: GroupTree.path(of: group, in: groups), symbol: group.symbol,
                                color: group.color.color, tasks: tasks.sorted { latest($0) > latest($1) }))
        }
        return result
    }

    /// The empty overview's line: how to record a stand, in the platform's own gesture or key.
    private var emptyHint: String {
        #if os(macOS)
        return "No stands yet. When you stop working on a task before it's done, select it and press ⌥⌘S (Record Stand…) to note what you worked on and what's still open."
        #else
        return "No stands yet. When you stop working on a task before it's done, touch and hold it → Record Stand… to note what you worked on and what's still open."
        #endif
    }

    var body: some View {
        NavigationStack {
            let blocks = self.blocks
            List {
                if blocks.isEmpty {
                    Text(emptyHint)
                        .theoFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .theoRows()
                }
                ForEach(blocks) { block in
                    Section {
                        ForEach(block.tasks, id: \.uuid) { task in
                            Button {
                                shown = task
                            } label: {
                                row(task)
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Label {
                                Text(block.title)
                            } icon: {
                                Image(systemName: block.symbol)
                                    .foregroundStyle(block.color)
                            }
                            Spacer()
                            if block.powerHours > 0 {
                                Text(PowerHours.format(block.powerHours) + " booked")
                                    .monospacedDigit()
                            }
                        }
                        .theoFont(.subheadline, weight: .semibold)
                        .textCase(nil)
                    }
                    .theoRows()
                }
            }
            .theoGroupedBackground()
            .navigationTitle(groupTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                #if os(macOS)
                // Esc closes it, as every sheet on the Mac (a Mac sheet takes Esc only from a
                // cancel button).
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                #else
                ToolbarItem(placement: .confirmationAction) {
                    // Esc on an iPad's keyboard closes it too.
                    Button("Done") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                #endif
            }
            .sheet(item: $shown) { task in
                StandSheet(task: task)
                    .theoStoredTextSize()
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 480, idealHeight: 640)
        #endif
    }

    private var groupTitle: String {
        guard let groupID, let group = groups.first(where: { $0.uuid == groupID }) else { return String(localized: "Stand Overview") }
        return String(localized: "Stand · \(group.displayName)")
    }

    private func row(_ task: TaskItem) -> some View {
        let entries = task.standEntries
        let summary = TaskStand.summary(entries)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let id = task.idLabel {
                    Text(id)
                        .theoFont(.caption, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(task.trimmedTitle.isEmpty ? "Untitled" : task.trimmedTitle)
                    .theoFont(.body, weight: .semibold)
                Spacer(minLength: 8)
                Text(summary.count == 1 ? "1 stand" : "\(summary.count) stands")
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
            }
            if let latest = summary.latest {
                StandEntryView(entry: latest)
            }
            HStack(spacing: 10) {
                if summary.powerHoursDone > 0 {
                    Text(PowerHours.format(summary.powerHoursDone) + " booked")
                }
                if task.estimate > 0 {
                    Text(PowerHours.format(task.estimate) + " still open")
                }
            }
            .theoFont(.caption)
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}
