import SwiftUI
import SwiftData
import Combine
#if os(iOS)
import GameController
#endif

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.undoManager) private var undoManager
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// At the accessibility text sizes the iPad's sidebar gets wider, so names keep whole words.
    @Environment(\.dynamicTypeSize) private var typeSize
    /// What the tab bar had when the window last widened to the split view. Narrowed again with
    /// none of it changed, the tab bar keeps its own state (the Search tab, the Lists page, a
    /// Lists stack several pages deep).
    @State private var pageWhenWidened: SidebarItem?
    @State private var tabWhenWidened: PhoneTab?
    @State private var pathWhenWidened = NavigationPath()
    #else
    @Environment(\.openSettings) private var openSettings
    /// Handed to `MainWindow`, so "Open Theo", the Dock and the Keyboard Shortcuts window work
    /// also while the menu bar icon is hidden (it used to be the only one handing it over).
    @Environment(\.openWindow) private var openWindow
    #endif
    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceChoice.system.rawValue
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.textSize) private var textSizeRaw = TextSizeChoice.platformDefault.rawValue
    /// The search field (at the top of the Mac's sidebar, in the iPad's toolbar), focused by
    /// Find… (⌘F).
    @FocusState private var searchFocused: Bool
    /// What the iPad's and Mac's search looks for: the field's text once typing pauses
    /// (`followSearch()`), so the whole history isn't searched again with every letter. Cleared
    /// at once.
    @State private var searchQuery = ""
    #if os(macOS)
    /// The sidebar is hidden (`sidebarVisibility`): Find… shows it again before the search field
    /// takes the cursor.
    @SceneStorage("mac.sidebarHidden") private var sidebarHidden = false
    #endif

    private let clock = Timer.publish(every: 30, tolerance: 3, on: .main, in: .common).autoconnect()

    private var appearance: AppearanceChoice { AppearanceChoice(rawValue: appearanceRaw) ?? .system }
    private var accent: AccentChoice { AccentChoice(rawValue: accentRaw) ?? .standard }

    /// iPhone gets a tab bar (Today, Plan, Lists, Search); iPad and Mac get a split view.
    @ViewBuilder
    private var navigation: some View {
        #if os(iOS)
        if sizeClass == .compact {
            phoneTabs
        } else {
            splitView
        }
        #else
        splitView
            // Keeps the window on its screen, never hanging off its bottom (see `WindowFitter`).
            .background {
                WindowFitter()
                    .frame(width: 0, height: 0)
            }
        #endif
    }

    #if os(iOS)
    private var phoneTabs: some View {
        @Bindable var app = app
        return TabView(selection: $app.phoneTab) {
            Tab("Today", systemImage: "sun.max.fill", value: PhoneTab.today) {
                NavigationStack {
                    TodayView(dayStart: app.todayPageStart)
                        .navigationDestination(for: DayRef.self) { day in
                            DayPageView(day: day)
                        }
                }
            }
            Tab("Plan", systemImage: "calendar.badge.plus", value: PhoneTab.plan) {
                NavigationStack {
                    // Behind another tab, Plan fetches nothing (see `PlanView.init`).
                    PlanView(today: app.dayStart, isActive: app.phoneTab == .plan)
                }
            }
            Tab("Overview", systemImage: "chart.pie", value: PhoneTab.overview) {
                NavigationStack {
                    OverviewView()
                        // Back from a page pushed here: the Overview is in front again.
                        .onAppear { if app.phoneTab == .overview { app.selection = .overview } }
                        .navigationDestination(for: SidebarItem.self) { item in
                            DetailRouter(selection: item, dayStart: app.dayStart)
                                .onAppear { app.selection = item }
                        }
                        // History (pushed from "done in 7 days") opens its days in place.
                        .navigationDestination(for: DayRef.self) { day in
                            DayPageView(day: day)
                        }
                }
            }
            Tab("Lists", systemImage: "list.bullet", value: PhoneTab.lists) {
                NavigationStack(path: $app.phonePath) {
                    // The iPhone's Lists page lies on Theo's canvas, like the pages it opens
                    // (the iPad's sidebar and the Mac's keep the system's).
                    SidebarView(usesSelection: false, showsDayPages: false)
                        .theoPageBackground()
                        .navigationDestination(for: SidebarItem.self) { item in
                            DetailRouter(selection: item, dayStart: app.dayStart)
                                .onAppear { app.selection = item }
                        }
                        .navigationDestination(for: DayRef.self) { day in
                            DayPageView(day: day)
                        }
                }
            }
            Tab(value: PhoneTab.search, role: .search) {
                NavigationStack {
                    SearchPage()
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .onChange(of: app.phoneTab) { _, tab in
            // `selection` follows the page in front, so the Home Screen's New Task adds there
            // (Plan's bar plans for its day) and never jumps to a tab you've left.
            switch tab {
            case .today: app.selection = .today
            case .plan: app.selection = .plan
            case .overview: app.selection = .overview
            case .lists: if app.phonePath.isEmpty { app.selection = nil }
            case .search: app.selection = nil
            }
        }
    }
    #endif

    private var splitView: some View {
        @Bindable var app = app
        #if os(macOS)
        // The sidebar's visibility is bound, so Find… (⌘F) can bring a hidden sidebar back: its
        // search field sits at the top of it.
        return NavigationSplitView(columnVisibility: sidebarVisibility, preferredCompactColumn: $app.compactColumn) {
            splitSidebar
        } detail: {
            splitDetail
        }
        // One search over every task, from any page, always in sight at the top of the sidebar
        // as in Reminders (Find…, ⌘F, puts the cursor there). Esc or a page change clears it.
        .searchable(text: $app.searchText, placement: .sidebar, prompt: "Search all tasks")
        .searchFocused($searchFocused)
        // Return in the field: the keyboard goes to the results, so ↓ and Space work on them
        // (the search runs at once then, without waiting for the pause).
        .onSubmit(of: .search) {
            // Return goes to the results. When they weren't showing yet (Return right after a
            // paste), the list is first built, then asked for the keys a moment later.
            let wasShowing = !searchQuery.isEmpty
            searchQuery = app.searchText
            if wasShowing {
                app.wantsListFocus = true
            } else {
                let model = app
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(50))
                    model.wantsListFocus = true
                }
            }
        }
        .task(id: app.searchText) { await followSearch() }
        #else
        return NavigationSplitView(preferredCompactColumn: $app.compactColumn) {
            splitSidebar
        } detail: {
            splitDetail
        }
        .task(id: app.searchText) { await followSearch() }
        #endif
    }

    #if os(iOS)
    /// Return in the iPad's search field (`.onSubmit(of: .search)`). When the results weren't
    /// showing yet, their list is first built, then asked for the cursor a moment later.
    private func submitSearch() {
        let wasShowing = !searchQuery.isEmpty
        searchQuery = app.searchText
        guard GCKeyboard.coalesced != nil else { return }
        if wasShowing {
            app.requestLineCursor(first: true)
        } else {
            let model = app
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                model.requestLineCursor(first: true)
            }
        }
    }
    #endif

    /// The search field's text becomes the query once typing pauses for a moment (as in the
    /// Search tab); an emptied field at once.
    private func followSearch() async {
        if !app.searchText.isEmpty {
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
        }
        searchQuery = app.searchText
    }

    /// The split view's sidebar: every page and group.
    private var splitSidebar: some View {
        SidebarView(usesSelection: true)
            #if os(macOS)
            .shrinkableColumn("sidebar")
            // A little slimmer on the Mac, so a 13-inch MacBook's window leaves the page
            // room next to the details column.
            .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
            #else
            // At the accessibility text sizes "Upcoming" and "Priority" would otherwise break
            // in the middle of the word.
            .navigationSplitViewColumnWidth(min: 220,
                                            ideal: typeSize.isAccessibilitySize ? 360 : 260,
                                            max: typeSize.isAccessibilitySize ? 420 : 340)
            // Words and glyphs in the accent (the selected page, New Group, the header's
            // buttons) in its deeper shade in light mode: Notes Yellow on the grey selection
            // is hard to read. The coloured tiles keep their own colours.
            .tint(accent.ink)
            #endif
    }

    /// The split view's page, with the selected task's details beside it.
    private var splitDetail: some View {
        @Bindable var app = app
        let page = NavigationStack(path: $app.detailPath) {
            // An emptied field shows the page at once, without waiting for the query to follow.
            DetailRouter(selection: app.selection, dayStart: app.dayStart, search: app.searchText.isEmpty ? "" : searchQuery)
                .navigationDestination(for: DayRef.self) { day in
                    DayPageView(day: day)
                }
                #if os(macOS)
                .shrinkableColumn("page")
                #else
                // On the stack's page rather than around the stack, where Apple places no
                // toolbar search field on the iPad.
                // One search over every task, from any page (Find…, ⌘F). Esc or a page change
                // clears it.
                .searchable(text: $app.searchText, placement: .toolbar, prompt: "Search all tasks")
                .searchFocused($searchFocused)
                // Return with a keyboard attached: the cursor goes into the first result's line,
                // so the keys go on in the results (the on-screen Search key only closes the
                // keyboard). The search runs at once then, without waiting for the pause.
                .onSubmit(of: .search) { submitSearch() }
                // iPad: a task's details open as a sheet, as on the iPhone (`AppChrome`). A
                // column beside the list didn't work out in the split view: the system's
                // inspector took the page's whole bar away (title, buttons, search), and a
                // column of Theo's own at the page's trailing edge was laid out past the
                // screen's edge.
                #endif
        }
        #if os(macOS)
        return page
            // The space a wide window has to spare goes to the selected task's details.
            .inspector(isPresented: $app.showInspector) {
                TaskInspector()
                    .shrinkableColumn("details")
                    .inspectorColumnWidth(min: 260, ideal: 300, max: 440)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        // The column slides in and out instead of appearing at once.
                        Motion.animate(Motion.layout) { app.showInspector.toggle() }
                    } label: {
                        Label(app.showInspector ? "Hide Details" : "Show Details", systemImage: "sidebar.trailing")
                    }
                    .help("Details of the selected task (⌥⌘I)")
                }
            }
            .onChange(of: app.showInspector) { _, shown in
                UserDefaults.standard.set(shown, forKey: "inspector.shown")
            }
        #else
        return page
        #endif
    }

    #if os(macOS)
    /// The sidebar shown, or hidden (View → Hide Sidebar, its toolbar button, or dragged shut),
    /// remembered with the window.
    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { sidebarHidden ? .detailOnly : .all },
            set: { sidebarHidden = $0 == .detailOnly }
        )
    }

    /// Find… (⌘F): the cursor goes to the search field at the top of the sidebar. A hidden
    /// sidebar slides in first, and the field takes the cursor once it's on screen.
    private func focusSearch() {
        guard sidebarHidden else {
            searchFocused = true
            return
        }
        // A field that had the cursor when the sidebar was hidden may still count as focused:
        // cleared first, so setting it below is a change SwiftUI acts on.
        searchFocused = false
        Motion.animate(Motion.layout) { sidebarHidden = false }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            searchFocused = true
        }
    }
    #endif

    var body: some View {
        @Bindable var app = app
        navigation
        // Red when Theo couldn't open its storage, orange when it isn't syncing; nothing otherwise.
        .safeAreaInset(edge: .top, spacing: 0) {
            StorageWarningBanner()
        }
        .tint(accent.color)
        .preferredColorScheme(appearance.colorScheme)
        .modifier(AppChrome(app: app, accent: accent.color))
        // Outside the toasts and sheets, so they follow the text size too.
        .theoTextSize(TextSizeChoice(rawValue: textSizeRaw) ?? .platformDefault)
        #if os(iOS)
        .sheet(isPresented: $app.showSettings) {
            NavigationStack {
                SettingsView()
            }
            .tint(accent.color)
            // The screenshots wait for this, not for the flag.
            .onAppear { ShotLog.note("settings on screen") }
        }
        .onChange(of: app.showSettings) { _, shown in
            ShotLog.note("settings \(shown ? "up" : "closed")")
        }
        .fullScreenCover(item: $app.tour) { request in
            TutorialView(steps: request.steps) { app.finishTour() }
                .preferredColorScheme(appearance.colorScheme)
                .onAppear { ShotLog.note("tour up") }
        }
        #else
        .sheet(item: $app.tour) { request in
            TutorialView(steps: request.steps) { app.finishTour() }
                // Fits a 13-inch MacBook above the Dock: the practice page scrolls when it's short.
                .frame(minWidth: 700, idealWidth: 900, minHeight: 480, idealHeight: 780)
                .theoStoredTextSize()
        }
        #endif
        .onAppear {
            // Shake to undo / ⌘Z for every change, not just text.
            app.container.mainContext.undoManager = undoManager
            #if os(macOS)
            MainWindow.opener = openWindow
            #endif
            // A Find… from while no window was open would otherwise stay set, and the next ⌘F
            // would change nothing.
            app.wantsSearchFocus = false
        }
        .onChange(of: undoManager) { _, manager in
            app.container.mainContext.undoManager = manager
        }
        .task {
            // The Focus that's on now (a scene's first phase sends no change).
            Task { await TheoFocusFilter.reconcile(app) }
            try? await Task.sleep(for: .milliseconds(600))
            app.offerTourIfNeeded()
            // The daily backup at launch (a scene's first phase sends no change).
            app.backups.backUpIfDue()
            // New mail at launch, when the interval in Settings says it's time.
            app.mail.refreshPerInterval()
            #if os(macOS)
            if app.opensSettingsAtLaunch {
                app.opensSettingsAtLaunch = false
                try? await Task.sleep(for: .seconds(2))
                openSettings()
            }
            // Screenshots (-TheoFindHiddenSidebar): Find… while the sidebar is hidden brings it
            // back with the cursor in its search field.
            if ProcessInfo.processInfo.arguments.contains("-TheoFindHiddenSidebar") {
                sidebarHidden = true
                try? await Task.sleep(for: .seconds(3))
                ShotLog.note("Find… with the sidebar hidden")
                app.wantsSearchFocus = true
            }
            #endif
        }
        .onReceive(clock) { _ in
            // A Mac window stays "active" for days: the new day, a focus phase that ran out and
            // the daily backup are checked here too (each is a cheap check when nothing is due).
            app.refreshDay()
            app.tickFocus()
            app.backups.backUpIfDue()
            // Mail per the interval in Settings while Theo is in front.
            app.mail.refreshPerInterval()
        }
        .onChange(of: scenePhase) { _, phase in
            // Hand changes to iCloud before the app goes to sleep.
            if phase != .active { app.store.save() }
            if phase == .active {
                app.backups.backUpIfDue()
                app.refreshDay()
                app.tickFocus()
                app.reminders?.scheduleSoon()
                app.mail.refreshPerInterval()
                // A system Focus that turned on or off while Theo wasn't running (or whose
                // groups weren't on this device yet): Today and Plan follow it.
                Task { await TheoFocusFilter.reconcile(app) }
                if QuickActions.pendingQuickEntry {
                    QuickActions.pendingQuickEntry = false
                    // Only outside entry points ask for it: a new task for today, with a sheet
                    // left open closed first.
                    app.stepToday(by: 0)
                    app.requestQuickEntryFromOutside()
                }
                // The icon's Focus Timer or Plan, chosen as Theo launched.
                if let url = QuickActions.pendingLink {
                    QuickActions.pendingLink = nil
                    app.openLink(url)
                }
            }
        }
        .onChange(of: app.selection) { _, _ in
            // A page change clears the old page's selection, unless `reveal(_:)` asked for a row.
            app.selectedRowIDs = app.pendingRevealRowID.map { Set([$0]) } ?? []
            app.pendingRevealRowID = nil
            app.isSelecting = false
            app.searchText = ""
        }
        .onChange(of: app.searchText) { _, text in
            // The results replace the page at the bottom of the stack: a day opened on top of it
            // (History) would hide them.
            if !text.isEmpty && !app.detailPath.isEmpty { app.detailPath = NavigationPath() }
        }
        #if os(iOS)
        // The window narrowed to the tab bar or widened to the split view (an iPad in Split
        // View or Stage Manager, a big iPhone turned): the page that was open stays in front,
        // and what depends on the tab bar (Back on the Lists tab, the bar stepping aside while
        // a line is typed) follows what's on screen. Pages only on a real change, so a launch
        // keeps the page it was asked for. A round trip with nothing changed in between leaves
        // the tab bar as it was (the Search tab, the Lists page, a Lists stack several deep).
        .onChange(of: sizeClass, initial: true) { old, size in
            app.tabsShown = size == .compact
            guard old != nil, old != size else { return }
            if size == .compact {
                // Another page in the split view, or go(_:) / a deleted group moved the tabs:
                // the page in front goes to its tab.
                if app.selection != pageWhenWidened || app.phoneTab != tabWhenWidened || app.phonePath != pathWhenWidened {
                    app.showInTabs(app.selection)
                }
            } else {
                tabWhenWidened = app.phoneTab
                pathWhenWidened = app.phonePath
                if app.selection == nil { app.selection = .today }
                pageWhenWidened = app.selection
            }
        }
        #endif
        // While the search field has the cursor, the iPad's Task-menu keys and Esc stay with it
        // instead of reaching the open Details task. Watched here, where it's always on screen:
        // a window narrowed to the tab bar takes the field away with the cursor still in it.
        .onChange(of: searchFocused) { _, isFocused in
            app.searchFieldFocused = isFocused
        }
        .onChange(of: app.wantsSearchFocus) { _, wants in
            guard wants else { return }
            app.wantsSearchFocus = false
            #if os(iOS)
            // The iPhone searches in its Search tab.
            if sizeClass == .compact {
                app.phoneTab = .search
                return
            }
            // The field is on the page stack's first page: a day opened on top of it (History)
            // goes, and the field takes the cursor once it's back on screen.
            if !app.detailPath.isEmpty {
                app.detailPath = NavigationPath()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    searchFocused = true
                }
                return
            }
            searchFocused = true
            #else
            focusSearch()
            #endif
        }
        // Links from the widgets, Control Center and Shortcuts (theo://today, theo://plan,
        // theo://task/<id>, theo://quick-entry, see `TheoLink`). This window takes them instead
        // of opening another one.
        .onOpenURL { url in
            app.openLink(url)
        }
        // Handoff: the task or page in front, offered to the other devices and taken from them.
        .modifier(HandoffActivities())
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
    }
}

