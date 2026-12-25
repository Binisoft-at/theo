import SwiftUI
import TheoCore

/// The Mail and Buddy pages' surfaces and small words. The cards lie on Theo's canvas as
/// Overview's and Today's do: white on warm paper by day, a lifted navy by night, and a soft
/// fill on the Mac's window.
enum MailLook {
    #if os(iOS)
    static let cardFill = Palette.card
    /// A faint edge, so white still parts from the warm paper.
    static let cardEdge = Palette.hairline
    #else
    static let cardFill = Color.secondary.opacity(0.1)
    static let cardEdge = Color.clear
    #endif
    /// A strip inside a card (a suggested task, a reason).
    static let rowFill = Color.secondary.opacity(0.08)
    static let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    static let rowShape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    /// The account colours, by `MailAccount.colorIndex`: calm ones, and none of them the
    /// warning orange or the delete red, so a chip never reads as a problem.
    static func accountColor(_ account: MailAccount?) -> Color {
        let colors: [Color] = [.blue, .teal, .purple, .indigo, .mint, .pink, .brown, .cyan]
        let index = account?.colorIndex ?? 0
        let count = colors.count
        return colors[((index % count) + count) % count]
    }

    /// A sender's avatar colour: the same for the same sender on every device and every launch
    /// (counted from its bundling key, as tags' colours are from their names), from the same calm
    /// colours, never the warning orange or the delete red.
    static func senderColor(_ key: String) -> Color {
        let colors: [Color] = [.blue, .teal, .purple, .indigo, .mint, .pink, .brown, .cyan, .green]
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = (hash &* 33) &+ UInt64(byte) }
        return colors[Int(hash % UInt64(colors.count))]
    }

    /// "PL" for Petra Lang, "P" for PayPal, "BS" for Bücherwurm Shop: the first letters of the
    /// first two words. Empty when the name has no letters or digits.
    static func initials(_ name: String) -> String {
        let words = name.split { !$0.isLetter && !$0.isNumber }
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    /// The first words of a mail's own text, on one line: what a mail Claude hasn't summarized
    /// shows instead of the summary.
    static func preview(_ text: String) -> String? {
        let words = text.prefix(400).split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        return words.joined(separator: " ")
    }

    /// When a mail came: the time today, "Yesterday", else the day ("23 Dec", with the year
    /// when it isn't this one).
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        return sameYear
            ? date.formatted(.dateTime.day().month(.abbreviated))
            : date.formatted(.dateTime.day().month(.abbreviated).year())
    }

    /// What the page is doing: "Checking 2 accounts…", "Sorting 3 of 12…", "Updated 10:42";
    /// nil before the first check.
    static func status(phase: MailPhase, lastFetch: Date?, now: Date = Date()) -> String? {
        switch phase {
        case .fetching(let accounts):
            return accounts == 1 ? "Checking 1 account…" : "Checking " + String(accounts) + " accounts…"
        case .analyzing(let done, let total):
            return "Sorting " + String(done) + " of " + String(total) + "…"
        case .idle:
            guard let lastFetch else { return nil }
            return "Updated " + when(lastFetch, now: now)
        }
    }

    /// Text Claude wrote, marked German when the owner asked for German, so VoiceOver reads it
    /// with a German voice. Otherwise as it is (never looked up as an app string).
    static func written(_ text: String, language: MailLanguage) -> Text {
        language == .german ? Text(german: text) : Text(verbatim: text)
    }

    /// The calendar of a suggested task's "yyyy-MM-dd" deadline: always the Gregorian one (in
    /// this device's time zone), so a device set to the Buddhist or Japanese calendar reads the
    /// same day Claude wrote.
    static var dayCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    /// "Due Friday · 0,5 PH" for a suggested task.
    static func suggestionLine(_ suggestion: TaskSuggestion, today: Date) -> String {
        var parts: [String] = []
        if let due = suggestion.deadlineDate(calendar: dayCalendar) {
            parts.append("Due " + DateText.due(due, hasTime: false, today: today))
        }
        parts.append(PowerHours.formatUnbroken(suggestion.powerHours))
        return parts.joined(separator: " · ")
    }
}

