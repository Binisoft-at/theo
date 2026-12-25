import SwiftUI
import TheoCore

/// The mail Theo read, as pages: Important first (what needs the owner, with summaries, why and
/// suggested tasks), then one page per topic (Direct, Planning, Finance, Orders, Info,
/// Promotions), each bundled by sender. Swipe between them, or tap the names on top (on the Mac
/// click them, or ⌃⌘← and ⌃⌘→). Above them: what Theo is doing, and the owner's address groups.
/// Read-only: Theo never deletes, moves or marks anything in a mailbox.
struct MailPage: View {
    /// Behind another iPhone tab the page stays alive: it checks for mail only while in front.
    let isActive: Bool

    @Environment(AppModel.self) private var app
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif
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
        let pages = empty ? MailPagesResult() : mail.pages
        let need: MailSetupNeed? = empty ? .account : mail.needsSetup
        // Without an account there's no mail to show, sort or put into groups yet.
        let showsHeader = !empty && need != .account
        let ids = pages.pageIDs
        let shown: MailPageID = ids.contains(mail.shownPage) ? mail.shownPage : .important
        VStack(spacing: 0) {
            if showsHeader {
                MailPageHeader(pages: pages, importantCount: sections.importantCount, shown: shown,
                               openMailSettings: openMailSettings, select: select)
            }
            MailPager(ids: ids, shown: shown, select: { id in app.mail.selectPage(id) }) { id in
                page(id, pages: pages, sections: sections, need: need, empty: empty)
            }
            // Another group's pages start afresh: bundles closed, each page at its top.
            .id(mail.selectedGroup?.id ?? "")
        }
        .theoPageBackground()
        .navigationTitle("Mail")
        #if os(iOS)
        // The header stays put above the pages: a large title that never folds away would only
        // take room from them.
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                refreshButton
            }
            ToolbarItem(placement: .primaryAction) {
                pageMenu
            }
        }
        #if os(iOS)
        // ⌃⌘← and ⌃⌘→ with an iPad's keyboard (the Mac has them on the arrows beside the names).
        .background {
            if showsHeader {
                HStack {
                    MailPageStepButton(back: true, target: step(-1, ids: ids, from: shown), select: select)
                    MailPageStepButton(back: false, target: step(1, ids: ids, from: shown), select: select)
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
                .disabled(!isActive)
            }
        }
        #endif
        .sensoryFeedback(.selection, trigger: shown)
        // The chosen page went away (another group chosen, its last mail moved or ignored): the
        // page shown becomes the choice, so it doesn't jump back by itself when such mail comes.
        .onChange(of: ids) { old, new in
            let chosen = app.mail.selectedPage
            if old.contains(chosen) && !new.contains(chosen) { app.mail.selectPage(.important) }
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

    @ViewBuilder
    private func page(_ id: MailPageID, pages: MailPagesResult, sections: MailSectionsResult, need: MailSetupNeed?,
                      empty: Bool) -> some View {
        switch id {
        case .important:
            MailImportantPage(pages: pages, sections: sections, need: need, empty: empty)
        case .topic(let topic):
            if let topicPage = pages.page(topic) {
                MailTopicPageView(page: topicPage)
            } else {
                // Gone this moment (its last mail moved or was ignored): the pager moves on.
                Color.clear
            }
        }
    }

    /// A tab tapped, ⌃⌘← or ⌃⌘→: the pages glide there (with Reduce Motion they're simply there).
    private func select(_ id: MailPageID) {
        if Motion.reduceMotion {
            app.mail.selectPage(id)
        } else {
            Motion.animate(Motion.layout) { app.mail.selectPage(id) }
        }
    }

    /// The page before (-1) or after (1) the one shown; nil at either end.
    private func step(_ delta: Int, ids: [MailPageID], from shown: MailPageID) -> MailPageID? {
        guard let index = ids.firstIndex(of: shown) else { return nil }
        let next = index + delta
        return ids.indices.contains(next) ? ids[next] : nil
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
                app.openMailGroups(adding: nil)
            } label: {
                Label("Mail Groups…", systemImage: "at")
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

// MARK: - Pages

/// The pages side by side, one screen wide each, swiped like a book's pages. The page shown
/// follows the tabs and the tabs follow a swipe: both read and set the same choice.
struct MailPager<Page: View>: View {
    let ids: [MailPageID]
    let shown: MailPageID
    let select: (MailPageID) -> Void
    private let page: (MailPageID) -> Page

    init(ids: [MailPageID], shown: MailPageID, select: @escaping (MailPageID) -> Void,
         @ViewBuilder page: @escaping (MailPageID) -> Page) {
        self.ids = ids
        self.shown = shown
        self.select = select
        self.page = page
    }

    var body: some View {
        let position = Binding<MailPageID?>(
            get: { shown },
            set: { id in
                if let id, id != shown { select(id) }
            }
        )
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(ids, id: \.self) { id in
                    page(id)
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: position)
        .scrollIndicators(.never)
        // One page only: nothing to swipe to, so no rubber band either.
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }
}

// MARK: - Header

/// Above the pages, not scrolling with them: what Theo is doing (and what went wrong), the
/// owner's address groups, and the names of the pages.
struct MailPageHeader: View {
    let pages: MailPagesResult
    let importantCount: Int
    let shown: MailPageID
    let openMailSettings: () -> Void
    let select: (MailPageID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            MailStatusHeader(openMailSettings: openMailSettings)
                .padding(.horizontal, Space.l + Space.xs)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            // Like a tab bar, the names stop growing at the largest standard size, so with the
            // largest text the header doesn't take the whole screen from the pages: touch and
            // hold a name to see it large.
            MailGroupChips()
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            MailPageSelector(pages: pages, importantCount: importantCount, shown: shown, select: select)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.top, Space.xs)
        .padding(.bottom, Space.s)
        .frame(maxWidth: 900, alignment: .leading)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.hairline)
                .frame(height: 1)
        }
    }
}

