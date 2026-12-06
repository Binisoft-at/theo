import SwiftUI
import SwiftData
import TheoCore

/// A line of a task tree that a Plan line opened: the task, and how deep it sits below the
/// line (1 = a direct subtask).
struct PlanTreeLine {
    let task: TaskItem
    let depth: Int
}

enum PlanTree {
    /// Every line below `task` in its group (subtasks at every level, finished ones too), in the
    /// group's order. The logged check-offs of ongoing tasks stay out.
    static func lines(below task: TaskItem, layouts: [UUID?: SectionLayout]) -> [PlanTreeLine] {
        guard let layout = layouts[task.groupID], let index = layout.index(of: task) else { return [] }
        let end = layout.blockEnd(after: index)
        guard end > index + 1 else { return [] }
        let base = layout.depths[index]
        return (index + 1 ..< end).compactMap { position in
            let line = layout.items[position]
            guard line.loggedFor == nil else { return nil }
            return PlanTreeLine(task: line, depth: max(1, layout.depths[position] - base))
        }
    }
}

/// A subtask in an opened task tree on the Plan page: indented under its parent, with its own
/// circle. A tap (on the Mac a click on the circle) puts just this part on the day or takes it
/// off; a finished one shows its check. Touch and hold (right-click) for the usual menu.
struct PlanTreeRow: View {
    let task: TaskItem
    let depth: Int
    let day: Date
    /// Called once it was planned or taken off (the page gives a light tick).
    var onToggle: () -> Void = {}

    @Environment(AppModel.self) private var app

    /// Each level steps in this far; the first lines up with the parent's title.
    private static let step: CGFloat = 24
    private static let firstIndent: CGFloat = 36

    private var isPlanned: Bool { task.isPlanned(for: day) }
    private var isToday: Bool { DateText.dayDelta(day, today: app.dayStart) == 0 }
    private var dayTint: Color { isToday ? Tint.today : Tint.planned }

    private var title: String {
        task.trimmedTitle.isEmpty ? "New Task" : task.trimmedTitle
    }

    private var symbol: String {
        if task.isDone { return "checkmark.circle.fill" }
        if isPlanned { return isToday ? "sun.max.fill" : "calendar.badge.checkmark" }
        return "plus.circle"
    }

    private var symbolColor: Color {
        if task.isDone { return Tint.done }
        return isPlanned ? dayTint : dayTint.opacity(0.75)
    }

    var body: some View {
        line
            .contextMenu {
                TaskMenuItems(tasks: [task])
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityValue(task.isDone ? "Done" : (isPlanned ? "Planned for this day" : "Not planned"))
            .accessibilityHint(task.isDone ? "" : (isPlanned ? "Takes it off this day" : "Plans it for this day"))
    }

    @ViewBuilder
    private var line: some View {
        #if os(macOS)
        HStack(alignment: .top, spacing: 8) {
            Button(action: toggle) {
                icon
            }
            .buttonStyle(.plain)
            .disabled(task.isDone)
            .help(isPlanned ? "Take it off this day" : "Plan it for this day")
            text
        }
        .padding(.leading, indent)
        #else
        Button(action: toggle) {
            HStack(alignment: .top, spacing: 8) {
                icon
                text
            }
            .padding(.leading, indent)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(task.isDone)
        #endif
    }

    private var indent: CGFloat {
        Self.firstIndent + CGFloat(depth - 1) * Self.step
    }

    private var icon: some View {
        Image(systemName: symbol)
            .theoFont(.body)
            .foregroundStyle(symbolColor)
            .frame(width: 22)
            .contentTransition(.symbolEffect(.replace))
    }

    private var text: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .theoFont(.subheadline)
                    .strikethrough(task.isDone)
                    .foregroundStyle(task.isDone ? Color.secondary : Color.primary)
                    .multilineTextAlignment(.leading)
                if !task.isDone {
                    TaskMetaLine(task: task, style: RowStyle(), today: app.dayStart, showAge: false)
                }
            }
            Spacer(minLength: 0)
            if !task.isDone, !isPlanned, let plannedDay = task.plannedDayLocal {
                plannedDayTag(plannedDay)
            }
        }
    }

    /// The day it's planned for now, when that isn't this one.
    private func plannedDayTag(_ plannedDay: Date) -> some View {
        let delta = DateText.dayDelta(plannedDay, today: app.dayStart)
        let color: Color = delta == 0 ? Tint.today : (delta > 0 ? Tint.planned : Color.secondary)
        return Text(DateText.due(plannedDay, hasTime: false, today: app.dayStart))
            .theoFont(.caption2, weight: .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }

    private func toggle() {
        guard !task.isDone else { return }
        Motion.animate(Motion.list) { app.plan([task], for: isPlanned ? nil : day) }
        onToggle()
    }
}
