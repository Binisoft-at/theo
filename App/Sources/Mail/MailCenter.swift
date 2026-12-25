import Foundation
import Observation
import SwiftUI
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum MailPhase: Equatable {
    case idle
    case fetching(accounts: Int)
    case analyzing(done: Int, total: Int)
}

/// What the Mail page still needs before it can sort mail, in the order the owner sets it up.
enum MailSetupNeed: Equatable {
    case account, claudeKey, model
}

/// The ways to answer a mail (Respond).
enum MailRespond: Hashable {
    case openInGmail, openWebmail, reply

    var title: String {
        switch self {
        case .openInGmail: "Open in Gmail"
        case .openWebmail: "Open Webmail"
        case .reply: "Reply"
        }
    }

    var symbol: String {
        switch self {
        case .openInGmail: "envelope.open"
        case .openWebmail: "safari"
        case .reply: "arrowshape.turn.up.left"
        }
    }
}

/// Why Settings' "Check" didn't work, in the owner's words.
struct MailCheckFailure: Error, Equatable {
    let message: String
}

/// The Mail page's model: the mailboxes (settings synced through iCloud, passwords in the
/// Keychain), the mails fetched on this device, what Claude made of them, what the owner decided
/// and taught, and the runs that fetch and sort.
///
/// Synced through iCloud's key-value store, one JSON string per list (`MailCloudKeys`), merged
/// item by item on every read and before every write: the settings, rules, memory, decisions,
/// analyses (so a second device doesn't pay for them again) and questions. On this device only
/// (Application Support/Theo/Mail): the mails themselves and the token counts.
///
/// Inert (the tour's practice page, the in-memory fallback): empty, and nothing works. Demo:
/// made-up mail, every action works in memory, nothing is read or written anywhere.
@MainActor
@Observable
final class MailCenter {
    // MARK: State

    private(set) var settings = MailSettings.empty
    /// Live rules, oldest first.
    private(set) var rules: [MailRule] = []
    /// Live memory, newest first.
    private(set) var memory: [MailMemoryItem] = []
    /// The cached mails, newest first.
    private(set) var messages: [MailMessage] = []
    /// Live analyses by mail key.
    private(set) var analyses: [String: MailAnalysis] = [:]
    /// Live decisions by mail key.
    private(set) var decisions: [String: MailDecision] = [:]
    /// Open questions, at most two, oldest first.
    private(set) var questions: [MailQuestion] = []
    /// "Theo noticed", at most two.
    private(set) var notices: [MailNotice] = []
    private(set) var phase = MailPhase.idle
    /// What stopped the last run (Claude, or no model chosen), for the status line.
    private(set) var problem: String?
    /// Account id → what went wrong with that mailbox in the last fetch.
    private(set) var accountProblems: [String: String] = [:]
    private(set) var lastFetch: Date?
    private(set) var hasClaudeKey = false
    /// "…AbCd": the key's last four characters, nil without a key.
    private(set) var claudeKeyHint: String?
    /// The models the key can use, as last loaded, newest first.
    private(set) var models: [ClaudeModel] = []
    private(set) var usage = ClaudeUsage()
    private(set) var isDemo = false
    /// The page's group filter (this device only); nil shows all. A group is a set of the
    /// owner's own addresses: choosing it shows only mail that came to them.
    var selectedGroupID: String?
    /// The Mail page's page (Important or a topic), remembered on this device (`selectPage`).
    /// A topic page without mail shows Important instead (`shownPage`).
    private(set) var selectedPage = MailPageID.important
    /// When the owner last looked at the Mail page (this device only): important mails sorted
    /// before then no longer count in the sidebar.
    private(set) var seenUntil = Date.distantPast

    /// Accounts with a stored password, so Settings can show which still need one.
    private var storedPasswords: Set<String> = []

    // MARK: Limits

    /// Mails kept on the device: the last 14 days, at most 500.
    static let cacheDays: TimeInterval = 14
    static let cacheLimit = 500
    /// New mails kept per account and fetch.
    static let fetchLimit = 80
    /// Mails sent to Claude per automatic run; the rest waits for the next one. A run the owner
    /// started (Check Mail, pull down, opening Mail when it's set to "Only when I open Mail",
    /// finishing the setup) sorts them all.
    static let mailsPerRun = 48
    /// Only the newest mails are sent at all. With at most 300 analyses kept (dropped oldest
    /// first), a larger window could drop an analysis that is still needed, send the mail again
    /// and drop another one: paying for the same mail over and over.
    static let analysisWindow = 150
    /// The shortest time between two automatic fetches.
    static let fetchFloor: TimeInterval = 10 * 60
    /// How long a device's hold on sorting lasts without being renewed: longer than one request
    /// can take, so it never runs out while a batch is on its way.
    private static var leaseSeconds: TimeInterval { ClaudeClient.messagesTimeout + 60 }
    /// Unreadable answers in a row before sorting pauses: more than isolating two bad mails of
    /// one batch takes (10 requests in a row), so only a lasting problem gets there.
    private static let unreadableLimit = 12
    // The owner's own words per platform: on iPhone and iPad "Check Mail" is only an icon in the
    // toolbar (pulling down does the same), and "Settings" alone could mean Theo's or the system's.
    #if os(macOS)
    static let unreadableProblem = "Claude's answers couldn't be read, so sorting has stopped for now. Press Check Mail (⌘R) to try again."
    /// What a mailbox shows while this device has no password for it.
    static let noPasswordText = "No password on this device yet. It comes from your other devices through iCloud Keychain (System Settings → your name → iCloud → Passwords must be on), or type it in Theo's Settings → Connections → Mail."
    /// The same in the account's own row in Settings, which opens the account.
    static let noPasswordRowText = "No password on this device yet: click to type it, or wait for iCloud Keychain to bring it from your other devices."
    /// Added to the message of a password the server turned down: the clock leaves it alone.
    static let refusedPasswordNote = " Theo tries again when you press Check Mail (⌘R) or type a new password."
    /// Added to the message of any other refusal: the clock tries again after `refusalRetry`.
    static let refusedLaterNote = " Theo tries again in a few hours, or when you press Check Mail (⌘R)."
    #else
    static let unreadableProblem = "Claude's answers couldn't be read, so sorting has stopped for now. Pull down on Mail to try again."
    /// What a mailbox shows while this device has no password for it.
    static let noPasswordText = "No password on this device yet. It comes from your other devices through iCloud Keychain (in the Settings app: your name → iCloud → Passwords must be on), or type it in Theo's Settings → Connections → Mail."
    /// The same in the account's own row in Settings, which opens the account.
    static let noPasswordRowText = "No password on this device yet: tap to type it, or wait for iCloud Keychain to bring it from your other devices."
    /// Added to the message of a password the server turned down: the clock leaves it alone.
    static let refusedPasswordNote = " Theo tries again when you pull down on Mail or type a new password."
    /// Added to the message of any other refusal: the clock tries again after `refusalRetry`.
    static let refusedLaterNote = " Theo tries again in a few hours, or when you pull down on Mail."
    #endif
    private static let day: TimeInterval = 86_400
    /// How long the clock leaves a refusal that doesn't say the password is wrong.
    private static let refusalRetry: TimeInterval = 3 * 3600
    /// As long as the live copies it cancels can last: a device away that long brings nothing back.
    private static let tombstoneAge: TimeInterval = 45 * day
    /// Tombstones of what never ages out (accounts, groups, rules, Tell Theo notes): a device away longer than
    /// this would bring the item back.
    private static let foreverTombstoneAge: TimeInterval = 400 * day
    private static let keepAge: TimeInterval = 45 * day
    private static let dismissedKey = "mail.dismissedNotices"
    private static let seenKey = "mail.seenUntil"
    private static let modelsKey = "mail.models"
    private static let pageKey = "mail.page"
    private static let topicAskedKey = "mail.topicAsked"

    // MARK: Internals

    private let inert: Bool
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false
    /// The synced lists with their tombstones: what is merged and written. The published
    /// properties above are their live parts.
    @ObservationIgnored private var allRules: [MailRule] = []
    @ObservationIgnored private var allMemory: [MailMemoryItem] = []
    @ObservationIgnored private var allDecisions: [MailDecision] = []
    @ObservationIgnored private var allAnalyses: [MailAnalysis] = []
    @ObservationIgnored private var allQuestions: [MailQuestion] = []
    @ObservationIgnored private var cursors: [String: MailCacheFile.Cursor] = [:]
    @ObservationIgnored private var dismissed: Set<String> = []
    /// The memory item of the latest discard per mail, for the "Why?" chip that follows it.
    @ObservationIgnored private var lastDiscard: [String: String] = [:]
    /// Bumped with every change the sections are built from.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var built: [String: (revision: Int, result: MailSectionsResult)] = [:]
    @ObservationIgnored private var builtPages: [String: (revision: Int, result: MailPagesResult)] = [:]
    @ObservationIgnored private var builtWindow: (revision: Int, keys: Set<String>)?
    /// Mails this device already asked Claude about once more for their topic (sorted by 1.25):
    /// never twice, whatever an older version on another device writes back.
    @ObservationIgnored private var askedForTopic: Set<String> = []
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var loaded = false
    /// What asks for a fetch: the Mail page appearing, or launch, coming to the front and the
    /// clocks (per the interval).
    private enum Trigger {
        case page, interval
    }

