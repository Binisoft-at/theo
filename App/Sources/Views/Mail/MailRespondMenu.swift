import SwiftUI
import TheoCore

/// "Respond": open the mail where it lives (Gmail opens the message itself, other accounts
/// their webmail) or write a reply. Theo never sends anything itself.
struct MailRespondMenu: View {
    let key: String

    @Environment(AppModel.self) private var app

    var body: some View {
        let options = app.mail.respondOptions(for: key)
        if !options.isEmpty {
            Menu {
                MailRespondButtons(key: key, options: options)
            } label: {
                MailActionLabel(title: "Respond", symbol: "arrowshape.turn.up.left.fill", color: Tint.mail)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
        }
    }

    /// The words for each way to respond.
    static func title(_ option: MailRespond) -> String {
        switch option {
        case .openInGmail: "Open in Gmail"
        case .openWebmail: "Open Webmail"
        case .reply: "Reply"
        }
    }

    static func symbol(_ option: MailRespond) -> String {
        switch option {
        case .openInGmail, .openWebmail: "safari"
        case .reply: "arrowshape.turn.up.left"
        }
    }
}

/// One button for each way to respond (a menu's items, or a section's rows in the details).
struct MailRespondButtons: View {
    let key: String
    let options: [MailRespond]

    @Environment(AppModel.self) private var app

    var body: some View {
        ForEach(options, id: \.self) { option in
            Button {
                app.mail.respond(option, key: key)
            } label: {
                Label(MailRespondMenu.title(option), systemImage: MailRespondMenu.symbol(option))
            }
        }
    }
}

/// A small action under a mail ("Respond", "Not Important"): its words on a faint capsule in
/// its colour, the same size as the page's chips.
struct MailActionLabel: View {
    let title: String
    let symbol: String
    var color: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .imageScale(.small)
                .foregroundStyle(color)
            Text(title)
                .foregroundStyle(.primary)
        }
        .theoFont(.subheadline, weight: .medium)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.1)))
        .contentShape(Capsule())
    }
}
