import SwiftUI
import TheoCore

/// Theo's questions about a kind of mail (at most two at a time) and what he noticed in the
/// owner's own corrections, above the mail.
struct MailAskCards: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let mail = app.mail
        ForEach(mail.questions) { question in
            MailQuestionCard(question: question)
        }
        ForEach(mail.notices) { notice in
            MailNoticeCard(notice: notice)
        }
    }
}

/// "Theo asks": the question, the mail it's about, an answer button for each option and "No
/// Thanks" (the same words as on "Theo noticed"). An answer becomes a rule or an instruction.
struct MailQuestionCard: View {
    let question: MailQuestion

    @Environment(AppModel.self) private var app

    var body: some View {
        let mail = app.mail
        VStack(alignment: .leading, spacing: 10) {
            MailAskHeading(title: "Theo asks", symbol: "questionmark.bubble.fill")
            MailLook.written(question.text, language: mail.settings.language)
                .theoFont(.body)
                .fixedSize(horizontal: false, vertical: true)
            if let key = question.mailKey, let message = mail.message(key: key) {
                Text(verbatim: (message.sender?.shown ?? "") + " · " + message.subject)
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(Array(question.options.enumerated()), id: \.offset) { item in
                    Button {
                        answer(item.element)
                    } label: {
                        Text(verbatim: item.element.label)
                    }
                    .buttonStyle(.glass)
                    .controlSize(.small)
                }
                // Closes the question for good (it isn't asked again), so not "Not Now".
                Button("No Thanks") {
                    answer(nil)
                }
                .buttonStyle(.plain)
                .theoFont(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
        }
        .mailCard(tint: Tint.mail)
    }

    private func answer(_ option: MailQuestionOption?) {
        Motion.animate(Motion.list) {
            app.mail.answer(question, with: option)
        }
    }
}

/// "Theo noticed": a pattern in the owner's corrections and the rule that would save him the
/// work, with the rule's button and "No Thanks".
struct MailNoticeCard: View {
    let notice: MailNotice

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MailAskHeading(title: "Theo noticed", symbol: "lightbulb.fill")
            Text(verbatim: notice.text)
                .theoFont(.body)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: notice.rule.title)
                .theoFont(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button {
                    Motion.animate(Motion.list) { app.mail.accept(notice) }
                } label: {
                    Text(verbatim: notice.acceptTitle)
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                Button("No Thanks") {
                    Motion.animate(Motion.list) { app.mail.dismiss(notice) }
                }
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
        .mailCard(tint: Tint.mail)
    }
}

/// The small heading of a question or notice card.
struct MailAskHeading: View {
    let title: String
    let symbol: String

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Tint.mail)
        }
        .theoFont(.subheadline, weight: .semibold)
        .foregroundStyle(Tint.mailInk)
    }
}
