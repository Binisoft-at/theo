import Foundation
import CoreData
import CloudKit
import Network
import Observation
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Watches the CloudKit mirroring events, the iCloud account, the connection and this device's
/// saves, so the sync line, Settings and the banner can say calmly and truthfully whether sync
/// works. Downloads and uploads are followed apart: a download that works says nothing about
/// changes made here reaching iCloud (iCloud storage full, say). `SyncState.resolve` (TheoCore)
/// turns what it knows into the one state they all show.
///
/// It also keeps Theo running a moment when it leaves the screen or quits while iCloud hasn't
/// taken the last changes yet (`waitForUpload`).
@MainActor
@Observable
final class SyncMonitor {
    /// The last time iCloud brought changes, and the last time this device's changes went up.
    /// Remembered across launches, so a new launch doesn't start at "Waiting for iCloud".
    private(set) var lastImport: Date?
    private(set) var lastExport: Date?
    /// When the last import that worked began (this launch only), for the watch face
    /// (`PhoneWatchLink`): only an iPhone import that began after a change from the wrist
    /// reached iCloud surely brought it.
    @ObservationIgnored private(set) var lastImportStarted: Date?
    /// The iCloud account, as CloudKit reports it for Theo's container.
    private(set) var account: SyncSignals.Account = .unknown
    private(set) var isOnline = true
    /// An iCloud event has been running for over a second and a half: the cloud pulses.
    /// Short ones (most uploads after a save) never show, so the line doesn't flicker.
    private(set) var showsActivity = false
    /// iCloud has delivered this account's data to this device at least once. Until then the
    /// store may look empty while the tasks are still on their way.
    private(set) var firstImportDone: Bool
    /// When the current wait for a first delivery began: the launch, or the last account switch.
    /// An empty Today says the tasks are on their way only for a while after it
    /// (`waitsForFirstSync`).
    private(set) var firstSyncWaitStart = Date()
    /// Problems of each side; only lasting ones are shown (see `SyncTrouble`).
    private(set) var uploads = SyncTrouble()
    private(set) var downloads = SyncTrouble()
    private(set) var setup = SyncTrouble()
    /// What this device saved compared with what iCloud has taken.
    private(set) var ledger = UploadLedger()
    var eventCount = 0

    /// The store whose saves count (the real one; nil for the tour's practice page).
    private let container: ModelContainer?
    /// False for the screenshot demo data and the tour's practice page: they read as synced.
    private let isLive: Bool

    /// iCloud events started and not ended yet, by event, with their start. An event whose end
    /// never came (Theo was suspended in the middle) drops out after five minutes.
    @ObservationIgnored private var running: [UUID: Date] = [:]
    /// Of those, the ones that bring changes in: iCloud's setup (an import follows it) and imports.
    @ObservationIgnored private var runningFetches: Set<UUID> = []
    @ObservationIgnored private var activityWatch: Task<Void, Never>?
    /// The last iCloud events as short lines (no task text), for the sync report.
    @ObservationIgnored private(set) var recentEvents: [String] = []
    @ObservationIgnored private var cloudContainer: CKContainer?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var lastAccountCheck: Date?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    /// iPhone and iPad: the background time taken while an upload is still on its way.
    @ObservationIgnored private var uploadHold: Task<Void, Never>?
    /// An account switch was announced; the next iCloud setup announces it once more.
    @ObservationIgnored private var resetFollowUpPending = false
    /// Screenshots only (`-TheoSyncDemo offline` with the demo data): the state shown instead of
    /// "Synced just now", so the sync line can be seen where it's quiet otherwise.
    @ObservationIgnored private var demoState: SyncState?

    private static let lastImportKey = "sync.lastImport"
    private static let lastExportKey = "sync.lastExport"
    private static let eventsKey = "sync.events"

    nonisolated static var accountAttentionMessage: String { SyncDiagnosis.accountAttentionMessage }