private struct DetailZoomKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Where a task's details zoom out of: its line in the list (iPhone and iPad).
    var detailZoom: Namespace.ID? {
        get { self[DetailZoomKey.self] }
        set { self[DetailZoomKey.self] = newValue }
    }
}

extension View {
    /// This line is where its details zoom out of and back into.
    @ViewBuilder
    func detailZoomSource(_ id: String, in namespace: Namespace.ID?) -> some View {
        #if os(iOS)
        if let namespace {
            matchedTransitionSource(id: id, in: namespace)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// The details sheet grows out of the line that was tapped and shrinks back into it.
    @ViewBuilder
    func detailZoomTransition(_ id: String, in namespace: Namespace.ID) -> some View {
        #if os(iOS)
        navigationTransition(.zoom(sourceID: id, in: namespace))
        #else
        self
        #endif
    }
}

/// Toasts and the sheets any page can open. Shared by the app window and the tour's practice page.
struct AppChrome: ViewModifier {
    @Bindable var app: AppModel
    let accent: Color

    @Namespace private var detailZoom

    /// The task whose details show as a sheet: on iPhone, iPad and the tour's practice page
    /// (the Mac shows them in its inspector column instead).
    @MainActor
    private var detailSheetTask: Binding<TaskItem?> {
        $app.detailTask
    }

    func body(content: Content) -> some View {
        content
            .environment(\.detailZoom, detailZoom)
            .overlay(alignment: .bottom) {
                toastLayer
            }
            .sheet(item: detailSheetTask) { task in
                TaskDetailView(task: task)
                    .onAppear { ShotLog.note("details on screen") }
                    .tint(accent)
                    .theoStoredTextSize()
                    // Not read from a task gone from the store (TaskDetailView then closes).
                    .detailZoomTransition(task.modelContext == nil || task.isDeleted ? "gone" : task.rowID, in: detailZoom)
                    // A new line opened in Details and closed without anything goes, as it
                    // would when left in the list. After the sheet's own last save of what was
                    // typed, not before it, and not while this same task is still the one open.
                    .onDisappear {
                        Task { @MainActor in
                            // Not one gone from the store meanwhile (deleted on another device).
                            if task.modelContext != nil, !task.isDeleted, app.detailTask !== task {
                                app.store.discardIfEmpty(task)
                            }
                            #if os(iOS)
                            // Opened with ⌘I from the line being typed in: typing goes on there.
                            if let resume = app.resumeLineID {
                                app.resumeLineID = nil
                                if app.detailTask == nil, task.modelContext != nil, !task.isDeleted,
                                   task.uuid == resume, task.deletedAt == nil, !task.isDone {
                                    app.pendingEditTaskID = resume
                                }
                            }
                            #endif
                        }
                    }
            }
            .sheet(item: $app.standTask) { task in
                StandSheet(task: task)
                    .tint(accent)
                    .theoStoredTextSize()
                    .onAppear { ShotLog.note("stand up") }
            }
            .sheet(item: $app.standOverview) { scope in
                StandOverviewView(groupID: scope.groupID)
                    .sheetToast()
                    .tint(accent)
                    .theoStoredTextSize()
            }
            .sheet(item: $app.moveBatch) { batch in
                MoveSheet(batch: batch)
                    .tint(accent)
                    .theoStoredTextSize()
                    .onDisappear { discardEmpty(batch) }
            }
            .sheet(item: $app.dateBatch) { batch in
                DateSheet(batch: batch)
                    .tint(accent)
                    .theoStoredTextSize()
                    .onDisappear { discardEmpty(batch) }
            }
            .sheet(item: $app.tagBatch) { batch in
                TagSheet(batch: batch)
                    .tint(accent)
                    .theoStoredTextSize()
                    .onDisappear { discardEmpty(batch) }
            }
            .sheet(item: $app.planBatch) { batch in
                PlanForSheet(batch: batch)
                    .sheetToast()
                    .tint(accent)
                    .theoStoredTextSize()
            }
            .sheet(item: $app.groupEditor) { target in
                GroupEditorView(target: target)
                    .sheetToast()
                    .tint(accent)
                    .theoStoredTextSize()
            }
            .sheet(isPresented: $app.showImport) {
                ImportView()
                    .tint(accent)
                    .theoStoredTextSize()
            }
            .sheet(isPresented: $app.showCalendar) {
                CalendarAssignSheet()
                    .sheetToast()
                    .tint(accent)
                    .theoStoredTextSize()
            }
            .sheet(isPresented: $app.showFocus) {
                FocusView()
                    .sheetToast()
                    .tint(accent)
                    .theoStoredTextSize()
            }
            .sheet(item: $app.reviewDay) { day in
                NavigationStack {
                    DayReviewView(day: day.start)
                }
                .onAppear { ShotLog.note("review up") }
                .sheetToast()
                .tint(accent)
                .theoStoredTextSize()
                #if os(macOS)
                // Short enough for a 13-inch MacBook above the Dock; the review scrolls.
                .frame(minWidth: 520, minHeight: 480, idealHeight: 640)
                #endif
            }
            #if os(iOS)
            // A reminder, Siri, a link or a focus banner that came while a stand, the group
            // editor or Import was open: carried out once that sheet (or the last one) has closed.
            .onChange(of: app.workSheetOpen) { _, open in
                if !open { app.runPendingFromOutsideSoon() }
            }
            .onChange(of: app.hasOpenSheet) { _, open in
                if !open { app.runPendingFromOutsideSoon() }
            }
            #endif
            .overlay {
                if let drag = app.matrixDrag {
                    MatrixDropOverlay(drag: drag)
                        .tint(accent)
                } else if let task = app.matrixTask {
                    MatrixPlacementOverlay(task: task)
                        .tint(accent)
                }
            }
            .overlay {
                insertGhostLayer
            }
            .overlay {
                if let pick = app.radialPick {
                    RadialPickerOverlay(pick: pick)
                        .tint(accent)
                }
            }
            .overlay {
                // Measures the visible part of the window (it shrinks above the keyboard), so a
                // circular pick always opens where it can be seen.
                Color.clear
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { app.visibleFrame = $0 }
                    .allowsHitTesting(false)
            }
            // The arc and the canvas follow a finger: quick. A task placed on the grid from a
            // menu opens and closes like any panel.
            .animation(Motion.resolved(Motion.tap), value: app.radialPick?.id)
            .animation(Motion.resolved(Motion.tap), value: app.matrixDrag == nil)
            .animation(Motion.resolved(Motion.layout), value: app.matrixTask == nil)
    }

    /// A sheet opened from a new, still empty line (Choose Date…, Tags…, Move to…) and closed
    /// without giving it anything: the line goes, as it would when left in the list.
    private func discardEmpty(_ batch: TaskBatch) {
        guard batch.tasks.count == 1, let task = batch.tasks.first, task.trimmedTitle.isEmpty else { return }
        app.store.discardIfEmpty(task)
    }

    /// The toast rises from just below the bottom bar with a little spring and settles there;
    /// a newer one takes its place the same way while the old one sinks and fades under it.
    /// Leaving, it sinks back the way it came, a little quicker.
    @MainActor
    private var toastLayer: some View {
        ZStack {
            if let toast = app.toast, !pageToastHidden {
                LandingToast(toast: toast) {
                    Motion.animate(Motion.tap) { app.toast = nil }
                }
                .tint(toast.isWarning ? Color.red : accent)
                .id(toast.id)
                .transition(Self.toastTransition)
            }
        }
        .modifier(ToastLift(app: app))
        .animation(toastAnimation, value: app.toast?.id)
    }

    /// iPhone and iPad: a sheet that shows the toast itself is up (`AppModel.sheetShowsToast`),
    /// so the page's copy, dimmed under it, would be a second one that only closes the sheet.
    @MainActor
    private var pageToastHidden: Bool {
        #if os(iOS)
        return app.sheetShowsToast
        #else
        return false
        #endif
    }

    /// A confirmation springs in; a warning comes in smoothly, without the playfulness; going
    /// away is quick.
    @MainActor
    private var toastAnimation: Animation {
        guard let toast = app.toast else { return Motion.resolved(Motion.tap) }
        return Motion.resolved(toast.isWarning ? Motion.layout : Motion.celebrate)
    }

    /// In: up from a little below, growing from its bottom edge, fading in. Out: a shorter way
    /// down, fading. With Reduce Motion it only fades.
    @MainActor
    private static var toastTransition: AnyTransition {
        guard !Motion.reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(y: 32).combined(with: .scale(scale: 0.9, anchor: .bottom)).combined(with: .opacity),
            removal: .offset(y: 16).combined(with: .scale(scale: 0.96, anchor: .bottom)).combined(with: .opacity)
        )
    }

    /// The composer's + while it's dragged over a list: it fades in under the finger and out
    /// where it's let go. Only its coming and going animate; it follows the finger as is.
    @MainActor
    private var insertGhostLayer: some View {
        ZStack {
            if let location = app.insertDragLocation {
                InsertGhost(title: app.insertDragTitle, location: location, accent: accent)
                    .tint(accent)
            }
        }
        .animation(Motion.resolved(Motion.tap), value: app.insertDragLocation == nil)
    }
}

/// How far above the bottom the toast sits: over the tab bar, and on iPhone and iPad also over
/// the page's bottom bar (with its chips, or Select's bar), so Undo never covers the field or
/// the button the finger goes to next. A modifier of its own, so only the toast follows the
/// bar's height as it grows and shrinks.
private struct ToastLift: ViewModifier {
    let app: AppModel
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    func body(content: Content) -> some View {
        // A toast that's up glides along as the bar grows or goes, instead of jumping.
        content
            .padding(.bottom, lift)
            .animation(Motion.resolved(Motion.layout), value: lift)
    }

