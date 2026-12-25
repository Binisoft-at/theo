#if os(macOS)
import SwiftUI

/// Help → Keyboard Shortcuts (⌘/): the keys worth remembering, in a small window of their own,
/// grouped the way the menus are. What each does on the left, the keys lined up on the right,
/// the way a menu shows them. Each page's own key shows in the sidebar while ⌘ is held.
struct ShortcutLegend: View {
    @AppStorage(HotKeyChoice.preferenceKey) private var hotKeyRaw = HotKeyChoice.standard.rawValue

    private struct LegendItem: Identifiable {
        let action: String
        let keys: String

        var id: String { action }
    }

    private struct LegendSection: Identifiable {
        let title: String
        let items: [LegendItem]
        /// A quiet line under the keys.
        var note: String?

        var id: String { title }
    }

    /// The sections in two columns side by side: getting around and working in a list on the
    /// left, planning, editing, the window and the key that works from any app on the right. One
    /// long column ran past a 13-inch MacBook's screen at the larger text sizes.
    private var columns: (left: [LegendSection], right: [LegendSection]) {
        let left = [
            LegendSection(title: "Go", items: [
                LegendItem(action: "Pages and Day Review", keys: "⌘1 – ⌘9"),
                LegendItem(action: "Favorites", keys: "⌃⌘1 – ⌃⌘9"),
                LegendItem(action: "Overview · All Tasks", keys: "⇧⌘O  ⇧⌘A"),
                LegendItem(action: "Mail · Buddy", keys: "⇧⌘E  ⇧⌘B"),
                LegendItem(action: "Previous / next page (Mail)", keys: "⌥⌘←  ⌥⌘→"),
                LegendItem(action: "Previous / next day (Today, Plan)", keys: "⌘←  ⌘→"),
                LegendItem(action: "Back to today", keys: "⌘T"),
                LegendItem(action: "Search", keys: "⌘F"),
                LegendItem(action: "Focus timer", keys: "⇧⌘F"),
            ], note: "Hold ⌘ over the sidebar to see each page's key."),
            LegendSection(title: "In a List", items: [
                LegendItem(action: "New task", keys: "⌘N"),
                LegendItem(action: "New subtask", keys: "⌥⌘N"),
                LegendItem(action: "New group", keys: "⇧⌘N"),
                LegendItem(action: "Edit line", keys: "Return"),
                LegendItem(action: "Done editing", keys: "Esc"),
                LegendItem(action: "Mark as done / not done", keys: "Space  ⌘Return"),
                LegendItem(action: "Edit details / back to the list", keys: "⌘I  Esc"),
                LegendItem(action: "Delete", keys: "⌫"),
                LegendItem(action: "Move up / down", keys: "⌥⌘↑  ⌥⌘↓"),
                LegendItem(action: "In / out", keys: "⌘]  ⌘["),
                LegendItem(action: "Fold / unfold", keys: "←  →"),
                LegendItem(action: "Duplicate", keys: "⌘D"),
            ], note: "While typing in a line, ⌘Return and the Task menu's keys act on that line."),
        ]
        var right = [
            LegendSection(title: "Planning", items: [
                LegendItem(action: "Priority", keys: "⌥⌘1–3"),
                LegendItem(action: "Raise priority", keys: "⌥⌘P"),
                LegendItem(action: "More / fewer Power Hours", keys: "⌃⌘↑  ⌃⌘↓"),
                LegendItem(action: "Place in Matrix", keys: "⌥⌘M"),
                LegendItem(action: "Plan for today / tomorrow", keys: "⌥⌘J  ⌥⌘L"),
                LegendItem(action: "Deadline today / tomorrow", keys: "⌥⌘T  ⇧⌥⌘T"),
                LegendItem(action: "Plan for…", keys: "⌥⌘K"),
                LegendItem(action: "Move to…", keys: "⇧⌘M"),
                LegendItem(action: "Focus on it", keys: "⌥⌘F"),
                LegendItem(action: "Pause / resume focus", keys: "⇧⌥⌘F"),
                LegendItem(action: "Record stand", keys: "⌥⌘S"),
                LegendItem(action: "Details column", keys: "⌥⌘I"),
            ], note: "In Place in Matrix: ↑ ↓ importance, ← → sooner or later, Return places it, Esc cancels."),
            LegendSection(title: "Editing", items: [
                LegendItem(action: "Copy / cut / paste lines", keys: "⌘C  ⌘X  ⌘V"),
                LegendItem(action: "Undo / redo", keys: "⌘Z  ⇧⌘Z"),
            ]),
            LegendSection(title: "Window", items: [
                LegendItem(action: "Sidebar", keys: "⌃⌘S"),
                LegendItem(action: "Text size", keys: "⌘+  ⌘−  ⌘0"),
            ]),
        ]
        // The Quick Add shortcut, as chosen in Settings, and only when it really works (another
        // app may hold it).
        let hotKey = HotKeyChoice(rawValue: hotKeyRaw) ?? .standard
        if hotKey != .off, GlobalHotKey.shared.isWorking(hotKey) {
            right.append(LegendSection(title: "Anywhere", items: [
                LegendItem(action: "Add a task from any app", keys: hotKey.title),
            ]))
        }
        return (left, right)
    }

    var body: some View {
        let both = columns
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 16) {
                ForEach(both.left) { section in
                    sectionView(section)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 16) {
                ForEach(both.right) { section in
                    sectionView(section)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// A heading, its actions with their keys lined up on the right, and its quiet note.
    private func sectionView(_ section: LegendSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title)
                .theoFont(.headline)
                .accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                ForEach(section.items) { item in
                    GridRow {
                        Text(item.action)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(item.keys)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .gridColumnAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .theoFont(.callout)
            if let note = section.note {
                Text(note)
                    .theoFont(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }
}
#endif
