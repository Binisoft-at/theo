import SwiftUI
import TheoCore

/// Adding or changing a mailbox: the provider, the address, the app password and, for an own
/// domain, the server. Check & Save logs in first and saves only what works, so a typo never
/// lands in the account list. The result shows in the form itself: in Settings a toast would
/// hide behind the sheet or window.
struct MailAccountForm: View {
    /// The account to change; nil adds one.
    let editing: MailAccount?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var provider: MailProvider = .gmail
    /// Picked by hand: a later change to the address no longer guesses it.
    @State private var providerChosen = false
    @State private var address = ""
    @State private var password = ""
    @State private var host = ""
    @State private var port = "993"
    @State private var username = ""
    @State private var webmail = ""
    @State private var checking = false
    @State private var result: String?
    @State private var failure: String?
    @State private var loaded = false

    var body: some View {
        Form {
            accountSection
            if provider == .custom {
                serverSection
            }
            checkSection
        }
        .formStyle(.grouped)
        .theoGroupedBackground()
        .navigationTitle(editing == nil ? "Add Account" : "Mail Account")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #else
        // A sheet of its own on the Mac; on iPhone and iPad it's pushed in Settings, with Back.
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
        }
        #endif
        .onAppear(perform: load)
        .onChange(of: address) { _, text in
            guard !providerChosen, editing == nil else { return }
            provider = MailProvider.guess(address: text)
        }
    }

    // MARK: - Sections

    private var accountSection: some View {
        Section {
            Picker("Provider", selection: providerBinding) {
                ForEach(MailProvider.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            TextField("Address", text: $address, prompt: Text(verbatim: "name@example.com"))
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .disabled(editing != nil)
            SecureField(passwordTitle, text: $password)
        } header: {
            Text("Mailbox")
        } footer: {
            Text(help)
                .theoFont(.footnote)
        }
    }

    private var serverSection: some View {
        Section {
            TextField("IMAP Server", text: $host, prompt: Text(verbatim: "imap.example.com"))
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            TextField("Port", text: $port, prompt: Text(verbatim: "993"))
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
            TextField("User Name", text: $username, prompt: Text(verbatim: "name@example.com"))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            TextField("Webmail Page (optional)", text: $webmail, prompt: Text(verbatim: "https://mail.example.com"))
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
        } header: {
            Text("Server")
        } footer: {
            Text("Theo connects with TLS (usually port 993). The webmail page is where Respond opens this account's mail.")
                .theoFont(.footnote)
        }
    }

    private var checkSection: some View {
        Section {
            Button(action: checkAndSave) {
                HStack(spacing: 8) {
                    ActionLabel("Check & Save", symbol: "checkmark.seal")
                    if checking {
                        Spacer(minLength: 4)
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(!canCheck)
            if let result {
                Text(verbatim: result)
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.doneInk)
            }
            if let failure {
                Text(verbatim: failure)
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
        } footer: {
            Text("Theo logs in and counts the mails in the inbox. The password stays in this device's keychain (and iCloud Keychain); it's never sent anywhere else.")
                .theoFont(.footnote)
        }
    }

    // MARK: - Words

    private var passwordTitle: String {
        // The demo's made-up accounts count as having one, without asking the keychain.
        if let id = editing?.id, app.mail.isDemo || app.mail.hasPassword(accountID: id) {
            return "App Password (unchanged)"
        }
        return provider == .gmail ? "App Password" : "Password"
    }

    private var help: String {
        switch provider {
        case .gmail:
            return "Gmail needs an app password, not your normal one: myaccount.google.com → Security → 2-Step Verification (turn it on if it's off) → App passwords → type \"Theo\" → Create. Copy the 16 letters here."
        case .gmx:
            return "In GMX webmail: E-Mail → Einstellungen (the gear) → POP3/IMAP Abruf → tick \"POP3 und IMAP Zugriff erlauben\" → Speichern. Then use your GMX password here, or an app password if the account has two-factor sign-in (Sicherheit → Anwendungsspezifische Passwörter)."
        case .webDe:
            return "In web.de webmail: E-Mail → Einstellungen (the gear) → POP3/IMAP Abruf → tick \"POP3 und IMAP Zugriff erlauben\" → Speichern. Then use your web.de password here, or an app password if the account has two-factor sign-in (Sicherheit → Anwendungsspezifische Passwörter)."
        case .custom:
            return "Your mail provider's IMAP server and password. If it offers app passwords, use one."
        }
    }

    // MARK: - Actions

    private var providerBinding: Binding<MailProvider> {
        Binding(
            get: { provider },
            set: { picked in
                providerChosen = true
                provider = picked
            }
        )
    }

    private var trimmedAddress: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var canCheck: Bool {
        guard !checking, trimmedAddress.contains("@") else { return false }
        if editing == nil && password.isEmpty { return false }
        if provider == .custom {
            return !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Int(port) != nil
        }
        return true
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let account = editing else { return }
        provider = account.provider
        providerChosen = true
        address = account.address
        host = account.host
        port = String(account.port)
        username = account.username
        webmail = account.webmailURL ?? ""
    }

    /// The account as the form describes it: a new one gets the provider's server and a free
    /// colour; a changed one keeps its id, label and colour.
    private func account() -> MailAccount {
        var account = editing ?? MailAccount.new(address: trimmedAddress, provider: provider, now: Date(),
                                                 existing: app.mail.settings.liveAccounts)
        account.provider = provider
        if provider == .custom {
            account.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
            account.port = Int(port) ?? 993
            let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
            account.username = user.isEmpty ? trimmedAddress : user
            let page = webmail.trimmingCharacters(in: .whitespacesAndNewlines)
            account.webmailURL = page.isEmpty ? nil : page
        } else {
            account.host = provider.defaultHost ?? account.host
            account.port = 993
            account.username = trimmedAddress
            account.webmailURL = nil
        }
        account.updatedAt = Date()
        return account
    }

    private func checkAndSave() {
        let candidate = account()
        let typed = password.isEmpty ? nil : password
        checking = true
        result = nil
        failure = nil
        Task {
            let outcome = await app.mail.checkAccount(candidate, password: typed)
            checking = false
            switch outcome {
            case .success(let text):
                app.mail.saveAccount(candidate, password: typed)
                result = text
                password = ""
                try? await Task.sleep(for: .seconds(1.2))
                dismiss()
            case .failure(let problem):
                failure = problem.message
            }
        }
    }
}
