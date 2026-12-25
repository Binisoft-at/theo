import SwiftUI
import SwiftData
import Accessibility
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

enum SidebarItem: Hashable {
    case today
    case plan
    case overview
    /// The mail Theo read and sorted (`MailPage`).
    case mail
    /// Theo's take on the open tasks (`BuddyPage`).
    case buddy
    case allTasks
    /// A saved view (`SavedView`).
    case view(UUID)
    case upcoming
    case priority
    case matrix
    case quickEntry
    case history
    case trash
    case group(UUID)
    case tag(String)
}

struct IndentRequest: Equatable {
    let id = UUID()
    let taskID: UUID
    /// +1 = subtask of the line above, -1 = out one level.
    let delta: Int
}

/// Move Up / Move Down (⌥⌘↑/↓): one place in the list as it's shown (ranked), not in the
/// stored order, which no page shows.
struct MoveRequest: Equatable {
    let id = UUID()
    let taskID: UUID
    let up: Bool
}

/// Mark as Done (⌘Return) on lines the list on screen shows (`AppModel.rowIDsOnScreen`): that
/// list checks them off as Space does and moves on to the next open line.
struct CheckRequest: Equatable {
    let id = UUID()
    let taskIDs: [UUID]
    /// The line was being typed in: on iPhone and iPad typing goes on in the next open line, on
    /// the Mac the keys go back to the list.
    var typedLine = false
}

/// A keyboard on iPhone or iPad: the cursor goes into a line of the list on screen, its first
/// open one (Return in the search field) or its last (↑ in the empty bottom bar).
struct LineCursorRequest: Equatable {
    let id = UUID()
    let first: Bool
}

/// ⌘← / ⌘→ on Plan: Plan's day one day back or on (Plan takes it and resets it). Its own id, so
/// the same step twice still counts as a change.
struct PlanStep: Equatable {
    let id = UUID()
    let delta: Int
}

/// A favorite group or view as the Go menu lists it (⌃⌘1–9), in the sidebar's order.
struct FavoritePage {
    let item: SidebarItem
    let title: String
}

/// iPhone tab bar: four tabs and Search, so iOS never folds one into "More". Overview lives
/// in the Lists grid.
enum PhoneTab: Hashable {
    case today, plan, mail, lists, search
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    var message: String
    var symbol: String = "checkmark.circle.fill"
    var undo: (() -> Void)?

    /// Something went wrong (a triangle symbol): drawn in red and kept on screen longer.
    var isWarning: Bool { symbol.hasPrefix("exclamationmark") }

    static func == (lhs: Toast, rhs: Toast) -> Bool { lhs.id == rhs.id }
}

/// A request to show the interactive tour (all of it, the essentials, or only what's new).
struct TourRequest: Identifiable {
    let id = UUID()
    let steps: [TutorialStep]
    /// Closing it counts as having seen the tour. A single tip from More Tips doesn't: a
    /// first tour or a What's New still waiting would be skipped otherwise.
    var marksSeen = true
}

/// Which tasks the stand overview covers.
struct StandScope: Identifiable {
    let id = UUID()
    /// nil: every group.
    var groupID: UUID?
}

/// A sheet that acts on one or more tasks.
struct TaskBatch: Identifiable {
    let id = UUID()
    let tasks: [TaskItem]
}

enum GroupEditorTarget: Identifiable {
    case new
    /// A new subgroup inside this group.
    case subgroup(TaskGroup)
    case edit(TaskGroup)

    var id: String {
        switch self {
        case .new: "new"
        case .subgroup(let parent): "sub-" + parent.uuid.uuidString
        case .edit(let group): group.uuid.uuidString
        }
    }
}

/// A task being dragged onto the Eisenhower canvas from the composer's handle.
struct MatrixDrag: Equatable {
    var title: String
    /// Finger position in global coordinates.
    var location: CGPoint
}

/// App-wide UI state shared by all windows (and the macOS menu bar extra).
@MainActor
@Observable
final class AppModel {
    let container: ModelContainer
    let sync: SyncMonitor
    /// The tour's practice page: nothing is remembered and nothing leaves the page.
    let isSandbox: Bool

    var selection: SidebarItem? = .today
    var compactColumn: NavigationSplitViewColumn = .detail
    var detailPath = NavigationPath()
    /// iPhone: a single Notes-style stack (lists → page → day).
    var phonePath = NavigationPath()
    var phoneTab: PhoneTab = .today

    var detailTask: TaskItem?
    #if os(iOS)
    /// A reminder, Siri, a link or a focus banner that came while a sheet held typed work, and
    /// when: carried out once that sheet has closed (`runPendingFromOutside()`).
    @ObservationIgnored var pendingFromOutside: OutsideRequest?
    @ObservationIgnored var pendingFromOutsideAt: Date?
    #endif
    /// The task whose stand is open (what was worked on, what's still open).
    var standTask: TaskItem?
    /// What's typed in each page's bottom bar and not added yet, so switching pages (or Select
    /// on iPhone) doesn't lose it. Kept while Theo runs.
    @ObservationIgnored var composerDrafts: [String: String] = [:]
    /// The last ⌘X on a list: pasted back as it is, the cut lines themselves come back (with
    /// their finished steps, Power Hours, deadlines and numbers) instead of new ones made from
    /// the text. Kept while Theo runs.
    @ObservationIgnored var lastCut: CutMark?
    /// Screenshots only ("-TheoComposerDemo 'Call mom Monday'"): the bottom bar starts with these
    /// words typed and the keyboard up.
    @ObservationIgnored var composerDemoText: String?
    /// iPhone and iPad: how tall each bottom bar on screen is, so the toast rises above it
    /// instead of landing on the field (the tallest one counts while Today and Plan are both
    /// alive).
    var composerHeights: [UUID: CGFloat] = [:]
    /// The overview of every task's stand, of one group (with its subgroups) or of all.
    var standOverview: StandScope?
    var moveBatch: TaskBatch?
    var dateBatch: TaskBatch?
    var tagBatch: TaskBatch?
    /// "Plan…": the day for these tasks, with each day's load (`PlanForSheet`).
    var planBatch: TaskBatch?
    var groupEditor: GroupEditorTarget?
    var showImport = false
    var showSettings = false
    /// "What were these appointments?" (`CalendarAssignSheet`).
    var showCalendar = false
    /// The mail whose details are open (`MailDetailSheet`).
    var mailDetailKey: MailSheetKey?
    /// The mail whose suggested task is being edited before it's added (`MailSuggestionSheet`).
    var mailSuggestionKey: MailSheetKey?
    /// The Mail page's editors, also opened from Settings → Connections → Mail.
    var showMailGroups = false
    /// An address of the owner's to put into a group: the groups editor offers it on top and
    /// picks it for a new group (from a mail's details: "Add … to a Group…").
    var mailGroupsAddress: String?
    var showMailRules = false
    var showMailInstructions = false
    /// The Settings group and section to open next (the Mail and Buddy pages' "Connect…"
    /// cards go to Connections → Mail or Claude); SettingsView takes it once it shows.
    var settingsRequest: SettingsRequest?
    #if os(macOS)
    /// `-TheoScreen settings` on the Mac: RootView opens the Settings window once it's up.
    var opensSettingsAtLaunch = false
    #endif
    var toast: Toast?
    var tour: TourRequest?
    /// The tour's practice-page model while the tour is open; menu commands go there.
    var tourModel: AppModel?

