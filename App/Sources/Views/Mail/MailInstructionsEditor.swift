import SwiftUI
import TheoCore

/// "What Matters to Me": in the owner's own words, what Theo should watch for. It goes with
/// every mail Theo reads, so it's best kept to a few sentences.
struct MailInstructionsEditor: View {
    /// In a sheet of its own: a Done button closes it.
    var showsDone = true

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 180)
                    .theoFont(.body)
            } header: {
                Text("What Matters to Me")
            } footer: {
                Text("For example: bills and deadlines, mail from the school, changes to lessons. Newsletters and ads don't matter. Theo reads this with every mail; write it in any language.")
                    .theoFont(.footnote)
            }
        }
        .formStyle(.grouped)
        .theoGroupedBackground()
        .navigationTitle("What Matters to Me")
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        save()
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = app.mail.settings.instructions
        }
        .onDisappear(perform: save)
    }

    private func save() {
        guard loaded else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != app.mail.settings.instructions else { return }
        app.mail.setInstructions(trimmed)
    }
}
