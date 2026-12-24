import SwiftUI
import TheoCore

/// The mail Theo read: what matters on top as cards, the rest as rows, Theo's questions and the
/// tasks he suggests. Read-only: Theo never deletes, moves or marks anything in a mailbox.
struct MailPage: View {
    /// Behind another iPhone tab the page stays alive: it checks for mail only while in front.
    let isActive: Bool

    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
    @State private var showsOther = false
    @State private var showsIgnored = false
    /// "mail on screen" for the screenshots, once.
    @State private var noted = false
    /// When the page last came to the front: switching to the Mail tab reports it twice (the
    /// page appears and `isActive` changes), and that's one check.
    @State private var cameToFrontAt: Date?

    /// Screenshots (-TheoMailEmpty, or -TheoScreen mail-empty): the demo shown as before any
    /// account was added.
    static let showsEmptyDemo: Bool = {
        let args = ProcessInfo.processInfo.arguments
        return args.contains("-TheoMailEmpty") || args.contains("mail-empty")
    }()

    var body: some View {
        let mail = app.mail
        let empty = Self.showsEmptyDemo && mail.isDemo
        let sections = empty ? MailSectionsResult() : mail.sections
        let need: MailSetupNeed? = empty ? .account : mail.needsSetup
        ScrollView {
            // Lazy, also the sections inside: over two weeks there are often 200 mails, and only
            // the rows on screen need to exist (each rebuilds whenever new mail comes in).
            LazyVStack(alignment: .leading, spacing: 18) {
                // Without an account there's no mail to show or put into groups yet.
                if !empty && need != .account {
                    MailStatusHeader(openMailSettings: openMailSettings)
                    MailGroupChips()
                }
                if need == .account && sections.all.isEmpty {
                    EmptyHint(symbol: "envelope.open", title: "Mail, sorted by Theo",
                              message: "Theo reads your mailboxes, puts what matters on top and suggests tasks. He never deletes, moves or marks a mail.",
                              buddy: .neutral)
                }
                if let need {
                    MailSetupCard(need: need)
                }
                if !empty {
                    MailAskCards()
                }
                MailSectionList(sections: sections, showsOther: $showsOther, showsIgnored: $showsIgnored)
                if need != .account && sections.all.isEmpty {
                    calmHint
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        #if os(iOS)
        .refreshable { await app.mail.refreshFromPull() }
        #endif
        .theoPageBackground()
        .navigationTitle("Mail")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                refreshButton
            }
            ToolbarItem(placement: .primaryAction) {
                pageMenu
            }
        }
        .onAppear { cameToFront() }
        // What was on the page when the owner left it no longer counts as new in the sidebar.
        .onDisappear { app.mail.markSeen() }
        .onChange(of: isActive) { _, active in
            if active {
                cameToFront()
            } else {
                app.mail.markSeen()
            }
        }
        .task(id: sections.all.count) {
            noteOnScreen(hasMail: !sections.all.isEmpty || empty)
        }
        .task {
            // Nothing to wait for (a first run): the page is what it is after a moment.
            try? await Task.sleep(for: .seconds(4))
            noteOnScreen(hasMail: true)
        }
    }

    /// "Inbox looks calm": nothing new, or nothing from the chosen group.
    @ViewBuilder
    private var calmHint: some View {
        let mail = app.mail
        if let id = mail.selectedGroupID, let group = mail.settings.liveGroups.first(where: { $0.id == id }), group.members.isEmpty {
            // A group is made with a name only: say so, not "no mail came".
            EmptyHint(symbol: "person.2", title: group.name + " has no one yet",
                      message: "Add the addresses (or @domain) whose mail belongs here, or open a mail and use Add Sender to Group.",
                      buddy: .neutral)
            Button("Add Senders…") { app.showMailGroups = true }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)
        } else if let id = mail.selectedGroupID, let group = mail.settings.liveGroups.first(where: { $0.id == id }) {
            EmptyHint(symbol: "person.2", title: "Nothing from " + group.name,
                      message: "No recent mail from anyone in this group. Pick All to see everything.",
                      buddy: .resting)
        } else if mail.phase == .idle {
            EmptyHint(symbol: "tray", title: "Inbox looks calm", message: Self.calmMessage, buddy: .happy)
        }
    }

    private static var calmMessage: String {
        #if os(macOS)
        "Nothing new right now. Press ⌘R to check again."
        #else
        "Nothing new right now. Pull down to check again."
        #endif
    }

    private var refreshButton: some View {
        Button {
            Task { await app.mail.refresh() }
        } label: {
            Label("Check Mail", systemImage: "arrow.clockwise")
        }
        .keyboardShortcut("r", modifiers: .command)
        .disabled(app.mail.phase != .idle || !isActive)
        .help("Check Mail (⌘R)")
    }

