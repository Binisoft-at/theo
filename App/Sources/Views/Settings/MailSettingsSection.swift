import SwiftUI
import TheoCore

/// Settings → Connections → Mail: the mailboxes Theo reads (each with how its last check
/// went), Add Account, the groups, rules and "What Matters to Me", and how often Theo checks.
/// On iPhone and iPad these push inside the Settings sheet; the Mac's Settings window has no
/// navigation of its own, so there they open as sheets with a Done button.
struct MailSettingsSection: View {
    @Environment(AppModel.self) private var app
    @State private var deleteCandidate: MailAccount?
    #if os(macOS)
    @State private var macSheet: MailSettingsSheet?
    #endif

    var body: some View {
        let mail = app.mail
        Section {
            ForEach(mail.settings.liveAccounts) { account in
                accountRow(account)
            }
            addAccountLink
            editorLink("Mail Groups", symbol: "person.2.fill", color: .cyan, sheet: .groups)
            editorLink("What Matters to Me", symbol: "text.quote", color: .indigo, sheet: .instructions)
            editorLink("Rules", symbol: "line.3.horizontal.decrease.circle.fill", color: .purple, sheet: .rules)
            Picker(selection: intervalBinding) {
                ForEach(MailInterval.allCases, id: \.self) { interval in
                    Text(interval.title).tag(interval)
                }
            } label: {
                SettingLabel("Check for Mail", symbol: "clock.arrow.circlepath", color: .blue)
            }
        } header: {
            Text("Mail")
        } footer: {
            Text("Theo reads the inbox of each account and never deletes, moves or marks a mail. Passwords stay in the keychain; the accounts, groups and rules are the same on all your devices.")
                .theoFont(.footnote)
        }
        .id(SettingsView.mailSectionID)
        // A password that came through iCloud Keychain since launch shows (and sorts) right away.
        .onAppear { app.mail.recheckKeychain() }
        .confirmationDialog(
            "Remove this account?",
            isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }),
            titleVisibility: .visible,
            presenting: deleteCandidate
        ) { account in
            Button("Remove Account", role: .destructive) {
                Motion.animate(Motion.list) { app.mail.deleteAccount(id: account.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { account in
            Text(verbatim: account.address + ": Theo forgets its password and its mail. Tasks already added stay.")
        }
    }

    // MARK: - Accounts

    private func accountRow(_ account: MailAccount) -> some View {
        let problem = app.mail.accountProblems[account.id]
        return HStack(spacing: 10) {
            accountLink(account) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: account.label)
                        Text(verbatim: account.address)
                            .theoFont(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let problem {
                            // The page's long "no password" words name this very screen.
                            Text(verbatim: problem == MailCenter.noPasswordText ? MailCenter.noPasswordRowText : problem)
                                .theoFont(.footnote)
                                .foregroundStyle(Tint.todayInk)
                        } else if !app.mail.isDemo && !app.mail.hasPassword(accountID: account.id) {
                            // The demo's accounts have no keychain item to look for.
                            Text(verbatim: MailCenter.noPasswordRowText)
                                .theoFont(.footnote)
                                .foregroundStyle(Tint.todayInk)
                        }
                    }
                } icon: {
                    IconTile(symbol: account.provider.isGmail ? "envelope.fill" : "tray.fill", color: MailLook.accountColor(account))
                }
            }
            Spacer(minLength: 4)
            Button(role: .destructive) {
                deleteCandidate = account
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove " + account.label)
        }
    }

    @ViewBuilder
    private func accountLink<RowLabel: View>(_ account: MailAccount, @ViewBuilder label: () -> RowLabel) -> some View {
        let row = label()
        #if os(macOS)
        Button {
            macSheet = .account(account.id)
        } label: {
            row
        }
        .buttonStyle(.plain)
        #else
        NavigationLink {
            MailAccountForm(editing: account)
        } label: {
            row
        }
        #endif
    }

    @ViewBuilder
    private var addAccountLink: some View {
        #if os(macOS)
        Button {
            macSheet = .newAccount
        } label: {
            ActionLabel("Add Account…", symbol: "plus")
        }
        // On one row rather than the section, so only one view presents it.
        .sheet(item: $macSheet) { sheet in
            NavigationStack {
                macSheetContent(sheet)
            }
            .theoStoredTextSize()
            .frame(minWidth: 460, idealWidth: 520, minHeight: 520, idealHeight: 640)
        }
        #else
        NavigationLink {
            MailAccountForm(editing: nil)
        } label: {
            ActionLabel("Add Account", symbol: "plus")
        }
        #endif
    }

    // MARK: - Editors

    @ViewBuilder
    private func editorLink(_ title: String, symbol: String, color: Color, sheet: MailSettingsSheet) -> some View {
        #if os(macOS)
        Button {
            macSheet = sheet
        } label: {
            editorLabel(title + "…", symbol: symbol, color: color)
        }
        #else
        NavigationLink {
            editor(sheet)
        } label: {
            editorLabel(title, symbol: symbol, color: color)
        }
        #endif
    }

    private func editorLabel(_ title: String, symbol: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            IconTile(symbol: symbol, color: color)
        }
    }

    #if os(iOS)
    @ViewBuilder
    private func editor(_ sheet: MailSettingsSheet) -> some View {
        switch sheet {
        case .groups: MailGroupsEditor(showsDone: false)
        case .rules: MailRulesEditor(showsDone: false)
        default: MailInstructionsEditor(showsDone: false)
        }
    }
    #endif

    #if os(macOS)
    @ViewBuilder
    private func macSheetContent(_ sheet: MailSettingsSheet) -> some View {
        switch sheet {
        case .groups: MailGroupsEditor()
        case .rules: MailRulesEditor()
        case .instructions: MailInstructionsEditor()
        case .newAccount: MailAccountForm(editing: nil)
        case .account(let id): MailAccountForm(editing: app.mail.account(id: id))
        }
    }
    #endif

    private var intervalBinding: Binding<MailInterval> {
        Binding(
            get: { app.mail.settings.interval },
            set: { app.mail.setInterval($0) }
        )
    }
}

/// What the Mac's Mail settings open in a sheet.
enum MailSettingsSheet: Identifiable, Hashable {
    case groups, rules, instructions, newAccount
    case account(String)

    var id: String {
        switch self {
        case .groups: "groups"
        case .rules: "rules"
        case .instructions: "instructions"
        case .newAccount: "new"
        case .account(let id): "account." + id
        }
    }
}
