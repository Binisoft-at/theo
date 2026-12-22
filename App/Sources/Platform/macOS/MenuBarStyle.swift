#if os(macOS)
import Foundation

/// What Theo shows in the menu bar (Settings → Quick Add): its icon, the icon with how many tasks
/// today still has open, or nothing at all, for a notched MacBook's crowded menu bar. This Mac
/// only. ⌘-dragging the icon out of the menu bar hides it too.
enum MenuBarStyle: String, CaseIterable, Identifiable {
    case icon, count, hidden

    static let preferenceKey = "menubar.style"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: "Icon"
        case .count: "Icon and Today's Count"
        case .hidden: "Hidden"
        }
    }
}
#endif
