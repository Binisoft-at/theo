import SwiftUI
import TheoCore

/// One of the Mail page's pages: its own vertical scroll (pull down checks for mail on iPhone
/// and iPad), the page's 16-point margins and its reading width, centred on a wide window.
struct MailPageScroll<Content: View>: View {
    private let content: Content

    @Environment(AppModel.self) private var app

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView(.vertical) {
            // Lazy: over two weeks there are often 200 mails, and only the rows on screen need
            // to exist (each rebuilds whenever new mail comes in).
            LazyVStack(alignment: .leading, spacing: 14) {
                content
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.m)
            .padding(.bottom, Space.xl)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
        .refreshable { await app.mail.refreshFromPull() }
        #endif
    }
}

/// The words the pages share.
enum MailPageText {
    /// "1 mail", "12 mails".
    static func mails(_ count: Int) -> String {
        count == 1 ? "1 mail" : String(count) + " mails"
    }

    /// A topic page's line: "12 mails · 2 important".
    static func detail(_ page: MailTopicPage) -> String {
        var parts = [mails(page.count)]
        if page.importantCount > 0 { parts.append(String(page.importantCount) + " important") }
        return parts.joined(separator: " · ")
    }

    /// Where the rest of the mail is, on the Important page.
    static var swipeHint: String {
        #if os(macOS)
        "Click a topic above for the rest of your mail."
        #else
        "Swipe for the rest of your mail."
        #endif
    }

    static var calmMessage: String {
        #if os(macOS)
        "Nothing new right now. Press ⌘R to check again."
        #else
        "Nothing new right now. Pull down to check again."
        #endif
    }
}

// MARK: - Important

/// The first page: what needs the owner. The setup cards, the important mails as cards (summary,
/// why, the suggested task), Theo's questions, then the other mails' suggestions, so a
/// suggested task never hides on a topic page only. When nothing needs the owner: a calm word and
/// the way to the rest. At the end the ignored mail and what isn't sorted yet.
struct MailImportantPage: View {
    let pages: MailPagesResult
    let sections: MailSectionsResult
    let need: MailSetupNeed?
    /// The screenshots' first run: no mail and no account.
    let empty: Bool
    var avatarSide = MailAvatarSide()

    @Environment(AppModel.self) private var app
    @State private var showsIgnored = false
    /// Suggestions just dismissed here: their rows stay a few seconds for "Why not?".
    @State private var lingering: [String] = []

