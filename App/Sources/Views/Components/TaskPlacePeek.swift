import SwiftUI
import TheoCore

/// "↳ Parent" under a subtask listed without its task (Today, Plan, the other lists). A tap
/// fades in where it sits: its group, the tasks above it, the lines beside it and its own
/// subtasks. A tap anywhere else fades it out again.
struct ParentPeekLabel: View {
    let task: TaskItem
    let title: String

    @Environment(AppModel.self) private var app
    @State private var showsPlace = false

    var body: some View {
        Button {
            showsPlace.toggle()
        } label: {
            Label(title, systemImage: "arrow.turn.down.right")
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .help("Subtask of “\(title)”. Click to see where it sits.")
        #endif
        .accessibilityLabel("Subtask of \(title)")
        .accessibilityHint("Shows the tasks it belongs to and the lines beside it")
        .popover(isPresented: $showsPlace, arrowEdge: .bottom) {
            TaskPlacePeek(task: task)
                .presentationCompactAdaptation(.popover)
        }
        // Screenshots (-TheoPeek): the demo's subtask opens its place once it's on screen.
        .task(id: app.peekAtLaunchID) {
            guard app.peekAtLaunchID == task.uuid else { return }
            try? await Task.sleep(for: .seconds(1))
            app.peekAtLaunchID = nil
            showsPlace = true
        }
    }
}

/// Where a task sits, at a glance: its group (with the groups it's in), then the tasks it sits
/// in from the top down, then the lines beside it with the task itself marked and its own
/// subtasks under it. Finished lines are ticked, lines planned for today carry the sun.
struct TaskPlacePeek: View {
    let task: TaskItem

    @Environment(AppModel.self) private var app

    /// One line of the peek.
    private struct Line: Identifiable {
        enum Kind { case ancestor, sibling, current, child, more }
        let id: String
        let task: TaskItem?
        let depth: Int
        let kind: Kind
        var count = 0
    }

    private var lines: [Line] {
        let layout = app.store.layout(for: task.groupID)
        guard let index = layout.index(of: task) else {
            return [Line(id: task.uuid.uuidString, task: task, depth: 0, kind: .current)]
        }
        let place = Checklist.place(of: index, depths: layout.depths, isDone: layout.items.map(\.isDone))
        var result: [Line] = []
        for (depth, ancestor) in place.ancestors.enumerated() {
            let item = layout.items[ancestor]
            result.append(Line(id: item.uuid.uuidString, task: item, depth: depth, kind: .ancestor))
        }
        let level = place.ancestors.count
        if place.siblingsBefore > 0 {
            result.append(Line(id: "before", task: nil, depth: level, kind: .more, count: place.siblingsBefore))
        }
        for sibling in place.siblings {
            let item = layout.items[sibling]
            let isSelf = sibling == index
            result.append(Line(id: item.uuid.uuidString, task: item, depth: level, kind: isSelf ? .current : .sibling))
            guard isSelf else { continue }
            for child in place.children {
                let line = layout.items[child]
                result.append(Line(id: line.uuid.uuidString, task: line, depth: level + 1, kind: .child))
            }
            if place.moreChildren > 0 {
                result.append(Line(id: "children", task: nil, depth: level + 1, kind: .more, count: place.moreChildren))
            }
        }
        if place.siblingsAfter > 0 {
            result.append(Line(id: "after", task: nil, depth: level, kind: .more, count: place.siblingsAfter))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            groupLine
            VStack(alignment: .leading, spacing: 2) {
                ForEach(lines) { line in
                    row(line)
                }
            }
        }
        .padding(14)
        .frame(minWidth: 240, idealWidth: 320, maxWidth: 360, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var groupLine: some View {
        if let group = task.group, group.deletedAt == nil {
            Label {
                Text(GroupTree.path(of: group, in: app.store.liveGroups()))
            } icon: {
                Image(systemName: group.symbol)
                    .foregroundStyle(group.color.color)
            }
            .theoFont(.caption, weight: .semibold)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        } else {
            Label("Quick Entry", systemImage: "tray.and.arrow.down.fill")
                .theoFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func row(_ line: Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let item = line.task {
                Image(systemName: symbol(item, kind: line.kind))
                    .imageScale(.small)
                    .foregroundStyle(item.isDone ? Color.green : (line.kind == .current ? Color.accentColor : Color.secondary))
                Text(title(item))
                    .theoFont(line.kind == .child ? .footnote : .subheadline, weight: weight(line.kind))
                    .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                    .strikethrough(item.isDone, color: .secondary)
                    .lineLimit(line.kind == .current ? 2 : 1)
                Spacer(minLength: 4)
                if !item.isDone && item.isPlanned(for: app.dayStart) {
                    Image(systemName: "sun.max.fill")
                        .imageScale(.small)
                        .foregroundStyle(Tint.today)
                        .accessibilityLabel("Planned for today")
                }
                if item.estimate > 0 && !item.isDone {
                    Text(PowerHours.format(item.estimate, witl: item.isWITL))
                        .theoFont(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            } else {
                Text(line.count == 1 ? "1 more" : "\(line.count) more")
                    .theoFont(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.leading, CGFloat(line.depth) * 16)
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background {
            if line.kind == .current {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(line.kind == .current ? .isSelected : [])
    }

    private func symbol(_ item: TaskItem, kind: Line.Kind) -> String {
        if item.isDone { return "checkmark.circle.fill" }
        return kind == .current ? "smallcircle.filled.circle" : "circle"
    }

    private func weight(_ kind: Line.Kind) -> Font.Weight? {
        switch kind {
        case .ancestor: return .semibold
        case .current: return .bold
        default: return nil
        }
    }

    private func title(_ item: TaskItem) -> String {
        let text = item.trimmedTitle.isEmpty ? "New Task" : item.trimmedTitle
        return item.idLabel.map { $0 + " " + text } ?? text
    }
}
