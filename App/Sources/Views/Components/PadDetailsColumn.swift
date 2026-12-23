#if os(iOS)
import SwiftUI

/// iPad in a wide window: the details of the task in `AppModel.detailTask`, in a column beside
/// the list as on the Mac, so the list stays in view and can still be changed. Done closes the
/// column; another task's details replace these. A narrow window (Split View, Slide Over) and
/// the iPhone keep the sheet (`AppChrome`).
struct PadDetailsColumn: View {
    @Environment(AppModel.self) private var app
    /// Done in the accent's deeper shade in light mode (Notes Yellow on white is hard to read).
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue

    var body: some View {
        if let task = app.detailTask {
            NavigationStack {
                TaskDetailView(task: task, embedded: true)
                    .navigationTitle("Details")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { close(task) }
                                .tint((AccentChoice(rawValue: accentRaw) ?? .standard).ink)
                        }
                    }
                    // Esc on the keyboard closes the column, as it closes the details sheet.
                    // Not while a line beside it is typed in: there Esc ends typing in the line.
                    // Not on the bar's Done, so it doesn't hang on how the bar is drawn.
                    .background {
                        Button("Close Details") { close(task) }
                            .keyboardShortcut(app.editingTaskID == nil ? KeyboardShortcut.cancelAction : nil)
                            .opacity(0)
                            .frame(width: 0, height: 0)
                            .accessibilityHidden(true)
                    }
            }
            // Another task: new details (and a new query for its group), not the old ones reused.
            .id(task.uuid)
            // Screenshots: the log says whether the column really came up.
            .onAppear { ShotLog.note("iPad details column on screen") }
            .onChange(of: task.deletedAt) { _, deleted in
                // Deleted here or from the list beside it: the column closes with it.
                if deleted != nil, app.detailTask === task {
                    Motion.animate(Motion.layout) { app.detailTask = nil }
                }
            }
            .onDisappear {
                // A new line opened here and closed without anything goes, as when the sheet
                // closes. After the details' own last save of what was typed, not before it.
                // Not when the window only narrowed: the sheet shows the same task then.
                let model = app
                Task { @MainActor in
                    if model.detailTask !== task { model.store.discardIfEmpty(task) }
                }
            }
        }
    }

    /// As the sheet's Done. What's still typed in the subtask and tag fields is added as the
    /// details go (their onDisappear).
    private func close(_ task: TaskItem) {
        task.touch()
        app.store.save()
        Motion.animate(Motion.layout) { app.detailTask = nil }
    }
}
#endif