    /// The running focus timer, if any (kept across launches through `saveFocus()`).
    var focus: FocusSession?
    var showFocus = false
    /// A drag from the composer's matrix handle, shown on the full-screen canvas.
    var matrixDrag: MatrixDrag?
    /// The canvas's frame in global coordinates while it's on screen.
    var matrixCanvasFrame: CGRect = .zero
    /// An existing task being placed on the canvas.
    var matrixTask: TaskItem?
    /// Schedules the notifications for timed tasks (not on the tour's practice page).
    let reminders: ReminderScheduler?
    /// Daily safety copies of everything (Settings → Backups).
    let backups: BackupManager
    /// Appointments from the calendar that become work (Settings → Calendar).
    let calendar: CalendarBridge
    /// Tasks with a deadline and a time as appointments in a calendar (Settings → Calendar).
    let calendarExport: CalendarExporter
    /// The Mail page: mailboxes, the mail fetched here, Claude's sorting and suggestions
    /// (Settings → Connections → Mail and Claude).
    let mail: MailCenter
    /// "Theo's take" on the open tasks (the Buddy page), with Mail's Claude key and model.
    let buddy: BuddyCenter

    /// The composer's + being dragged over a list (global position), to insert a task there.
    var insertDragLocation: CGPoint?
    /// What the dragged + carries: the typed title, or empty for a blank line.
    var insertDragTitle = ""
    /// A circular hold-and-slide pick in progress (drawn by the window, above everything).
    var radialPick: RadialPick?
    /// The day whose review is open (today's, or a past day's from History).
    var reviewDay: DayRef?
    /// The Mac's inspector column: the selected task's details, editable in place.
    var showInspector = UserDefaults.standard.object(forKey: "inspector.shown") as? Bool ?? true
    /// The window's visible part in global coordinates, above the keyboard when it's up.
    @ObservationIgnored var visibleFrame: CGRect = .zero
    /// Set by the list on screen: inserts a task where the + was dropped; false if nowhere.
    @ObservationIgnored var insertHandler: ((CGPoint, ParsedEntry?) -> Bool)?
    @ObservationIgnored var insertHandlerOwner: UUID?
    /// Set by the same list: ⌘V of the last ⌘X into the bottom bar (Mac) brings those lines back
    /// to this page (`lastCut`); false when the text is anything else.
    @ObservationIgnored var cutPasteHandler: ((String) -> Bool)?
    /// The rows that list shows, so Mark as Done knows whether the list can check its tasks off
    /// and move on (`checkRequest`).
    @ObservationIgnored var rowIDsOnScreen: Set<String> = []
    /// Swipe-style indent / outdent requested from the menu bar; the list on screen resolves it.
    var indentRequest: IndentRequest?
    var moveRequest: MoveRequest?
    /// Mark as Done from the menu on lines the list on screen shows; that list resolves it.
    var checkRequest: CheckRequest?
    /// The task whose line is being typed in (set by the list on screen), so ⌘] / ⌘[ in the
    /// Mac's menu can indent it: the menu gets those keys before the line does.
    var editingTaskID: UUID?
    /// That line's title when typing in it began: search results and lists sorted by title read
    /// it, so the line stays put while it's typed in (it moves, or leaves, once it's left).
    var editingTaskTitle: String?
    /// The bottom bar's field and the search field have the cursor. Observed, so the Task
    /// menu dims with them: on iPad its keys and Esc fall back to the open Details task only
    /// when nothing is being typed anywhere.
    var composerFocused = false
    var searchFieldFocused = false

    /// Where menu-bar commands act: the practice page during the tour, otherwise this model.
    var commandTarget: AppModel { tourModel ?? self }

    /// Parents whose subtasks are folded away (this device only).
    private(set) var collapsedTaskIDs: Set<UUID> = []
    /// A task that should start inline editing as soon as its list shows it.
    var pendingEditTaskID: UUID?
    #if os(iOS)
    /// Details opened with ⌘I from the line being typed in: once they close, typing goes on in
    /// that line (`pendingEditTaskID`).
    @ObservationIgnored var resumeLineID: UUID?
    #endif
    /// Screenshots (-TheoPeek): the subtask whose place opens once its row shows.
    var peekAtLaunchID: UUID?

    /// Set to focus the quick entry field; the field resets it once focused.
    var wantsQuickEntryFocus = false
    /// iPhone and iPad with a keyboard: the list on screen puts the cursor in one of its lines
    /// (`requestLineCursor(first:)`), takes it and resets it.
    var lineCursorRequest: LineCursorRequest?
    /// Mac: set to hand the keyboard to the list on screen (after Esc in a line, a page picked
    /// from the Go menu, a search sent), so ↑↓, Space and Return work at once. The list on
    /// screen takes it and resets it. Set it on `commandTarget`, so the tour's practice list
    /// takes it while the tour is open.
    var wantsListFocus = false
    /// Mac: set by Details… (⌘I) to put the cursor in the details column's description; the
    /// column takes it and resets it, and the command drops it if no column took it soon.
    var wantsDetailsFocus = false
    /// "More Reminders…" in a task's menu: its details open with the reminders unfolded and in
    /// view. The details take it and reset it.
    var wantsDetailsReminders = false
    /// The day Plan should open on (set by `openPlan(on:)`); Plan takes it and resets it.
    var planDayRequest: Date?
    /// ⌘← / ⌘→ while Plan is in front: Plan steps its own day (see `PlanStep`).
    var planStepRequest: PlanStep?
    /// Mac and iPad: the toolbar search over every task. While it holds text, the results
    /// replace the page; a page change clears it.
    var searchText = ""
    /// Set by Find… (⌘F) to put the cursor in the search field; RootView resets it.
    var wantsSearchFocus = false
    /// The sidebar's Favorites, for the Go menu's ⌃⌘1–9. The sidebar keeps them current (the
    /// menu can't query the store on every redraw); the last ones stay while it's closed.
    var favoritePages: [FavoritePage] = []
    /// Selected rows in the current list (macOS + iOS edit mode).
    var selectedRowIDs: Set<String> = []
    /// iOS multi-select mode.
    var isSelecting = false

    /// The groups a system Focus shows (`FocusFilterState`, written by `TheoFocusFilter`); nil
    /// while no Focus filters Theo. Never on the tour's practice page.
    private(set) var focusFilterIDs: Set<UUID>?
    /// Today's "Show All": the Focus filter is set aside until the Focus changes.
    var focusFilterLifted = false

    /// "Show All" on Today or Plan: every group until the Focus changes. "Back to Focus" (`lifted`
    /// false) filters again.
    func liftFocusFilter(_ lifted: Bool = true) {
        guard focusFilterLifted != lifted else { return }
        Motion.animate(Motion.list) { focusFilterLifted = lifted }
        // The app icon's badge counts what Today shows, and the widgets list it.
        reminders?.scheduleSoon()
        NotificationCenter.default.post(name: WidgetSnapshotWriter.refreshRequest, object: nil)
    }

    /// The Focus's groups as Today, Plan, the menu bar panel and "What's Left Today" apply them
    /// (`focusFiltered(_:ids:)`): nil shows every group.
    var focusFilterShown: Set<UUID>? {
        focusFilterLifted ? nil : focusFilterIDs
    }

    /// The Focus's groups changed (a Focus turned on or off, its filter edited): the pages
    /// follow, and a "Show All" from before no longer holds.
    func applyFocusFilter(_ ids: Set<UUID>?) {
        guard ids != focusFilterIDs else { return }
        Motion.animate(Motion.list) {
            focusFilterIDs = ids
            focusFilterLifted = false
        }
        // The app icon's badge counts what Today shows.
        reminders?.scheduleSoon()
    }