/// "Updated 10:42" or what Theo is doing, and what went wrong (Claude, an account's login), in
/// a few lines at most: a long problem opens the place to fix it, where it is in full.
struct MailStatusHeader: View {
    let openMailSettings: () -> Void

    @Environment(AppModel.self) private var app

    var body: some View {
        let mail = app.mail
        let problems = accountProblems
        VStack(alignment: .leading, spacing: 4) {
            if let status = MailLook.status(phase: mail.phase, lastFetch: mail.lastFetch) {
                HStack(spacing: 6) {
                    if mail.phase != .idle {
                        ProgressView().controlSize(.small)
                    }
                    Text(verbatim: status)
                        .lineLimit(1)
                }
                .theoFont(.footnote)
                .foregroundStyle(.secondary)
            }
            if let problem = mail.problem {
                MailProblemLine(text: problem)
                    .lineLimit(3)
            }
            ForEach(problems, id: \.self) { line in
                MailProblemLine(text: line, action: openMailSettings)
                    .lineLimit(2)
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

/// All · Tutoring · Work · ＋: a group is a set of the owner's own addresses, and choosing it shows
/// only the mail that came to them, on every page.
struct MailGroupChips: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let mail = app.mail
        let groups = mail.settings.liveGroups
        let chosen = mail.selectedGroup?.id
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChipButton(title: "All", isOn: chosen == nil, emphasized: false) {
                    select(nil)
                }
                ForEach(groups) { group in
                    ChipButton(title: group.name, symbol: "at", color: Tint.mail, isOn: chosen == group.id) {
                        select(group.id)
                    }
                    .accessibilityHint("Shows only mail sent to this group's addresses")
                }
                if groups.isEmpty {
                    ChipButton(title: "New Group", symbol: "plus", color: Tint.mail, isOn: false) {
                        app.openMailGroups(adding: nil)
                    }
                    .accessibilityHint("Groups some of your own addresses, to see only the mail sent to them")
                } else {
                    Button {
                        app.openMailGroups(adding: nil)
                    } label: {
                        Image(systemName: "plus")
                            .theoFont(.subheadline, weight: .semibold)
                            .foregroundStyle(Tint.mailInk)
                            .frame(width: 32, height: 30)
                            .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.09)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Mail Groups")
                    .accessibilityLabel("Mail Groups")
                }
            }
            .padding(.vertical, 2)
        }
        .contentMargins(.horizontal, Space.l, for: .scrollContent)
    }

    private func select(_ id: String?) {
        Motion.animate(Motion.list) {
            app.mail.selectedGroupID = id
        }
    }
}

/// The pages' names: "★ Important 2", "Direct 3", "Finance 5"… on a quiet track, the page shown
/// filled in the mail colour, the fill gliding from name to name. It scrolls when the names
/// don't fit (large text, a narrow window) and keeps the page shown in view. On the Mac ‹ and ›
/// beside it step through the pages (⌃⌘← and ⌃⌘→), as a mouse wheel can't scroll sideways.
struct MailPageSelector: View {
    let pages: MailPagesResult
    let importantCount: Int
    let shown: MailPageID
    let select: (MailPageID) -> Void