    /// A trigger that came before the cache was read; tried once it is.
    @ObservationIgnored private var triggerWhenLoaded: Trigger?
    @ObservationIgnored private var running: Task<Void, Never>?
    /// The owner asked for everything (pull down) while an automatic run went: a full run follows it.
    @ObservationIgnored private var wantsEverything = false
    /// The run going sorts everything waiting (the owner's own, or the one that follows a pull).
    @ObservationIgnored private var runningEverything = false
    /// The last automatic or manual try, failed ones too: a wrong password isn't tried every minute.
    @ObservationIgnored private var lastAttempt: Date?
    /// The models list is loaded once per launch when the chosen model isn't in it.
    @ObservationIgnored private var triedModels = false
    /// A login the server refused: its `loginHash`, and when the clock may try it again (nil:
    /// only once the owner asks or the login changes; see `IMAPFailure.triedAgainLater`).
    private struct Refusal {
        var login: String
        var retryAfter: Date?
    }

    /// Per account: the login the server refused. The clock doesn't try a refused password
    /// again: many failed logins can get the account locked, also for the owner's other mail
    /// apps. Check Mail does; a new password (typed, or from iCloud Keychain) or changed login
    /// fields (server, port, user name) hash differently.
    @ObservationIgnored private var refusedPasswords: [String: Refusal] = [:]
    /// Unreadable answers in a row, and whether that stopped sorting until the owner checks mail
    /// himself (or Theo starts again): every answer failing alike points at a lasting problem, and
    /// splitting each batch down to single mails would pay for some 30 requests per 8 mails.
    @ObservationIgnored private var unreadableInARow = 0
    @ObservationIgnored private var unreadablePause = false

    init(inert: Bool) {
        self.inert = inert
        self.isDemo = Persistence.isDemo && !inert
    }

    /// Nothing is read, written or fetched: no iCloud, no Keychain, no network.
    private var persists: Bool { !inert && !isDemo }