/// A card on the Mail or Buddy page, washed faintly in `tint` when it has one.
struct MailCardSurface: ViewModifier {
    var padding: CGFloat = 14
    var tint: Color?

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    MailLook.cardShape.fill(MailLook.cardFill)
                    if let tint {
                        MailLook.cardShape.fill(tint.opacity(0.07))
                    }
                }
            }
            .overlay { MailLook.cardShape.strokeBorder(MailLook.cardEdge, lineWidth: 1) }
    }
}

extension View {
    /// See `MailCardSurface`.
    func mailCard(padding: CGFloat = 14, tint: Color? = nil) -> some View {
        modifier(MailCardSurface(padding: padding, tint: tint))
    }

    /// Rows of mail on one card, the way Mail and Messages list them: the card's surface, the
    /// rows' own padding, hairlines between them (`MailRowDivider`), and a pressed row's
    /// highlight kept inside the rounded corners.
    func mailRowsCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .background(MailLook.cardShape.fill(MailLook.cardFill))
            .clipShape(MailLook.cardShape)
            .overlay { MailLook.cardShape.strokeBorder(MailLook.cardEdge, lineWidth: 1) }
    }
}

/// How large a sender's avatar is: 40 points on iPhone and iPad, growing with Dynamic Type up
/// to 64; 32 on the Mac, times Theo's text size. The rows indent their bundled mails by it.
struct MailAvatarSide: DynamicProperty {
    #if os(macOS)
    @Environment(\.textScale) private var textScale
    var value: CGFloat { 32 * textScale }
    #else
    @ScaledMetric(relativeTo: .body) private var scaled: CGFloat = 40
    var value: CGFloat { min(scaled, 64) }
    #endif

    /// The gap between the avatar and the words next to it.
    static let gap: CGFloat = Space.m
    /// A row's padding on the card's left and right.
    static let rowPadding: CGFloat = 14
}

/// A sender's initials on a disc of its own colour ("PL" for Petra Lang, "P" for PayPal), like
/// a contact's monogram. Decoration: the row says who it is.
struct MailSenderAvatar: View {
    let name: String
    let key: String
    let side: CGFloat
    /// For mail that matters least (a bundle of Other mail): quieter.
    var dimmed = false

    @Environment(\.self) private var environment

    var body: some View {
        let color = MailLook.senderColor(key)
        let initials = MailLook.initials(name)
        ZStack {
            Circle()
                .fill(color.gradient)
            if initials.isEmpty {
                Image(systemName: "envelope.fill")
                    .font(.system(size: side * 0.4, weight: .semibold))
            } else {
                Text(verbatim: initials)
                    .font(.system(size: side * (initials.count > 1 ? 0.38 : 0.44), weight: .semibold, design: .rounded))
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(color.onFillForeground(in: environment))
        .frame(width: side, height: side)
        .saturation(dimmed ? 0.35 : 1)
        .opacity(dimmed ? 0.75 : 1)
        .accessibilityHidden(true)
    }
}

/// A row of mail that opens something when tapped: it lights up faintly under the finger (or
/// the click) across the card's width, as a list row does.
struct MailRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(configuration.isPressed ? 0.12 : 0))
            .contentShape(Rectangle())
            .animation(Motion.press, value: configuration.isPressed)
    }
}

/// The hairline between two rows on a card, starting where the words start.
struct MailRowDivider: View {
    var inset: CGFloat = MailAvatarSide.rowPadding

    var body: some View {
        Divider()
            .padding(.leading, inset)
    }
}

/// "3": how many mails a bundle or a section holds, on a small grey capsule.
struct MailCountBadge: View {
    let count: Int

    var body: some View {
        Text(verbatim: String(count))
            .theoFont(.caption, weight: .semibold)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 1)
            .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.14)))
    }
}

/// A page's own line on top: "Finance" and what's on it ("12 mails · 2 important").
struct MailPageTitle: View {
    let title: String
    let symbol: String
    var color: Color = Tint.mail
    let detail: String