    /// The model used by the scene; lets UIKit callbacks (Home Screen quick actions), notification
    /// actions and App Intents reach it. Strong, so Siri/Shortcuts still find it when Theo was
    /// launched in the background without a window.
    static var shared: AppModel?
    /// A row to select once the page `reveal(_:)` switched to is on screen (RootView applies it
    /// after it clears the old page's selection).
    @ObservationIgnored var pendingRevealRowID: String?

    /// Start of the current logical day, refreshed by `refreshDay()`.
    var dayStart: Date
    /// Days the Today tab is stepped away from today (−1: yesterday, 2: the day after
    /// tomorrow). Back to 0 when a new day starts.
    var todayOffset = 0

    /// The day the Today tab shows.
    var todayPageStart: Date {
        todayOffset == 0 ? dayStart : DayBoundary.current.dayStart(byAdding: todayOffset, to: dayStart)
    }

    /// Today shows the day `days` away from the one it shows now (0: back to today).
    func stepToday(by days: Int) {
        todayOffset = days == 0 ? 0 : todayOffset + days
    }

    /// Today shows the day of `date` (from the date picker).
    func showOnToday(_ date: Date) {
        todayOffset = DateText.dayDelta(date, today: dayStart)
    }

    /// Listens for failed saves (`TaskStore.save()` posts "TheoSaveFailed").
    @ObservationIgnored private var saveFailureObserver: NSObjectProtocol?
    /// When the last "Couldn't save" toast showed: at most one a minute.
    @ObservationIgnored private var lastSaveWarning: Date?
    /// iCloud has delivered (an import finished) since Theo last came back: launched, came to
    /// the front, the Mac woke. The cleanup that deletes for good waits for it (`purgeWhenDelivered`).
    @ObservationIgnored private var importedSinceActive = false
    /// When Theo last came back (see `importedSinceActive`).
    @ObservationIgnored private var activeSince = Date()
    /// The cleanup was due but waits for iCloud's next delivery.
    @ObservationIgnored private var purgeOwed = false
    /// Follows the store's settled bursts while a cleanup is owed (set up the first time one is).
    @ObservationIgnored private var purgeFollower: NSObjectProtocol?
    @ObservationIgnored private var deliveryObservers: [NSObjectProtocol] = []

    init(container: ModelContainer, isSandbox: Bool = false) {
        self.container = container
        self.isSandbox = isSandbox
        // The practice page's saves never go to iCloud: its monitor reads as synced.
        self.sync = SyncMonitor(container: isSandbox ? nil : container)
        self.dayStart = DayBoundary.current.start(of: Date())
        // No reminders on the practice page or the screenshot demo data, nor on the temporary
        // in-memory store Theo falls back to when it couldn't open its data (a rebuild from that
        // empty store would remove every reminder already scheduled on this device).
        let realStore = !isSandbox && !Persistence.isDemo && Persistence.storeKind != .memory
        self.reminders = realStore ? ReminderScheduler(container: container) : nil
        self.backups = BackupManager(container: container, enabled: !isSandbox && !Persistence.isDemo)
        // Not on the practice page, nor on the empty fallback store (its tasks would be lost).
        self.calendar = CalendarBridge(inert: isSandbox || (!Persistence.isDemo && Persistence.storeKind == .memory))
        self.calendarExport = CalendarExporter(inert: isSandbox || (!Persistence.isDemo && Persistence.storeKind == .memory))
        // The same: no mail, no Claude, no iCloud or Keychain on the practice page or the fallback.
        self.mail = MailCenter(inert: isSandbox || (!Persistence.isDemo && Persistence.storeKind == .memory))
        self.buddy = BuddyCenter(inert: isSandbox || (!Persistence.isDemo && Persistence.storeKind == .memory))
        guard !isSandbox else { return }
        focus = Self.loadFocus()
        // A Focus that turned on while Theo wasn't running (RootView asks the system again once
        // a window is up).
        focusFilterIDs = FocusFilterState.groupIDs
        // One-time repairs only on the real store: on the in-memory fallback they would mark
        // themselves done without touching anything.
        if realStore {
            store.syncImportanceWithPriority()
            store.applyDefaultEstimateOnce()
        }
        let stored = UserDefaults.standard.stringArray(forKey: Prefs.collapsedTasks) ?? []
        collapsedTaskIDs = Set(stored.compactMap(UUID.init(uuidString:)))
        // A save that fails keeps failing, and everything after it would be lost on quit: say so.
        saveFailureObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("TheoSaveFailed"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let message = note.userInfo?["message"] as? String ?? "unknown error"
            MainActor.assumeIsolated {
                self?.reportSaveFailure(message)
            }
        }
        if realStore && Persistence.storeKind == .cloud { watchDeliveries() }
        applyLaunchArguments()
        if let selection, selection != .today { go(selection) }
        AppModel.shared = self
        calendar.start(app: self)
        calendarExport.start(app: self)
        mail.start(app: self)
        buddy.start(app: self)
    }

    var store: TaskStore { TaskStore(context: container.mainContext) }

    func refreshDay() {
        let start = DayBoundary.current.start(of: Date())
        // Appointments that ended since the last look (at most every five minutes).
        calendar.refreshIfStale()
        guard start != dayStart else { return }
        dayStart = start
        todayOffset = 0
        // A Mac can stay open for days without its window ever going inactive, so the new day
        // also empties expired trash and takes the daily backup.
        guard !isSandbox, !Persistence.isDemo, Persistence.storeKind != .memory else { return }
        purgeWhenDelivered()
        backups.backUpIfDue()
    }

    /// Empties the trash older than 30 days and puts away blank lines (`purgeExpired`), at
    /// launch and when a new day starts, but on a store that syncs only once iCloud has
    /// delivered since Theo came back (`UpkeepGate`): an iPad opened after a week, or a Mac that
    /// slept, would otherwise delete for good tasks another device restored meanwhile. Until
    /// then it's owed, and runs once a burst of saves and imports has settled after a delivery.
    func purgeWhenDelivered() {
        guard !isSandbox, !Persistence.isDemo, Persistence.storeKind != .memory else { return }
        // Signed out of iCloud: nothing comes and nothing it deletes goes anywhere.
        let syncs = Persistence.storeKind == .cloud && sync.account != .noAccount
        guard UpkeepGate.mayRun(storeSyncs: syncs, imported: importedSinceActive, since: activeSince,
                                now: Date(), patience: nil) else {
            purgeOwed = true
            if purgeFollower == nil {
                // In upkeep's turn, after the task numbers and repairs (`TaskNumbering`).
                purgeFollower = StoreSettled.observe(.upkeep, in: container) { [weak self] _ in
                    guard let self, self.purgeOwed else { return }
                    self.purgeWhenDelivered()
                }
            }
            return
        }
        purgeOwed = false
        // The line being typed in or shown in Details is in use, however long it sat empty.
        let inUse = Set([editingTaskID, pendingEditTaskID, detailTask?.uuid].compactMap { $0 })
        store.withoutUndo { store.purgeExpired(sparing: inUse) }
    }

    /// Details open on a task another device deleted, or that a restored backup replaced: the
    /// sheet closes and says why (as on the watch), so nothing typed goes into a line nobody
    /// sees. Whether it's still in the store is asked before anything else is read from it.
    func closeDetailsIfGone() {
        guard let task = detailTask else { return }
        if task.modelContext == nil || task.isDeleted {
            detailTask = nil
            show("That task was replaced on another device", symbol: "exclamationmark.triangle.fill")
        } else if task.deletedAt != nil {
            let title = task.trimmedTitle
            detailTask = nil
            show(title.isEmpty ? "That task was deleted on another device" : "“\(title)” was deleted on another device",
                 symbol: "trash.fill") { [weak self] in
                self?.store.restoreWithBlock([task])
            }
        }
    }

