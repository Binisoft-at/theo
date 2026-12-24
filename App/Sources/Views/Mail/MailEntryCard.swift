import SwiftUI
import TheoCore

/// One important mail as a card: who sent it, to which address, what it says and why it
/// matters, the task Theo suggests, and what to do about it. Tapped, its details open.
struct MailEntryCard: View {
    let entry: MailEntry

    @Environment(AppModel.self) private var app

    var body: some View {
        let language = app.mail.settings.language
        VStack(alignment: .leading, spacing: 8) {
            MailEntryHeader(entry: entry)
            Text(verbatim: MailEntryText.subject(entry))
                .theoFont(.headline)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            if let summary = MailEntryText.summary(entry) {
                MailLook.written(summary, language: language)
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let reason = MailEntryText.reason(entry) {
                whyImportant(MailLook.written(reason, language: language))
            } else if let own = MailEntryText.ownReason(entry, rules: app.mail.rules) {
                whyImportant(Text(verbatim: own))
            }
            MailSuggestionArea(entry: entry)
            MailEntryActions(entry: entry)
                .padding(.top, 2)
        }
        .mailCard(tint: Tint.mailImportant)
        .contentShape(MailLook.cardShape)
        .onTapGesture { app.openMailDetail(entry.id) }
        .contextMenu { MailEntryMenu.items(entry, app: app) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show Details") { app.openMailDetail(entry.id) }
    }

    private func whyImportant(_ text: Text) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Why important")
                .theoFont(.caption, weight: .semibold)
            text
                .theoFont(.footnote)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Tint.mailImportantInk)
    }
}

/// A mail as a compact row (Normal, Other, not sorted yet): sender, account, time, subject
/// and a line of summary, with a suggestion strip when Theo found something to do.
struct MailEntryRow: View {
    let entry: MailEntry

    @Environment(AppModel.self) private var app

    var body: some View {
        let language = app.mail.settings.language
        VStack(alignment: .leading, spacing: 4) {
            MailEntryHeader(entry: entry)
            Text(verbatim: MailEntryText.subject(entry))
                .theoFont(.subheadline, weight: .medium)
                .lineLimit(2)
            if let summary = MailEntryText.summary(entry) {
                MailLook.written(summary, language: language)
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            MailSuggestionArea(entry: entry)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MailLook.rowShape.fill(MailLook.cardFill))
        .overlay { MailLook.rowShape.strokeBorder(MailLook.cardEdge, lineWidth: 1) }
        .contentShape(MailLook.rowShape)
        .onTapGesture { app.openMailDetail(entry.id) }
        .contextMenu { MailEntryMenu.items(entry, app: app) }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Show Details") { app.openMailDetail(entry.id) }
    }
}

/// The words of a mail as the page shows them (pure, so the card and the row agree).
enum MailEntryText {
    static func sender(_ entry: MailEntry) -> String {
        entry.message.sender?.shown ?? "Unknown sender"
    }

    static func subject(_ entry: MailEntry) -> String {
        let subject = entry.message.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        return subject.isEmpty ? "(no subject)" : subject
    }

    /// Claude's summary; nil for a mail not read yet (or one Claude declined).
    static func summary(_ entry: MailEntry) -> String? {
        guard let analysis = entry.analysis else { return nil }
        let text = analysis.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        // The stand-in for a mail Claude declined to read (`MailAnalysis.notAnalysed`).
        return text.isEmpty || text == "(not analysed)" ? nil : text
    }