    var body: some View {
        let suggestions = suggestionRows
        let inset = MailAvatarSide.rowPadding + avatarSide.value + MailAvatarSide.gap
        MailPageScroll {
            if need == .account && sections.all.isEmpty {
                EmptyHint(symbol: "envelope.open", title: "Mail, sorted by Theo",
                          message: "Theo reads your mailboxes, puts what matters on top, sorts the rest by topic and suggests tasks. He never deletes, moves or marks a mail.",
                          buddy: .neutral)
            }
            if let need {
                MailSetupCard(need: need)
            }
            // The mails that need the owner come first; Theo's questions about how to sort
            // (they teach him, nothing waits on them) follow.
            if !pages.important.isEmpty {
                MailPageTitle(title: "Important", symbol: "star.fill", color: Tint.mailImportant,
                              detail: MailPageText.mails(pages.important.count))
                ForEach(pages.important) { entry in
                    MailEntryCard(entry: entry)
                }
            }
            if !empty {
                MailAskCards()
            }
            if !suggestions.isEmpty {
                SectionHeading("More Suggestions", symbol: "checklist", color: Tint.mailSuggestion) {
                    Text(verbatim: String(suggestions.count))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.horizontal, Space.xs)
                .padding(.top, pages.important.isEmpty ? 0 : Space.s)
                LazyVStack(spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            MailRowDivider(inset: inset)
                        }
                        MailEntryRow(entry: entry, style: .suggestion, onDiscard: linger)
                    }
                }
                .mailRowsCard()
            }
            calmHint(suggestions: suggestions)
            unsortedNote
            ignoredFooter(inset: inset)
        }
    }

    /// The other mails' open suggestions, and the ones just dismissed (until their "Why not?"
    /// goes), newest first.
    private var suggestionRows: [MailEntry] {
        let listed = pages.moreSuggestions
        guard !lingering.isEmpty else { return listed }
        let keys = Set(listed.map(\.id))
        let extra = lingering
            .filter { !keys.contains($0) }
            .compactMap { app.mail.entry(key: $0) }
            .filter { $0.category != .important && $0.category != .ignored }
        guard !extra.isEmpty else { return listed }
        return (listed + extra).sorted { a, b in
            a.message.date != b.message.date ? a.message.date > b.message.date : a.id < b.id
        }
    }

    private func linger(_ key: String) {
        if !lingering.contains(key) { lingering.append(key) }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.5))
            Motion.animate(Motion.list) { lingering.removeAll { $0 == key } }
        }
    }

    /// A group without addresses, a group nothing came to, an empty inbox, or nothing that needs
    /// the owner right now.
    @ViewBuilder
    private func calmHint(suggestions: [MailEntry]) -> some View {
        let mail = app.mail
        let group = empty ? nil : mail.selectedGroup
        if let group, group.members.isEmpty {
            // A group is made with a name only: say so, not "nothing came".
            EmptyHint(symbol: "at", title: group.name + " has no addresses yet",
                      message: "Add the addresses whose mail belongs here: your own, like the ones you use for tutoring.",
                      buddy: .neutral)
            Button("Add Addresses…") { app.openMailGroups(adding: nil) }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)
        } else if let group, sections.all.isEmpty {
            EmptyHint(symbol: "at", title: "Nothing came to " + group.name + " lately",
                      message: "Pick All to see everything.", buddy: .resting)
        } else if !empty && need != .account && sections.all.isEmpty {
            if mail.phase == .idle {
                EmptyHint(symbol: "tray", title: "Inbox looks calm", message: MailPageText.calmMessage, buddy: .happy)
            }
        } else if !empty && pages.important.isEmpty && suggestions.isEmpty && !pages.topics.isEmpty {
            EmptyHint(symbol: "checkmark.seal", title: "Nothing needs you right now", message: MailPageText.swipeHint,
                      buddy: .happy)
        }
    }

    /// "3 mails aren't sorted yet", while Theo can sort them (without a key or a model the card
    /// on top says what's missing).
    @ViewBuilder
    private var unsortedNote: some View {
        let count = pages.unsortedCount
        if count > 0 && need == nil && !empty {
            let sorting: Bool = {
                if case .analyzing = app.mail.phase { return true }
                return false
            }()
            let text: String = sorting
                ? (count == 1 ? "1 mail isn't sorted yet: Theo is reading it now." : String(count) + " mails aren't sorted yet: Theo is reading them now.")
                : (count == 1 ? "1 mail isn't sorted yet. Until Theo has read it, it sits on the page that fits it at first glance."
                   : String(count) + " mails aren't sorted yet. Until Theo has read them, they sit on the page that fits them at first glance.")
            Label {
                Text(verbatim: text)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "tray.full")
            }
            .theoFont(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.xs)
            .padding(.top, Space.xs)
        }
    }

    /// "5 ignored · Show", and the ignored mail once shown.
    @ViewBuilder
    private func ignoredFooter(inset: CGFloat) -> some View {
        let ignored = pages.ignored
        if !ignored.isEmpty {
            HStack(spacing: 6) {
                Text(verbatim: String(ignored.count) + " ignored")
                    .foregroundStyle(.secondary)
                Text(verbatim: "·")
                    .foregroundStyle(.tertiary)
                Button(showsIgnored ? "Hide" : "Show") {
                    Motion.animate(Motion.list) { showsIgnored.toggle() }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Tint.mailInk)
            }
            .theoFont(.footnote, weight: .medium)
            .frame(maxWidth: .infinity)
            .padding(.top, Space.s)
            if showsIgnored {
                LazyVStack(spacing: 0) {
                    ForEach(Array(ignored.enumerated()), id: \.element.id) { index, entry in
                        if index > 0 {
                            MailRowDivider(inset: inset)
                        }
                        MailEntryRow(entry: entry, dimmed: true)
                    }
                }
                .mailRowsCard()
                .transition(.opacity)
            }
        }
    }
}

