import SwiftUI
import TheoCore

/// The rules Theo applies before he reads a mail: ignore it, always sort it one way, or never
/// suggest tasks for it. They come from "Ignore Mails Like This…", from answers to Theo's
/// questions and from "Theo noticed"; here they can be removed or added by hand.
struct MailRulesEditor: View {
    /// In a sheet of its own: a Done button closes it.
    var showsDone = true

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var action: MailRule.Action = .ignore
    @State private var kind = "sender"
    @State private var value = ""
    @State private var invalid = false

    /// What a rule can look at (`MailMatcher(kind:value:)`'s kinds).
    private static let kinds = ["sender", "domain", "subject", "listID"]

    var body: some View {
        let rules = app.mail.rules
        Form {
            Section {
                if rules.isEmpty {
                    Text("No rules yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(rules) { rule in
                    ruleRow(rule)
                }
                .onDelete { offsets in
                    let ids = offsets.map { rules[$0].id }
                    Motion.animate(Motion.list) {
                        for id in ids { app.mail.deleteRule(id: id) }
                    }
                }
            } header: {
                Text("Rules")
            } footer: {
                Text("Rules apply before Theo reads a mail: an ignored mail is never sent to Claude.")
                    .theoFont(.footnote)
            }
            newRuleSection
        }
        .formStyle(.grouped)
        .theoGroupedBackground()
        .navigationTitle("Mail Rules")
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func ruleRow(_ rule: MailRule) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.action.title)
                    .theoFont(.subheadline, weight: .semibold)
                Text(verbatim: rule.matcher.title)
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(role: .destructive) {
                Motion.animate(Motion.list) { app.mail.deleteRule(id: rule.id) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .foregroundStyle(.red)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove Rule")
        }
    }

    private var newRuleSection: some View {
        Section {
            Picker("Do", selection: $action) {
                ForEach(MailRule.Action.allCases, id: \.self) { item in
                    Text(item.title).tag(item)
                }
            }
            Picker("For", selection: $kind) {
                ForEach(Self.kinds, id: \.self) { item in
                    Text(Self.kindTitle(item)).tag(item)
                }
            }
            HStack(spacing: 8) {
                TextField(placeholder, text: $value)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                    .onSubmit(addRule)
                Button("Add", action: addRule)
                    .disabled(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if invalid {
                Text("That doesn't look like something a rule can match.")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
        } header: {
            Text("New Rule")
        }
    }

    /// A kind as the picker names it.
    private static func kindTitle(_ kind: String) -> String {
        switch kind {
        case "domain": "Sender domain"
        case "subject": "Subject words"
        case "listID": "Mailing list"
        default: "From address"
        }
    }

    private var placeholder: String {
        switch kind {
        case "domain": "example.com"
        case "subject": "Newsletter"
        case "listID": "news.example.com"
        default: "news@example.com"
        }
    }

    private func addRule() {
        guard let matcher = MailMatcher(kind: kind, value: value), matcher.canMatch else {
            Motion.animate(Motion.list) { invalid = true }
            return
        }
        Motion.animate(Motion.list) {
            invalid = false
            app.mail.addRule(action, matcher)
        }
        value = ""
    }
}
