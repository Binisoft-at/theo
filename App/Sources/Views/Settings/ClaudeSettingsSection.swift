import SwiftUI
import TheoCore

/// Settings → Connections → Claude: the API key Mail and Buddy share, the model they use (the
/// owner picks it from what the key offers; Theo never picks one by itself), the language of
/// Theo's texts and this month's usage as a rough cost hint. Results show inline: a toast would
/// hide behind the Settings sheet or window.
struct ClaudeSettingsSection: View {
    @Environment(AppModel.self) private var app
    @State private var key = ""
    /// Typing a new key over the saved one.
    @State private var replacing = false
    @State private var working = false
    @State private var result: String?
    @State private var failure: String?
    @State private var confirmsRemove = false

    var body: some View {
        let mail = app.mail
        Section {
            if mail.hasClaudeKey && !replacing {
                savedKeyRow
            } else {
                keyField
            }
            if mail.hasClaudeKey {
                checkKeyButton
                modelPicker
            }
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
            languagePicker
            usageRow
        } header: {
            Text("Claude")
        } footer: {
            Text("Mail text and task titles are sent to Anthropic for analysis. Ignored mails are never sent. Get a key at platform.claude.com → API Keys, after adding credit under Settings → Billing; the key stays in the keychain (and iCloud Keychain).")
                .theoFont(.footnote)
        }
        .id(SettingsView.claudeSectionID)
        // A key that came through iCloud Keychain since launch shows here at once.
        .onAppear { app.mail.recheckKeychain() }
        .confirmationDialog("Remove the Claude key?", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("Remove Key", role: .destructive) {
                app.mail.removeClaudeKey()
                result = nil
                failure = nil
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Mail is then listed newest first, unsorted, and Buddy rests until a key is back.")
        }
    }

    // MARK: - Key

    private var savedKeyRow: some View {
        HStack(spacing: 8) {
            LabeledContent {
                Text(verbatim: app.mail.claudeKeyHint ?? "Saved")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } label: {
                SettingLabel("API Key", symbol: "key.fill", color: .orange)
            }
            Button("Replace") {
                replacing = true
                result = nil
                failure = nil
            }
            .buttonStyle(.borderless)
            Button("Remove", role: .destructive) {
                confirmsRemove = true
            }
            .buttonStyle(.borderless)
        }
    }

    private var keyField: some View {
        VStack(alignment: .leading, spacing: 8) {
            SecureField("API Key", text: $key, prompt: Text(verbatim: "sk-ant-…"))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit(saveKey)
            HStack(spacing: 10) {
                Button(action: saveKey) {
                    HStack(spacing: 6) {
                        Text("Save & Check Key")
                        if working {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .buttonStyle(.glassProminent)
                .disabled(trimmedKey.isEmpty || working)
                if replacing {
                    Button("Cancel") {
                        replacing = false
                        key = ""
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var checkKeyButton: some View {
        Button(action: checkKey) {
            HStack(spacing: 8) {
                ActionLabel("Check Key", symbol: "checkmark.seal")
                if working {
                    Spacer(minLength: 4)
                    ProgressView().controlSize(.small)
                }
            }
        }
        .disabled(working)
    }

    // MARK: - Model, language, usage

    /// The models the key can use, by name, newest first. Until the owner picks one, Mail and
    /// Buddy wait ("Choose a model").
    private var modelPicker: some View {
        let mail = app.mail
        var models = mail.models
        if let chosen = mail.chosenModel, !models.contains(where: { $0.id == chosen.id }) {
            // Chosen on another device, or the list isn't loaded yet: keep the choice shown.
            models.insert(chosen, at: 0)
        }
        return Picker(selection: modelBinding) {
            Text("Choose a model").tag(String?.none)
            ForEach(models) { model in
                Text(verbatim: model.displayName).tag(String?.some(model.id))
            }
        } label: {
            SettingLabel("Model", symbol: "cpu", color: .purple)
        }
    }

    private var languagePicker: some View {
        Picker(selection: languageBinding) {
            ForEach(MailLanguage.allCases, id: \.self) { language in
                Text(language.title).tag(language)
            }
        } label: {
            SettingLabel("Theo Writes In", symbol: "character.bubble", color: .blue)
        }
    }

    private var usageRow: some View {
        LabeledContent {
            // As of now: a count from last month shows as nothing yet, not as this month's.
            Text(verbatim: Self.usage(app.mail.usage.current(now: Date(), calendar: .current)))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        } label: {
            SettingLabel("This Month", symbol: "chart.bar.fill", color: .teal)
        }
    }

    /// "14 requests · 52,300 tokens in, 6,100 out".
    static func usage(_ usage: ClaudeUsage) -> String {
        guard usage.requests > 0 else { return "Nothing yet" }
        let requests = usage.requests == 1 ? "1 request" : usage.requests.formatted() + " requests"
        let input = usage.inputTokens + usage.cacheReadTokens + usage.cacheWriteTokens
        return requests + " · " + input.formatted() + " tokens in, " + usage.outputTokens.formatted() + " out"
    }

    // MARK: - Actions

    private var trimmedKey: String {
        key.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var modelBinding: Binding<String?> {
        Binding(
            get: { app.mail.settings.modelID },
            set: { app.mail.setModel(id: $0) }
        )
    }

    private var languageBinding: Binding<MailLanguage> {
        Binding(
            get: { app.mail.settings.language },
            set: { app.mail.setLanguage($0) }
        )
    }

    private func saveKey() {
        let text = trimmedKey
        guard !text.isEmpty, !working else { return }
        working = true
        result = nil
        failure = nil
        Task {
            let problem = await app.mail.saveClaudeKey(text)
            working = false
            if let problem {
                failure = problem
            } else {
                key = ""
                replacing = false
                result = Self.worked(models: app.mail.models.count)
            }
        }
    }

    private func checkKey() {
        guard !working else { return }
        working = true
        result = nil
        failure = nil
        Task {
            let problem = await app.mail.loadModels()
            working = false
            if let problem {
                failure = problem
            } else {
                result = Self.worked(models: app.mail.models.count)
            }
        }
    }

    /// "Works: 4 models to choose from".
    static func worked(models: Int) -> String {
        switch models {
        case 0: "The key works, but it can't use any model Theo can work with."
        case 1: "Works: 1 model to choose from."
        default: "Works: " + String(models) + " models to choose from."
        }
    }
}