// MARK: - Topics

/// One topic's page: its line on top ("Finance · 12 mails · 2 important"), then its mail bundled
/// by sender on a card, the senders with something important first. Bundles of nothing but
/// Other mail come last, under their own heading and a little quieter.
struct MailTopicPageView: View {
    let page: MailTopicPage
    var avatarSide = MailAvatarSide()

    /// The bundles opened on this page (while the page lives).
    @State private var expanded: Set<String> = []

    var body: some View {
        let quiet = page.bundles.filter(Self.isAllOther)
        let main = page.bundles.filter { !Self.isAllOther($0) }
        // Only quiet mail on the page: nothing to set it apart from.
        let splits = !main.isEmpty && !quiet.isEmpty
        MailPageScroll {
            MailPageTitle(title: page.topic.title, symbol: page.topic.symbol, detail: MailPageText.detail(page))
            bundleCard(splits ? main : page.bundles, dimmed: false)
            if splits {
                SectionHeading("Other", symbol: "tray.fill", color: .secondary) {
                    Text(verbatim: String(quiet.reduce(0) { $0 + $1.entries.count }))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.horizontal, Space.xs)
                .padding(.top, Space.s)
                bundleCard(quiet, dimmed: true)
            }
        }
    }

    static func isAllOther(_ bundle: MailSenderBundle) -> Bool {
        bundle.entries.allSatisfy { $0.category == .other }
    }

    private func bundleCard(_ bundles: [MailSenderBundle], dimmed: Bool) -> some View {
        let inset = MailAvatarSide.rowPadding + avatarSide.value + MailAvatarSide.gap
        return LazyVStack(spacing: 0) {
            ForEach(Array(bundles.enumerated()), id: \.element.id) { index, bundle in
                if index > 0 {
                    MailRowDivider(inset: inset)
                }
                MailBundleView(bundle: bundle, isExpanded: expanded.contains(bundle.id), dimmed: dimmed) {
                    toggle(bundle.id)
                }
            }
        }
        .mailRowsCard()
    }

    private func toggle(_ id: String) {
        Motion.animate(Motion.list) {
            if expanded.contains(id) {
                expanded.remove(id)
            } else {
                expanded.insert(id)
            }
        }
    }
}

/// One sender's mail on a topic page: a single mail as its row; several as one row ("PayPal 3")
/// that opens in place to show each of them, lined up under the sender's name.
struct MailBundleView: View {
    let bundle: MailSenderBundle
    let isExpanded: Bool
    let dimmed: Bool
    var avatarSide = MailAvatarSide()
    let toggle: () -> Void

    var body: some View {
        if bundle.entries.count == 1, let entry = bundle.entries.first {
            MailEntryRow(entry: entry, dimmed: dimmed)
        } else {
            let inset = MailAvatarSide.rowPadding + avatarSide.value + MailAvatarSide.gap
            VStack(spacing: 0) {
                MailSenderBundleRow(bundle: bundle, isExpanded: isExpanded, dimmed: dimmed, toggle: toggle)
                if isExpanded {
                    VStack(spacing: 0) {
                        ForEach(bundle.entries) { entry in
                            MailRowDivider(inset: inset)
                            MailEntryRow(entry: entry, style: .inBundle, dimmed: dimmed)
                        }
                    }
                    .background(Color.secondary.opacity(0.04))
                    .transition(.opacity)
                }
            }
        }
    }
}