    @Environment(\.self) private var environment
    /// Where the fill glides between the names.
    @Namespace private var selection

    var body: some View {
        let ids = pages.pageIDs
        #if os(macOS)
        HStack(spacing: 0) {
            MailPageStepButton(back: true, target: step(-1, ids: ids), select: select)
            strip(ids)
            MailPageStepButton(back: false, target: step(1, ids: ids), select: select)
        }
        .padding(.horizontal, Space.s)
        #else
        strip(ids)
        #endif
    }

    private func strip(_ ids: [MailPageID]) -> some View {
        // The mail colour's deeper ink (bright cyan in dark mode), so the name on it stays easy
        // to read in white (dark on the bright cyan).
        let onFill = Tint.mailInk.onFillForeground(in: environment)
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Array(ids.enumerated()), id: \.element) { index, id in
                        tab(id, number: index + 1, of: ids.count, onFill: onFill)
                            .matchedGeometryEffect(id: id, in: selection)
                            .id(id)
                    }
                }
                .padding(3)
                .background {
                    ZStack {
                        Capsule(style: .continuous)
                            .fill(Color.secondary.opacity(0.08))
                        Capsule(style: .continuous)
                            .fill(Tint.mailInk.gradient)
                            .matchedGeometryEffect(id: shown, in: selection, isSource: false)
                            .animation(Motion.resolved(Motion.layout), value: shown)
                    }
                }
                .padding(.vertical, 1)
            }
            #if os(iOS)
            .contentMargins(.horizontal, Space.l, for: .scrollContent)
            #endif
            .onAppear { proxy.scrollTo(shown, anchor: .center) }
            .onChange(of: shown) { _, id in
                Motion.animate(Motion.layout) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func tab(_ id: MailPageID, number: Int, of total: Int, onFill: Color) -> some View {
        let isOn = id == shown
        let title: String
        let symbol: String
        let count: Int
        let spokenCount: String
        switch id {
        case .important:
            title = "Important"
            symbol = "star.fill"
            count = importantCount
            spokenCount = count == 0 ? "nothing new" : (count == 1 ? "1 needs you" : String(count) + " need you")
        case .topic(let topic):
            title = topic.title
            symbol = topic.symbol
            count = pages.page(topic)?.count ?? 0
            spokenCount = MailPageText.mails(count)
        }
        let ink: AnyShapeStyle = isOn ? AnyShapeStyle(onFill) : AnyShapeStyle(HierarchicalShapeStyle.secondary)
        return Button {
            select(id)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .imageScale(.small)
                Text(title)
                if count > 0 {
                    Text(verbatim: String(count))
                        .monospacedDigit()
                        .opacity(isOn ? 0.85 : 0.7)
                }
            }
            .theoFont(.subheadline, weight: .semibold)
            .lineLimit(1)
            .foregroundStyle(ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(Text(verbatim: title + ", " + spokenCount + ", page " + String(number) + " of " + String(total)))
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: symbol)
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func step(_ delta: Int, ids: [MailPageID]) -> MailPageID? {
        guard let index = ids.firstIndex(of: shown) else { return nil }
        let next = index + delta
        return ids.indices.contains(next) ? ids[next] : nil
    }
}

/// The page before or after (⌃⌘← and ⌃⌘→): on the Mac a ‹ or › beside the names, dimmed at
/// either end; on iPad only the keys (the button is invisible).
struct MailPageStepButton: View {
    let back: Bool
    /// The page it goes to; nil at that end.
    let target: MailPageID?
    let select: (MailPageID) -> Void

    var body: some View {
        let label = back ? "Previous Page" : "Next Page"
        Button {
            if let target { select(target) }
        } label: {
            Label(label, systemImage: back ? "chevron.left" : "chevron.right")
                .labelStyle(.iconOnly)
                .theoFont(.body, weight: .semibold)
                .frame(width: 24, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .keyboardShortcut(back ? KeyEquivalent.leftArrow : KeyEquivalent.rightArrow, modifiers: [.command, .control])
        .disabled(target == nil)
        .opacity(target == nil ? 0.3 : 1)
        .help(back ? "Previous page (⌃⌘←)" : "Next page (⌃⌘→)")
    }
}