    @MainActor
    private var lift: CGFloat {
        #if os(iOS)
        // A line is typed in: the bar is folded away (`ComposerStepsAside`) but still reports
        // its height, which doesn't count then.
        let folded = app.editingTaskID != nil && !app.wantsQuickEntryFocus
            && (app.showsTabs || UIDevice.current.userInterfaceIdiom == .phone)
        let bar = folded ? 0 : (app.composerHeights.values.max() ?? 0)
        // With the tab bar (iPhone, a narrow iPad window): above it and the bar. At regular
        // width there's no tab bar: just above the bar, and never lower than before.
        if sizeClass == .compact { return 84 + bar }
        return max(84, bar + 12)
        #else
        return 84
        #endif
    }
}

/// A toast that, once it has risen into place, gives its symbol one small bounce: the
/// confirmation lands with it. Warnings don't bounce.
private struct LandingToast: View {
    let toast: Toast
    let dismiss: () -> Void

    @State private var landed = false

    var body: some View {
        ToastView(toast: toast, dismiss: dismiss)
            .symbolEffect(.bounce, value: landed)
            .onAppear { ShotLog.note("toast up") }
            .task {
                // After the spring has carried it up, not while it's still rising.
                try? await Task.sleep(for: .milliseconds(180))
                if !toast.isWarning && !Motion.reduceMotion { landed = true }
            }
    }
}

/// The task the composer's + carries while it's dragged over a list, just above the finger:
/// lifted off the page, with the + it came from.
struct InsertGhost: View {
    let title: String
    /// Finger position in global coordinates.
    let location: CGPoint
    /// The chosen accent (the glass takes a colour, not the tint).
    var accent: Color = .accentColor

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            Label {
                Text(title.isEmpty ? "New Task" : title)
            } icon: {
                Image(systemName: "plus.circle.fill")
                    .foregroundStyle(.tint)
            }
            .theoFont(.subheadline, weight: .semibold)
            .lineLimit(1)
            .frame(maxWidth: 240)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassEffect(.regular.tint(accent.opacity(0.25)), in: .capsule)
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .fixedSize()
            .position(x: location.x - origin.x + 60, y: location.y - origin.y - 34)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// Picks the page for the current sidebar selection.
struct DetailRouter: View {
    let selection: SidebarItem?
    let dayStart: Date
    /// The search over every task (Mac and iPad): while it holds text, the results replace the
    /// page.
    var search = ""