    /// Loads what this device has (or the demo), and listens for the other devices' changes.
    /// Never fetches by itself: the Mail page calls `refreshIfDue()`, launch, coming to the
    /// front and the clocks call `refreshPerInterval()`.
    func start(app: AppModel) {
        guard !inert, !started else { return }
        started = true
        self.app = app
        if isDemo {
            loadDemo()
            return
        }
        dismissed = Set(UserDefaults.standard.stringArray(forKey: Self.dismissedKey) ?? [])
        if let date = UserDefaults.standard.object(forKey: Self.seenKey) as? Date { seenUntil = date }
        if let raw = UserDefaults.standard.string(forKey: Self.pageKey), let page = MailPageID(rawValue: raw) { selectedPage = page }
        askedForTopic = Set(UserDefaults.standard.stringArray(forKey: Self.topicAskedKey) ?? [])
        if let data = UserDefaults.standard.data(forKey: Self.modelsKey),
           let list = try? JSONDecoder().decode([ClaudeModel].self, from: data) {
            models = ClaudeModel.sorted(list)
        }
        let cloud = NSUbiquitousKeyValueStore.default
        observers.append(NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                                object: cloud, queue: .main) { [weak self] note in
            // Only the mail lists: focus logs, calendar answers and settings come this way too.
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            let mailKeys = keys.map { Set($0.filter { $0.hasPrefix("mail.") }) }
            if let mailKeys, mailKeys.isEmpty { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                self.pull(mailKeys)
            }
        })
        // The lists and the files are read after launch, not during it.
        loading = Task { @MainActor [weak self] in
            guard let self else { return }
            NSUbiquitousKeyValueStore.default.synchronize()
            self.pull(nil)
            let ids = self.settings.accounts.map(\.id)
            let startup = await Task.detached(priority: .utility) { MailStartup.load(accountIDs: ids) }.value
            self.apply(startup)
        }
    }

    private func apply(_ startup: MailStartup) {
        cursors = startup.cache.cursors
        lastFetch = startup.cache.lastFetch
        setMessages(startup.cache.messages)
        if let saved = startup.usage { usage = saved.current(now: Date(), calendar: .current) }
        hasClaudeKey = startup.keyHint != nil
        claudeKeyHint = startup.keyHint
        storedPasswords = startup.passwords
        loaded = true
        if let trigger = triggerWhenLoaded {
            triggerWhenLoaded = nil
            refreshWhenDue(trigger)
        }
    }

    // MARK: - Derived

    /// The page's sections for the chosen group, built once per change.
    var sections: MailSectionsResult {
        // Every input is read here, also when the answer comes from the cache: that's what makes
        // the page draw again when one of them changes.
        _ = (messages, analyses, decisions, rules, settings)
        return sections(for: selectedGroup)
    }

    /// The chosen group, while it still exists (another device may have deleted it).
    var selectedGroup: MailGroup? {
        selectedGroupID.flatMap { id in settings.liveGroups.first { $0.id == id } }
    }

    /// The page's pages for the chosen group: Important, then one per topic with mail, each
    /// bundled by sender. Built once per change, from `sections`.
    var pages: MailPagesResult {
        let current = sections
        let cacheKey = selectedGroup?.id ?? ""
        if let hit = builtPages[cacheKey], hit.revision == revision { return hit.result }
        let result = MailPagesResult.build(current, sortable: sortWindow)
        builtPages[cacheKey] = (revision: revision, result: result)
        return result
    }

    /// The mails Claude is ever asked about: the newest `analysisWindow`. An older one without an
    /// analysis is never sorted, so it isn't "Not sorted yet" either.
    var sortWindow: Set<String> {
        if let hit = builtWindow, hit.revision == revision { return hit.keys }
        let keys = Set(messages.prefix(Self.analysisWindow).map(\.key))
        builtWindow = (revision: revision, keys: keys)
        return keys
    }

    /// The page on screen: the chosen one, or Important when the chosen topic has no mail (for
    /// the chosen group) right now.
    var shownPage: MailPageID {
        let ids = pages.pageIDs
        return ids.contains(selectedPage) ? selectedPage : .important
    }

    /// Chooses the page (a tab tapped, a swipe, ⌃⌘← or ⌃⌘→) and remembers it on this device.
    func selectPage(_ page: MailPageID) {
        guard page != selectedPage else { return }
        selectedPage = page
        if persists { UserDefaults.standard.set(page.rawValue, forKey: Self.pageKey) }
    }

    /// The owner's own addresses to put into groups: each account's, then the others mail came
    /// to (aliases, forwarded addresses), most frequent first.
    var ownerAddresses: [String] {
        MailOwnerAddresses.known(accounts: settings.liveAccounts, messages: messages)
    }

    /// Important mails not dealt with yet, in every group (the sidebar's count): a suggestion
    /// still open, or sorted since the owner last looked at the page. Looking is enough for an
    /// important mail without a suggestion; moving it out of Important would teach Claude the
    /// opposite.
    var importantCount: Int {
        _ = (messages, analyses, decisions, rules, settings, seenUntil)
        return sections(for: nil).unseenImportantCount(seenUntil: seenUntil)
    }

    /// The owner looked at the Mail page (it came to the front or went away): what is on it now
    /// no longer counts as new.
    func markSeen() {
        guard !inert else { return }
        seenUntil = Date()
        if persists { UserDefaults.standard.set(seenUntil, forKey: Self.seenKey) }
    }

    private func sections(for group: MailGroup?) -> MailSectionsResult {
        let cacheKey = group?.id ?? ""
        if let hit = built[cacheKey], hit.revision == revision { return hit.result }
        // What the owner chose for another account's copy of a mail (on a device that listed only
        // that one) holds for the copy kept here: a suggestion he dealt with isn't offered again.
        let decided = MailMessage.decisionsWithTwins(decisions, messages: messages, accountIDs: settings.accounts.map(\.id))
        var result = MailSections.build(messages: messages, analyses: analyses, decisions: decided, rules: rules,
                                        accounts: settings.accounts, group: group)
        // Only the newest `analysisWindow` mails are ever sent to Claude: an older one without an
        // analysis would stay "Not Sorted Yet" until it leaves the cache.
        let window = sortWindow
        result.unsorted.removeAll { !window.contains($0.message.key) }
        built[cacheKey] = (revision: revision, result: result)
        return result
    }

    /// The chosen model; just its id while the list isn't loaded on this device.
    var chosenModel: ClaudeModel? {
        guard let id = settings.modelID, !id.isEmpty else { return nil }
        return models.first { $0.id == id } ?? ClaudeModel(id: id)
    }

    var needsSetup: MailSetupNeed? {
        if settings.liveAccounts.isEmpty { return .account }
        if !hasClaudeKey { return .claudeKey }
        if chosenModel == nil { return .model }
        return nil
    }

    func account(id: String) -> MailAccount? {
        settings.accounts.first { $0.id == id && !$0.deleted }
    }

    func message(key: String) -> MailMessage? {
        messages.first { $0.key == key }
    }

    func entry(key: String) -> MailEntry? {
        _ = (messages, analyses, decisions, rules, settings)
        return sections(for: nil).all.first { $0.message.key == key }
    }

    func hasPassword(accountID: String) -> Bool {
        storedPasswords.contains(accountID)
    }

    // MARK: - Runs

    /// Fetches every enabled account, then lets Claude sort the new mails: all of them when the
    /// owner asked (`everything`), else at most `mailsPerRun`. A run already going is waited for
    /// instead of starting a second one; when that is an automatic one and the owner asked for
    /// everything, a full run follows it. In demo mode a short pause.
    func refresh(everything: Bool = true) async {
        guard !inert else { return }
        if let running {
            if everything && !runningEverything { wantsEverything = true }
            await running.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            if self.isDemo {
                await self.demoRun()
            } else {
                self.runningEverything = everything
                await self.run(everything: everything)
                // The owner pulled down while the automatic run went: the rest is sorted now,
                // past the per-run limit, another device's hold and the unreadable pause.
                if self.wantsEverything {
                    self.wantsEverything = false
                    self.runningEverything = true
                    await self.run(everything: true)
                }
                self.runningEverything = false
            }
            self.wantsEverything = false
            self.running = nil
        }
        running = task
        await task.value
    }

    /// Pull to refresh: starts a run (or, while an automatic one goes, a full one after it), and
    /// returns once the mail is in. The status line shows the sorting after that, so the spinner
    /// doesn't stay up for minutes.
    func refreshFromPull() async {
        guard !inert else { return }
        Task { @MainActor [weak self] in await self?.refresh() }
        // The run reaches the fetch within a moment. A cancelled pull returns at once (a sleep
        // that throws right away would otherwise spin here).
        try? await Task.sleep(for: .milliseconds(300))
        while case .fetching = phase, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// The Mail page appeared: a fetch when the last try is 10 minutes old, whatever the interval
    /// in Settings ("Only when I open Mail" too). Never while one runs, and not offline.
    func refreshIfDue() {
        refreshWhenDue(.page)
    }

    /// Launch, coming to the front and the clocks: a fetch when the interval in Settings says
    /// it's time (never more often than every 10 minutes). Never with "Only when I open Mail".
    func refreshPerInterval() {
        refreshWhenDue(.interval)
    }

    private func refreshWhenDue(_ trigger: Trigger) {
        guard persists, running == nil else { return }
        guard loaded else {
            // The page's trigger waits less, so it wins over the clock's.
            if triggerWhenLoaded != .page { triggerWhenLoaded = trigger }
            return
        }
        // On a second device the key and the passwords come through iCloud Keychain, often after
        // the settings: look again (before the accounts check, so a Buddy-only device gets its
        // key too), and sort right away when that completed the setup.
        if waitsForKeychain, refreshKeychainState() {
            runSoon()
            return
        }
        guard settings.liveAccounts.contains(where: \.enabled) else { return }
        let wait: TimeInterval
        switch trigger {
        case .page:
            wait = Self.fetchFloor
        case .interval:
            guard let seconds = settings.interval.seconds else { return }
            wait = max(seconds, Self.fetchFloor)
        }
        if let last = lastAttempt ?? lastFetch, Date().timeIntervalSince(last) < wait { return }
        if let app, !app.sync.isOnline { return }
        Task { @MainActor [weak self] in await self?.refresh(everything: false) }
    }

    /// The setup just got complete or was mended (a password, the key, the model): fetch and
    /// sort now, not at the next interval. Closing the Settings sheet doesn't bring the Mail page
    /// to the front again, so nothing else would start it.
    private func runSoon() {
        guard persists, running == nil, settings.liveAccounts.contains(where: \.enabled) else { return }
        Task { @MainActor [weak self] in await self?.refresh() }
    }

    private func demoRun() async {
        phase = .fetching(accounts: settings.liveAccounts.count)
        try? await Task.sleep(for: .milliseconds(600))
        phase = .idle
        lastFetch = Date()
    }

    private func run(everything: Bool) async {
        await loading?.value
        lastAttempt = Date()
        #if os(iOS)
        // The request in flight may finish after Theo leaves the screen (iOS would cut it off,
        // paid for); no new one starts then (see analyseNew).
        let work = BackgroundWork.begin("Theo mail")
        defer { work.end() }
        #endif
        problem = nil
        refreshKeychainState()
        await fetchAll(manual: everything)
        await analyseNew(everything: everything)
        phase = .idle
    }

    // MARK: Fetching

    /// `manual`: the owner asked (Check Mail, pull down, a mended setup): a password the server
    /// refused before is tried again too.
    private func fetchAll(manual: Bool) async {
        let accounts = settings.liveAccounts.filter(\.enabled)
        guard !accounts.isEmpty else { return }
        let now = Date()
        var problems = accountProblems.filter { id, _ in accounts.contains { $0.id == id } }
        var jobs: [MailFetchJob] = []
        for account in accounts {
            guard let password = MailKeychain.password(accountID: account.id) else {
                // No label: the page and the Settings row put the account in front.
                problems[account.id] = Self.noPasswordText
                continue
            }
            // A password the server turned down isn't tried again by the clock (any other refusal
            // only after a few hours); its message stays.
            if !manual, let refusal = refusedPasswords[account.id], refusal.login == Self.loginHash(account, password),
               refusal.retryAfter.map({ now < $0 }) ?? true { continue }
            let cursor = cursors[account.id]
            // The first fetch looks a week back; later ones two weeks, keeping what's newer than the last.
            let days: TimeInterval = cursor == nil ? 7 : Self.cacheDays
            jobs.append(MailFetchJob(account: account, password: password, since: now.addingTimeInterval(-days * Self.day),
                                     afterUID: cursor?.lastUID ?? 0, knownValidity: cursor?.uidValidity, limit: Self.fetchLimit))
        }
        phase = .fetching(accounts: jobs.count)
        var outcomes: [MailFetchOutcome] = []
        if !jobs.isEmpty { outcomes = await IMAPClient.fetchAll(jobs) }
        var byKey: [String: MailMessage] = [:]
        for m in messages { byKey[m.key] = m }
        var fetched = 0
        var anyFetched = false
        for outcome in outcomes {
            guard let account = accounts.first(where: { $0.id == outcome.accountID }) else { continue }
            switch outcome.result {
            case .success(let result):
                for mail in result.mails {
                    let m = MailMessage(fetched: mail, account: account, uidValidity: result.uidValidity, now: now)
                    byKey[m.key] = m
                }
                fetched += result.mails.count
                anyFetched = true
                cursors[account.id] = MailCacheFile.Cursor(uidValidity: result.uidValidity, lastUID: result.highestUID)
                problems[account.id] = nil
                refusedPasswords[account.id] = nil
            case .failure(let failure):
                problems[account.id] = failure.message
                if failure.isLogin, let job = jobs.first(where: { $0.account.id == account.id }) {
                    let later = failure.triedAgainLater
                    refusedPasswords[account.id] = Refusal(login: Self.loginHash(job.account, job.password),
                                                           retryAfter: later ? Date().addingTimeInterval(Self.refusalRetry) : nil)
                    problems[account.id] = failure.message + (later ? Self.refusedLaterNote : Self.refusedPasswordNote)
                }
                print("Theo: mail: \(account.label) failed\(failure.isLogin ? " (login)" : "")")
            }
        }
        accountProblems = problems
        if anyFetched { lastFetch = Date() }
        if !outcomes.isEmpty { print("Theo: mail: fetched \(fetched) new mails from \(outcomes.count) accounts") }
        setMessages(Array(byKey.values))
        saveCache()
    }

    /// What a login used: a changed server, port or user name is a new try, like a new password.
    private static func loginHash(_ a: MailAccount, _ password: String) -> String {
        MailKey.hash([a.host, String(a.port), a.username.isEmpty ? a.address : a.username, password].joined(separator: "\n"))
    }

    // MARK: Analysis

    private enum BatchOutcome {
        case analysed(MailBrain.Result)
        case split
        case failed(ClaudeFailure)
    }

    /// Claude sorts the new mails, newest first, a batch at a time: all of the analysis window
    /// with `everything`, else the newest `mailsPerRun`. A batch whose answer didn't come out
    /// right is asked once more, one that was cut off or took too long in halves; a mail that
    /// still fails, or that Claude declines, is listed as normal and never sent again. A failure
    /// of the key, the credit, the service or a single mail that keeps taking too long ends the
    /// run with `problem`.
    private func analyseNew(everything: Bool) async {
        let pending = MailBrain.pending(messages: Array(messages.prefix(Self.analysisWindow)), analyses: analyses, rules: allRules)
            .filter(wantsAnalysis)
        guard !pending.isEmpty else { return }
        if everything { unreadablePause = false }
        if unreadablePause {
            problem = Self.unreadableProblem
            return
        }
        // Without a key the mails are listed unsorted; the page shows the "Connect Claude" card.
        guard let client = claudeClient() else { return }
        guard let model = await resolvedModel() else {
            problem = ClaudeFailure.noModel.message
            return
        }
        // Another device is sorting the same mails: an automatic run leaves them to it, so two
        // devices don't pay for the same batches. A run the owner started takes over.
        if !everything && otherDeviceSorts() {
            print("Theo: mail: another device is sorting")
            return
        }
        holdSorting(for: Self.leaseSeconds, full: everything)
        defer { if !otherDeviceSorts() { releaseSorting() } }
        let todo = everything ? pending : Array(pending.prefix(Self.mailsPerRun))
        if pending.count > todo.count { print("Theo: mail: \(pending.count - todo.count) mails wait for the next run") }
        // Tasks already made from mail: a reminder or a reply about the same matter suggests
        // nothing new. Once per run and in a fixed order, so the cached context stays the same
        // from batch to batch.
        let madeFromMail = (app?.store.openTasks() ?? [])
            .filter { $0.mailKey != nil && $0.loggedFor == nil }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt > $1.createdAt : $0.uuid.uuidString < $1.uuid.uuidString }
            .map(\.trimmedTitle)
        // The sender names Claude gave so far, so the same shop or service keeps one name (and
        // one bundle on its topic page). Also once per run, for the same cached context.
        let knownSenders = MailSenders.knownNames(analyses: allAnalyses, messages: messages)
        var queue = MailBrain.batches(todo)
        var done = 0
        var askedAgain: Set<String> = []
        phase = .analyzing(done: 0, total: todo.count)
        while !queue.isEmpty {
            #if os(iOS)
            // In the background no new request starts: iOS would suspend Theo before the answer
            // comes. The rest waits under "Not Sorted Yet" for the next run.
            if UIApplication.shared.applicationState == .background {
                print("Theo: mail: in the background; the rest waits for the next run")
                break
            }
            #endif
            // Another device took over: what's left stays pending. A run the owner started gives
            // way only to another such run.
            if otherDeviceSorts(fullOnly: everything) { break }
            holdSorting(for: Self.leaseSeconds, full: everything)
            let next = queue.removeFirst()
            // Analyses that came from another device meanwhile aren't bought again (one that
            // still lacks a topic, as 1.25 wrote them, is still wanted).
            let batch = next.filter(wantsAnalysis)
            done += next.count - batch.count
            if batch.isEmpty {
                phase = .analyzing(done: min(done, todo.count), total: todo.count)
                continue
            }
            let lackedTopic = batch.filter { analyses[$0.key]?.lacksTopic == true }.map(\.key)
            let outcome = await analyse(batch, client: client, model: model, openTasks: madeFromMail,
                                        knownSenders: knownSenders, full: everything)
            switch outcome {
            case .analysed(let result):
                noteAskedForTopic(lackedTopic)
                let answered = Set(result.analyses.map(\.key))
                var fresh = result.analyses
                var again: [MailMessage] = []
                // A mail the answer left out is asked about once more on its own.
                for m in batch where !answered.contains(m.key) {
                    if batch.count > 1, !askedAgain.contains(m.key) {
                        askedAgain.insert(m.key)
                        again.append(m)
                    } else {
                        fresh.append(standIn(for: m))
                    }
                }
                storeAnalyses(fresh)
                if let question = result.question { consider(question) }
                done += batch.count - again.count
                if !again.isEmpty { queue.append(again) }
            case .split:
                let half = batch.count / 2
                queue.insert(Array(batch[half...]), at: 0)
                queue.insert(Array(batch[..<half]), at: 0)
            case .failed(let failure):
                problem = unreadablePause ? Self.unreadableProblem : failure.message
                print("Theo: mail: the run stopped: \(failure.message)")
                // The rest stays pending (not marked "not analysed").
                queue.removeAll()
                // A retired model: the list is reloaded (free), so Settings offers what works now.
                if failure == .modelGone { _ = await loadModels() }
            }
            phase = .analyzing(done: min(done, todo.count), total: todo.count)
        }
    }

    /// Whether the mail is (still) to be sent to Claude: no analysis yet, or one from 1.25 without
    /// a topic that this device hasn't asked about before.
    private func wantsAnalysis(_ m: MailMessage) -> Bool {
        let analysis = analyses[m.key]
        guard MailBrain.needsAnalysis(analysis) else { return false }
        return !(analysis?.lacksTopic == true && askedForTopic.contains(m.key))
    }

    /// Remembers on this device the mails just asked about for their topic (only those still in
    /// the cache are kept).
    private func noteAskedForTopic(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        let cached = Set(messages.map(\.key))
        askedForTopic = askedForTopic.filter(cached.contains).union(keys)
        if persists { UserDefaults.standard.set(askedForTopic.sorted(), forKey: Self.topicAskedKey) }
    }

    /// What a mail gets when Claude didn't answer for it (declined, cut off, unreadable): the
    /// "not analysed" stand-in, never sent again. A mail sorted by 1.25 and only asked about again
    /// for its topic keeps what Claude said then, with Theo's own first guess at the topic.
    private func standIn(for m: MailMessage) -> MailAnalysis {
        if var old = analyses[m.key], old.lacksTopic {
            old.topic = MailTopic.guess(m)
            old.updatedAt = Date()
            return old
        }
        return MailAnalysis.notAnalysed(key: m.key, now: Date())
    }

    /// `full`: a run the owner started (see `otherDeviceSorts`).
    private func analyse(_ batch: [MailMessage], client: ClaudeClient, model: ClaudeModel,
                         openTasks: [String], knownSenders: [(name: String, from: String)], full: Bool) async -> BatchOutcome {
        var tries = 0
        while true {
            tries += 1
            // A second try can take as long as the first: the hold is renewed for it, unless
            // another device has taken over meanwhile (the batch loop renews before the first).
            if tries > 1, !otherDeviceSorts(fullOnly: full) { holdSorting(for: Self.leaseSeconds, full: full) }
            // Claude reads and writes yyyy-MM-dd as Gregorian days (as addTask and the strip read
            // them), in this device's time zone, also on a device set to another calendar.
            let request = MailBrain.request(model: model, settings: settings, rules: allRules, memory: allMemory, mails: batch,
                                            today: Date(), calendar: MailLook.dayCalendar,
                                            fallbacks: ClaudeClient.fallbacksAllowed(for: model.id), openTasks: openTasks,
                                            knownSenders: knownSenders)
            do {
                let reply = try await client.send(request)
                countUsage(reply)
                if let failure = reply.failure { throw failure }
                let seed = MailKey.hash(batch.map(\.key).joined(separator: "\n"))
                let result = try MailBrain.parse(reply.text, keys: batch.map(\.key), now: Date(), idSeed: seed,
                                                 messages: batch)
                unreadableInARow = 0
                return .analysed(result)
            } catch let failure as ClaudeFailure {
                switch failure {
                case .refusal:
                    // Most likely one mail of the batch: the others are asked about apart.
                    if batch.count > 1 { return .split }
                    return .analysed(MailBrain.Result(analyses: [standIn(for: batch[0])], question: nil))
                case .truncated, .timedOut:
                    // Too much at once: in halves straight away, as asking the same again would
                    // pay for the same long answer. A single mail that took too long stops the
                    // run instead, so a stalled network never marks a mail as done.
                    if batch.count > 1 { return .split }
                    if failure == .timedOut { return .failed(failure) }
                    return .analysed(MailBrain.Result(analyses: [standIn(for: batch[0])], question: nil))
                case .schemaFailed, .unparseable:
                    unreadableInARow += 1
                    if unreadableInARow >= Self.unreadableLimit {
                        unreadableInARow = 0
                        unreadablePause = true
                        return .failed(failure)
                    }
                    if tries < 2 { continue }
                    if batch.count > 1 { return .split }
                    return .analysed(MailBrain.Result(analyses: [standIn(for: batch[0])], question: nil))
                default:
                    return .failed(failure)
                }
            } catch {
                return .failed(ClaudeFailure.network(error.localizedDescription))
            }
        }
    }

    private func storeAnalyses(_ fresh: [MailAnalysis]) {
        guard !fresh.isEmpty else { return }
        var byKey: [String: MailAnalysis] = [:]
        for a in allAnalyses { byKey[a.key] = a }
        for var analysis in fresh {
            if let old = byKey[analysis.key] {
                // Dated after the version it replaces (a tombstone from a device whose clock is ahead).
                analysis.updatedAt = Self.after(old.updatedAt, analysis.updatedAt)
            }
            // A mail 1.25 sorted, asked about again only for its topic, takes only the topic and
            // the sender's name: what the owner has seen stays, and it isn't news.
            analysis = analysis.addingTopic(to: byKey[analysis.key])
            byKey[analysis.key] = analysis
        }
        allAnalyses = sync(Array(byKey.values), key: MailCloudKeys.analyses, prune: Self.prunedAnalyses)
        publishAnalyses()
    }

    /// A question from Claude, unless two are open already, it was asked before, or an open one
    /// is about the same mails.
    private func consider(_ question: MailQuestion) {
        guard MailQuestion.shouldAsk(question, existing: allQuestions) else { return }
        let matchers = Self.matchers(of: question)
        if !matchers.isEmpty {
            let repeats = allQuestions.filter(\.isOpen).contains { old in
                Self.matchers(of: old).contains { oldMatcher in matchers.contains { $0.isSame(as: oldMatcher) } }
            }
            if repeats { return }
        }
        allQuestions = sync(allQuestions + [question], key: MailCloudKeys.questions, prune: Self.prunedQuestions)
        publishQuestions()
    }

    private static func matchers(of question: MailQuestion) -> [MailMatcher] {
        question.options.compactMap { option -> MailMatcher? in
            if case .rule(_, let matcher) = option.effect { return matcher }
            return nil
        }
    }

    // MARK: Which device sorts

    /// This device's id: the one CalendarExporter keeps (the same UserDefaults key).
    private static var deviceID: String {
        let key = "device.id"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    /// Another device holds sorting now: "<device id> <until, seconds since 1970>[ full]" in
    /// iCloud, not yet run out. Two devices that start within the same few seconds can still both
    /// sort. `fullOnly`: only the hold of a run the owner started there counts, so an automatic
    /// run that missed this device's hold (those few seconds, or a clock that is off) never stops
    /// a run the owner started here.
    private func otherDeviceSorts(fullOnly: Bool = false) -> Bool {
        guard persists else { return false }
        let parts = (NSUbiquitousKeyValueStore.default.string(forKey: MailCloudKeys.sorting) ?? "").split(separator: " ")
        guard parts.count == 2 || parts.count == 3, String(parts[0]) != Self.deviceID,
              let until = Double(parts[1]) else { return false }
        if fullOnly && (parts.count < 3 || parts[2] != "full") { return false }
        // A clock some minutes off is honoured both ways. Only a hold that ends more than an hour
        // beyond one renewal comes from a clock that is badly off and isn't honoured: after a
        // crash there, it would keep the others waiting for as long.
        let now = Date().timeIntervalSince1970
        return until > now && until < now + Self.leaseSeconds + 3600
    }

    /// Holds sorting for this device for `seconds`; `full`: for a run the owner started.
    private func holdSorting(for seconds: TimeInterval, full: Bool = false) {
        guard persists else { return }
        let until = Date().addingTimeInterval(seconds).timeIntervalSince1970
        let cloud = NSUbiquitousKeyValueStore.default
        cloud.set(Self.deviceID + " " + String(until) + (full ? " full" : ""), forKey: MailCloudKeys.sorting)
        cloud.synchronize()
    }

    /// Lets go of sorting: "0" means over on every clock.
    private func releaseSorting() {
        guard persists else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        cloud.set(Self.deviceID + " 0", forKey: MailCloudKeys.sorting)
        cloud.synchronize()
    }

    // MARK: Claude

    /// A client with the stored key; nil without one (and always in demo mode).
    func claudeClient() -> ClaudeClient? {
        guard persists, let key = MailKeychain.claudeKey() else { return nil }
        return ClaudeClient(apiKey: key)
    }

    /// The chosen model with its capabilities: the models list is loaded once when this device
    /// doesn't know the model yet (it was chosen on another one). nil when none is chosen.
    func resolvedModel() async -> ClaudeModel? {
        guard let id = settings.modelID, !id.isEmpty else { return nil }
        if !models.contains(where: { $0.id == id }), !triedModels {
            triedModels = true
            _ = await loadModels()
        }
        return chosenModel
    }

    /// Counts a reply's tokens for "Usage this month" (the buddy's too).
    func countUsage(_ reply: ClaudeReply) {
        guard persists else { return }
        usage.add(reply, now: Date(), calendar: .current)
        MailFiles.write(usage, name: MailFiles.usageName)
    }

    // MARK: - Owner's decisions

    func setCategory(_ category: MailCategory, for key: String, note: String?) {
        guard !inert else { return }
        let old = allDecisions.first { $0.key == key }
        var decision = old ?? MailDecision(key: key, updatedAt: Date())
        decision.category = category
        decision.deleted = false
        decision.updatedAt = Self.after(old?.updatedAt, Date())
        putDecision(decision)
        if let m = message(key: key) {
            let text = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            remember(MailMemoryItem(kind: .correction, about: m, date: Date(), aiCategory: analyses[key]?.category,
                                    ownerCategory: category, text: (text?.isEmpty ?? true) ? nil : text))
        }
    }

    /// Moves the mail to another topic page: the owner's choice wins over Claude's from then on
    /// (its category and task stay as they are), and Theo learns from it for similar mail. Moved
    /// back to where Claude put it, the owner's choice goes, and so does what the earlier move
    /// taught. Returns what takes it back (the toast's Undo); nil when the mail is on that topic
    /// already.
    @discardableResult
    func setTopic(_ topic: MailTopic, forKey key: String) -> (() -> Void)? {
        guard !inert else { return nil }
        if let current = entry(key: key), current.topic == topic { return nil }
        let previous = allDecisions.first { $0.key == key }
        // A deleted decision's old choices don't come back with the topic.
        let live: MailDecision? = previous?.deleted == false ? previous : nil
        let previousTopic = live?.topic
        let claudes = analyses[key]?.topic
        let backToClaude = claudes == topic
        var decision = live ?? MailDecision(key: key, updatedAt: Date())
        decision.topic = backToClaude ? nil : topic
        decision.deleted = decision.choosesNothing
        decision.updatedAt = Self.after(previous?.updatedAt, Date())
        putDecision(decision)
        // Only the newest move of a mail teaches: an earlier one ("info to finance") goes. A
        // topic move, not a category correction: no categories, so the "Theo noticed" patterns
        // (which read the categories) leave it alone.
        let earlier = allMemory.filter { item in
            !item.deleted && item.mailKey == key && item.kind == .correction && item.ownerTopic != nil && item.ownerCategory == nil
        }
        for item in earlier { forget(memoryID: item.id) }
        var memoryID: String?
        if !backToClaude, let m = message(key: key) {
            let item = MailMemoryItem(kind: .correction, about: m, date: Date(), aiTopic: claudes, ownerTopic: topic)
            remember(item)
            memoryID = item.id
        }
        let restore = earlier.map(\.id)
        return { [weak self] in
            guard let self else { return }
            // Only the topic goes back: what the owner did to the mail since (a dismissed
            // suggestion, another category) stays.
            let now = self.allDecisions.first { $0.key == key }
            var restored = MailDecision(key: key, updatedAt: Date())
            if let now, !now.deleted { restored = now }
            restored.topic = previousTopic
            restored.deleted = restored.choosesNothing
            restored.updatedAt = Self.after(now?.updatedAt, Date())
            self.putDecision(restored)
            if let memoryID { self.forget(memoryID: memoryID) }
            for id in restore { self.unforget(memoryID: id) }
        }
    }

    func tellTheo(_ note: String, about key: String) {
        guard !inert else { return }
        let text = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let m = message(key: key) {
            remember(MailMemoryItem(kind: .note, about: m, date: Date(), aiCategory: analyses[key]?.category, text: text))
        } else {
            remember(MailMemoryItem(kind: .note, date: Date(), mailKey: key, text: text))
        }
    }

    /// Adds the suggestion (or its edited form) to the "Mails" group as a task, with the mail's
    /// summary and origin in its notes and a link back to it. One toast, whose Undo takes the
    /// task back (and the group, when this made it) and puts the suggestion back.
    @discardableResult
    func addTask(for key: String, edited: TaskSuggestion?) -> TaskItem? {
        guard !inert, let app, let m = message(key: key) else { return nil }
        let analysis = analyses[key]
        guard let suggestion = edited ?? analysis?.task else { return nil }
        let title = suggestion.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let hash = MailKey.hash(key)
        let store = app.store
        // Added already, here or on another device, from this copy or another account's copy of
        // the same mail (see `withoutTwins`): that task, and no second one.
        var hashes = [hash]
        if let id = m.messageID.map(MailKey.normalizedMessageID), !id.isEmpty {
            hashes += settings.accounts.filter { $0.id != m.accountID }.map { MailKey.hash($0.id + "|" + id) }
        }
        if let existing = hashes.compactMap({ store.task(withMailKey: $0) }).first {
            markAdded(key: key, taskID: existing.uuid)
            return existing
        }
        app.refreshDay()
        let madeGroup = store.mailGroup(creating: false) == nil
        guard let group = store.mailGroup(creating: true) else { return nil }
        // The suggestion's day is Gregorian (as Claude writes it and the strip and the Edit sheet
        // read it), in this device's time zone, also on a device set to another calendar.
        let calendar = MailLook.dayCalendar
        let due = suggestion.deadlineDate(calendar: calendar).map { calendar.startOfDay(for: $0) }
        let notes = m.taskNotes(summary: analysis?.summary, suggestionNotes: suggestion.notes, calendar: calendar)
        let entry = ParsedEntry(title: title, due: due, dueHasTime: false, groupID: group.uuid,
                                estimate: suggestion.powerHours > 0 ? suggestion.powerHours : nil, notes: notes)
        let link = account(id: m.accountID).flatMap { MailLinks.open(m, account: $0) }?.absoluteString
        let task: TaskItem = Motion.animate(Motion.list) { () -> TaskItem in
            store.holdingSaves { () -> TaskItem in
                let made = store.addTask(entry, defaultGroupID: group.uuid, placement: .bottom)
                made.mailKey = hash
                made.mailURL = link
                store.save()
                return made
            }
        }
        let previous = allDecisions.first { $0.key == key }
        markAdded(key: key, taskID: task.uuid)
        let chosen = TaskSuggestion(title: title, notes: suggestion.notes, deadline: suggestion.deadline,
                                    powerHours: suggestion.powerHours, why: suggestion.why)
        var changed = false
        if edited != nil, let suggested = analysis?.task {
            changed = suggested.title != chosen.title || suggested.deadline != chosen.deadline
                || suggested.powerHours != chosen.powerHours
        }
        let item = MailMemoryItem(kind: changed ? .taskEdited : .taskAdded, about: m, date: Date(),
                                  aiCategory: analysis?.category, suggested: analysis?.task, final: chosen)
        remember(item)
        app.show("Added to " + group.displayName, symbol: "envelope.badge") { [weak self] in
            guard let self, let app = self.app else { return }
            let store = app.store
            Motion.animate(Motion.list) {
                store.purge([task])
                if madeGroup, group.liveTasks.isEmpty { store.purge([group]) }
            }
            self.undoAdd(key: key, previous: previous, memoryID: item.id)
        }
        return task
    }

    private func markAdded(key: String, taskID: UUID) {
        let old = allDecisions.first { $0.key == key }
        if old?.task == .added, old?.deleted == false { return }
        var decision = old ?? MailDecision(key: key, updatedAt: Date())
        decision.task = .added
        decision.taskID = taskID.uuidString
        decision.deleted = false
        decision.updatedAt = Self.after(old?.updatedAt, Date())
        putDecision(decision)
    }

    private func undoAdd(key: String, previous: MailDecision?, memoryID: String) {
        let now = Date()
        let current = allDecisions.first { $0.key == key }
        var restored = previous ?? MailDecision(key: key, updatedAt: now, deleted: true)
        restored.updatedAt = Self.after(current?.updatedAt, now)
        putDecision(restored)
        forget(memoryID: memoryID)
    }

    func discardSuggestion(for key: String) {
        guard !inert else { return }
        let old = allDecisions.first { $0.key == key }
        var decision = old ?? MailDecision(key: key, updatedAt: Date())
        decision.task = .discarded
        decision.taskID = nil
        decision.deleted = false
        decision.updatedAt = Self.after(old?.updatedAt, Date())
        putDecision(decision)
        guard let m = message(key: key) else { return }
        let item = MailMemoryItem(kind: .taskDiscarded, about: m, date: Date(), aiCategory: analyses[key]?.category,
                                  suggested: analyses[key]?.task)
        lastDiscard[key] = item.id
        remember(item)
    }

    /// The optional "Why?" after a discard ("Already done", "Not mine").
    func setDiscardReason(_ reason: String, for key: String) {
        guard !inert else { return }
        let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let id = lastDiscard[key] ?? allMemory
            .filter { $0.mailKey == key && $0.kind == .taskDiscarded && !$0.deleted }
            .max { $0.date < $1.date }?.id
        guard let id, let index = allMemory.firstIndex(where: { $0.id == id }) else { return }
        var item = allMemory[index]
        item.text = text
        item.updatedAt = Self.after(item.updatedAt, Date())
        allMemory[index] = item
        pushMemory()
    }

    // MARK: Rules

    /// Adds the rule. Returns what takes it back (a category rule it replaced comes back too);
    /// nil when nothing changed (it existed already, or can't match), so an undo never deletes
    /// a rule the owner had before.
    @discardableResult
    func addRule(_ action: MailRule.Action, _ matcher: MailMatcher) -> (() -> Void)? {
        guard !inert, matcher.canMatch else { return nil }
        let now = Date()
        let rule = MailRule(action: action, matcher: matcher, now: now)
        guard !MailRules.hasEquivalent(rule, in: allRules) else { return nil }
        let liveBefore = Set(allRules.filter { !$0.deleted }.map(\.id))
        allRules = MailRules.adding(rule, to: allRules, now: now)
        let replaced = allRules.filter { $0.deleted && liveBefore.contains($0.id) }.map(\.id)
        pushRules()
        return { [weak self] in
            guard let self else { return }
            self.deleteRule(id: rule.id)
            for id in replaced { self.restoreRule(id: id) }
        }
    }

    private func restoreRule(id: String) {
        guard let index = allRules.firstIndex(where: { $0.id == id }) else { return }
        allRules[index].deleted = false
        allRules[index].updatedAt = Self.after(allRules[index].updatedAt, Date())
        pushRules()
    }

    func deleteRule(id: String) {
        guard !inert, let index = allRules.firstIndex(where: { $0.id == id }) else { return }
        var rule = allRules[index]
        rule.deleted = true
        rule.updatedAt = Self.after(rule.updatedAt, Date())
        allRules[index] = rule
        pushRules()
    }

    // MARK: Questions and notices

    /// An answer to a "Theo asks" card; nil is "No Thanks". Either way the question is closed and
    /// never asked again.
    func answer(_ question: MailQuestion, with option: MailQuestionOption?) {
        guard !inert else { return }
        let now = Date()
        var closed = allQuestions.first { $0.id == question.id } ?? question
        closed.answeredAt = now
        closed.updatedAt = Self.after(closed.updatedAt, now)
        allQuestions.removeAll { $0.id == question.id }
        allQuestions.append(closed)
        pushQuestions()
        guard let option else { return }
        switch option.effect {
        case .rule(let action, let matcher):
            addRule(action, matcher)
        case .instruction(let text):
            let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sentence.isEmpty {
                let current = settings.instructions.trimmingCharacters(in: .whitespacesAndNewlines)
                setInstructions(current.isEmpty ? sentence : current + "\n" + sentence)
            }
        case .none:
            break
        }
        remember(MailMemoryItem(kind: .answer, date: now, mailKey: question.mailKey,
                                text: Self.answerLine(question: question.text, answer: option.label)))
    }

    /// The memory line of an answered question: "Question → Answer".
    private static func answerLine(question: String, answer: String) -> String {
        question.trimmingCharacters(in: .whitespacesAndNewlines) + " → " + answer.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func accept(_ notice: MailNotice) {
        guard !inert else { return }
        addRule(notice.rule.action, notice.rule.matcher)
        dismiss(notice)
    }

    func dismiss(_ notice: MailNotice) {
        guard !inert else { return }
        dismissed.insert(notice.id)
        if persists { UserDefaults.standard.set(Array(dismissed).sorted(), forKey: Self.dismissedKey) }
        publishNotices()
    }

    // MARK: - Accounts

    /// Adds or changes an account; a password replaces the stored one (nil keeps it).
    func saveAccount(_ account: MailAccount, password: String?) {
        guard !inert else { return }
        var account = account
        let old = settings.accounts.first { $0.id == account.id }
        // A mended server, port or user name is a new login, like a new password.
        let loginChanged = old.map {
            ($0.host, $0.port, $0.username, $0.address) != (account.host, account.port, account.username, account.address)
        } ?? false
        account.deleted = false
        account.updatedAt = Self.after(old?.updatedAt, Date())
        var next = settings
        if let index = next.accounts.firstIndex(where: { $0.id == account.id }) {
            next.accounts[index] = account
        } else {
            next.accounts.append(account)
        }
        setSettings(next)
        if var typed = password?.trimmingCharacters(in: .whitespacesAndNewlines), !typed.isEmpty {
            // Google shows app passwords in groups of four; the password itself has no spaces.
            if account.provider.isGmail { typed = typed.replacingOccurrences(of: " ", with: "") }
            if isDemo || MailKeychain.setPassword(typed, accountID: account.id) {
                storedPasswords.insert(account.id)
            }
            accountProblems[account.id] = nil
            refusedPasswords[account.id] = nil
            // A new or mended password: no need to wait for the next interval.
            runSoon()
        } else if loginChanged {
            accountProblems[account.id] = nil
            runSoon()
        }
        pushSettings()
    }

    /// Removes the account, its password and its mails on this device.
    func deleteAccount(id: String) {
        guard !inert, let index = settings.accounts.firstIndex(where: { $0.id == id }) else { return }
        var next = settings
        next.accounts[index].deleted = true
        next.accounts[index].updatedAt = Self.after(next.accounts[index].updatedAt, Date())
        setSettings(next)
        if persists { MailKeychain.deletePassword(accountID: id) }
        storedPasswords.remove(id)
        accountProblems[id] = nil
        cursors[id] = nil
        setMessages(messages.filter { $0.accountID != id })
        saveCache()
        pushSettings()
    }

    /// Settings' "Check": logs in with the typed password (or the stored one) and opens the inbox.
    func checkAccount(_ account: MailAccount, password: String?) async -> Result<String, MailCheckFailure> {
        guard !inert else { return .failure(MailCheckFailure(message: "Mail isn't available here.")) }
        if isDemo {
            try? await Task.sleep(for: .milliseconds(600))
            return .success(Self.worksText(1234))
        }
        var typed = password?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if account.provider.isGmail { typed = typed.replacingOccurrences(of: " ", with: "") }
        let stored: String? = typed.isEmpty ? MailKeychain.password(accountID: account.id) : typed
        guard let secret = stored else {
            return .failure(MailCheckFailure(message: "Enter the app password first."))
        }
        do {
            let count = try await IMAPClient.check(account: account, password: secret)
            accountProblems[account.id] = nil
            refusedPasswords[account.id] = nil
            // Checked with the stored password (none typed): it's on this device, whether or not
            // the row knew yet (it may have come through iCloud Keychain).
            if typed.isEmpty { storedPasswords.insert(account.id) }
            return .success(Self.worksText(count))
        } catch let failure as IMAPFailure {
            return .failure(MailCheckFailure(message: failure.message))
        } catch {
            return .failure(MailCheckFailure(message: "Couldn't reach " + account.host + "."))
        }
    }

    private static func worksText(_ count: Int) -> String {
        "Works: " + count.formatted() + (count == 1 ? " mail in Inbox" : " mails in Inbox")
    }

    // MARK: Groups

    func saveGroup(_ group: MailGroup) {
        guard !inert else { return }
        let old = settings.groups.first { $0.id == group.id }
        // A deleted group changes only through a deletion or a sync: a stale copy in an editor
        // must not undelete it (its newer date would win on every device).
        if old?.deleted == true { return }
        let saved = MailGroup(id: group.id, name: group.name.trimmingCharacters(in: .whitespacesAndNewlines),
                              members: group.members, ownAddresses: group.ownAddresses,
                              updatedAt: Self.after(old?.updatedAt, Date()))
        var next = settings
        if let index = next.groups.firstIndex(where: { $0.id == group.id }) {
            next.groups[index] = saved
        } else {
            next.groups.append(saved)
        }
        setSettings(next)
        pushSettings()
    }

    func deleteGroup(id: String) {
        guard !inert, let index = settings.groups.firstIndex(where: { $0.id == id }) else { return }
        var next = settings
        next.groups[index].deleted = true
        next.groups[index].updatedAt = Self.after(next.groups[index].updatedAt, Date())
        setSettings(next)
        if selectedGroupID == id { selectedGroupID = nil }
        pushSettings()
    }

    /// "Add to group": one of the owner's addresses, or "@domain".
    func addToGroup(groupID: String, member: String) {
        guard !inert, let normalized = MailGroup.member(member),
              var group = settings.groups.first(where: { $0.id == groupID && !$0.deleted }),
              !group.members.contains(normalized) else { return }
        group.members.append(normalized)
        saveGroup(group)
    }

    // MARK: Single settings

    func setInstructions(_ text: String) {
        updateScalars { $0.instructions = text }
    }

    func setLanguage(_ language: MailLanguage) {
        updateScalars { $0.language = language }
    }

    func setInterval(_ interval: MailInterval) {
        updateScalars { $0.interval = interval }
    }

    func setModel(id: String?) {
        let chosen = id.flatMap { $0.isEmpty ? nil : $0 }
        updateScalars { $0.modelID = chosen }
        if chosen != nil, problem == ClaudeFailure.noModel.message { problem = nil }
        if chosen != nil, hasClaudeKey { runSoon() }
    }

    private func updateScalars(_ change: (inout MailSettings) -> Void) {
        guard !inert else { return }
        var next = settings
        change(&next)
        guard next != settings else { return }
        next.scalarsUpdatedAt = Self.after(settings.scalarsUpdatedAt, Date())
        setSettings(next)
        pushSettings()
    }

    // MARK: Claude key and models

    /// Checks the key by loading the models it can use, then keeps it in the Keychain. nil when
    /// saved and checked; else what went wrong (a key Claude refused isn't kept).
    func saveClaudeKey(_ key: String) async -> String? {
        let typed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return "Paste the key first." }
        guard !inert else { return "Claude isn't available here." }
        if isDemo {
            hasClaudeKey = true
            claudeKeyHint = MailKeychain.hint(for: typed)
            return nil
        }
        do {
            let list = try await ClaudeClient(apiKey: typed).models()
            guard keep(typed) else { return "The Keychain didn't take the key. Try again." }
            setModels(list)
            if settings.modelID != nil { runSoon() }
            return nil
        } catch let failure as ClaudeFailure {
            if failure == .badKey { return failure.message }
            // The key may well be right: kept, and checked again with the next use.
            guard keep(typed) else { return "The Keychain didn't take the key. Try again." }
            return "Saved, but Theo couldn't check it yet. " + failure.message
        } catch {
            guard keep(typed) else { return "The Keychain didn't take the key. Try again." }
            return "Saved, but Theo couldn't check it yet."
        }
    }

    private func keep(_ key: String) -> Bool {
        guard MailKeychain.setClaudeKey(key) else { return false }
        hasClaudeKey = true
        claudeKeyHint = MailKeychain.hint(for: key)
        if problem == ClaudeFailure.badKey.message { problem = nil }
        return true
    }

    func removeClaudeKey() {
        guard !inert else { return }
        if persists {
            MailKeychain.deleteClaudeKey()
            UserDefaults.standard.removeObject(forKey: Self.modelsKey)
        }
        hasClaudeKey = false
        claudeKeyHint = nil
        models = []
    }

    /// Loads the models the key can use. nil when that worked.
    func loadModels() async -> String? {
        guard !inert else { return "Claude isn't available here." }
        if isDemo { return nil }
        guard let client = claudeClient() else { return "Add your Claude key first." }
        do {
            let list = try await client.models()
            setModels(list)
            return nil
        } catch let failure as ClaudeFailure {
            return failure.message
        } catch {
            return ClaudeFailure.network(error.localizedDescription).message
        }
    }

    private func setModels(_ list: [ClaudeModel]) {
        models = ClaudeModel.sorted(list)
        if persists, let data = try? JSONEncoder().encode(models) {
            UserDefaults.standard.set(data, forKey: Self.modelsKey)
        }
    }

    /// The key or a password may have arrived through iCloud Keychain since the last look. True
    /// when something arrived that a run can use now.
    @discardableResult
    private func refreshKeychainState() -> Bool {
        guard persists else { return false }
        let hadKey = hasClaudeKey
        let key = MailKeychain.claudeKey()
        hasClaudeKey = key != nil
        claudeKeyHint = key.map { MailKeychain.hint(for: $0) }
        let before = storedPasswords
        storedPasswords = Set(settings.liveAccounts.map(\.id).filter { MailKeychain.password(accountID: $0) != nil })
        let arrived = storedPasswords.subtracting(before)
        for id in arrived where accountProblems[id] == Self.noPasswordText { accountProblems[id] = nil }
        return (!hadKey && hasClaudeKey) || !arrived.isEmpty
    }

    /// Something is still missing on this device (the key, a password).
    private var waitsForKeychain: Bool {
        !hasClaudeKey || settings.liveAccounts.contains { !storedPasswords.contains($0.id) }
    }

    /// Settings appeared: shows what iCloud Keychain brought, and sorts when that completed the setup.
    func recheckKeychain() {
        guard persists, loaded else { return }
        if waitsForKeychain, refreshKeychainState() { runSoon() }
    }

    // MARK: - Respond

    func respondOptions(for key: String) -> [MailRespond] {
        guard let m = message(key: key), let account = self.account(id: m.accountID) else { return [] }
        var options: [MailRespond] = []
        if MailLinks.open(m, account: account) != nil {
            options.append(account.provider.isGmail ? .openInGmail : .openWebmail)
        }
        if MailLinks.mailtoReply(m) != nil { options.append(.reply) }
        return options
    }

    /// Opens the mail in Gmail (the app when it claims the link, else the browser) or the
    /// webmail, or starts a reply (the Gmail app on iPhone and iPad for Gmail, else the default
    /// mail app).
    func respond(_ action: MailRespond, key: String) {
        // The demo's mailboxes don't exist.
        guard persists, let m = message(key: key), let account = self.account(id: m.accountID) else { return }
        switch action {
        case .openInGmail, .openWebmail:
            guard let url = MailLinks.open(m, account: account) else { return }
            Self.openLink(url, appFirst: action == .openInGmail, otherwise: nil)
        case .reply:
            let mailto = MailLinks.mailtoReply(m)
            #if os(iOS)
            if account.provider.isGmail, let gmail = MailLinks.gmailReply(m) {
                Self.openLink(gmail, appFirst: false, otherwise: mailto)
                return
            }
            #endif
            if let mailto { Self.openLink(mailto, appFirst: false, otherwise: nil) }
        }
    }

    /// `appFirst`: only as a universal link (the app that claims it), then in the browser.
    /// `otherwise`: tried when nothing opened the first.
    private static func openLink(_ url: URL, appFirst: Bool, otherwise: URL?) {
        #if os(iOS)
        Task { @MainActor in
            let options: [UIApplication.OpenExternalURLOptionsKey: Any] = appFirst ? [.universalLinksOnly: true] : [:]
            let opened = await UIApplication.shared.open(url, options: options)
            guard !opened else { return }
            if appFirst {
                _ = await UIApplication.shared.open(url, options: [:])
            } else if let otherwise {
                _ = await UIApplication.shared.open(otherwise, options: [:])
            }
        }
        #elseif os(macOS)
        if !NSWorkspace.shared.open(url), let otherwise {
            NSWorkspace.shared.open(otherwise)
        }
        #endif
    }

    // MARK: - Lists

    private func putDecision(_ decision: MailDecision) {
        allDecisions.removeAll { $0.key == decision.key }
        allDecisions.append(decision)
        allDecisions = sync(allDecisions, key: MailCloudKeys.decisions, prune: Self.prunedDecisions)
        publishDecisions()
    }

    private func remember(_ item: MailMemoryItem) {
        allMemory.removeAll { $0.id == item.id }
        allMemory.append(item)
        pushMemory()
    }

    private func forget(memoryID: String) {
        guard let index = allMemory.firstIndex(where: { $0.id == memoryID }) else { return }
        var item = allMemory[index]
        item.deleted = true
        item.updatedAt = Self.after(item.updatedAt, Date())
        allMemory[index] = item
        pushMemory()
    }

    /// Takes a forgetting back (an Undo).
    private func unforget(memoryID: String) {
        guard let index = allMemory.firstIndex(where: { $0.id == memoryID }), allMemory[index].deleted else { return }
        var item = allMemory[index]
        item.deleted = false
        item.updatedAt = Self.after(item.updatedAt, Date())
        allMemory[index] = item
        pushMemory()
    }

    private func pushMemory() {
        allMemory = sync(allMemory, key: MailCloudKeys.memory, prune: Self.prunedMemory)
        publishMemory()
    }

    private func pushRules() {
        allRules = sync(allRules, key: MailCloudKeys.rules, prune: Self.prunedRules)
        publishRules()
    }

    private func pushQuestions() {
        allQuestions = sync(allQuestions, key: MailCloudKeys.questions, prune: Self.prunedQuestions)
        publishQuestions()
    }

    private func pushSettings() {
        guard persists else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        var merged = settings
        if let remote = MailSync.decode(MailSettings.self, from: cloud.string(forKey: MailCloudKeys.settings)) {
            merged = MailSync.merge(settings, remote)
        }
        merged = Self.prunedSettings(merged)
        if merged != settings { setSettings(merged) }
        write(MailSync.encode(merged), key: MailCloudKeys.settings)
    }

    /// The list merged with iCloud's, trimmed, and written back when that changed anything.
    private func sync<T: MailSyncItem & Decodable>(_ list: [T], key: String, prune: ([T]) -> [T]) -> [T] {
        guard persists else { return list }
        let cloud = NSUbiquitousKeyValueStore.default
        let remote = MailSync.decodeList(T.self, from: cloud.string(forKey: key)) ?? []
        let merged = prune(MailSync.merge(list, remote))
        write(MailSync.encode(merged), key: key)
        return merged
    }

    private func write(_ text: String, key: String) {
        let cloud = NSUbiquitousKeyValueStore.default
        guard !text.isEmpty, cloud.string(forKey: key) != text else { return }
        cloud.set(text, forKey: key)
        cloud.synchronize()
    }

    /// iCloud's lists merged into this device's (`keys`: only those; nil: all). What this
    /// device holds and iCloud's value lacks goes back to iCloud (`adopt`).
    private func pull(_ keys: Set<String>?) {
        guard persists else { return }
        let cloud = NSUbiquitousKeyValueStore.default
        func wanted(_ key: String) -> Bool { keys?.contains(key) ?? true }
        if wanted(MailCloudKeys.settings),
           let remote = MailSync.decode(MailSettings.self, from: cloud.string(forKey: MailCloudKeys.settings)) {
            let merged = Self.prunedSettings(MailSync.merge(settings, remote))
            if merged != settings { setSettings(merged) }
            // Compared as text: dates are kept to the millisecond there, and a field only a newer
            // version knows isn't lost by writing when nothing else changed.
            let text = MailSync.encode(merged)
            if text != MailSync.encode(Self.prunedSettings(remote)) { write(text, key: MailCloudKeys.settings) }
        }
        if wanted(MailCloudKeys.rules), let remote = MailSync.decodeList(MailRule.self, from: cloud.string(forKey: MailCloudKeys.rules)) {
            allRules = adopt(allRules, remote: remote, key: MailCloudKeys.rules, prune: Self.prunedRules)
            publishRules()
        }
        if wanted(MailCloudKeys.memory), let remote = MailSync.decodeList(MailMemoryItem.self, from: cloud.string(forKey: MailCloudKeys.memory)) {
            allMemory = adopt(allMemory, remote: remote, key: MailCloudKeys.memory, prune: Self.prunedMemory)
            publishMemory()
        }
        if wanted(MailCloudKeys.decisions),
           let remote = MailSync.decodeList(MailDecision.self, from: cloud.string(forKey: MailCloudKeys.decisions)) {
            allDecisions = adopt(allDecisions, remote: remote, key: MailCloudKeys.decisions, prune: Self.prunedDecisions)
            publishDecisions()
        }
        if wanted(MailCloudKeys.analyses),
           let remote = MailSync.decodeList(MailAnalysis.self, from: cloud.string(forKey: MailCloudKeys.analyses)) {
            allAnalyses = adopt(allAnalyses, remote: remote, key: MailCloudKeys.analyses, prune: Self.prunedAnalyses)
            publishAnalyses()
        }
        if wanted(MailCloudKeys.questions),
           let remote = MailSync.decodeList(MailQuestion.self, from: cloud.string(forKey: MailCloudKeys.questions)) {
            allQuestions = adopt(allQuestions, remote: remote, key: MailCloudKeys.questions, prune: Self.prunedQuestions)
            publishQuestions()
        }
    }

    /// After a pull: the list merged with iCloud's and trimmed, written back when this device
    /// holds an item iCloud's value lacks, or a newer version of one. iCloud keeps one value per
    /// key (the last writer wins), and this device keeps the lists nowhere else: what only it had
    /// would be gone at its next launch. Can't loop: a device writes only what is news to iCloud,
    /// and `write` skips text iCloud already has.
    private func adopt<T: MailSyncItem & Decodable>(_ list: [T], remote: [T], key: String, prune: ([T]) -> [T]) -> [T] {
        let merged = prune(MailSync.merge(list, remote))
        if MailSync.isAhead(merged, of: remote) { write(MailSync.encode(merged), key: key) }
        return merged
    }

    // MARK: Publishing

    private func setSettings(_ next: MailSettings) {
        let accountsChanged = next.accounts != settings.accounts
        settings = next
        revision += 1
        // An account deleted on another device: its mails go here too.
        if accountsChanged, loaded {
            let live = Set(next.liveAccounts.map(\.id))
            if messages.contains(where: { !live.contains($0.accountID) }) {
                setMessages(messages)
                saveCache()
            }
        }
    }

    /// The cache as kept: live accounts, the last 14 days, the newest 500, newest first.
    private func setMessages(_ list: [MailMessage]) {
        let live = Set(settings.liveAccounts.map(\.id))
        let oldest = Date().addingTimeInterval(-Self.cacheDays * Self.day)
        let current = list.filter { (isDemo || live.contains($0.accountID)) && $0.date >= oldest }
        // One mail that reached two of the owner's accounts is listed, paid for and suggested once.
        let analysed = analyses, decided = decisions
        let kept = MailMessage.withoutTwins(current, rank: { decided[$0] != nil ? 2 : (analysed[$0] != nil ? 1 : 0) })
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.key < $1.key }
        messages = Array(kept.prefix(Self.cacheLimit))
        revision += 1
    }

    private func saveCache() {
        guard persists else { return }
        MailFiles.write(MailCacheFile(messages: messages, cursors: cursors, lastFetch: lastFetch), name: MailFiles.cacheName)
    }

    private func publishRules() {
        rules = allRules.filter { !$0.deleted }.sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id < $1.id }
        revision += 1
        publishNotices()
    }

    private func publishMemory() {
        memory = allMemory.filter { !$0.deleted }.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
        publishNotices()
    }

    private func publishDecisions() {
        var live: [String: MailDecision] = [:]
        for decision in allDecisions where !decision.deleted { live[decision.key] = decision }
        decisions = live
        revision += 1
    }

    private func publishAnalyses() {
        var live: [String: MailAnalysis] = [:]
        for analysis in allAnalyses where !analysis.deleted { live[analysis.key] = analysis }
        analyses = live
        revision += 1
    }

    private func publishQuestions() {
        questions = Array(allQuestions.filter(\.isOpen).sorted { $0.askedAt != $1.askedAt ? $0.askedAt < $1.askedAt : $0.id < $1.id }.prefix(2))
    }

    private func publishNotices() {
        notices = Array(MailPatterns.notices(memory: allMemory, rules: allRules, dismissed: dismissed, now: Date()).prefix(2))
    }

    // MARK: Trimming (spec: analyses ≤ 300, memory ≤ 150, decisions ≤ 600, 45 days; tombstones 45 days, 400 for accounts, groups and rules)
    // Each list also stays under a size of its own: iCloud's key-value store holds 1 MB for all
    // of Theo, and going over stops all of its syncing, not only Mail's.

    private static func prunedAnalyses(_ list: [MailAnalysis]) -> [MailAnalysis] {
        let date: (MailAnalysis) -> Date = { $0.analyzedAt }
        let pruned = MailSync.prune(list, keep: 300, now: Date(), maxAge: keepAge, tombstoneAge: tombstoneAge, date: date)
        return MailSync.capped(pruned, maxBytes: 240_000, date: date)
    }

    /// The owner's "Tell Theo" notes are kept apart from the other memory: they are meant for
    /// every mail from then on, so neither age nor many newer decisions push them out.
    private static func prunedMemory(_ list: [MailMemoryItem]) -> [MailMemoryItem] {
        let now = Date()
        let date: (MailMemoryItem) -> Date = { $0.date }
        let notes = MailSync.prune(list.filter { $0.kind == .note }, keep: 50, now: now, maxAge: .greatestFiniteMagnitude,
                                   tombstoneAge: foreverTombstoneAge, date: date)
        let rest = MailSync.prune(list.filter { $0.kind != .note }, keep: 150, now: now, maxAge: keepAge,
                                  tombstoneAge: tombstoneAge, date: date)
        let kept = MailSync.capped(notes, maxBytes: 40_000, date: date) + MailSync.capped(rest, maxBytes: 120_000, date: date)
        // One order for the text, as `prune` gives it, so devices don't write the list back and forth.
        return kept.sorted { $0.syncID < $1.syncID }
    }

    private static func prunedDecisions(_ list: [MailDecision]) -> [MailDecision] {
        let date: (MailDecision) -> Date = { $0.updatedAt }
        let pruned = MailSync.prune(list, keep: 600, now: Date(), maxAge: keepAge, tombstoneAge: tombstoneAge, date: date)
        return MailSync.capped(pruned, maxBytes: 160_000, date: date)
    }

    private static func prunedQuestions(_ list: [MailQuestion]) -> [MailQuestion] {
        let date: (MailQuestion) -> Date = { $0.askedAt }
        let pruned = MailSync.prune(list, keep: 60, now: Date(), maxAge: keepAge, tombstoneAge: tombstoneAge, date: date)
        return MailSync.capped(pruned, maxBytes: 60_000, date: date)
    }

    /// Rules are the owner's own: kept until he deletes them (or there are too many to sync).
    private static func prunedRules(_ list: [MailRule]) -> [MailRule] {
        let date: (MailRule) -> Date = { $0.updatedAt }
        let pruned = MailSync.prune(list, keep: 1000, now: Date(), maxAge: .greatestFiniteMagnitude,
                                    tombstoneAge: foreverTombstoneAge, date: date)
        return MailSync.capped(pruned, maxBytes: 60_000, date: date)
    }

    private static func prunedSettings(_ settings: MailSettings) -> MailSettings {
        let now = Date()
        var trimmed = settings
        trimmed.accounts = settings.accounts.filter { !$0.deleted || now.timeIntervalSince($0.updatedAt) <= foreverTombstoneAge }
        trimmed.groups = settings.groups.filter { !$0.deleted || now.timeIntervalSince($0.updatedAt) <= foreverTombstoneAge }
        return trimmed
    }

    /// `now`, but at least a millisecond after `previous` (the sync keeps dates to the
    /// millisecond): the newer version wins on every device, also against a clock that's ahead.
    static func after(_ previous: Date?, _ now: Date) -> Date {
        guard let previous else { return now }
        return max(now, previous.addingTimeInterval(0.001))
    }

    // MARK: - Demo

    /// Made-up mailboxes and mail for demo mode and the screenshots. `-TheoMailEmpty` shows the
    /// first-run state instead (no account yet).
    private func loadDemo() {
        let now = Date()
        loaded = true
        if ProcessInfo.processInfo.arguments.contains("-TheoMailEmpty") { return }
        settings = MailDemo.settings(now: now)
        allRules = MailDemo.rules(now: now)
        allMemory = MailDemo.memory(now: now)
        allAnalyses = Array(MailDemo.analyses(now: now).values)
        allQuestions = MailDemo.questions(now: now)
        models = ClaudeModel.sorted(MailDemo.models(now: now))
        usage = MailDemo.usage(now: now)
        hasClaudeKey = true
        claudeKeyHint = "…D3mo"
        storedPasswords = Set(settings.accounts.map(\.id))
        lastFetch = now.addingTimeInterval(-4 * 60)
        setMessages(MailDemo.messages(now: now))
        publishRules()
        publishMemory()
        publishDecisions()
        publishAnalyses()
        publishQuestions()
    }
}
