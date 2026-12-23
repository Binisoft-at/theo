#if os(macOS)
import AppKit

/// The Mac's Share as Text (Today's and a group's ⋯ menu) and a past day's Share: the system's
/// share menu, opened where the item was just clicked (under the ⋯ or Share button). A ShareLink
/// in those menus set up a new system share picker on every redraw of the page, each keystroke
/// and check-off included; this makes the text and the picker only when the item is chosen.
@MainActor
enum MacShare {
    /// The picker last shown, kept until the next share so its menu always has an owner.
    private static var lastPicker: NSSharingServicePicker?

    static func text(_ text: String) {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let view = window.contentView else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        // Inside the window, also when the menu was worked with the keyboard.
        let x = min(max(point.x, 0), view.bounds.maxX)
        let y = min(max(point.y, 0), view.bounds.maxY)
        // Below the point, whichever way the view counts its y.
        let edge: NSRectEdge = view.isFlipped ? .maxY : .minY
        let picker = NSSharingServicePicker(items: [text])
        lastPicker = picker
        picker.show(relativeTo: NSRect(x: x, y: y, width: 1, height: 1), of: view, preferredEdge: edge)
    }
}
#endif