    @Environment(AppModel.self) private var app
    /// The search's "Show N Finished".
    @State private var searchShowsFinished = false

    var body: some View {
        if search.trimmingCharacters(in: .whitespaces).isEmpty {
            page
                // The search was cleared: the next one starts with its finished matches folded.
                .onAppear { searchShowsFinished = false }
        } else {
            // A task list like any page: selection, the details column and right-click work.
            SearchResultsView(query: search, showsFinished: $searchShowsFinished)
                .navigationTitle("Search")
        }
    }

    @ViewBuilder
    private var page: some View {
        switch selection {
        case .today, .none:
            TodayView(dayStart: app.todayPageStart)
        case .plan:
            PlanView(today: dayStart)
        case .overview:
            OverviewView()
        case .allTasks:
            AllTasksView()
        case .view(let id):
            AllTasksView(viewID: id)
                .id(id)
        case .upcoming:
            UpcomingView()
        case .priority:
            PriorityView()
        case .matrix:
            MatrixPageView()
        case .quickEntry:
            GroupPageView(groupID: nil)
        case .group(let id):
            GroupPageView(groupID: id)
                .id(id)
        case .tag(let tag):
            TagView(tag: tag)
                .id(tag)
        case .history:
            HistoryView()
        case .trash:
            TrashView()
        }
    }
}

/// The Search tab: everything, including History. It searches once typing pauses, so the whole
/// history isn't searched again with every letter.
struct SearchPage: View {
    @Environment(AppModel.self) private var app
    /// What's in the field.
    @State private var typed = ""
    /// What the results show: `typed` once typing pauses, an emptied field at once.
    @State private var query = ""
    /// "Show N Finished", here so it stays while the results are away behind another tab.
    @State private var showsFinished = false