    var body: some View {
        // One line while it fits; at the largest text sizes the details go under the title.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                heading
                if !detail.isEmpty {
                    detailText("· " + detail)
                }
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: Space.xxs) {
                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                    heading
                }
                if !detail.isEmpty {
                    detailText(detail)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.xs)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var heading: some View {
        Image(systemName: symbol)
            .foregroundStyle(color)
            .imageScale(.medium)
            .theoFont(.title3, weight: .semibold)
        Text(title)
            .theoFont(.title3, weight: .bold, design: .rounded)
            .foregroundStyle(.primary)
    }

    private func detailText(_ text: String) -> some View {
        Text(verbatim: text)
            .theoFont(.subheadline)
            .foregroundStyle(.secondary)
    }
}

/// The address a mail came to, on a faint capsule in its account's colour: which mailbox (or
/// alias) it belongs to at a glance.
struct MailAccountChip: View {
    let address: String
    let color: Color

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(verbatim: address)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .theoFont(.caption, weight: .medium)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.13)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "To " + address))
    }
}

/// A line that says what went wrong, in the calm warning colour; tapped, it opens the place
/// to fix it.
struct MailProblemLine: View {
    let text: String
    var action: (() -> Void)?

    var body: some View {
        if let action {
            Button(action: action) {
                line
            }
            .buttonStyle(.plain)
        } else {
            line
        }
    }

    private var line: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .imageScale(.small)
            Text(verbatim: text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .theoFont(.footnote, weight: .medium)
        .foregroundStyle(Tint.todayInk)
    }
}

/// What Mail and Buddy need before they can work: an account, Claude's key or the model.
/// Its button opens Settings → Connections at the right section.
struct MailSetupCard: View {
    enum Place {
        case mail, buddy
    }

    let need: MailSetupNeed
    var place: Place = .mail

    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(Tint.mail)
            }
            .theoFont(.headline)
            Text(message)
                .theoFont(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(buttonTitle, action: openSetup)
                .buttonStyle(.glassProminent)
        }
        .mailCard(padding: 16, tint: Tint.mail)
    }

    private var title: String {
        switch need {
        case .account: "Connect your mail"
        case .claudeKey: "Connect Claude"
        case .model: "Choose a model"
        }
    }

    private var symbol: String {
        switch need {
        case .account: "envelope.badge"
        case .claudeKey: "key.fill"
        case .model: "cpu"
        }
    }

    private var message: String {
        switch need {
        case .account:
            return "Add your Gmail, GMX, web.de or own address in Settings → Connections → Mail. Theo only reads: he never deletes, moves or marks a mail. Gmail needs an app password; the form says where to make one."
        case .claudeKey:
            // A model is chosen, so a key was added before: on another device, and then it's on
            // its way through iCloud Keychain (often after the settings), not something to make
            // again; or the owner removed it, and then a new one is needed. Both ways out.
            if app.mail.settings.modelID != nil {
                #if os(macOS)
                return "If you added your Claude key on another device, it comes from there through iCloud Keychain, usually within a few minutes (System Settings → your name → iCloud → Passwords must be on). Otherwise add your key in Theo's Settings → Connections → Claude."
                #else
                return "If you added your Claude key on another device, it comes from there through iCloud Keychain, usually within a few minutes (in the Settings app: your name → iCloud → Passwords must be on). Otherwise add your key in Theo's Settings → Connections → Claude."
                #endif
            }
            return place == .mail
                ? "To sort, summarize and suggest tasks, Theo needs your Claude API key: Settings → Connections → Claude. Until then your mail is listed newest first."
                : "Theo's take on your tasks needs your Claude API key: Settings → Connections → Claude."
        case .model:
            return "Choose the Claude model Theo uses in Settings → Connections → Claude."
        }
    }

    private var buttonTitle: String {
        switch need {
        case .account: "Add Account…"
        case .claudeKey: "Connect Claude…"
        case .model: "Choose Model…"
        }
    }

    private func openSetup() {
        app.requestConnections(section: need == .account ? SettingsView.mailSectionID : SettingsView.claudeSectionID)
        #if os(macOS)
        openSettings()
        #endif
    }
}
