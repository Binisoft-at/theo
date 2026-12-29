import SwiftUI
import TheoCore

/// Settings → Backups & Help → Test Notes: the iPhone's round button and the way to the notes.
struct TestNotesSettingsSection: View {
    #if os(iOS)
    @AppStorage(Prefs.testNotesButton) private var showsButton = true
    #endif

    var body: some View {
        Section {
            #if os(iOS)
            Toggle(isOn: $showsButton) {
                SettingLabel("Test Notes Button", symbol: "text.bubble.fill", color: .indigo)
            }
            .onChange(of: showsButton) { TestNotesBubble.shared.update() }
            #endif
            Button {
                #if os(iOS)
                TestNotesPresenter.open(picture: false)
                #else
                TestNotesWindow.open()
                #endif
            } label: {
                ActionLabel("Open Test Notes", symbol: "text.bubble")
            }
        } header: {
            Text("Test Notes")
        } footer: {
            #if os(iOS)
            Text("Notes for Claude while you test, with pictures. The round button at the edge of the screen starts one with a picture of the screen; drag it anywhere, hold it for more. After a screenshot it glows for a few seconds: a tap then adds that picture.")
                .theoFont(.footnote)
            #else
            Text("Notes for Claude while you test, with pictures. Help → Add Test Note… (⇧⌘K) or the menu bar panel starts one with a picture of the window in front.")
                .theoFont(.footnote)
            #endif
        }
    }
}