    var body: some View {
        Group {
            if query.trimmingCharacters(in: .whitespaces).isEmpty {
                ContentUnavailableView("Search Theo", systemImage: "magnifyingglass", description: Text("Titles, notes, tags and IDs like SL-3, finished tasks too."))
            } else if app.phoneTab != .search {
                // Results behind another tab are neither fetched nor searched after every
                // change; the field keeps its words, so they come back with the tab.
                Color.clear
            } else {
                SearchResultsView(query: query, showsFinished: $showsFinished)
            }
        }
        .navigationTitle("Search")
        .searchable(text: $typed, prompt: "Search all tasks")
        .task(id: typed) {
            if !typed.isEmpty {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            query = typed
            // An emptied field: the next search starts with its finished matches folded away.
            if typed.trimmingCharacters(in: .whitespaces).isEmpty { showsFinished = false }
        }
    }
}

/// Bridges UIKit-only entry points (Home Screen quick actions) into SwiftUI.
enum QuickActions {
    nonisolated(unsafe) static var pendingQuickEntry = false
    /// The Focus Timer or Plan quick action, chosen as Theo launched: opened once it's active
    /// (`QuickActions.link(for:)`, TheoAppDelegate.swift).
    nonisolated(unsafe) static var pendingLink: URL?
}
