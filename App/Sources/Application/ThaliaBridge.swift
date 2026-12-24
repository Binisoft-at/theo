import Foundation
import CoreData
import SwiftData
import Observation
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
import Security
#endif

// Theo → Thalia (Binisoft exchange, format v1; the rules are in TheoCore's `TheoExchange` and
// `ThaliaExchangeWriter`, the plan in docs/thalia-exchange.md). This target is the iPhone/iPad/Mac
// app only: the watch never reads or writes the exchange.

/// Theo's folder in the shared App Group, Thalia's catalog next to it, and the "changed" note.
enum ThaliaFolder {
    /// `<group>/Theo`; nil without the App Group (an unsigned build) and on a Mac whose signed app
    /// doesn't carry the group (macOS would ask about other apps' data otherwise). Call it off the
    /// main thread: on the Mac it reads the app's entitlements.
    static func appFolder() -> URL? {
        #if os(macOS)
        guard hasAppGroupEntitlement else { return nil }
        #endif
        guard let root = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: BinisoftExchange.appGroup) else {
            return nil
        }
        return root.appendingPathComponent(TheoExchange.appName, isDirectory: true)
    }

    /// Thalia's catalog on this device, read off the main thread; nil while Thalia hasn't written one
    /// here. With `-TheoThaliaCatalogDemo` (screenshots, demo data only) a neutral sample.
    static func loadCatalog() async -> ExchangeCatalog? {
        if Persistence.isDemo {
            return ProcessInfo.processInfo.arguments.contains("-TheoThaliaCatalogDemo") ? demoCatalog : nil
        }
        return await Task.detached(priority: .userInitiated) {
            appFolder().flatMap { ThaliaExchangeWriter.catalog(appFolder: $0) }
        }.value
    }

    /// Thalia may look right away (it also looks at launch, in the foreground and every 5 minutes).
    static func postChanged() {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFNotificationName(BinisoftExchange.changedNotification as CFString),
                                             nil, nil, true)
    }

    #if os(macOS)
    /// Whether the signed app carries `group.at.binisoft.shared`. Worked out once, off the main
    /// thread, on the first use (never during launch).
    static let hasAppGroupEntitlement: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil)
        return (value as? [String])?.contains(BinisoftExchange.appGroup) ?? false
    }()
    #endif

    private static let demoCatalog = ExchangeCatalog(
        generatedAt: "2026-11-22T06:00:00+01:00", week: "2026-W47",
        segment: .init(id: "seg-2", title: "Abschnitt 2"),
        goals: [.init(key: "1", title: "Gesundheit"), .init(key: "3", title: "Arbeit"), .init(key: "5", title: "Lesen")],
        categories: [.init(key: "1.2", goal: "1", title: "Sport / Verein", segment: "seg-2"),
                     .init(key: "3.2", goal: "3", title: "Kunden", segment: "seg-2"),
                     .init(key: "5", goal: "5", title: "Lesen", segment: "seg-2")]
    )
}

/// The switch "An Thalia liefern" (on unless switched off), the same on every iPhone, iPad and Mac
/// through iCloud's key-value store, and what this device last wrote.
@MainActor
@Observable
final class ThaliaSettings {
    static let shared = ThaliaSettings()

    private static let deliverKey = "thalia.deliver"
    /// This device's copy of the switch, for when iCloud isn't there yet.
    private static let localKey = "thalia.deliver.local"
    private static let lastWrittenKey = "thalia.lastWritten"
    /// Set once iCloud has delivered this store's data at least once (see `ThaliaExchange`).
    static let importSeenKey = "thalia.importSeen"

    private(set) var deliver: Bool
    /// When this device last changed a file for Thalia.
    private(set) var lastWritten: Date?
    /// When this device last compared its files with the tasks (also when nothing had changed).
    private(set) var lastChecked: Date?
    /// The last write that failed, in words (cleared by the next one that works).
    var lastFailure: String?
    /// Why nothing reaches Thalia from this device, nil when it does (or nothing was tried yet).
    var unavailable: String?
    /// Whether the switch's value is known here: iCloud had one, this device set it before, or
    /// iCloud had half a minute to deliver it. Until then a new device delivers nothing, so it
    /// can't send what another device switched off.
    private(set) var isKnown: Bool
    /// What "Alles neu an Thalia senden" (or the repair) did last, for the button's words.
    var resend: ResendState = .idle

