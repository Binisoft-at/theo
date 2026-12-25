import SwiftUI
import TheoCore

/// The Mail page's sheets, presented by the window (`AppChrome`): a mail's details, its
/// suggested task to edit, and the groups, rules and "What Matters to Me" editors.
struct MailSheets: ViewModifier {
    @Bindable var app: AppModel
    let accent: Color

    func body(content: Content) -> some View {
        content
            .sheet(item: $app.mailDetailKey) { item in
                MailDetailSheet(mailKey: item.id)
                    .sheetToast()
                    .tint(accent)
                    .theoStoredTextSize()
                    // The screenshots wait for this.
                    .onAppear { ShotLog.note("mail sheet up") }
                    #if os(macOS)
                    .frame(minWidth: 520, idealWidth: 600, minHeight: 480, idealHeight: 640)
                    #endif
            }
            .sheet(item: $app.mailSuggestionKey) { item in
                MailSuggestionSheet(mailKey: item.id)
                    .tint(accent)
                    .theoStoredTextSize()
                    #if os(macOS)
                    .frame(minWidth: 420, idealWidth: 480, minHeight: 380, idealHeight: 460)
                    #endif
            }
            .sheet(isPresented: $app.showMailGroups, onDismiss: { app.mailGroupsAddress = nil }) {
                NavigationStack {
                    MailGroupsEditor(offered: app.mailGroupsAddress)
                }
                .tint(accent)
                .theoStoredTextSize()
                // The screenshots wait for this.
                .onAppear { ShotLog.note("mail sheet up") }
                #if os(macOS)
                .frame(minWidth: 460, idealWidth: 540, minHeight: 520, idealHeight: 660)
                #endif
            }
            .sheet(isPresented: $app.showMailRules) {
                NavigationStack {
                    MailRulesEditor()
                }
                .tint(accent)
                .theoStoredTextSize()
                #if os(macOS)
                .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 600)
                #endif
            }
            .sheet(isPresented: $app.showMailInstructions) {
                NavigationStack {
                    MailInstructionsEditor()
                }
                .tint(accent)
                .theoStoredTextSize()
                #if os(macOS)
                .frame(minWidth: 460, idealWidth: 520, minHeight: 400, idealHeight: 480)
                #endif
            }
    }
}