    private var pageMenu: some View {
        Menu {
            Button {
                app.showMailGroups = true
            } label: {
                Label("Mail Groups…", systemImage: "person.2")
            }
            Button {
                app.showMailRules = true
            } label: {
                Label("Rules…", systemImage: "line.3.horizontal.decrease.circle")
            }
            Button {
                app.showMailInstructions = true
            } label: {
                Label("What Matters to Me…", systemImage: "text.quote")
            }
            Divider()
            Button(action: openMailSettings) {
                Label("Mail Settings…", systemImage: "gearshape")
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    private func openMailSettings() {
        app.requestConnections(section: SettingsView.mailSectionID)
        #if os(macOS)
        openSettings()
        #endif
    }

    /// The page came to the front: check if it's time (every time when the owner chose
    /// "Only when I open Mail").
    private func cameToFront() {
        guard isActive, !Self.showsEmptyDemo else { return }
        app.mail.markSeen()
        let now = Date()
        if let cameToFrontAt, now.timeIntervalSince(cameToFrontAt) < 2 { return }
        cameToFrontAt = now
        if app.mail.settings.interval == .onOpen {
            // Not a second run over one still going.
            guard app.mail.phase == .idle else { return }
            Task { await app.mail.refresh() }
        } else {
            app.mail.refreshIfDue()
        }
    }

    private func noteOnScreen(hasMail: Bool) {
        guard hasMail, !noted, isActive else { return }
        noted = true
        ShotLog.note("mail on screen")
    }
}

/// "Updated 10:42" or what Theo is doing, and what went wrong (Claude, an account's login).
struct MailStatusHeader: View {
    let openMailSettings: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        let mail = app.mail
        let problems = accountProblems
        VStack(alignment: .leading, spacing: 6) {
            if let status = MailLook.status(phase: mail.phase, lastFetch: mail.lastFetch) {
                HStack(spacing: 6) {
                    if mail.phase != .idle {
                        ProgressView().controlSize(.small)
                    }
                    Text(verbatim: status)
                }
                .theoFont(.subheadline)
                .foregroundStyle(.secondary)
            }
            if let problem = mail.problem {
                MailProblemLine(text: problem)
            }
            ForEach(problems, id: \.self) { line in
                MailProblemLine(text: line, action: openMailSettings)
            }
        }
    }

    /// "GMX: wrong password", one line per account, in the account list's order.
    private var accountProblems: [String] {
        let mail = app.mail
        return mail.settings.liveAccounts.compactMap { account in
            guard let problem = mail.accountProblems[account.id] else { return nil }
            return account.label + ": " + problem
        }
    }
}

/// All · Nachhilfe · Arbeit · ＋: choosing a group shows only mail from its senders.
struct MailGroupChips: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let mail = app.mail
        let groups = mail.settings.liveGroups
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChipButton(title: "All", isOn: mail.selectedGroupID == nil, emphasized: false) {
                    select(nil)
                }
                ForEach(groups) { group in
                    ChipButton(title: group.name, symbol: "person.2.fill", color: Tint.mail, isOn: mail.selectedGroupID == group.id) {
                        select(group.id)
                    }
                }
                if groups.isEmpty {
                    ChipButton(title: "New Group", symbol: "plus", color: Tint.mail, isOn: false) {
                        app.showMailGroups = true
                    }
                } else {
                    Button {
                        app.showMailGroups = true
                    } label: {
                        Image(systemName: "plus")
                            .theoFont(.subheadline, weight: .semibold)
                            .foregroundStyle(Tint.mailInk)
                            .frame(width: 32, height: 30)
                            .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.09)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Mail Groups")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func select(_ id: String?) {
        Motion.animate(Motion.list) {
            app.mail.selectedGroupID = id
        }
    }
}

/// The mail by section: Important as cards, Normal and the mail not sorted yet as rows, Other
/// folded away with its count, Ignored only as a line at the end.
struct MailSectionList: View {
    let sections: MailSectionsResult
    @Binding var showsOther: Bool
    @Binding var showsIgnored: Bool

    var body: some View {
        if !sections.important.isEmpty {
            LazyVStack(alignment: .leading, spacing: 10) {
                heading("Important", symbol: "star.fill", color: Tint.mailImportant, count: sections.important.count)
                ForEach(sections.important) { entry in
                    MailEntryCard(entry: entry)
                }
            }
        }
        if !sections.normal.isEmpty {
            rows("Normal", symbol: "envelope.fill", color: Tint.mail, entries: sections.normal)
        }
        if !sections.unsorted.isEmpty {
            rows("Not Sorted Yet", symbol: "tray.full.fill", color: .secondary, entries: sections.unsorted)
        }
        if !sections.other.isEmpty {
            otherSection
        }
        if !sections.ignored.isEmpty {
            ignoredSection
        }
    }

    private func heading(_ title: String, symbol: String, color: Color, count: Int) -> some View {
        SectionHeading(title, symbol: symbol, color: color) {
            Text(verbatim: String(count))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private func rows(_ title: String, symbol: String, color: Color, entries: [MailEntry]) -> some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            heading(title, symbol: symbol, color: color, count: entries.count)
            ForEach(entries) { entry in
                MailEntryRow(entry: entry)
            }
        }
    }

    /// "Other · 23" and who they're from, opened on a tap.
    private var otherSection: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            Button {
                Motion.animate(Motion.list) { showsOther.toggle() }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    heading("Other", symbol: "tray.fill", color: .secondary, count: sections.other.count)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .theoFont(.footnote, weight: .semibold)
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(showsOther ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showsOther ? "Shown" : "Hidden")
            if showsOther {
                ForEach(sections.other) { entry in
                    MailEntryRow(entry: entry)
                }
            } else {
                Text(verbatim: Self.senders(of: sections.other))
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    /// "5 ignored · Show", and the ignored mail once shown.
    private var ignoredSection: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(verbatim: String(sections.ignored.count) + " ignored")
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
            if showsIgnored {
                ForEach(sections.ignored) { entry in
                    MailEntryRow(entry: entry)
                }
            }
        }
        .padding(.top, 4)
    }

    /// "From news@example.com, Shop, Example Bank …": the first few senders of the folded mail.
    static func senders(of entries: [MailEntry]) -> String {
        var names: [String] = []
        for entry in entries {
            let name = MailEntryText.sender(entry)
            if !names.contains(name) { names.append(name) }
            if names.count == 3 { break }
        }
        let more = Set(entries.map { MailEntryText.sender($0) }).count > names.count ? " …" : ""
        return "From " + names.joined(separator: ", ") + more
    }
}