    /// After an iCloud import: `closeDetailsIfGone` once it has been merged into the main
    /// context, a moment after the import ends.
    private func checkDetailsAfterImport() {
        guard detailTask != nil else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            self?.closeDetailsIfGone()
        }
    }

    /// Theo came back (to the front, out of the background, a background refresh, a Mac out of
    /// sleep) or is about to be away: what this device holds may be old until iCloud delivers
    /// again.
    func awaitFreshDelivery() {
        importedSinceActive = false
        activeSince = Date()
    }

    /// Notes iCloud's deliveries for `purgeWhenDelivered`, and forgets them whenever Theo comes
    /// back, so a delivery from before a long sleep doesn't count.
    private func watchDeliveries() {
        deliveryObservers.append(CloudImports.observe(in: container) { [weak self] in
            self?.importedSinceActive = true
            self?.checkDetailsAfterImport()
        })
        #if os(iOS)
        let center = NotificationCenter.default
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification] {
            deliveryObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.awaitFreshDelivery() }
            })
        }
        #elseif os(macOS)
        // Before the Mac sleeps too: the minute timer may check the new day before the wake is
        // announced.
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            deliveryObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.awaitFreshDelivery() }
            })
        }
        #endif
    }

    /// The red toast for a failed save, at most once a minute (every later save fails too).
    private func reportSaveFailure(_ message: String) {
        let now = Date()
        if let lastSaveWarning, now.timeIntervalSince(lastSaveWarning) < 60 { return }
        lastSaveWarning = now
        show("Couldn't save: \(message)", symbol: "exclamationmark.triangle.fill")
    }

    #if os(iOS)
    /// The tab bar is on screen (a compact width: the iPhone, an iPad window narrowed in Split
    /// View or Stage Manager), not the split view. RootView sets `tabsShown` as the width
    /// changes; until then (and on the tour's practice page) the device decides.
    var showsTabs: Bool { tabsShown ?? (UIDevice.current.userInterfaceIdiom == .phone) }
    /// See `showsTabs`.
    var tabsShown: Bool?

    /// The window narrowed from the split view to the tab bar: the page the split view showed
    /// stays in front, in its tab (a list page on the Lists tab's stack), as `go(_:)` puts it.
    func showInTabs(_ item: SidebarItem?) {
        switch item {
        case nil, .today?:
            phoneTab = .today
        case .plan?:
            phoneTab = .plan
        case .mail?:
            phoneTab = .mail
        case let page?:
            // The stack first, so the tab's change finds a page on it and keeps the selection.
            phonePath = NavigationPath([page])
            phoneTab = .lists
        }
    }
    #endif

    /// A deleted group's page leaves the screen the same way from everywhere (the editor, the
    /// sidebar, a section header): where the tab bar shows (the iPhone, a narrow iPad window)
    /// the Lists tab goes back to its list (no "Group Not Found" left behind), elsewhere Today
    /// opens.
    func leaveDeletedGroup(_ id: UUID) {
        let onIt = selection == .group(id)
        #if os(iOS)
        // The Lists tab's stack also while the split view shows: a window narrowed later
        // shows it.
        phonePath = NavigationPath()
        if showsTabs {
            if onIt { selection = nil }
            return
        }
        #endif
        if onIt { go(.today) }
    }

    /// A page opened from inside another (a subgroup, "Open as Page"): on the Lists tab (the
    /// iPhone, a narrow iPad window) it goes on top of the pages there, so Back returns to the
    /// page it came from.
    func open(_ item: SidebarItem) {
        #if os(iOS)
        if showsTabs, phoneTab == .lists, !phonePath.isEmpty {
            selection = item
            phonePath.append(item)
            return
        }
        #endif
        go(item)
    }

    func go(_ item: SidebarItem) {
        detailPath = NavigationPath()
        searchText = ""
        selection = item
        compactColumn = .detail
        switch item {
        case .today:
            phoneTab = .today
        case .plan:
            phoneTab = .plan
        case .mail:
            phoneTab = .mail
        default:
            // Overview and Buddy are cards in the Lists grid: pushed on its stack like the others.
            phoneTab = .lists
            phonePath = NavigationPath([item])
        }
    }

    /// Plan, opened on `day` (the day a page or a line is about) instead of the one picked
    /// there last. A day that's over opens on today.
    func openPlan(on day: Date) {
        planDayRequest = day
        go(.plan)
    }

    /// The logical day as stored in `plannedDay` (midnight of that calendar day).
    var todayKey: Date { Calendar.current.startOfDay(for: dayStart) }

    func plan(_ tasks: [TaskItem], for day: Date?) {
        // Nothing selected (⌥⌘J, ⌥⌘L): no "0 planned" message.
        guard !tasks.isEmpty else { return }
        // The store plans whole blocks (subtasks too) and starts or ends each line's run of
        // plans, so Undo puts back both values for every line it can touch. Old ongoing logs
        // inside a block keep their day, unless one was passed in itself.
        let passed = Set(tasks.map(ObjectIdentifier.init))
        var layouts: [UUID?: SectionLayout] = [:]
        var seen = Set<ObjectIdentifier>()
        // The days a line was on the plan, too: undone, today isn't kept as a day it was planned.
        var before: [(task: TaskItem, day: Date?, since: Date?, history: [String])] = []
        for task in tasks {
            let layout = layouts[task.groupID] ?? store.layout(for: task.groupID)
            layouts[task.groupID] = layout
            for line in layout.block(of: task) where !seen.contains(ObjectIdentifier(line)) {
                seen.insert(ObjectIdentifier(line))
                guard line.loggedFor == nil || passed.contains(ObjectIdentifier(line)) else { continue }
                before.append((task: line, day: line.plannedDay, since: line.plannedSince, history: line.plannedDays))
            }
        }
        store.plan(tasks, for: day)
        var label = ""
        if let day {
            let delta = DateText.dayDelta(day, today: dayStart)
            label = delta == 0 ? "today" : (delta == 1 ? "tomorrow" : day.formatted(.dateTime.weekday(.wide).day().month()))
        }
        let message = day == nil
            ? (tasks.count == 1 ? "Taken off the plan" : "\(tasks.count) taken off the plan")
            : (tasks.count == 1 ? "Planned for \(label)" : "\(tasks.count) planned for \(label)")
        show(message, symbol: "calendar.badge.checkmark") { [weak self] in
            for item in before {
                var changed = false
                if item.task.plannedDay != item.day {
                    item.task.plannedDay = item.day
                    changed = true
                }
                if item.task.plannedSince != item.since {
                    item.task.plannedSince = item.since
                    changed = true
                }
                if item.task.plannedDays != item.history {
                    item.task.plannedDays = item.history
                    changed = true
                }
                if changed { item.task.touch() }
            }
            self?.store.save()
        }
    }

    /// ⌘N, the Home Screen's New Task and the Quick Add hotkey. Plan, Upcoming and Priority keep
    /// their page, because they have a bar of their own (Plan's plans for the day it shows);
    /// pages without one send the task to Today.
    func requestQuickEntry() {
        switch selection {
        case .history, .trash, .matrix, .overview, .mail, .buddy, .none: go(.today)
        // A group that's gone (deleted on another device) has no bar: Today.
        case .group(let id) where store.group(id: id) == nil: go(.today)
        default: if phonePath.isEmpty { go(selection ?? .today) }
        }
        // Search results have no bar: back to the page.
        searchText = ""
        detailPath = NavigationPath()
        compactColumn = .detail
        wantsQuickEntryFocus = true
    }

    func endSelection() {
        isSelecting = false
        selectedRowIDs = []
    }

    /// iPhone and iPad with a keyboard: the cursor goes into the first or the last open line of
    /// the list on screen. A request no list took soon is dropped, so a list shown later never
    /// takes the keyboard.
    func requestLineCursor(first: Bool) {
        let request = LineCursorRequest(first: first)
        lineCursorRequest = request
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            if self?.lineCursorRequest == request { self?.lineCursorRequest = nil }
        }
    }

    /// ⌘V of the text the last ⌘X put on the clipboard (the Mac), while every cut line is still in
    /// Recently Deleted: the lines themselves come back (finished steps, Power Hours, deadlines,
    /// descriptions, reminders and numbers as they were), filed at the bottom of `groupID`, or
    /// where they were when that's their group (`keepsGroups`: each where it was), and on the plan
    /// of `plansFor` (a day's page). False when the text is anything else (another app's, edited,
    /// a second ⌘V): then it's pasted as new lines.
    func putBackCut(_ text: String, toGroup groupID: UUID?, keepsGroups: Bool, plansFor: Date?) -> Bool {
        guard let mark = lastCut, TaskClipboard.sameText(text, mark.text) else { return false }
        let store = self.store
        let lines = mark.lineIDs.compactMap { store.task(id: $0) }
        guard lines.count == mark.lineIDs.count, lines.allSatisfy({ $0.deletedAt != nil }) else { return false }
        lastCut = nil
        let roots = mark.rootIDs.compactMap { store.task(id: $0) }
        var moved = false
        Motion.animate(Motion.list) {
            store.restore(lines)
            // Pasted on a day's page: on that day's plan, as pasted lines are.
            if let plansFor {
                let unplanned = roots.filter { !$0.isDone && !$0.isPlanned(for: plansFor) }
                if !unplanned.isEmpty { store.plan(unplanned, for: plansFor) }
            }
            // Its toast offers Undo (back where they were before the cut).
            let moving: [TaskItem] = keepsGroups ? [] : roots.filter { $0.groupID != groupID }
            if !moving.isEmpty {
                self.move(moving, toGroup: groupID)
                moved = true
            }
        }
        if !moved {
            show("Put back " + Counted.text(roots.count, "task"), symbol: "arrow.uturn.backward") { [weak self] in
                Motion.animate(Motion.list) { _ = store.delete(lines) }
                // Cut again: ⌘V brings these same lines back once more (the line the Mac
                // selects then is noted afresh, `TaskListView.followSelection`).
                var again = mark
                again.followRowID = nil
                self?.lastCut = again
            }
        }
        #if os(iOS)
        if isSelecting { selectedRowIDs = Set(roots.map(\.rowID)) }
        #else
        selectedRowIDs = Set(roots.map(\.rowID))
        #endif
        return true
    }

    func show(_ message: String, symbol: String = "checkmark.circle.fill", undo: (() -> Void)? = nil) {
        let toast = Toast(message: message, symbol: symbol, undo: undo)
        Motion.animate(Motion.layout) { self.toast = toast }
        let id = toast.id
        // VoiceOver says what happened, and that it can be undone (the toast isn't where its
        // focus is). Said a moment later: the change that made the toast (a row going, a dialog
        // or sheet closing) moves VoiceOver's focus first, and reading that would cut it off.
        let spoken = undo == nil ? message : message + ". Undo available"
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            if self.toast?.id == id { AccessibilityNotification.Announcement(spoken).post() }
        }
        // Undo and warnings stay long enough to be read and reached; longer with VoiceOver or
        // Switch Control, which take a while to get there.
        let assisted = Self.assistiveTechRunning
        let seconds = undo == nil && !toast.isWarning ? (assisted ? 4 : 2.2) : (assisted ? 10 : 4.5)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if self.toast?.id == id {
                Motion.animate(Motion.layout) { self.toast = nil }
            }
        }
    }

    /// VoiceOver or Switch Control is on: a toast stays longer, so its Undo can be reached.
    static var assistiveTechRunning: Bool {
        #if os(iOS)
        return UIAccessibility.isVoiceOverRunning || UIAccessibility.isSwitchControlRunning
        #elseif os(macOS)
        return NSWorkspace.shared.isVoiceOverEnabled || NSWorkspace.shared.isSwitchControlEnabled
        #else
        return false
        #endif
    }

    // MARK: - Actions used by menus, swipes and keyboard commands

    func delete(_ tasks: [TaskItem]) {
        guard !tasks.isEmpty else { return }
        let deleted = store.delete(tasks)
        let label = deleted.count == 1 ? "Deleted “\(deleted[0].trimmedTitle)”" : "Deleted \(deleted.count) tasks"
        show(label, symbol: "trash.fill") { [weak self] in
            self?.store.restore(deleted)
        }
    }

    /// The row checkbox (see `check(_:)`).
    func toggle(_ task: TaskItem) {
        check(task)
    }

    /// Files tasks under another group, with Undo. Arriving there can add the group's traits
    /// (importance, PH, tags, a deadline) and a suggestion; Undo takes those back too.
    func move(_ tasks: [TaskItem], toGroup groupID: UUID?) {
        guard !tasks.isEmpty else { return }
        var seen = Set<ObjectIdentifier>()
        var before: [MoveSnapshot] = []
        for task in tasks {
            for line in store.layout(for: task.groupID).block(of: task) where !seen.contains(ObjectIdentifier(line)) {
                seen.insert(ObjectIdentifier(line))
                before.append(MoveSnapshot(line))
            }
        }
        store.move(tasks, toGroup: groupID)
        let name = store.group(id: groupID)?.displayName ?? "Quick Entry"
        show("Moved to \(name)", symbol: "folder.fill") { [weak self] in
            for snapshot in before { snapshot.restore() }
            self?.store.save()
        }
    }

    /// Folds or unfolds a parent's subtasks.
    func toggleSubtasks(_ task: TaskItem) {
        if collapsedTaskIDs.contains(task.uuid) {
            collapsedTaskIDs.remove(task.uuid)
        } else {
            collapsedTaskIDs.insert(task.uuid)
        }
        saveCollapsed()
    }

    /// Opens what hides a task: its folded group (and the groups it sits in) and folded tasks
    /// above it, so a revealed or searched task can be seen.
    func unfoldPath(to task: TaskItem) {
        let groups = store.liveGroups()
        var group = task.group
        var seen = Set<UUID>()
        while let current = group, current.deletedAt == nil, !seen.contains(current.uuid) {
            if current.isCollapsed { store.setCollapsed(current, false) }
            seen.insert(current.uuid)
            group = current.parentUUID.flatMap { id in groups.first { $0.uuid == id } }
        }
        let layout = store.layout(for: task.groupID)
        guard var index = layout.index(of: task) else { return }
        let parents = Checklist.parents(depths: layout.depths)
        var changed = false
        while let parent = parents[index] {
            if collapsedTaskIDs.contains(layout.items[parent].uuid) {
                collapsedTaskIDs.remove(layout.items[parent].uuid)
                changed = true
            }
            index = parent
        }
        if changed { saveCollapsed() }
    }

    private func saveCollapsed() {
        guard !isSandbox else { return }
        UserDefaults.standard.set(collapsedTaskIDs.map(\.uuidString), forKey: Prefs.collapsedTasks)
    }

    /// Adds an empty subtask under `parent` (unfolding it) and starts editing it.
    func addSubtask(to parent: TaskItem) {
        if collapsedTaskIDs.contains(parent.uuid) {
            collapsedTaskIDs.remove(parent.uuid)
            saveCollapsed()
        }
        let child = store.addSubtask(ParsedEntry(title: ""), to: parent)
        pendingEditTaskID = child.uuid
    }

    // MARK: - Tour

    /// Shows the tour on first launch, or the steps added since the last one someone saw.
    /// A device that has never shown the tour first gives iCloud a moment: the tour version seen
    /// on the other devices comes from there (`SyncedSettings`), so a new Mac or a reinstall shows
    /// only what's new, and "What's new" shows on one device, not on each.
    func offerTourIfNeeded(waited: Bool = false) {
        guard !isSandbox, !Persistence.isDemo, tour == nil else { return }
        let seen = UserDefaults.standard.integer(forKey: Prefs.tourSeenVersion)
        if !waited, Persistence.storeKind == .cloud, seen < TutorialCatalog.version {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(seen == 0 ? 20 : 6))
                // A new device: the tour waits for iCloud's first delivery (at most a minute
                // more), so it doesn't start while the tasks are still arriving underneath. Not
                // when nothing can arrive (signed out, offline, sync failing).
                var extra = 0
                while self.sync.state == .waitingForFirstSync && extra < 60 {
                    try? await Task.sleep(for: .seconds(5))
                    extra += 5
                }
                // Not over what's being typed or an open sheet (it wouldn't appear at all): up
                // to two minutes more, then the next launch offers it again.
                var busy = 0
                while self.tourWouldInterrupt && busy < 120 {
                    try? await Task.sleep(for: .seconds(2))
                    busy += 2
                }
                // A sheet that just closed finishes sliding away first.
                if busy > 0 { try? await Task.sleep(for: .seconds(1)) }
                guard !self.tourWouldInterrupt else { return }
                self.offerTourIfNeeded(waited: true)
            }
            return
        }
        let steps = TutorialCatalog.steps(newerThan: UserDefaults.standard.integer(forKey: Prefs.tourSeenVersion))
        guard !steps.isEmpty else { return }
        tour = TourRequest(steps: steps)
    }

    /// Someone is typing (a line or the bottom bar) or a sheet is up: the tour offered on its
    /// own waits, as it would cover the keyboard or, over a sheet, silently not appear.
    var tourWouldInterrupt: Bool {
        if editingTaskID != nil || composerDrafts.values.contains(where: { !$0.isEmpty }) { return true }
        #if os(iOS)
        return detailTask != nil || standTask != nil || standOverview != nil || moveBatch != nil || dateBatch != nil
            || tagBatch != nil || planBatch != nil || groupEditor != nil || reviewDay != nil
            || showImport || showFocus || showSettings || showCalendar || mailSheetOpen
        #else
        // The details are a sheet on the Mac only when opened from History (`detailTask`); the
        // inspector column needs no wait.
        return detailTask != nil || standTask != nil || standOverview != nil || moveBatch != nil || dateBatch != nil
            || tagBatch != nil || planBatch != nil || groupEditor != nil || reviewDay != nil || showImport || showFocus
            || showCalendar || mailSheetOpen
        #endif
    }

    /// The whole tour, every step (Take the Tour, the Help menu).
    func startTour() {
        tour = TourRequest(steps: TutorialCatalog.steps)
    }

    /// A tour of just these steps: a tip from More Tips (Settings → Backups & Help), which
    /// doesn't count as having seen the tour.
    func startTour(_ steps: [TutorialStep]) {
        guard !steps.isEmpty else { return }
        tour = TourRequest(steps: steps, marksSeen: false)
    }

    func finishTour() {
        if tour?.marksSeen ?? true {
            UserDefaults.standard.set(TutorialCatalog.version, forKey: Prefs.tourSeenVersion)
        }
        tour = nil
    }

    /// No Deadline. A repeat needs a date, so it ends too: that one says so, with Undo (the
    /// rule would be gone for good otherwise).
    func removeDeadline(_ tasks: [TaskItem]) {
        let before = tasks.map { (task: $0, due: $0.dueDate, timed: $0.dueHasTime, rule: $0.recurrenceRaw, anchor: $0.repeatAnchorDay) }
        Motion.animate(Motion.list) { store.setDue(tasks, nil) }
        let ended = before.filter { !$0.rule.isEmpty }
        guard !ended.isEmpty else { return }
        let message = ended.count == 1 ? "Deadline and repeat removed" : "\(ended.count) repeats ended"
        show(message, symbol: "repeat") { [weak self] in
            for item in before {
                item.task.dueDate = item.due
                item.task.dueHasTime = item.timed
                item.task.recurrenceRaw = item.rule
                item.task.repeatAnchorDay = item.anchor
                item.task.touch()
            }
            self?.store.save()
        }
    }

    /// "Tomorrow" (Plan for Tomorrow): onto tomorrow's plan.
    func deferToTomorrow(_ tasks: [TaskItem]) {
        plan(tasks, for: DayBoundary.current.dayStart(byAdding: 1, to: dayStart))
    }

    /// The selected tasks in a fixed order (list position, then id), so commands that take the
    /// first one don't pick a different task each time.
    var selectedTasks: [TaskItem] {
        let ids = selectedRowIDs.compactMap { id -> UUID? in
            guard id.hasPrefix("t-") else { return nil }
            return UUID(uuidString: String(id.dropFirst(2)))
        }
        guard !ids.isEmpty else { return [] }
        // A fetch each for a few lines; with many selected (⌘A) one fetch for all of them,
        // instead of one per line on every redraw of the inspector and the menus.
        let found: [TaskItem]
        if ids.count <= 3 {
            found = ids.compactMap { store.task(id: $0) }
        } else {
            found = store.liveTasks(withIDs: ids)
        }
        return found
            .filter { $0.deletedAt == nil }
            .inManualOrder()
    }

    // MARK: - Launch arguments (screenshots)

    /// Made-up stands for the screenshots (demo data only).
    private func seedDemoStands(_ task: TaskItem, second: TaskItem?) {
        guard Persistence.isDemo, !task.hasStand else { return }
        let now = Date()
        var latest = StandEntry(at: now.addingTimeInterval(-50 * 60), worked: "Section two drafted, numbers checked",
                                open: "Summary and a last read-through", powerHoursDone: 0, powerHoursOpen: 1)
        latest.focusSeconds = task.focusSeconds
        task.standEntries = [
            StandEntry(at: now.addingTimeInterval(-26 * 3600), worked: "Outline and first section written",
                       open: "Numbers for section two, then the summary", powerHoursDone: 0.5, powerHoursOpen: 1.5),
            latest,
        ]
        // A focus stretch since: the new stand starts with it as done.
        task.focusSeconds += 40 * 60
        if let second, !second.hasStand {
            second.standEntries = [StandEntry(at: now.addingTimeInterval(-3 * 3600), worked: "Called twice, left a message",
                                              open: "Wait for the call back, then confirm by mail")]
        }
        store.save()
    }

    #if os(iOS)
    /// Screenshots: Settings once the window has its final size. Presented at once, an iPad's
    /// sheet could go up while the window still switched from the phone's tabs to the split
    /// view, and be gone again.
    private func presentSettingsAtLaunch() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            ShotLog.note("settings presented")
            self?.showSettings = true
        }
    }
    #endif

    private func applyLaunchArguments() {
        let args = ProcessInfo.processInfo.arguments
        // Theo, the task buddy, in screenshots: -TheoBuddyQuiet sets Quiet for the run, every
        // other demo run starts from the standard again (a setting stays on the simulator).
        // -TheoDayDone (the day's plan all checked off) is made with the demo data (DemoData).
        if Persistence.isDemo {
            let presence: BuddyPresence = args.contains("-TheoBuddyQuiet") ? .quiet : .standard
            UserDefaults.standard.set(presence.rawValue, forKey: Prefs.buddyPresence)
        }
        if args.contains("-TheoTour") { startTour() }
        // The first-run tour (the essentials), as a new user sees it.
        if args.contains("-TheoTourFirstRun") { tour = TourRequest(steps: TutorialCatalog.steps(newerThan: 0)) }
        if let index = args.firstIndex(of: "-TheoComposerDemo"), index + 1 < args.count {
            composerDemoText = args[index + 1]
            wantsQuickEntryFocus = true
        }
        // Today stepped to another day ("-TheoTodayOffset -1": yesterday).
        if let index = args.firstIndex(of: "-TheoTodayOffset"), index + 1 < args.count, let offset = Int(args[index + 1]) {
            todayOffset = offset
        }
        if let index = args.firstIndex(of: "-TheoScreen"), index + 1 < args.count {
            switch args[index + 1] {
            case "upcoming": selection = .upcoming
            case "priority": selection = .priority
            case "matrix": selection = .matrix
            case "plan": selection = .plan
            case "history": selection = .history
            case "quick": selection = .quickEntry
            case "overview": selection = .overview
            // The made-up mail (`MailDemo`); with -TheoMailEmpty (or "mail-empty") the page
            // shows its first-run card instead (`MailPage.showsEmptyDemo`).
            case "mail", "mail-empty": selection = .mail
            case "mail-finance":
                // The Finance page, its mail bundled by sender (the demo has Zahlfix's).
                selection = .mail
                mail.selectPage(.topic(.finance))
            case "mail-groups":
                // The groups editor over Mail: the owner's addresses to pick from.
                selection = .mail
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    self.openMailGroups(adding: nil)
                }
            case "mail-detail":
                // The first important mail's details, once the demo mail is in.
                selection = .mail
                Task { @MainActor in
                    for _ in 0..<8 {
                        try? await Task.sleep(for: .seconds(0.75))
                        if let first = self.mail.sections.important.first {
                            self.mailDetailKey = MailSheetKey(first.id)
                            return
                        }
                    }
                }
            case "buddy": selection = .buddy
            case "alltasks": selection = .allTasks
            case "review":
                selection = .today
                reviewDay = DayRef(start: dayStart)
            case "work":
                if let work = store.liveGroups().first(where: { $0.name == "Work" }) { selection = .group(work.uuid) }
            case "sidebar":
                selection = nil
                compactColumn = .sidebar
                phoneTab = .lists
            case "tag":
                // The demo's most used tag, with its page's bottom bar.
                var counts: [String: Int] = [:]
                for task in store.liveTasks() where !task.isDone { for tag in task.tags { counts[tag, default: 0] += 1 } }
                if let top = counts.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key { selection = .tag(top) }
            case "settings":
                #if os(macOS)
                // The Settings window (its tabs), once the main window is up. RootView opens it:
                // only SwiftUI's openSettings action can, the old menu selector does nothing now.
                opensSettingsAtLaunch = true
                #else
                // Settings' four groups.
                presentSettingsAtLaunch()
                #endif
            case "settings-thalia", "settings-calendar", "settings-tips", "settings-appearance", "settings-mail",
                 "settings-claude":
                // The group with that section, scrolled to it (`SettingsView.launchSection`);
                // More Tips opened; General with Appearance (Theo's setting) at its top.
                #if os(iOS)
                presentSettingsAtLaunch()
                #endif
            case "group-thalia":
                // The Work group with a Thalia category, its editor opened at the Thalia section.
                if let work = store.liveGroups().first(where: { $0.name == "Work" }) {
                    work.setExtra(TheoExchange.categoryKey, "3.2")
                    work.setExtra(TheoExchange.categoryTitleKey, "Kunden")
                    selection = .group(work.uuid)
                    groupEditor = .edit(work)
                }
            case "focus":
                selection = .today
                showFocus = true
            case "focus-running":
                // The timer running on today's first task, a third of the way through.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    let planned = store.liveTasks().filter { !$0.isDone && $0.isPlanned(for: dayStart) }
                    startFocus(on: planned.first)
                    if var session = focus {
                        session.startedAt = Date().addingTimeInterval(-session.duration / 3)
                        focus = session
                    }
                }
            case "planfor":
                // "Plan…" for today's top task: the day with what each one holds.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    if let task = self.topTaskPlannedToday() { self.planBatch = TaskBatch(tasks: [task]) }
                }
            case "calendar":
                // The demo's made-up appointments, waiting to be answered.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    self.showCalendar = true
                }
            case "import":
                // Import from Notes with a made-up note pasted in (`ImportView`): its preview.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1))
                    self.showImport = true
                }
            case "stand", "stand-overview":
                // Today's top task (and the next one) with a few stands, the stand or the overview open.
                selection = .today
                let screen = args[index + 1]
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    let planned = self.store.liveTasks().filter { !$0.isDone && $0.isPlanned(for: self.dayStart) }
                    guard let first = self.topTaskPlannedToday() ?? planned.first else { return }
                    self.seedDemoStands(first, second: planned.first { $0 !== first })
                    if screen == "stand" { self.standTask = first } else { self.standOverview = StandScope(groupID: nil) }
                }
            case "edit-line":
                // Today's top task being typed in: the keyboard with its bar of line tools.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    if let task = self.topTaskPlannedToday() { self.pendingEditTaskID = task.uuid }
                }
            case "select":
                // Select on Today with three tasks picked: the bar of bulk actions.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    // The top three of the ranked page, so the ticks show at the top.
                    let day = self.dayStart
                    let planned = self.store.liveTasks().activeOnly(self.store.liveGroups())
                        .filter { !$0.isDone && $0.indent == 0 && $0.isPlanned(for: day) }
                        .sorted { $0.matrixScore(today: day) > $1.matrixScore(today: day) }
                    self.isSelecting = true
                    self.selectedRowIDs = Set(planned.prefix(3).map(\.rowID))
                }
            case "toast":
                // A swipe's Undo toast over Today, set directly so it's still there for the shot.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    self.toast = Toast(message: "Planned for Tomorrow", symbol: "moon.zzz.fill", undo: {})
                }
            case "select-toast":
                // Select with three tasks picked and an action's Undo toast: it sits above the
                // bar of bulk actions.
                selection = .today
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    let day = self.dayStart
                    let planned = self.store.liveTasks().activeOnly(self.store.liveGroups())
                        .filter { !$0.isDone && $0.indent == 0 && $0.isPlanned(for: day) }
                        .sorted { $0.matrixScore(today: day) > $1.matrixScore(today: day) }
                    self.isSelecting = true
                    self.selectedRowIDs = Set(planned.prefix(3).map(\.rowID))
                    try? await Task.sleep(for: .seconds(0.5))
                    self.toast = Toast(message: "3 planned for tomorrow", symbol: "calendar.badge.checkmark", undo: {})
                }
            case "work-subgroups":
                // Work with its switched-off subgroups switched on: the page reads their lines too.
                if let work = store.liveGroups().first(where: { $0.name == "Work" }) {
                    for child in store.liveGroups() where child.parentUUID == work.uuid && !child.isActive {
                        store.setActive(child, true)
                    }
                    selection = .group(work.uuid)
                }
            default: selection = .today
            }
        }
        // The highest-ranked task on today's page, shown with its details: the Mac's details
        // column (-TheoSelectFirst) or the iPhone's details sheet (-TheoDetailFirst).
        let selectFirst = args.contains("-TheoSelectFirst")
        let detailFirst = args.contains("-TheoDetailFirst")
        if selectFirst || detailFirst {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                // With -TheoRemindersOpen: a task with a time, whose reminders can be shown.
                let timed = args.contains("-TheoRemindersOpen")
                    ? store.liveTasks().first { !$0.isDone && $0.dueHasTime && $0.dueDate != nil } : nil
                guard let task = timed ?? topTaskPlannedToday() else {
                    ShotLog.note("no task for the details")
                    return
                }
                ShotLog.note("details for \(task.title), \(detailFirst ? "sheet" : "Mac column")")
                if detailFirst {
                    detailTask = task
                } else {
                    showDetails(task)
                }
            }
        }
        // The search over every task with a few letters typed ("-TheoSearch re"): the iPad's
        // toolbar field and its results.
        if let index = args.firstIndex(of: "-TheoSearch"), index + 1 < args.count {
            let text = args[index + 1]
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                ShotLog.note("search for \(text)")
                self.searchText = text
            }
        }
        #if os(iOS)
        // The iPad turned to landscape ("-TheoLandscape"): the lines' readable width with the
        // sidebar beside them. Asked for once the window is up (on a slow runner half a minute
        // after launch).
        if args.contains("-TheoLandscape") {
            Task { @MainActor in
                for _ in 0..<90 {
                    let active = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive })
                    if let scene = active as? UIWindowScene {
                        try? await Task.sleep(for: .seconds(1))
                        ShotLog.note("landscape asked")
                        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                            ShotLog.note("landscape refused: \(error.localizedDescription)")
                        }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
                ShotLog.note("landscape: no window")
            }
        }
        #endif
        if args.contains("-TheoPeek") { seedDemoPeek() }
        // A Focus that shows only the demo's Work group: Today's note under its card, and Plan
        // and the menu bar panel without the other groups.
        if args.contains("-TheoFocusFilter"), let work = store.liveGroups().first(where: { $0.name == "Work" }) {
            focusFilterIDs = [work.uuid]
            // With -TheoFocusShowAll: after "Show All", the note offers "Back to Work".
            focusFilterLifted = args.contains("-TheoFocusShowAll")
            ShotLog.note("Focus filter on Work")
        }
        if args.contains("-TheoRadialDemo") {
            // The circular picker opened from the send button, pointing at 1 PH.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                let bounds = visibleFrame.isEmpty ? CGRect(x: 0, y: 0, width: 402, height: 874) : visibleFrame
                let origin = CGPoint(x: bounds.maxX - 34, y: bounds.maxY - 120)
                var pick = RadialPick(title: "Power Hours", options: QuickEntryBar.estimateOptions, origin: origin, location: origin, bounds: bounds)
                let target = pick.layout.position(of: 4)
                pick.location = target
                pick.selection = pick.layout.selection(at: target)
                radialPick = pick
            }
        }
    }

    /// Screenshots (-TheoPeek): a subtask two levels down, planned for today without the tasks
    /// it sits in, at the top of Today with its place open.
    private func seedDemoPeek() {
        guard let groceries = store.liveTasks().first(where: { $0.title == "Groceries" && $0.indent == 0 }) else { return }
        let market = store.addSubtask(ParsedEntry(title: "Farmers market"), to: groceries)
        let tomatoes = store.addSubtask(ParsedEntry(title: "Tomatoes"), to: market)
        store.addSubtask(ParsedEntry(title: "Fresh herbs"), to: market)
        let honey = store.addSubtask(ParsedEntry(title: "Honey"), to: market)
        honey.isDone = true
        honey.completedAt = Date().addingTimeInterval(-3600)
        for task in store.layout(for: groceries.groupID).block(of: groceries) {
            task.plannedDay = nil
            task.plannedSince = nil
        }
        tomatoes.plannedDay = dayStart
        tomatoes.plannedSince = dayStart
        tomatoes.importance = Matrix.importance(forLevel: 10)
        tomatoes.priority = Matrix.priority(forImportance: tomatoes.importance)
        // Due today too, so it ranks first and its row is on screen.
        tomatoes.dueDate = Calendar.current.startOfDay(for: dayStart)
        store.save()
        peekAtLaunchID = tomatoes.uuid
    }

    /// The open task planned for today that ranks first (a top-level line when there is one).
    private func topTaskPlannedToday() -> TaskItem? {
        // Today leaves out switched-off groups, so the pick does too.
        let planned = store.liveTasks().activeOnly(store.liveGroups()).filter { !$0.isDone && $0.isPlanned(for: dayStart) }
        let roots = planned.filter { $0.indent == 0 }
        let candidates = roots.isEmpty ? planned : roots
        return candidates.min { a, b in
            let scoreA = a.matrixScore(today: dayStart)
            let scoreB = b.matrixScore(today: dayStart)
            return scoreA != scoreB ? scoreA > scoreB : a.sortOrder < b.sortOrder
        }
    }
}