    /// `container` is the store whose saves have to reach iCloud; the tour's practice page
    /// passes nil and gets a monitor that reads as synced and never holds Theo back.
    init(container: ModelContainer?) {
        self.container = container
        let defaults = UserDefaults.standard
        let live = container != nil && !Persistence.isDemo
        isLive = live
        firstImportDone = Persistence.isDemo || defaults.bool(forKey: ThaliaSettings.importSeenKey)
        guard live else {
            // Screenshots: "Synced just now", and Settings shows times for both directions.
            let now = Date()
            lastImport = now
            lastExport = now
            demoState = Persistence.isDemo ? Self.requestedDemoState(at: now) : nil
            return
        }
        lastImport = defaults.object(forKey: Self.lastImportKey) as? Date
        lastExport = defaults.object(forKey: Self.lastExportKey) as? Date
        recentEvents = defaults.stringArray(forKey: Self.eventsKey) ?? []
        // CloudKit is asked about the account only where Theo's store really syncs: a container
        // missing from the entitlements (simulator builds, which run a local store) fails.
        if Persistence.storeKind == .cloud, let identifier = AppIdentifiers.appCloudKitContainer {
            cloudContainer = CKContainer(identifier: identifier)
        }
        startObserving()
        startPathMonitor()
        refreshAccount()
    }

    // MARK: - What everything shows

    /// Everything known right now, for the resolver.
    var signals: SyncSignals {
        SyncSignals(
            store: storeSignal,
            account: account,
            isOnline: isOnline,
            showsActivity: showsActivity,
            lastImport: lastImport,
            lastExport: lastExport,
            hasUnsentChanges: hasUnsentChanges,
            uploadFailure: uploads.lasting,
            downloadFailure: downloads.lasting ?? setup.lasting,
            firstImportDone: firstImportDone
        )
    }

    /// The one state the sync line, Settings and the banner show.
    var state: SyncState { demoState ?? SyncState.resolve(signals) }