    /// Why it's important: Claude's reason, only when Claude itself chose Important. Its reason
    /// is for its own category, so it would read wrong under a mail the owner or a rule moved.
    static func reason(_ entry: MailEntry) -> String? {
        guard entry.category == .important, let analysis = entry.analysis, analysis.category == .important else { return nil }
        let text = analysis.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// Why it's important when the owner or one of his rules put it there.
    static func ownReason(_ entry: MailEntry, rules: [MailRule]) -> String? {
        guard entry.category == .important, entry.analysis?.category != .important else { return nil }
        if entry.decision?.category == .important { return "You marked it important." }
        guard let rule = MailRules.matching(entry.message, rules: rules).first(where: { $0.action == .important }) else { return nil }
        return "Rule: " + rule.title
    }

    /// The heading over Claude's reason in the details: "Why", or "Why Theo had it as Normal"
    /// when the owner or a rule put the mail elsewhere (the reason is for Claude's category).
    static func reasonHeading(_ entry: MailEntry) -> String {
        guard let analysis = entry.analysis else { return "Why" }
        let claude = analysis.category == .ignored ? MailCategory.other : analysis.category
        return claude == entry.category ? "Why" : "Why Theo had it as " + claude.title
    }
}

/// Sender, the address it came to (in its account's colour) and the time. At the largest
/// text sizes the chip and the time go under the sender.
struct MailEntryHeader: View {
    let entry: MailEntry

    var body: some View {
        let sender = MailEntryText.sender(entry)
        let when = MailLook.when(entry.message.date)
        let chip = MailAccountChip(address: entry.message.receivedAt, color: MailLook.accountColor(entry.account))
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(verbatim: sender)
                    .theoFont(.subheadline, weight: .semibold)
                    .lineLimit(1)
                chip
                Spacer(minLength: 4)
                Text(verbatim: when)
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: sender)
                    .theoFont(.subheadline, weight: .semibold)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    chip
                    Text(verbatim: when)
                        .theoFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}

/// Under an important mail: Respond, Not Important (to Normal or Other, optionally saying why) and
/// Ignore Mails Like This. They wrap onto a second line when the text is large.
struct MailEntryActions: View {
    let entry: MailEntry

    @Environment(AppModel.self) private var app