    enum ResendState: Equatable {
        case idle
        /// Asked for, not written yet (it may wait for iCloud's first delivery here).
        case sending
        /// Every day written again at this time.
        case sent(Date)
        /// Not written: the shared folder is missing, or writing failed (`lastFailure` says so).
        case failed
    }

    @ObservationIgnored private var observer: NSObjectProtocol?

    private init() {
        let cloud = NSUbiquitousKeyValueStore.default
        let local = UserDefaults.standard
        let state = TheoExchange.deliverSwitch(cloud: cloud.object(forKey: Self.deliverKey) as? Bool,
                                               local: local.object(forKey: Self.localKey) as? Bool)
        deliver = state.isOn
        isKnown = state.isKnown
        lastWritten = local.object(forKey: Self.lastWrittenKey) as? Date
        observer = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                          object: cloud, queue: .main) { _ in
            MainActor.assumeIsolated { ThaliaSettings.shared.cloudChanged() }
        }
        cloud.synchronize()
        if !isKnown {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                ThaliaSettings.shared.isKnown = true
            }
        }
    }

    /// Switched on this device: every device follows through iCloud.
    func setDeliver(_ value: Bool) {
        isKnown = true
        guard value != deliver else { return }
        deliver = value
        UserDefaults.standard.set(value, forKey: Self.localKey)
        NSUbiquitousKeyValueStore.default.set(value, forKey: Self.deliverKey)
        NSUbiquitousKeyValueStore.default.synchronize()
        // Switched on again: every day with the time of writing, so it replaces the days the
        // switch emptied (they carry the time they were emptied).
        if value {
            ThaliaBridge.resendAll()
        } else {
            ThaliaBridge.scheduleSoon(after: 0.5)
        }
    }

    /// Switched on another device.
    private func cloudChanged() {
        isKnown = true
        guard let value = NSUbiquitousKeyValueStore.default.object(forKey: Self.deliverKey) as? Bool, value != deliver else { return }
        deliver = value
        UserDefaults.standard.set(value, forKey: Self.localKey)
        ThaliaBridge.scheduleSoon(after: 0.5)
    }

    func noteChecked(_ date: Date) {
        lastChecked = date
    }

    func noteWritten(_ date: Date) {
        lastWritten = date
        UserDefaults.standard.set(date, forKey: Self.lastWrittenKey)
    }
}

/// Starts the exchange once (from `TheoApp`): only with the store that syncs through iCloud (so every
/// device writes the same), never for the demo, the tour's practice store, the local or in-memory
/// fallback store, and never in previews.
@MainActor
enum ThaliaBridge {
    private static var exchange: ThaliaExchange?

    static func start(app: AppModel) {
        guard exchange == nil, !app.isSandbox, !Persistence.isDemo,
              ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" else { return }
        guard Persistence.storeKind == .cloud else {
            ThaliaSettings.shared.unavailable = "Auf diesem Gerät geht nichts an Thalia: Theo synchronisiert hier gerade nicht mit iCloud. Theo beenden und neu öffnen, und in iCloud angemeldet sein."
            return
        }
        _ = ThaliaSettings.shared
        exchange = ThaliaExchange(container: app.container)
    }

    static func scheduleSoon(after seconds: Double = 2) {
        exchange?.scheduleSoon(after: seconds)
    }

    /// Every day again from this device, stamped now (Settings → Thalia).
    static func resendAll() {
        exchange?.resendAll()
    }
}

/// Keeps Theo's day files and `source.json` in step with its synced store: rebuilt (from all of the
/// last 62 days) a couple of seconds after every save that changed something, after each iCloud
/// import, when Theo comes to the front (at most every ten minutes, on a new
/// day at once), when a new calendar day starts and when the switch or a group's category changes.
/// Building (from a context of its own) and writing happen off the main actor and never show an
/// error (problems go to the log).
@MainActor
final class ThaliaExchange {
    private let container: ModelContainer
    private var pending: Task<Void, Never>?
    private var writing = false
    private var writeAgain = false
    /// No App Group on this device (or, on a Mac, not in the signed app): nothing is built anymore.
    private var unavailable = false
    private let startedAt = Date()
    /// When the files were last built, and for which of Theo's days (`becameActive()`).
    private var lastBuiltAt: Date?
    private var lastBuiltDay: Date?
    /// A write found this device still waiting for its first iCloud delivery: the next import
    /// that works writes, whatever it brought.
    private var waitsForFirstImport = false
    private var observers: [NSObjectProtocol] = []
    #if os(iOS)
    /// Keeps Theo running while it writes as it goes to the background.
    private var backgroundWork: UIBackgroundTaskIdentifier = .invalid
    #endif