    /// `-TheoSyncDemo offline` (an hour since the last sync, a change waiting) or `waiting`
    /// (a new device), for screenshots of the sync line. `-TheoFirstSync`: a new device before
    /// iCloud's first delivery, with an empty store (`DemoData`), for Today's wait.
    private static func requestedDemoState(at now: Date) -> SyncState? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-TheoFirstSync") { return .waitingForFirstSync }
        guard let index = args.firstIndex(of: "-TheoSyncDemo"), index + 1 < args.count else { return nil }
        switch args[index + 1] {
        case "offline": return .offline(lastSynced: now.addingTimeInterval(-3600), pending: true)
        case "waiting": return .waitingForFirstSync
        default: return nil
        }
    }

    /// The cloud beside the status.
    var symbolName: String { state.symbolName }

    /// An empty page on a new device (or after an account switch) says the tasks are on their
    /// way instead of "Nothing planned": while iCloud's first delivery hasn't come (signed in,
    /// online, nothing failing; never for the demo data or a store on this device only), for a
    /// minute and a half at most after the wait began. `hasTasks`: what the page reads isn't
    /// empty, so there's something to show anyway.
    func waitsForFirstSync(hasTasks: Bool, at now: Date = Date()) -> Bool {
        FirstSyncWait.showsPlaceholder(state: state, hasTasks: hasTasks, since: firstSyncWaitStart, now: now,
                                       limit: FirstSyncWait.pageLimit)
    }

    /// When an empty page stops waiting for the first delivery (views redraw then).
    var firstSyncDeadline: Date { firstSyncWaitStart.addingTimeInterval(FirstSyncWait.pageLimit) }

    private var storeSignal: SyncSignals.Store {
        guard isLive else { return .demo }
        switch Persistence.storeKind {
        case .cloud: return .cloud
        case .local: return .local
        case .memory: return .memory
        }
    }

    /// Signed in (or not known yet: no alarm before CloudKit has answered).
    var hasICloudAccount: Bool { account != .noAccount }

    /// The last time anything synced.
    var lastSuccess: Date? { [lastImport, lastExport].compactMap { $0 }.max() }

    /// iCloud is bringing changes in right now (or setting up, which an import follows).
    var isImporting: Bool { !runningFetches.isEmpty }

    /// Changes made here keep failing to reach iCloud (in plain words); passing trouble and a
    /// single failure that isn't definitive stay out.
    var persistentExportError: String? { uploads.lasting }

    /// What's wrong, in plain words, when something lasting is.
    var lastError: String? {
        switch state {
        case .uploadsFailing(let message), .failing(let message): return message
        case .accountNeedsAttention: return Self.accountAttentionMessage
        default: return nil
        }
    }

    /// Kept for the views that ask whether something runs: 1 while the cloud pulses.
    var activeEvents: Int { showsActivity ? 1 : 0 }

    /// "Synced 2 minutes ago", worked out at `now` (views redraw it as time goes by).
    func statusText(at now: Date = Date()) -> String {
        switch state {
        case .demo:
            return "Synced just now"
        case .deviceOnly:
            return "On this \(Self.deviceName) only"
        case .notSaved:
            return "Not saved"
        case .signedOut:
            return "Not signed in to iCloud"
        case .accountNeedsAttention:
            return "Apple Account needs attention"
        case .waitingForFirstSync:
            return "Bringing your tasks from iCloud…"
        case .offline(let lastSynced, let pending):
            if pending { return "Offline · changes sync when you're back" }
            guard let lastSynced else { return "Offline" }
            return "Offline · synced " + Self.relative(lastSynced, now: now)
        case .syncing:
            return "Syncing…"
        case .uploadsFailing:
            return "Changes here aren't syncing"
        case .failing:
            return "Sync problem"
        case .synced(let date):
            return "Synced " + Self.relative(date, now: now)
        case .unknown:
            return "Waiting for iCloud"
        }
    }

    var statusText: String { statusText() }

    /// A sentence under the status in Settings when there's something to know or do.
    var detail: String? {
        switch state {
        case .uploadsFailing(let message), .failing(let message):
            return message
        case .accountNeedsAttention:
            return Self.accountAttentionMessage
        case .signedOut:
            #if os(macOS)
            return "Sign in to iCloud in System Settings to sync Theo with your other devices."
            #else
            return "Sign in to iCloud in Settings to sync Theo with your other devices."
            #endif
        case .waitingForFirstSync:
            return "Your tasks are on their way. This can take a minute on a new device."
        case .deviceOnly:
            return Persistence.startupError
        case .notSaved:
            return Persistence.localError
        default:
            return nil
        }
    }

    /// The detail is a problem (red), not a hint.
    var detailIsProblem: Bool {
        switch state {
        case .uploadsFailing, .failing, .accountNeedsAttention, .deviceOnly, .notSaved: return true
        default: return false
        }
    }

    /// "just now", "2 minutes ago", "yesterday".
    private static func relative(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "just now" }
        return date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }

    private static var deviceName: String {
        #if os(macOS)
        return "Mac"
        #else
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #endif
    }

    // MARK: - Uploads before Theo is suspended or quits

    /// Changes saved here that iCloud hasn't taken yet.
    var hasUnsentChanges: Bool {
        isLive && Persistence.storeKind == .cloud && ledger.hasUnsentChanges
    }

    /// Waiting for an upload makes sense: the store syncs, someone is signed in, there's a
    /// connection and uploads aren't being turned down.
    var canUploadNow: Bool {
        isLive && Persistence.storeKind == .cloud && isOnline
            && account != .noAccount && account != .needsAttention && uploads.lasting == nil
    }

    /// Waits until iCloud has taken this device's changes, at most `timeout` seconds. True when
    /// nothing is left to send; false when time ran out or sending can't work now (offline,
    /// signed out, a local or demo store).
    func waitForUpload(timeout: Double) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if !hasUnsentChanges { return true }
            guard canUploadNow, Date() < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(250))
        }
    }

    /// Whether quitting now should wait a moment for iCloud: something was just saved (or is
    /// still on its way up) and an upload can work.
    func shouldWaitForUpload(afterSaving saved: Bool) -> Bool {
        canUploadNow && (saved || hasUnsentChanges)
    }

    /// The real store has edits not saved yet.
    var hasUnsavedEdits: Bool {
        container?.mainContext.hasChanges ?? false
    }

    #if os(iOS)
    /// iOS suspends Theo moments after it leaves the screen (or after a banner action or a
    /// Siri request ran in the background): changes iCloud hasn't taken yet get up to 25 more
    /// seconds to go up, ending as soon as they're there.
    private func holdForUpload() {
        guard uploadHold == nil, hasUnsentChanges, canUploadNow else { return }
        let work = BackgroundWork.begin("Theo iCloud upload")
        uploadHold = Task { @MainActor [weak self] in
            _ = await self?.waitForUpload(timeout: 25)
            work.end()
            self?.uploadHold = nil
        }
    }
    #endif

    // MARK: - Watching

    private func startObserving() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else { return }
            let record = EventRecord(
                id: event.identifier,
                type: event.type,
                start: event.startDate,
                end: event.endDate,
                succeeded: event.succeeded,
                diagnosis: event.error.map { SyncMonitor.diagnose($0) }
            )
            MainActor.assumeIsolated { self?.handle(record) }
        })
        // Every save of the real store: something iCloud has to take.
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let saved = note.object as? ModelContext, saved.container === self.container,
                      SyncMonitor.savedSomething(note) else { return }
                self.savedHere()
            }
        })
        // Signed in or out, into another account, or the account needs confirming.
        observers.append(center.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccount(force: true) }
        })
        observers.append(center.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshAccount(force: true)
                // Another account: like the Thalia exchange (which clears `importSeenKey`), wait
                // for its first delivery again; Import from Notes stays held until then too.
                if Persistence.storeKind == .cloud { self.firstImportDone = false }
            }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccount() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.holdForUpload() }
        })
        #elseif os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshAccount() }
        })
        #endif
    }

    /// Online or not, as the system sees the connection (offline import errors are no "problem").
    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            MainActor.assumeIsolated { self?.setOnline(online) }
        }
        monitor.start(queue: .main)
        pathMonitor = monitor
    }

    private func setOnline(_ online: Bool) {
        guard online != isOnline else { return }
        isOnline = online
        // Back online: the account may have changed meanwhile.
        if online { refreshAccount() }
    }

    /// Asks CloudKit about the account (at most once a minute unless `force`). "Couldn't tell"
    /// keeps what was known, so it never raises an alarm. Also notices another account, or a
    /// sign-out, since Theo last looked (`StoreReset`).
    func refreshAccount(force: Bool = false) {
        guard let cloudContainer else { return }
        let now = Date()
        if !force, let lastAccountCheck, now.timeIntervalSince(lastAccountCheck) < 60 { return }
        lastAccountCheck = now
        Task { @MainActor [weak self] in
            guard let status = try? await cloudContainer.accountStatus() else { return }
            self?.apply(status)
            if await StoreReset.isSwitch(status, container: cloudContainer) {
                self?.accountSwitched()
            }
        }
    }

    /// This device signed out of iCloud or into another account. iCloud's copy of the old
    /// account's tasks leaves the device (they stay in iCloud), so what was known about sync
    /// starts over: Import from Notes, task numbers and Thalia wait for the new account's first
    /// delivery, and widgets, reminders and Spotlight rebuild from what the store holds now
    /// (`StoreReset`), a few seconds on and again once iCloud has set up the new account.
    /// Nothing is deleted here.
    private func accountSwitched() {
        guard isLive, Persistence.storeKind == .cloud else { return }
        let defaults = UserDefaults.standard
        // The same mark the Thalia exchange clears on another iCloud identity.
        defaults.set(false, forKey: ThaliaSettings.importSeenKey)
        firstImportDone = false
        firstSyncWaitStart = Date()
        lastImport = nil
        lastImportStarted = nil
        lastExport = nil
        defaults.removeObject(forKey: Self.lastImportKey)
        defaults.removeObject(forKey: Self.lastExportKey)
        // Changes saved under the old account never go to the new one.
        ledger = UploadLedger()
        uploads = SyncTrouble()
        downloads = SyncTrouble()
        setup = SyncTrouble()
        // For the sync report: when it happened (never which account).
        let line = "\(SyncEventLog.timestamp(Date())) account changed: widgets, reminders and Spotlight rebuilt"
        recentEvents = SyncEventLog.appending(line, to: recentEvents)
        defaults.set(recentEvents, forKey: Self.eventsKey)
        resetFollowUpPending = true
        StoreReset.announce(after: 5)
    }

    private func apply(_ status: CKAccountStatus) {
        let next: SyncSignals.Account
        switch status {
        case .available: next = .available
        case .noAccount: next = .noAccount
        case .restricted, .temporarilyUnavailable: next = .needsAttention
        case .couldNotDetermine: return
        @unknown default: return
        }
        if account != next { account = next }
    }

    /// A save on this device that changed something.
    private func savedHere() {
        ledger.saved(at: Date())
        #if os(iOS)
        // A banner action, a Siri request or a widget button saved while Theo isn't on screen.
        // Looked at a moment later: a save during launch comes before the app object is ready.
        Task { @MainActor [weak self] in
            guard UIApplication.shared.applicationState != .active else { return }
            self?.holdForUpload()
        }
        #endif
    }

    private static func savedSomething(_ note: Notification) -> Bool {
        let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
        return keys.contains { key in
            guard let ids = note.userInfo?[key.rawValue] as? [PersistentIdentifier] else { return false }
            return !ids.isEmpty
        }
    }

    // MARK: - Events

    /// What an iCloud event said, taken off the notification.
    private struct EventRecord {
        let id: UUID
        let type: NSPersistentCloudKitContainer.EventType
        let start: Date
        let end: Date?
        let succeeded: Bool
        let diagnosis: Diagnosis?
    }

    private func handle(_ event: EventRecord) {
        eventCount += 1
        if event.type == .import || event.type == .setup {
            if event.end == nil { runningFetches.insert(event.id) } else { runningFetches.remove(event.id) }
        }
        guard let end = event.end else {
            running[event.id] = event.start
            activityChanged()
            return
        }
        running[event.id] = nil
        activityChanged()
        let diagnosis = event.diagnosis
        switch event.type {
        case .import:
            if event.succeeded {
                setLastImport(end)
                lastImportStarted = event.start
                if let cleared = Self.cleared(downloads) { downloads = cleared }
                if !firstImportDone {
                    firstImportDone = true
                    // The same mark the Thalia exchange sets (Backups and task numbers wait for it).
                    UserDefaults.standard.set(true, forKey: ThaliaSettings.importSeenKey)
                }
            } else if let diagnosis {
                downloads.failed(diagnosis.message, passing: diagnosis.passing, definitive: diagnosis.definitive)
            }
        case .export:
            if event.succeeded {
                setLastExport(end)
                if let cleared = Self.cleared(uploads) { uploads = cleared }
                // Only what was saved before this upload started is surely in it.
                var covered = ledger
                covered.uploaded(startedAt: event.start)
                if covered != ledger { ledger = covered }
            } else if let diagnosis {
                uploads.failed(diagnosis.message, passing: diagnosis.passing, definitive: diagnosis.definitive)
            }
        case .setup:
            if resetFollowUpPending {
                // iCloud has set up after an account switch: the old account's tasks are gone
                // from the store by now, so widgets, reminders and Spotlight look once more.
                resetFollowUpPending = false
                StoreReset.announce(after: 2)
            }
            if event.succeeded {
                if let cleared = Self.cleared(setup) { setup = cleared }
            } else if let diagnosis {
                // Sync didn't start: worth saying at once, unless it's only the connection.
                setup.failed(diagnosis.message, passing: diagnosis.passing, definitive: true)
            }
        @unknown default:
            break
        }
        log(event, end: end)
    }

    /// One side worked: its trouble cleared, or nil when there was none. Only a real change is
    /// written back: every write (even of the same value) redraws the views that show the sync
    /// state.
    private static func cleared(_ side: SyncTrouble) -> SyncTrouble? {
        var next = side
        next.succeeded()
        return next == side ? nil : next
    }

    private func setLastImport(_ date: Date) {
        lastImport = date
        UserDefaults.standard.set(date, forKey: Self.lastImportKey)
    }

    private func setLastExport(_ date: Date) {
        lastExport = date
        UserDefaults.standard.set(date, forKey: Self.lastExportKey)
    }

    /// The cloud pulses only once an event has run for a moment, and stops when none runs.
    private func activityChanged() {
        dropStaleEvents()
        if running.isEmpty {
            activityWatch?.cancel()
            activityWatch = nil
            if showsActivity { showsActivity = false }
            return
        }
        guard activityWatch == nil else { return }
        activityWatch = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            while !Task.isCancelled {
                guard let self else { return }
                self.dropStaleEvents()
                if self.running.isEmpty {
                    if self.showsActivity { self.showsActivity = false }
                    self.activityWatch = nil
                    return
                }
                if !self.showsActivity { self.showsActivity = true }
                // Checked again now and then, so an end that never comes can't keep it pulsing.
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    private func dropStaleEvents() {
        let cutoff = Date().addingTimeInterval(-5 * 60)
        running = running.filter { $0.value > cutoff }
        runningFetches = runningFetches.filter { running[$0] != nil }
    }

    private func log(_ event: EventRecord, end: Date) {
        let line = SyncEventLog.line(
            type: Self.typeName(event.type),
            start: event.start,
            end: end,
            succeeded: event.succeeded,
            errorDomain: event.diagnosis?.domain,
            errorCode: event.diagnosis?.code,
            innerCodes: event.diagnosis?.innerCodes ?? []
        )
        recentEvents = SyncEventLog.appending(line, to: recentEvents)
        UserDefaults.standard.set(recentEvents, forKey: Self.eventsKey)
    }

    private static func typeName(_ type: NSPersistentCloudKitContainer.EventType) -> String {
        switch type {
        case .setup: return "setup"
        case .import: return "import"
        case .export: return "export"
        @unknown default: return "event"
        }
    }

    // MARK: - Errors in plain words

    /// What an error means for the user (`SyncDiagnosis`, shared with the watch).
    typealias Diagnosis = SyncDiagnosis.Result

    nonisolated static func diagnose(_ error: Error) -> Diagnosis {
        SyncDiagnosis.diagnose(error)
    }

    // MARK: - Sync report

    /// What Settings → Copy Sync Report puts on the clipboard: versions, the state, the last
    /// times and the last iCloud events with their error codes. Never a task's text, an
    /// account's ID or the device's name, so it's safe to paste anywhere.
    func report(at now: Date = Date()) -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        var lines: [String] = [
            "Theo sync report · \(SyncEventLog.timestamp(now))",
            "Theo \(version) (\(build)) · \(Self.systemDescription)",
            "Store: \(Self.storeDescription(storeSignal))",
            "Account: \(Self.accountDescription(account))",
            "Online: \(isOnline ? "yes" : "no")",
            "Status: \(statusText(at: now))",
            "First delivery on this device: \(firstImportDone ? "done" : "waiting")",
            "Last received: \(lastImport.map { SyncEventLog.timestamp($0) } ?? "never")",
            "Last sent: \(lastExport.map { SyncEventLog.timestamp($0) } ?? "never")",
            "Unsent changes here: \(hasUnsentChanges ? "yes" : "no")",
            "Failed uploads in a row: \(uploads.failuresInRow)",
            "Failed downloads in a row: \(downloads.failuresInRow)",
            "Events running: \(running.count)",
            "Startup problem: \(Persistence.startupError == nil ? "no" : "yes")",
            "",
            recentEvents.isEmpty ? "No iCloud events recorded yet." : "Last \(recentEvents.count) iCloud events:",
        ]
        lines += recentEvents
        return lines.joined(separator: "\n")
    }

    /// The report on the clipboard.
    func copyReport() {
        let text = report()
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    private static var systemDescription: String {
        #if os(macOS)
        return "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"
        #else
        return "\(deviceName) · iOS \(UIDevice.current.systemVersion)"
        #endif
    }

    private static func storeDescription(_ store: SyncSignals.Store) -> String {
        switch store {
        case .cloud: return "iCloud"
        case .local: return "this device only"
        case .memory: return "memory only (not saved)"
        case .demo: return "demo data"
        }
    }

    private static func accountDescription(_ account: SyncSignals.Account) -> String {
        switch account {
        case .available: return "signed in"
        case .noAccount: return "not signed in"
        case .needsAttention: return "needs attention"
        case .unknown: return "not known yet"
        }
    }
}
