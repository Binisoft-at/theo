import SwiftUI
import TheoCore

/// One mail in full: who sent it to which address, Theo's summary and why he sorted it so, the
/// category and the topic to correct, a note that teaches him, the suggested task, the ways to
/// respond and the mail's own text (selectable).
struct MailDetailSheet: View {
    let mailKey: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// "Tell Theo…": what's typed and not sent yet.
    @State private var note = ""
    /// The note went to Theo: a short thank-you under the field.
    @State private var noteSent = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Mail")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }

    @ViewBuilder
    private var content: some View {
        if let entry = app.mail.entry(key: mailKey) {
            Form {
                headerSection(entry)
                sortSection(entry)
                if let suggestion = entry.suggestion {
                    suggestionSection(suggestion)
                } else if entry.decision?.task == .added {
                    Section {
                        Button("Show the Task") { app.revealMailTask(mailKey) }
                    } header: {
                        Text("Task")
                    }
                }
                teachSection(entry)
                respondSection
                textSection(entry.message)
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
        } else {
            EmptyHint(symbol: "envelope.badge", title: "Mail Gone",
                      message: "This mail is no longer in Theo's list (its account was removed, or it's older than the mail Theo keeps).")
        }
    }

    private var language: MailLanguage { app.mail.settings.language }

    // MARK: - Sections

    private func headerSection(_ entry: MailEntry) -> some View {
        let message = entry.message
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: MailEntryText.subject(entry))
                    .theoFont(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if let summary = MailEntryText.summary(entry) {
                    MailLook.written(summary, language: language)
                        .theoFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 2)
            LabeledContent("From") {
                // Who it is the way the owner would say it ("PayPal"), then the address itself.
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: MailEntryText.sender(entry))
                        .fontWeight(.semibold)
                    Text(verbatim: Self.sender(message))
                        .theoFont(.footnote)
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
            }
            LabeledContent("To") {
                HStack(spacing: 6) {
                    if let account = entry.account {
                        Text(verbatim: account.label)
                            .foregroundStyle(.secondary)
                    }
                    MailAccountChip(address: message.receivedAt, color: MailLook.accountColor(entry.account))
                }
            }
            LabeledContent("Received") {
                Text(verbatim: message.date.formatted(date: .abbreviated, time: .shortened))
            }
        }
    }

    /// The category and the topic to correct, and why Theo put it there.
    private func sortSection(_ entry: MailEntry) -> some View {
        Section {
            Picker("Sorted as", selection: categoryBinding(entry)) {
                ForEach(Self.categories, id: \.self) { category in
                    Text(category.title).tag(category)
                }
            }
            Picker("Topic", selection: topicBinding(entry)) {
                ForEach(MailTopic.allCases) { topic in
                    Text(topic.title).tag(topic)
                }
            }
            if let reason = entry.analysis?.reason.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: MailEntryText.reasonHeading(entry))
                        .theoFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                    MailLook.written(reason, language: language)
                        .theoFont(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } header: {
            Text("Sorting")
        } footer: {
            Text(entry.analysis == nil
                 ? "Theo hasn't read this mail yet. A category or topic you pick here counts all the same."
                 : "What you pick here teaches Theo: he keeps it for this mail and learns from it for similar ones.")
                .theoFont(.footnote)
        }
    }

    private func suggestionSection(_ suggestion: TaskSuggestion) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                MailLook.written(suggestion.title, language: language)
                    .theoFont(.body, weight: .semibold)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: MailLook.suggestionLine(suggestion, today: app.dayStart))
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                let why = suggestion.why.trimmingCharacters(in: .whitespacesAndNewlines)
                if !why.isEmpty {
                    MailLook.written(why, language: language)
                        .theoFont(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                Button {
                    Motion.animate(Motion.list) {
                        _ = app.mail.addTask(for: mailKey, edited: nil)
                    }
                } label: {
                    Label("Add to Mails", systemImage: "plus")
                }
                .buttonStyle(.glassProminent)
                Button("Edit…") {
                    app.editMailSuggestion(mailKey)
                }
                .buttonStyle(.glass)
                Spacer(minLength: 0)
                Button("Dismiss", role: .destructive) {
                    Motion.animate(Motion.list) {
                        app.mail.discardSuggestion(for: mailKey)
                    }
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text("Suggested Task")
        }
    }

    /// "Tell Theo…", the address it came to into a group, and rules for mail like this.
    private func teachSection(_ entry: MailEntry) -> some View {
        let groups = app.mail.settings.liveGroups
        // Groups are the owner's own addresses: the one this mail came to, when no group has it.
        let address = entry.message.receivedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        let grouped = groups.contains { $0.contains(entry.message, account: entry.account) }
        let matchers = MailMatcher.suggestions(for: entry.message)
        return Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("Mails from this school are always important", text: $note, axis: .vertical)
                    .lineLimit(1...4)
                    .onSubmit(sendNote)
                Button("Send", action: sendNote)
                    .disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if noteSent {
                Text("Theo will keep that in mind.")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.doneInk)
            }
            if !address.isEmpty, !grouped, MailGroup.member(address) != nil {
                Button {
                    app.openMailGroups(adding: address)
                } label: {
                    Label {
                        Text(verbatim: "Add " + address + " to a Group…")
                    } icon: {
                        Image(systemName: "at.badge.plus")
                    }
                }
            }
            if !matchers.isEmpty {
                Menu {
                    MailEntryMenu.ignoreItems(matchers, app: app)
                } label: {
                    Label("Ignore Mails Like This…", systemImage: "eye.slash")
                }
            }
        } header: {
            Text("Tell Theo")
        } footer: {
            Text("In your own words, how mail like this should be treated. Theo reads it with every mail from now on.")
                .theoFont(.footnote)
        }
    }

    @ViewBuilder
    private var respondSection: some View {
        let options = app.mail.respondOptions(for: mailKey)
        if !options.isEmpty {
            Section {
                MailRespondButtons(key: mailKey, options: options)
            } header: {
                Text("Respond")
            }
        }
    }

    /// The mail's text as it was fetched, to read and copy from.
    private func textSection(_ message: MailMessage) -> some View {
        let text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return Section {
            Text(verbatim: text.isEmpty ? "(This mail has no text Theo could read.)" : String(text.prefix(20_000)))
                .theoFont(.callout)
                .foregroundStyle(text.isEmpty ? Color.secondary : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        } header: {
            Text("Mail")
        }
    }

    // MARK: - Actions

    private static let categories: [MailCategory] = [.important, .normal, .other, .ignored]

    private func categoryBinding(_ entry: MailEntry) -> Binding<MailCategory> {
        Binding(
            get: { entry.category },
            set: { category in
                guard category != entry.category else { return }
                Motion.animate(Motion.list) {
                    app.mail.setCategory(category, for: mailKey, note: nil)
                }
            }
        )
    }

    private func topicBinding(_ entry: MailEntry) -> Binding<MailTopic> {
        Binding(
            get: { entry.topic },
            set: { topic in
                guard topic != entry.topic else { return }
                Motion.animate(Motion.list) {
                    _ = app.mail.setTopic(topic, forKey: mailKey)
                }
            }
        )
    }

    private func sendNote() {
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        app.mail.tellTheo(text, about: mailKey)
        note = ""
        Motion.animate(Motion.list) { noteSent = true }
    }

    /// "Alex Example <alex@example.com>", or the address alone.
    private static func sender(_ message: MailMessage) -> String {
        guard let sender = message.sender else { return "Unknown sender" }
        guard let name = sender.name else { return sender.address }
        return name + " <" + sender.address + ">"
    }
}