    var body: some View {
        FlowLayout(spacing: 8, lineSpacing: 8) {
            MailRespondMenu(key: entry.id)
            Menu {
                MailEntryMenu.moves(entry, app: app)
                Divider()
                // Moves it first (that's the correction Theo learns from), then the details sheet
                // takes the "why", which goes next to it.
                Button {
                    Motion.animate(Motion.list) { app.mail.setCategory(.normal, for: entry.id, note: nil) }
                    app.openMailDetail(entry.id)
                } label: {
                    Label("Move to Normal and Say Why…", systemImage: "text.bubble")
                }
            } label: {
                MailActionLabel(title: "Not Important", symbol: "arrow.down.circle", color: .secondary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            MailIgnoreMenu(entry: entry)
        }
    }
}

/// "Ignore Mails Like This…": the sender, the domain, the list or a subject word, each a rule
/// that keeps such mail out of the page (and away from Claude) from now on.
struct MailIgnoreMenu: View {
    let entry: MailEntry

    @Environment(AppModel.self) private var app

    var body: some View {
        let matchers = MailMatcher.suggestions(for: entry.message)
        if !matchers.isEmpty {
            Menu {
                MailEntryMenu.ignoreItems(matchers, app: app)
            } label: {
                MailActionLabel(title: "Ignore…", symbol: "eye.slash", color: .secondary)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel("Ignore Mails Like This")
        }
    }
}

/// The items of a mail's context menu, and the pieces the card's menus share.
enum MailEntryMenu {
    @MainActor @ViewBuilder
    static func items(_ entry: MailEntry, app: AppModel) -> some View {
        Button {
            app.openMailDetail(entry.id)
        } label: {
            Label("Show Details", systemImage: "info.circle")
        }
        let options = app.mail.respondOptions(for: entry.id)
        if !options.isEmpty {
            MailRespondButtons(key: entry.id, options: options)
        }
        Divider()
        MailEntryMenu.moves(entry, app: app)
        let matchers = MailMatcher.suggestions(for: entry.message)
        if !matchers.isEmpty {
            Menu {
                MailEntryMenu.ignoreItems(matchers, app: app)
            } label: {
                Label("Ignore Mails Like This…", systemImage: "eye.slash")
            }
        }
    }

    /// "Move to Normal", "Move to Other", "Move to Important": every category but the mail's own.
    @MainActor @ViewBuilder
    static func moves(_ entry: MailEntry, app: AppModel) -> some View {
        let targets = [MailCategory.important, MailCategory.normal, MailCategory.other].filter { $0 != entry.category }
        ForEach(targets, id: \.self) { category in
            Button {
                Motion.animate(Motion.list) {
                    app.mail.setCategory(category, for: entry.id, note: nil)
                }
            } label: {
                Label("Move to " + category.title, systemImage: MailEntryMenu.symbol(for: category))
            }
        }
    }

    @MainActor @ViewBuilder
    static func ignoreItems(_ matchers: [MailMatcher], app: AppModel) -> some View {
        ForEach(matchers, id: \.self) { matcher in
            Button {
                // One tap hides every such mail from now on (and keeps it from Claude): the toast
                // says so and can take it back, as Add's does.
                let undo = Motion.animate(Motion.list) { app.mail.addRule(.ignore, matcher) }
                if let undo {
                    app.show("Ignoring from now on: " + matcher.title, symbol: "eye.slash") {
                        Motion.animate(Motion.list) { undo() }
                    }
                }
            } label: {
                Text(verbatim: matcher.title)
            }
        }
    }

    static func symbol(for category: MailCategory) -> String {
        switch category {
        case .important: "star"
        case .normal: "envelope"
        case .other: "tray"
        case .ignored: "eye.slash"
        }
    }
}

/// A mail's suggested task, or, just after it was dismissed, a few reasons to pick from for a
/// moment (optional; they teach Theo what isn't a task).
struct MailSuggestionArea: View {
    let entry: MailEntry

    @Environment(AppModel.self) private var app
    @State private var asksWhy = false

    var body: some View {
        if let suggestion = entry.suggestion {
            MailSuggestionStrip(key: entry.id, suggestion: suggestion, onDismiss: dismissSuggestion)
                .transition(.opacity)
        } else if asksWhy {
            MailDiscardReasons(key: entry.id) {
                Motion.animate(Motion.list) { asksWhy = false }
            }
            .transition(.opacity)
        } else if entry.decision?.task == .added {
            // Which mails are dealt with, and the way to their task (looked up on the tap only).
            Button {
                app.revealMailTask(entry.id)
            } label: {
                Label("Task added to Mails", systemImage: "checkmark.circle")
                    .theoFont(.subheadline)
                    .foregroundStyle(Tint.mailInk)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the task")
        }
    }

    private func dismissSuggestion() {
        Motion.animate(Motion.list) {
            app.mail.discardSuggestion(for: entry.id)
            asksWhy = true
        }
        // The reasons are optional: they go again after a few seconds.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            Motion.animate(Motion.list) { asksWhy = false }
        }
    }
}

/// "Suggested: Pay the invoice · Due Friday · 0,5 PH" with Add, Edit… and ✕.
struct MailSuggestionStrip: View {
    let key: String
    let suggestion: TaskSuggestion
    let onDismiss: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Suggested Task", systemImage: "checklist")
                        .theoFont(.caption, weight: .semibold)
                        .foregroundStyle(Tint.mailSuggestionInk)
                    MailLook.written(suggestion.title, language: app.mail.settings.language)
                        .theoFont(.subheadline, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: MailLook.suggestionLine(suggestion, today: app.dayStart))
                        .theoFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .theoFont(.footnote, weight: .semibold)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss Suggestion")
            }
            HStack(spacing: 8) {
                Button {
                    Motion.animate(Motion.list) {
                        _ = app.mail.addTask(for: key, edited: nil)
                    }
                } label: {
                    Label("Add", systemImage: "plus")
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                Button("Edit…") {
                    app.editMailSuggestion(key)
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MailLook.rowShape.fill(Tint.mailSuggestion.opacity(0.12)))
    }
}

/// Why a suggestion was dismissed, as chips: one tap teaches Theo, or they fade on their own.
struct MailDiscardReasons: View {
    let key: String
    let onDone: () -> Void

    @Environment(AppModel.self) private var app

    static let reasons = ["No action needed", "Already done", "Not mine", "Too vague"]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why not?")
                .theoFont(.caption, weight: .semibold)
                .foregroundStyle(.secondary)
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(Self.reasons, id: \.self) { reason in
                    ChipButton(title: reason, isOn: false) {
                        app.mail.setDiscardReason(reason, for: key)
                        onDone()
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(MailLook.rowShape.fill(MailLook.rowFill))
    }
}