/// Lines cut with ⌘X (`AppModel.lastCut`): the text put on the clipboard, the lines that start
/// each cut block, and every line that went.
struct CutMark {
    var text: String
    var rootIDs: [UUID]
    var lineIDs: [UUID]
    /// The line the Mac selected once the cut lines went (`TaskListView.followSelection`).
    var followRowID: String? = nil
}

/// What moving a task to another group can change (its place, and what the new group's traits
/// add), so Undo puts all of it back.
private struct MoveSnapshot {
    let task: TaskItem
    let group: TaskGroup?
    let sortOrder: Double
    let indent: Int
    let importance: Double
    let priorityRaw: Int
    let estimate: Double
    let tagsRaw: String
    let dueDate: Date?
    let dueHasTime: Bool
    let repeatAnchorDay: Int?
    let traitProposalGroupID: UUID?

    init(_ task: TaskItem) {
        self.task = task
        group = task.group
        sortOrder = task.sortOrder
        indent = task.indent
        importance = task.importance
        priorityRaw = task.priorityRaw
        estimate = task.estimate
        tagsRaw = task.tagsRaw
        dueDate = task.dueDate
        dueHasTime = task.dueHasTime
        repeatAnchorDay = task.repeatAnchorDay
        traitProposalGroupID = task.traitProposalGroupID
    }

    func restore() {
        task.group = group
        task.sortOrder = sortOrder
        task.indent = indent
        task.importance = importance
        task.priorityRaw = priorityRaw
        task.estimate = estimate
        task.tagsRaw = tagsRaw
        task.dueDate = dueDate
        task.dueHasTime = dueHasTime
        task.repeatAnchorDay = repeatAnchorDay
        task.traitProposalGroupID = traitProposalGroupID
        task.touch()
    }
}

/// Screenshot runs (-TheoDemo) only: a line in the system log for each step the launch
/// arguments take, so CI's log shows where a screenshot went wrong.
enum ShotLog {
    static let isOn = ProcessInfo.processInfo.arguments.contains("-TheoDemo")

    static func note(_ text: @autoclosure () -> String) {
        guard isOn else { return }
        NSLog("TheoShot: %@", text())
    }
}