    init(container: ModelContainer) {
        self.container = container
        let center = NotificationCenter.default
        // Every save of Theo's store that changed something (a group's category is saved with
        // the group). An empty save changes nothing Thalia reads.
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let saved = note.object as? ModelContext, saved.container === self.container,
                      StoreSettled.changedSomething(note) else { return }
                self.changeArrived()
            }
        })
        // Tasks finished on another device arrive through iCloud: right after each import
        // (`CloudImports`).
        observers.append(CloudImports.observe(in: container) { [weak self] in self?.changeArrived() })
        // Every import that worked: the first one opens the gate (see `importSeen`), and a
        // write that waited for it goes now. A failed one changes nothing.
        observers.append(center.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil,
                                            queue: .main) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil, event.succeeded else { return }
            MainActor.assumeIsolated {
                UserDefaults.standard.set(true, forKey: ThaliaSettings.importSeenKey)
                guard let self else { return }
                self.importedThisLaunch = true
                self.repairIfDue()
                if self.waitsForFirstImport {
                    self.waitsForFirstImport = false
                    self.changeArrived()
                }
            }
        })
        // Another iCloud account: wait for its data before telling Thalia anything.
        observers.append(center.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { UserDefaults.standard.set(false, forKey: ThaliaSettings.importSeenKey) }
        })
        observers.append(center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleSoon() }
        })
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        // iOS may suspend Theo next (often right after a task is ticked off, on the way to Thalia):
        // the last change shouldn't wait for the next launch.
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.backgroundWork == .invalid {
                    self.backgroundWork = UIApplication.shared.beginBackgroundTask(withName: "Theo for Thalia") { [weak self] in
                        MainActor.assumeIsolated { self?.endBackgroundWork() }
                    }
                }
                self.writeNow()
            }
        })
        #elseif os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.becameActive() }
        })
        // A task ticked off just before ⌘Q still reaches Thalia.
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.writeBeforeQuitting() }
        })
        #endif
        scheduleSoon(after: Self.launchDelay)
    }

    /// Theo came to the front (on a Mac, every click into its window). Saves, imports and the
    /// day change write anyway, so the files are built again here only when the last build is
    /// ten minutes old, or was for an earlier day, or none has been made since launch.
    private func becameActive() {
        let day = DayBoundary.current.start(of: Date())
        if let last = lastBuiltAt, Date().timeIntervalSince(last) < Self.activationInterval, lastBuiltDay == day { return }
        scheduleSoon()
    }

    private static let activationInterval: TimeInterval = 10 * 60

    /// A save or an iCloud import: written a moment later, or right away while Theo is in the
    /// background on the iPhone (iOS may suspend it any second, and Thalia there would read the
    /// old files until Theo is opened again).
    private func changeArrived() {
        #if os(iOS)
        if UIApplication.shared.applicationState == .background {
            if backgroundWork == .invalid {
                backgroundWork = UIApplication.shared.beginBackgroundTask(withName: "Theo for Thalia") { [weak self] in
                    MainActor.assumeIsolated { self?.endBackgroundWork() }
                }
            }
            writeNow()
            return
        }
        #endif
        scheduleSoon()
    }

    /// Nothing is built in the first seconds after launch.
    private static let launchDelay = 5.0

    func scheduleSoon(after seconds: Double = 2) {
        guard !unavailable else { return }
        let wait = max(seconds, Self.launchDelay - Date().timeIntervalSince(startedAt))
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.writeNow()
        }
    }

    func writeNow() {
        pending?.cancel()
        pending = nil
        guard !unavailable else {
            finishBackgroundWork()
            return
        }
        // A new or reinstalled device (or another iCloud account) before iCloud has delivered
        // this store's data: what's here isn't the whole picture yet. The import starts the
        // next write.
        guard UserDefaults.standard.bool(forKey: ThaliaSettings.importSeenKey) else {
            ThaliaSettings.shared.unavailable = "Wartet auf den ersten iCloud-Abgleich auf diesem Gerät."
            waitsForFirstImport = true
            finishBackgroundWork()
            return
        }
        // The switch may still be on its way from iCloud on a new device.
        guard ThaliaSettings.shared.isKnown else {
            scheduleSoon(after: 5)
            finishBackgroundWork()
            return
        }
        // One write at a time; a change meanwhile writes once more afterwards.
        guard !writing else {
            writeAgain = true
            return
        }
        let deliver = ThaliaSettings.shared.deliver
        let startHour = DayBoundary.current.startHour
        let builtAt = Date()
        lastBuiltAt = builtAt
        lastBuiltDay = DayBoundary.current.start(of: builtAt)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let repair = repairNext
        repairNext = false
        writing = true
        let container = self.container
        // Built off the main actor too, from a context of its own: a group's whole history goes
        // along for nesting. It sees what's saved; an edit not saved yet writes again with its save.
        Task.detached(priority: .utility) { [weak self] in
            let outcome = Self.write(deliver: deliver, appVersion: version, now: Date(), repair: repair, records: {
                Self.buildRecords(in: ModelContext(container), including: deliver, startHour: startHour)
            })
            await self?.finished(outcome, repaired: repair)
        }
    }

    // MARK: - Repair

    /// Bumped when every device should send all its days once more (1: the days written before
    /// carried the time of writing, so a device that was behind could win; 2: a main task's own
    /// Power Hours no longer count once a subtask has some, also when it's finished on another
    /// day, so past days lose those facts; rewritten with their old stamps and fewer facts, Thalia
    /// would keep the larger, older files).
    private static let repairVersion = 2
    private static let repairKey = "thalia.repairedVersion"
    /// The next write sends every day again, stamped with the time of writing.
    private var repairNext = false
    private var importedThisLaunch = false
    private var repairTimer: Task<Void, Never>?

    /// After this launch's iCloud import has settled (half a minute without another one), this
    /// device sends every day once more with the time of writing, once per `repairVersion`: it has
    /// just been brought up to date, so its view replaces whatever an incomplete device left.
    private func repairIfDue() {
        guard importedThisLaunch, UserDefaults.standard.integer(forKey: Self.repairKey) < Self.repairVersion else { return }
        repairTimer?.cancel()
        repairTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled, let self else { return }
            self.resendAll()
        }
    }

    /// Settings → Thalia → "Alles neu senden": every day again from this device, as it is now.
    func resendAll() {
        guard !unavailable else {
            ThaliaSettings.shared.resend = .failed
            return
        }
        ThaliaSettings.shared.resend = .sending
        repairNext = true
        writeNow()
    }

    private func finished(_ outcome: Outcome, repaired: Bool = false) {
        writing = false
        switch outcome {
        case .unavailable:
            unavailable = true
            #if os(macOS)
            ThaliaSettings.shared.unavailable = "Auf diesem Mac geht nichts an Thalia: dieser Theo-Build hat keinen Zugriff auf den gemeinsamen Ordner mit Thalia."
            #else
            ThaliaSettings.shared.unavailable = "Auf diesem Gerät geht nichts an Thalia: der gemeinsame Ordner mit Thalia fehlt."
            #endif
            // Nothing will be written here: a resend that waited says so.
            if ThaliaSettings.shared.resend == .sending { ThaliaSettings.shared.resend = .failed }
        case .written(let date):
            ThaliaSettings.shared.unavailable = nil
            ThaliaSettings.shared.lastFailure = nil
            ThaliaSettings.shared.noteChecked(Date())
            if let date { ThaliaSettings.shared.noteWritten(date) }
            if repaired {
                UserDefaults.standard.set(Self.repairVersion, forKey: Self.repairKey)
                ThaliaSettings.shared.resend = .sent(Date())
            }
        case .failed:
            // Tried again with the next write, also the next time Theo comes to the front.
            if repaired {
                repairNext = true
                ThaliaSettings.shared.resend = .failed
            }
            lastBuiltAt = nil
            ThaliaSettings.shared.lastFailure = "Die Dateien für Thalia konnten nicht geschrieben werden. Theo versucht es bei der nächsten Änderung wieder."
            ThaliaSettings.shared.noteChecked(Date())
        }
        if writeAgain {
            writeAgain = false
            #if os(iOS)
            // On the way to the background: right away, while iOS still lets Theo run.
            if backgroundWork != .invalid {
                writeNow()
                return
            }
            #endif
            scheduleSoon(after: 0.5)
        }
        finishBackgroundWork()
    }

    private func finishBackgroundWork() {
        #if os(iOS)
        endBackgroundWork()
        #endif
    }

    #if os(iOS)
    private func endBackgroundWork() {
        guard backgroundWork != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundWork)
        backgroundWork = .invalid
    }
    #endif

    #if os(macOS)
    /// Right away and on the main thread: the app is about to quit, and the files are small.
    private func writeBeforeQuitting() {
        pending?.cancel()
        pending = nil
        guard !unavailable, UserDefaults.standard.bool(forKey: ThaliaSettings.importSeenKey),
              ThaliaSettings.shared.isKnown else { return }
        let deliver = ThaliaSettings.shared.deliver
        let startHour = DayBoundary.current.startHour
        let context = container.mainContext
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        _ = Self.write(deliver: deliver, appVersion: version, now: Date(), records: {
            Self.buildRecords(in: context, including: deliver, startHour: startHour)
        })
    }
    #endif

    /// Theo's synced store as plain values: every group; the finished tasks of about the last 62
    /// days with every other task of their groups (for how they nest); and when the tasks changed
    /// in that time last changed, trashed ones included (for the stamps). No tasks while the switch
    /// is off, so every day Thalia has is written empty. Reads `context` only (one made for this
    /// write off the main actor, the main one on quitting) and hands no models out, so nothing of
    /// the main actor's (no `TaskStore`, no `AppModel`) is used here.
    nonisolated private static func buildRecords(in context: ModelContext, including tasks: Bool, startHour: Int) -> Records {
        let liveGroups = FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.deletedAt == nil },
                                                    sortBy: [SortDescriptor(\TaskGroup.sortOrder)])
        let groupModels = (try? context.fetch(liveGroups)) ?? []
        let groups = groupModels.map(\.exchangeRecord)
        guard tasks else { return Records(tasks: [], groups: groups, changed: [:], dayStartHour: startHour) }
        // Only what the last 62 days (and a margin for time zones) can hold; History keeps the rest.
        let since = Date().addingTimeInterval(-Double(BinisoftExchange.keepDays + 2) * 86_400)
        let past = Date.distantPast
        let descriptor = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> {
            $0.deletedAt == nil && $0.isDone && ($0.completedAt ?? past) >= since
        })
        let finished = ((try? context.fetch(descriptor)) ?? []).filter { ($0.completedAt ?? past) >= since }
        // Every live task of the sections those are in (as Theo shows them: a task whose group is
        // gone is in Quick Entry).
        var sections: [UUID?: [TaskItem]] = [:]
        var needsQuickEntry = false
        for task in finished where sections[task.groupID] == nil {
            if let id = task.groupID, let group = task.group {
                sections[id] = (group.tasks ?? []).filter { $0.deletedAt == nil }
            } else if task.groupID == nil {
                needsQuickEntry = true
            }
        }
        if needsQuickEntry {
            sections[nil] = quickEntryTasks(in: context)
        }
        // The ID and the place kept at check-off only go into facts, so only lines finished in the
        // window need them: the rest of a group's history is there for nesting, not read twice.
        let all = sections.values.joined().map { task -> TheoExchange.TaskRecord in
            let inWindow = task.isDone && (task.completedAt ?? past) >= since
            return TheoExchange.TaskRecord(id: task.uuid.uuidString, title: task.title, groupID: task.group?.uuid.uuidString,
                                           isDone: task.isDone, completedAt: task.completedAt, estimate: task.estimate,
                                           sortOrder: task.sortOrder, indent: task.indent,
                                           idLabel: inWindow ? task.idLabel : nil, modifiedAt: task.modifiedAt,
                                           doneContext: inWindow ? task.doneContext : nil)
        }
        let recent = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.modifiedAt >= since })
        var changed: [String: Date] = [:]
        for task in (try? context.fetch(recent)) ?? [] {
            changed[task.uuid.uuidString] = task.modifiedAt
        }
        // The groups fetched above stay loaded until the tasks are read, so each task.group is one
        // already in this context, not read again while another change may be removing it (as in
        // Backups.snapshot).
        withExtendedLifetime(groupModels) {}
        return Records(tasks: Array(all), groups: groups, changed: changed, dayStartHour: startHour)
    }

    /// Quick Entry's lines as `TaskStore.sectionTasks(nil)` reads them (lines without a group, and
    /// the lines a deleted group left behind), from `context`.
    nonisolated private static func quickEntryTasks(in context: ModelContext) -> [TaskItem] {
        let loose = FetchDescriptor<TaskItem>(
            predicate: #Predicate<TaskItem> { $0.deletedAt == nil && $0.group == nil },
            sortBy: [SortDescriptor(\TaskItem.sortOrder)]
        )
        let goneGroups = FetchDescriptor<TaskGroup>(predicate: #Predicate<TaskGroup> { $0.deletedAt != nil })
        guard var found = try? context.fetch(loose), let gone = try? context.fetch(goneGroups) else {
            let live = FetchDescriptor<TaskItem>(predicate: #Predicate<TaskItem> { $0.deletedAt == nil },
                                                 sortBy: [SortDescriptor(\TaskItem.sortOrder)])
            return ((try? context.fetch(live)) ?? []).filter { $0.groupID == nil }
        }
        for group in gone { found += (group.tasks ?? []).filter { $0.deletedAt == nil } }
        return found.filter { $0.groupID == nil }.sorted { $0.sortOrder < $1.sortOrder }
    }

    struct Records: Sendable {
        var tasks: [TheoExchange.TaskRecord]
        var groups: [TheoExchange.GroupRecord]
        /// When tasks changed recently, by id (trashed ones too).
        var changed: [String: Date]
        /// Theo's day start ("New day starts at"): which finished lines count their Power Hours.
        var dayStartHour: Int
    }

    enum Outcome: Sendable {
        case unavailable
        /// When something changed, nil when everything already was as it should be.
        case written(Date?)
        case failed
    }

    /// Off the main actor: build the days, write what changed, tell Thalia.
    /// `repair`: every day again, stamped with the time of writing (see `repairIfDue`).
    /// One write at a time, also the one on quitting while a background write still runs: the
    /// store is read (`records`) inside the lock, so the newer one goes second and older data
    /// never lands last.
    nonisolated private static let writeLock = NSLock()

    nonisolated private static func write(deliver: Bool, appVersion: String?, now: Date, repair: Bool = false,
                                          records build: () -> Records) -> Outcome {
        writeLock.lock()
        defer { writeLock.unlock() }
        guard let folder = ThaliaFolder.appFolder() else { return .unavailable }
        let records = build()
        let groups = records.groups
        let today = ExchangeDate.day(now)
        let facts = deliver ? TheoExchange.facts(tasks: records.tasks, groups: groups, today: today,
                                                 dayStartHour: records.dayStartHour) : [:]
        // Each changed day says how new the changes behind it are, so an iPhone, iPad or Mac that
        // iCloud hasn't brought up to date can't replace a complete day in Thalia.
        let stamps = ThaliaExchangeWriter.Stamps(days: TheoExchange.dayStamps(tasks: records.tasks, groups: groups, today: today),
                                                 tasks: records.changed, useNow: repair)
        var changed = false
        var failed = false
        do {
            changed = try ThaliaExchangeWriter.sync(facts, source: TheoExchange.source, appFolder: folder, today: today, now: now,
                                                    mayEmptyAll: !deliver, stamps: stamps, rewriteAll: repair && deliver)
        } catch let error as ThaliaExchangeWriter.WriteError {
            // Some days were written all the same: Thalia is still told below.
            changed = error.changed
            failed = true
            print("Theo: exchange files for Thalia: \(error)")
        } catch {
            failed = true
            print("Theo: exchange files for Thalia not written: \(error)")
        }
        // No groups at all is a store that isn't filled yet: Thalia keeps the groups it knows.
        if deliver && !groups.isEmpty {
            do {
                let refs = TheoExchange.refs(groups: groups)
                if try ThaliaExchangeWriter.writeSource(refs: refs, appVersion: appVersion, source: TheoExchange.source,
                                                        app: TheoExchange.appName, appFolder: folder, now: now) {
                    changed = true
                }
            } catch {
                failed = true
                print("Theo: source.json for Thalia not written: \(error)")
            }
        }
        if changed { ThaliaFolder.postChanged() }
        if failed && !changed { return .failed }
        return .written(changed ? now : nil)
    }
}
