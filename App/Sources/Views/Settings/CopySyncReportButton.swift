import SwiftUI

/// Settings → iCloud Sync → Copy Sync Report: the report (times and error codes, never a task)
/// goes to the clipboard, and the button says "Copied" for a moment. Said in place, because the
/// usual message at the bottom of the window sits behind the Settings sheet and window.
struct CopySyncReportButton: View {
    @Environment(AppModel.self) private var app
    @State private var copied = false

    var body: some View {
        Button {
            app.sync.copyReport()
            Motion.animate(Motion.tap) { copied = true }
        } label: {
            actionLabel(copied ? "Copied" : "Copy Sync Report", symbol: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.opacity)
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            Motion.animate(Motion.tap) { copied = false }
        }
        #if os(iOS)
        .sensoryFeedback(.success, trigger: copied) { _, now in now }
        #endif
        .accessibilityHint("Puts the times and error codes of the last iCloud events on the clipboard, without any tasks.")
    }

    /// Lined up with the other actions in Settings: on iPhone and iPad the symbol stands in the
    /// tiles' column; the Mac's buttons keep their usual look.
    @ViewBuilder
    private func actionLabel(_ title: String, symbol: String) -> some View {
        #if os(macOS)
        Label(title, systemImage: symbol)
        #else
        Label {
            Text(title)
        } icon: {
            IconTile(symbol: symbol, kind: .bare)
        }
        #endif
    }
}
