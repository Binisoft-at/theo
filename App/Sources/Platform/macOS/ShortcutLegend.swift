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

    private var sections: [LegendSection] {
        var anywhere: [LegendItem] = []
        // The Quick Add shortcut, as chosen in Settings, and only when it really works (another
        // app may hold it).
        let hotKey = HotKeyChoice(rawValue: hotKeyRaw) ?? .standard
        if hotKey != .off, GlobalHotKey.shared.isWorking(hotKey) {
            anywhere.append(LegendItem(action: "Add a task from any app", keys: hotKey.title))
        }
        var list = [
            LegendSection(title: "Go", items: [
                LegendItem(action: "Pages and Day Review", keys: "⌘1 – ⌘9"),
                LegendItem(action: "Overview · All Tasks", keys: "⇧⌘O  ⇧⌘A"),
                LegendItem(action: "Previous / next day", keys: "⌘←  ⌘→"),
                LegendItem(action: "Back to today", keys: "⌘T"),
                LegendItem(action: "Search", keys: "⌘F"),
                LegendItem(action: "Focus timer", keys: "⇧⌘F"),
            ], note: "Hold ⌘ over the sidebar to see each page's key."),
            LegendSection(title: "In a List", items: [
                LegendItem(action: "New task", keys: "⌘N"),
                LegendItem(action: "Subtask", keys: "⌥⌘N"),
                LegendItem(action: "Edit line", keys: "Return"),
                LegendItem(action: "Done editing", keys: "Esc"),
                LegendItem(action: "Done", keys: "Space"),
                LegendItem(action: "Delete", keys: "⌫"),
                LegendItem(action: "In / out", keys: "⌘]  ⌘["),
                LegendItem(action: "Fold / unfold", keys: "←  →"),
                LegendItem(action: "Duplicate", keys: "⌘D"),
            ]),
            LegendSection(title: "Planning", items: [
                LegendItem(action: "Priority", keys: "⌥⌘1–3"),
                LegendItem(action: "Place in Matrix", keys: "⌥⌘M"),
                LegendItem(action: "Today / tomorrow", keys: "⌥⌘J  ⌥⌘L"),
                LegendItem(action: "Plan for…", keys: "⌥⌘K"),
                LegendItem(action: "Move to…", keys: "⇧⌘M"),
                LegendItem(action: "Focus on it", keys: "⌥⌘F"),
                LegendItem(action: "Details column", keys: "⌥⌘I"),
            ]),
        ]
        if !anywhere.isEmpty {
            list.append(LegendSection(title: "Anywhere", items: anywhere))
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(sections) { section in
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
        .fixedSize(horizontal: false, vertical: true)
    }
}
#endif