/// A sender with several mails on the page: the avatar, the name and how many, a star when one
/// of them is important, the newest one's subject and summary, and its time. Tapped, the mails
/// open in place (and close again).
struct MailSenderBundleRow: View {
    let bundle: MailSenderBundle
    let isExpanded: Bool
    let dimmed: Bool
    var avatarSide = MailAvatarSide()
    let toggle: () -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let newest = bundle.entries.first
        Button(action: toggle) {
            HStack(alignment: .top, spacing: MailAvatarSide.gap) {
                MailSenderAvatar(name: bundle.name, key: bundle.id, side: avatarSide.value, dimmed: dimmed)
                VStack(alignment: .leading, spacing: 3) {
                    topLine
                    if let newest {
                        Text(verbatim: MailEntryText.subject(newest))
                            .theoFont(.subheadline, weight: .medium)
                            .foregroundStyle(dimmed ? AnyShapeStyle(HierarchicalShapeStyle.secondary) : AnyShapeStyle(HierarchicalShapeStyle.primary))
                            .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                        if let summary = MailEntryText.summary(newest) {
                            MailLook.written(summary, language: app.mail.settings.language)
                                .theoFont(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(typeSize.isAccessibilitySize ? 4 : 1)
                        } else if let preview = MailEntryText.preview(newest) {
                            Text(verbatim: preview)
                                .theoFont(.footnote)
                                .foregroundStyle(.tertiary)
                                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, MailAvatarSide.rowPadding)
            .padding(.vertical, 12)
            .frame(minHeight: 56, alignment: .top)
        }
        .buttonStyle(MailRowButtonStyle())
        .accessibilityLabel(Text(verbatim: spokenLabel(newest: newest)))
        .accessibilityHint(isExpanded ? "Hides its mails" : "Shows its mails")
        .contextMenu {
            Button(action: toggle) {
                Label(isExpanded ? "Hide Mails" : "Show " + MailPageText.mails(bundle.entries.count),
                      systemImage: isExpanded ? "chevron.up" : "chevron.down")
            }
            if let newest {
                Button {
                    app.openMailDetail(newest.id)
                } label: {
                    Label("Show Newest Mail", systemImage: "info.circle")
                }
            }
        }
    }

    /// The name, how many, the star, the newest one's time and the chevron that turns.
    @ViewBuilder
    private var topLine: some View {
        let name = Text(verbatim: bundle.name)
            .theoFont(.subheadline, weight: .semibold)
            .foregroundStyle(dimmed ? AnyShapeStyle(HierarchicalShapeStyle.secondary) : AnyShapeStyle(HierarchicalShapeStyle.primary))
        let when = Text(verbatim: MailLook.when(bundle.newest))
            .theoFont(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        let chevron = Image(systemName: "chevron.right")
            .theoFont(.footnote, weight: .semibold)
            .foregroundStyle(.tertiary)
            .rotationEffect(.degrees(isExpanded ? 90 : 0))
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name.lineLimit(3)
                    MailCountBadge(count: bundle.entries.count)
                    star
                }
                HStack(spacing: 6) {
                    when
                    Spacer(minLength: 4)
                    chevron
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                name.lineLimit(1)
                MailCountBadge(count: bundle.entries.count)
                star
                Spacer(minLength: 4)
                when
                chevron
            }
        }
    }

    @ViewBuilder
    private var star: some View {
        if bundle.importantCount > 0 {
            Image(systemName: "star.fill")
                .imageScale(.small)
                .theoFont(.caption)
                .foregroundStyle(Tint.mailImportant)
        }
    }

    /// "PayPal, 3 mails, 1 important, collapsed. Newest: Payment received".
    private func spokenLabel(newest: MailEntry?) -> String {
        var parts = [bundle.name, MailPageText.mails(bundle.entries.count)]
        if bundle.importantCount > 0 { parts.append(String(bundle.importantCount) + " important") }
        parts.append(isExpanded ? "expanded" : "collapsed")
        var label = parts.joined(separator: ", ")
        if let newest { label += ". Newest: " + MailEntryText.subject(newest) }
        return label
    }
}
