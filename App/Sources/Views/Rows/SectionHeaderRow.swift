import SwiftUI
import TheoCore

/// A heading line on a page: Quick Entry, a group, or a computed section.
struct SectionHeaderRow: View {
    let info: SectionHeaderInfo
    let today: Date
    var onToggleCollapse: () -> Void
    var onAdd: (() -> Void)?

    private var title: String {
        switch info.kind {
        case .quickEntry: "Quick Entry"
        case .group(let group): group.displayName
        case .label(_, let title, _, _): title
        }
    }

    private var symbol: String {
        switch info.kind {
        case .quickEntry: "tray.and.arrow.down.fill"
        case .group(let group): group.symbol
        case .label(_, _, let symbol, _): symbol
        }
    }

    private var color: Color {
        switch info.kind {
        case .quickEntry: .gray
        case .group(let group): group.color.color
        case .label(_, _, _, let color): color
        }
    }

    /// Round for a group (something you made), a rounded square for Theo's own sections, as
    /// in the sidebar.
    private var tileKind: IconTile.Kind {
        if case .group = info.kind { return .circle }
        return .square
    }

    private var project: TaskGroup? {
        if case .group(let group) = info.kind, group.isProject { return group }
        return nil
    }

    /// A project counts its whole group (`SectionHeaderInfo.progress`), other sections the page.
    private var doneCount: Int { info.progress?.done ?? info.doneCount }
    private var total: Int { info.progress?.total ?? (info.openCount + info.doneCount) }

    /// Around the + : 28 + 2 × 8 = 44 points to tap.
    private static let addTouchMargin: CGFloat = 8

    /// At accessibility sizes the title may take a second line instead of ending in "Quick…".
    @Environment(\.dynamicTypeSize) private var typeSize

    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var ringSize: CGFloat { 12 * textScale }
    #else
    @ScaledMetric(relativeTo: .subheadline) private var ringSize: CGFloat = 15
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                IconTile(symbol: symbol, color: color, kind: tileKind, size: info.level == 0 ? 0.9 : 0.76)
                Text(title)
                    .theoFont(info.level == 0 ? .title3 : .headline, weight: info.level == 0 ? .bold : .semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                if let project, let due = project.dueDate {
                    Text(DateText.due(due, hasTime: false, today: today))
                        .theoFont(.caption, weight: .semibold)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(color.opacity(0.15)))
                        .foregroundStyle(color)
                }
                Spacer(minLength: 8)
                if info.openEstimate > 0 {
                    Text(PowerHours.format(info.openEstimate))
                        .theoFont(.caption, weight: .semibold, design: .rounded)
                        .rollingNumber(info.openEstimate)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        .help("Power Hours still open here")
                        .accessibilityLabel(PowerHours.spoken("\(PowerHours.format(info.openEstimate)) left"))
                }
                if total > 0 {
                    HStack(spacing: 5) {
                        // A project shows how far along it is as a ring, like a parent line's subtasks.
                        if project != nil {
                            MiniRing(fraction: Double(doneCount) / Double(total), tint: color, lineWidth: max(1.5, ringSize * 0.15))
                                .frame(width: ringSize, height: ringSize)
                        }
                        Text(doneCount > 0 ? "\(doneCount)/\(total)" : "\(total - doneCount)")
                            .theoFont(.subheadline, weight: .medium, design: .rounded)
                            .rollingNumber(doneCount * 10_000 + total)
                            .foregroundStyle(.secondary)
                    }
                }
                if let onAdd {
                    Button(action: onAdd) {
                        Image(systemName: "plus")
                            .theoFont(.subheadline, weight: .semibold)
                            .foregroundStyle(.tint)
                            .frame(width: 28, height: 28)
                            // A 44-point touch area that takes no more room than the 28 points
                            // it always had (it overlaps the heading's margins).
                            .padding(Self.addTouchMargin)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(-Self.addTouchMargin)
                    .help("Add a task to \(title)")
                    // VoiceOver: one of the heading's actions (below), not a stop of its own.
                    .accessibilityHidden(true)
                }
                if info.collapsible {
                    Image(systemName: "chevron.right")
                        .theoFont(.caption, weight: .bold)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(info.isCollapsed ? 0 : 90))
                        .animation(Motion.resolved(Motion.tap), value: info.isCollapsed)
                        // Its state is the heading's value ("Collapsed", "Expanded").
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.leading, CGFloat(info.level) * 18)
        // The list gives a heading no margins of its own (see `TaskListView`): the room above
        // sets sections apart, the little below keeps the heading with its tasks.
        .padding(.top, info.level == 0 ? 18 : 10)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .onTapGesture {
            if info.collapsible { onToggleCollapse() }
        }
        // VoiceOver: one heading (title, Power Hours, count) that says whether its section is
        // folded and folds it when activated; adding a task is one of its actions.
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(info.collapsible ? [.isHeader, .isButton] : [.isHeader])
        .accessibilityValue(info.collapsible ? (info.isCollapsed ? "Collapsed" : "Expanded") : "")
        .accessibilityAction {
            if info.collapsible { onToggleCollapse() }
        }
        .accessibilityActions {
            if let onAdd {
                Button("Add Task to \(title)", action: onAdd)
            }
        }
    }
}
