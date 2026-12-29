#if os(macOS)
import AppKit
import SwiftUI
import TheoCore

/// The Mac's Test Notes: a window of its own (`TestNotesView`), opened from Help → Add Test
/// Note… (⇧⌘K), Help → Test Notes, the menu bar panel and Settings → Backups & Help.
@MainActor
enum TestNotesWindow {
    static let id = "testNotes"
    static let title = "Test Notes"

    /// A new note with a picture of the window in front (a half-written note gets the picture
    /// added), then the window.
    static func addNote() {
        TestNotesStore.shared.begin(screen: AppModel.shared?.testNoteScreen ?? "Theo", screenshot: captureFrontWindow())
        open()
    }

    static func open() {
        NSApp.activate()
        // A closed window can linger in the list: only one on screen (or in the Dock) is reused.
        if let window = NSApp.windows.first(where: { ($0.isVisible || $0.isMiniaturized) && isTestNotesWindow($0) }) {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else if let open = MainWindow.opener {
            open(id: id)
        }
    }

    /// The window being worked in: the key one, else a main window; never Test Notes itself, a
    /// panel or the menu bar's.
    static func captureFrontWindow() -> Data? {
        let candidates = [NSApp.keyWindow, NSApp.mainWindow].compactMap { $0 } + MainWindow.windows
        guard let window = candidates.first(where: { $0.isVisible && !($0 is NSPanel) && !isTestNotesWindow($0) }) else { return nil }
        return ScreenGrab.capture(window)
    }

    static func isTestNotesWindow(_ window: NSWindow) -> Bool {
        window.title == title || (window.identifier?.rawValue ?? "").hasPrefix(id)
    }

    /// Screenshots (-TheoTestNotes): the window with a note begun on Today and two made-up ones.
    static func showForScreenshots() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            addNote()
            TestNotesStore.shared.draft.text = "The plus button in the toolbar could show its shortcut."
        }
    }
}
#endif
