import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import TheoCore
#if os(macOS)
import AppKit
#endif

/// Settings' four groups: the Mac's tabs, and on iPhone and iPad the four rows of the first
/// page, each opening its own. Both show the same sections (`SettingsView.sections(for:)`).
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case general, remindersFocus, connections, backupsHelp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .remindersFocus: "Reminders & Focus"
        case .connections: "Connections"
        case .backupsHelp: "Backups & Help"
        }
    }

    /// The Mac's tab symbol.
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .remindersFocus: "bell.badge"
        case .connections: "icloud"
        case .backupsHelp: "externaldrive"
        }
    }

    /// The iPhone's tile: the same symbol, filled, on a colour of its own.
    var tileSymbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .remindersFocus: "bell.badge.fill"
        case .connections: "icloud.fill"
        case .backupsHelp: "externaldrive.fill"
        }
    }

    var tileColor: Color {
        switch self {
        case .general: .gray
        case .remindersFocus: .red
        case .connections: .blue
        case .backupsHelp: .green
        }
    }
}

struct SettingsView: View {
    /// iPhone and iPad: nil is the first page with the four groups, a pane is the page of that
    /// group. The Mac shows every pane as a tab of one window and leaves this nil.
    let pane: SettingsPane?
    /// iPhone and iPad: the section a pushed group's page scrolls to once it's up (the Mail
    /// page's "Connect…" cards ask for Mail or Claude).
    private let scrollTarget: String?

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// For the swatches' check: dark on bright colours, white on the others.
    @Environment(\.self) private var environment

    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceChoice.system.rawValue
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.standard.rawValue
    /// How present Theo, the task buddy, is on this device (`BuddyPresence`).
    @AppStorage(Prefs.buddyPresence) private var presenceRaw = BuddyPresence.standard.rawValue
    @AppStorage(Prefs.textSize) private var textSizeRaw = TextSizeChoice.platformDefault.rawValue
    @AppStorage(Prefs.dayStartHour) private var dayStartHour = 4
    @AppStorage(Prefs.showAge) private var showAge = true
    @AppStorage(Prefs.showNotesPreview) private var showNotesPreview = true
    @AppStorage(Prefs.completedMode) private var completedRaw = CompletedMode.bottom.rawValue
    @AppStorage(Prefs.newTaskPlacement) private var placementRaw = NewTaskPlacement.bottom.rawValue
    @AppStorage(Prefs.focusMinutes) private var focusMinutes = 50
    @AppStorage(Prefs.breakMinutes) private var breakMinutes = 10
    #if os(macOS)
    @AppStorage(Prefs.breakScreen) private var breakScreen = true
    @AppStorage(Prefs.keepWorkingMinutes) private var keepWorkingMinutes = HoldToKeepWorking.standardMinutes
    #else
    @AppStorage(Prefs.breakInMaria) private var breakInMaria = true
    @AppStorage(Prefs.breaksFromOtherDevices) private var breaksFromOtherDevices = true
    #endif
    @AppStorage(Prefs.defaultEstimate) private var defaultEstimate = 0.25
    @AppStorage(Prefs.reviewPowerHours) private var reviewPowerHours = true
    @AppStorage(Prefs.reviewBreakdown) private var reviewBreakdown = true
    @AppStorage(Prefs.reviewComparison) private var reviewComparison = true
    @AppStorage(Prefs.reviewShare) private var reviewShare = true
    @AppStorage(Prefs.reviewTasks) private var reviewTasks = true
    @AppStorage(Prefs.reviewCompareDays) private var reviewCompareDays = 7
    /// "off" or "today": today's open count on the app icon (iPhone) or the Dock icon (Mac).
    /// The reminder scheduler reads the same key and does the counting.
    @AppStorage("badge.mode") private var badgeMode = "off"
    #if os(macOS)
    @AppStorage(HotKeyChoice.preferenceKey) private var hotKeyRaw = HotKeyChoice.standard.rawValue
    @AppStorage(HotKeyTarget.preferenceKey) private var hotKeyTargetRaw = HotKeyTarget.standard.rawValue
    @AppStorage(MenuBarStyle.preferenceKey) private var menuBarStyleRaw = MenuBarStyle.icon.rawValue
    #endif
    @State private var restoreCandidate: URL? = nil
    /// What the backup about to be restored holds ("312 tasks in 9 groups, from 23 Dec 2026 at 09:41").
    @State private var restoreSummary: String? = nil
    @State private var pickBackupFile = false
    /// The badge is on but notifications (and so badges) are off for Theo in the system settings.
    @State private var badgeBlocked = false
    /// "Alles neu an Thalia senden" asks first on a device that may not have everything yet.
    @State private var confirmsThaliaResend = false
    /// What the last backup action here did ("Backed up at 14:32", "Restored 84 tasks"), shown
    /// in Settings itself: the toast is in the window (or under the sheet) behind it.
    @State private var backupNote: (text: String, failed: Bool)? = nil
    #if os(macOS)
    /// The Mac's Settings window has tabs, like other Mac apps.
    @State private var tab: SettingsPane = SettingsView.launchPane ?? .general
    /// More Tips, in a sheet of its own (the Settings window has no pages to push).
    @State private var showsTips = false
    #else
    /// `-TheoScreen settings-…` (screenshots): the group pushed open at launch, and More Tips in it.
    @State private var opensLaunchPane = false
    @State private var opensLaunchTips = false
    /// The group (and section) another page asked for (`AppModel.settingsRequest`), pushed
    /// open in place of a launch argument's.
    @State private var requestedPane: SettingsPane?
    @State private var requestedSection: String?
    #endif

    init(pane: SettingsPane? = nil, scrollsTo section: String? = nil) {
        self.pane = pane
        self.scrollTarget = section
    }

    var body: some View {
        ScrollViewReader { proxy in
            settingsForm
                .task {
                    guard let section = scrollTarget ?? (showsLaunchSection ? Self.launchSection : nil) else { return }
                    try? await Task.sleep(for: .milliseconds(800))
                    proxy.scrollTo(section, anchor: .top)
                    ShotLog.note("settings section on screen")
                }
                #if os(macOS)
                // The Mail page's "Connect…" cards: their tab, scrolled to their section, also
                // when the window was already open.
                .onAppear { takeRequest(app.settingsRequest, proxy: proxy) }
                .onChange(of: app.settingsRequest) { _, request in takeRequest(request, proxy: proxy) }
                #endif
        }
    }

    #if os(macOS)
    private func takeRequest(_ request: SettingsRequest?, proxy: ScrollViewProxy) {
        guard let request else { return }
        app.settingsRequest = nil
        tab = request.pane
        guard let section = request.section else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            proxy.scrollTo(section, anchor: .top)
        }
    }
    #endif

    /// The page that holds the section a launch argument asks for.
    private var showsLaunchSection: Bool {
        #if os(macOS)
        true
        #else
        pane != nil && pane == Self.launchPane
        #endif
    }

    /// Whether this page shows the settings themselves (not only the list of groups), and so
    /// reacts to their changes. Only one page does, so a change isn't handled twice.
    private var showsSections: Bool {
        #if os(macOS)
        true
        #else
        pane != nil
        #endif
    }

    /// iPhone and iPad: the four groups, each opening its page. Mac: four tabs.
    @ViewBuilder
    private var settingsContent: some View {
        #if os(macOS)
        TabView(selection: $tab) {
            tabForm { sections(for: .general) }
                .tabItem { Label(SettingsPane.general.title, systemImage: SettingsPane.general.symbol) }
                .tag(SettingsPane.general)
            tabForm { sections(for: .remindersFocus) }
                .tabItem { Label(SettingsPane.remindersFocus.title, systemImage: SettingsPane.remindersFocus.symbol) }
                .tag(SettingsPane.remindersFocus)
            tabForm { sections(for: .connections) }
                .tabItem { Label(SettingsPane.connections.title, systemImage: SettingsPane.connections.symbol) }
                .tag(SettingsPane.connections)
            tabForm { sections(for: .backupsHelp) }
                .tabItem { Label(SettingsPane.backupsHelp.title, systemImage: SettingsPane.backupsHelp.symbol) }
                .tag(SettingsPane.backupsHelp)
        }
        .sheet(isPresented: $showsTips) {
            NavigationStack {
                MoreTipsView(onTry: tryTip)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showsTips = false }
                        }
                    }
            }
            .frame(minWidth: 460, idealWidth: 520, minHeight: 520, idealHeight: 640)
        }
        #else
        if let pane {
            Form {
                sections(for: pane)
                    .theoRows()
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
            .navigationBarTitleDisplayMode(.inline)
            // More Tips at launch (screenshots), pushed on top of this page.
            .navigationDestination(isPresented: $opensLaunchTips) {
                MoreTipsView(onTry: tryTip)
                    .onAppear { ShotLog.note("settings tips on screen") }
            }
            .task {
                guard pane == .backupsHelp, Self.launchOpensTips else { return }
                try? await Task.sleep(for: .milliseconds(400))
                opensLaunchTips = true
            }
        } else {
            paneList
        }
        #endif
    }

    /// The sections of one group, the same on the Mac's tab and on the iPhone's page.
    @ViewBuilder
    private func sections(for pane: SettingsPane) -> some View {
        switch pane {
        case .general:
            appearanceSection
            dailyPageSection
            tasksSection
            #if os(macOS)
            quickAddSection
            #endif
            badgeSection
        case .remindersFocus:
            ReminderSettingsSection()
            focusSection
            reviewSection
        case .connections:
            syncSection
            thaliaSection
            CalendarSettingsSection()
            MailSettingsSection()
            ClaudeSettingsSection()
        case .backupsHelp:
            backupSection
            dataSection
            helpSection
            TestNotesSettingsSection()
            #if os(macOS)
            // On iPhone and iPad the version is under the four groups.
            versionSection
            #endif
        }
    }

    #if os(macOS)
    private func tabForm<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Form { content() }
            .formStyle(.grouped)
    }

    /// Settings steps aside (the Mac's Settings window closes) for what opens in the main
    /// window: the tour, What's New, Import.
    private func closeSettingsWindow() {
        NSApp.keyWindow?.performClose(nil)
    }
    #else
    /// The first page on iPhone and iPad: four rows, like the Mac's tabs, each with what's set
    /// there in one line, and the version underneath.
    private var paneList: some View {
        Form {
            Section {
                ForEach(SettingsPane.allCases) { item in
                    NavigationLink(value: item) {
                        SettingsPaneRow(pane: item, summary: summary(of: item))
                    }
                }
            } footer: {
                Text("Theo \(Self.version) — your daily page, on steroids.")
                    .theoFont(.footnote)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .theoRows()
        }
        .formStyle(.grouped)
        .theoGroupedBackground()
        .navigationDestination(for: SettingsPane.self) { item in
            SettingsView(pane: item)
        }
        // The group a launch argument (screenshots) or another page asks for, once the sheet
        // is up.
        .navigationDestination(isPresented: $opensLaunchPane) {
            if let launch = requestedPane ?? Self.launchPane {
                SettingsView(pane: launch, scrollsTo: requestedSection)
                    .onAppear { ShotLog.note("settings pane on screen") }
            }
        }
        .task {
            if let request = app.settingsRequest {
                app.settingsRequest = nil
                requestedPane = request.pane
                requestedSection = request.section
            }
            guard requestedPane != nil || Self.launchPane != nil else { return }
            try? await Task.sleep(for: .milliseconds(300))
            opensLaunchPane = true
        }
    }

    /// What's set in a group, in a few words: "Notes Yellow · Large Text".
    private func summary(of pane: SettingsPane) -> String {
        switch pane {
        case .general:
            let accentTitle = (AccentChoice(rawValue: accentRaw) ?? .standard).title
            let size = TextSizeChoice(rawValue: textSizeRaw) ?? .platformDefault
            // "Large Text", but "System Text Size" (it follows the system's).
            let sizeTitle = size == .system ? "System Text Size" : "\(size.title) Text"
            return "\(accentTitle) · \(sizeTitle)"
        case .remindersFocus:
            if NotificationAccess.shared.isDenied { return "Notifications off · Focus \(focusMinutes) min" }
            return "Focus \(focusMinutes) min · Break \(breakMinutes) min"
        case .connections:
            if let storageStatus { return storageStatus }
            var parts = ["iCloud"]
            if ThaliaSettings.shared.deliver { parts.append("Thalia") }
            if app.calendarExport.isEnabled { parts.append("Calendar") }
            if !app.mail.settings.liveAccounts.isEmpty { parts.append("Mail") }
            if app.mail.hasClaudeKey { parts.append("Claude") }
            return parts.joined(separator: " · ")
        case .backupsHelp:
            guard let last = app.backups.lastBackup else { return "Backups · Tour & Tips" }
            return "Backed up \(last.formatted(.relative(presentation: .named))) · Tips"
        }
    }
    #endif

    private var settingsForm: some View {
        settingsContent
        .navigationTitle(pane?.title ?? "Settings")
        .onChange(of: dayStartHour) { _, _ in
            if showsSections { app.refreshDay() }
        }
        .task {
            // "Export Backup" shares what's there now, not a copy from this morning. Once the
            // sheet has slid up: writing it on the way in made the opening stutter.
            guard pane == nil else { return }
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            if let last = app.backups.lastBackup, Date().timeIntervalSince(last) > 3600 {
                try? app.backups.backUpNow()
            }
        }
        .onChange(of: badgeMode) { _, mode in
            if showsSections { badgeModeChanged(mode) }
        }
        #if os(macOS)
        .onChange(of: hotKeyRaw) { _, raw in
            GlobalHotKey.shared.apply(HotKeyChoice(rawValue: raw) ?? .standard)
        }
        #else
        .task {
            // Notifications may have been switched off in the Settings app since.
            if showsSections, badgeMode == "today" {
                let blocked = await Self.badgesBlocked()
                Motion.animate(Motion.list) { badgeBlocked = blocked }
            }
        }
        #endif
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") {
                    // A group's page would only go back with `dismiss`: Done closes Settings.
                    if pane == nil {
                        dismiss()
                    } else {
                        app.showSettings = false
                    }
                }
                // Esc on an iPad's keyboard closes Settings.
                .keyboardShortcut(.cancelAction)
            }
        }
        #else
        .frame(width: 520)
        .frame(minHeight: 560)
        #endif
    }

    // MARK: - Sections
    //
    // Like the Settings app: every setting has its icon on a coloured tile in one column (the
    // colour says what it's about: orange for Today, teal for Power Hours, green for done ...);
    // actions (back up, restore, the tour) show the accent's symbol in the same column.

    private var appearanceSection: some View {
        Section {
            Picker(selection: $appearanceRaw) {
                ForEach(AppearanceChoice.allCases) { choice in
                    Text(choice.title).tag(choice.rawValue)
                }
            } label: {
                SettingLabel("Theme", symbol: "circle.lefthalf.filled", color: .indigo)
            }
            .pickerStyle(.segmented)

            Picker(selection: Binding(get: {
                TextSizeChoice.offered.contains { $0.rawValue == textSizeRaw } ? textSizeRaw : TextSizeChoice.standard.rawValue
            }, set: { textSizeRaw = $0 })) {
                // On the Mac "System" is the same size as "Standard": offered once.
                ForEach(TextSizeChoice.offered) { choice in
                    Text(choice.title).tag(choice.rawValue)
                }
            } label: {
                SettingLabel("Text Size", symbol: "textformat.size", color: .blue)
            }

            accentRow
            buddyRow
        } header: {
            Text("Appearance")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                #if os(macOS)
                Text("⌘+ and ⌘− change the text size from anywhere, ⌘0 goes back to Large.")
                #else
                Text("System follows the text size chosen in the Settings app.")
                #endif
                Text("Theo appears where a page is empty and when a day's plan is done. Quiet keeps every page and message, just without the figure.")
            }
            .theoFont(.footnote)
        }
    }

    /// How present Theo, the task buddy, is: Full, Compact or Quiet, with Theo beside it as the
    /// choice shows it (gone when Quiet). On the Mac beside the name, on iPhone and iPad below.
    @ViewBuilder
    private var buddyRow: some View {
        #if os(macOS)
        LabeledContent {
            HStack(spacing: 10) {
                buddyPreview
                buddyPicker
                    .fixedSize()
            }
        } label: {
            SettingLabel("Theo", symbol: "face.smiling.inverse", color: AccentChoice.theo.color)
        }
        #else
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SettingLabel("Theo", symbol: "face.smiling.inverse", color: AccentChoice.theo.color)
                Spacer(minLength: 0)
                buddyPreview
            }
            buddyPicker
        }
        .padding(.vertical, 4)
        #endif
    }

    private var buddyPicker: some View {
        Picker("Theo", selection: $presenceRaw) {
            ForEach(BuddyPresence.allCases) { choice in
                Text(choice.title).tag(choice.rawValue)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    /// Theo as the choice shows it, about 36 points: a little larger for Full, nothing for
    /// Quiet. The space stays, so the row doesn't jump.
    private var buddyPreview: some View {
        let presence = BuddyPresence(rawValue: presenceRaw) ?? .standard
        return ZStack {
            if presence.showsFigure {
                TheoBuddy(detail: .avatar)
                    .frame(width: presence == .full ? 40 : 32, height: presence == .full ? 40 : 32)
                    .transition(AnyTransition.opacity.combined(with: .scale(scale: 0.6)))
            }
        }
        .frame(width: 40, height: 40)
        .animation(Motion.resolved(Motion.tap), value: presenceRaw)
    }

    /// The accent colours as swatches; the chosen one carries a check and a ring. On the Mac
    /// they sit to the right of the name, on iPhone and iPad in a row of their own.
    @ViewBuilder
    private var accentRow: some View {
        #if os(macOS)
        LabeledContent {
            accentSwatches
        } label: {
            SettingLabel("Accent Color", symbol: "paintpalette.fill", color: accent)
        }
        #else
        VStack(alignment: .leading, spacing: 8) {
            SettingLabel("Accent Color", symbol: "paintpalette.fill", color: accent)
            accentSwatches
        }
        .padding(.vertical, 4)
        #endif
    }

    private var accentSwatches: some View {
        HStack(spacing: Self.swatchSpacing) {
            ForEach(AccentChoice.allCases) { choice in
                swatch(choice)
            }
        }
        .animation(Motion.resolved(Motion.tap), value: accentRaw)
        .sensoryFeedback(.selection, trigger: accentRaw)
    }

    /// One colour: the check grows into it and a ring draws around it when it's picked. The
    /// check is dark on the bright ones (Notes Yellow), white on the others.
    private func swatch(_ choice: AccentChoice) -> some View {
        let isOn = accentRaw == choice.rawValue
        return Button {
            accentRaw = choice.rawValue
        } label: {
            Circle()
                .fill(choice.color.gradient)
                .frame(width: Self.swatchSize, height: Self.swatchSize)
                .overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: Self.swatchSize * 0.42, weight: .bold))
                        .foregroundStyle(choice.color.onFillForeground(in: environment))
                        .scaleEffect(isOn ? 1 : 0.4)
                        .opacity(isOn ? 1 : 0)
                }
                .padding(4)
                .overlay {
                    Circle()
                        .strokeBorder(choice.color, lineWidth: 2)
                        .scaleEffect(isOn ? 1 : 0.85)
                        .opacity(isOn ? 1 : 0)
                }
                #if os(iOS)
                .frame(maxWidth: .infinity, minHeight: 44)
                #endif
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(choice.title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var dailyPageSection: some View {
        Section {
            Picker(selection: $dayStartHour) {
                ForEach(0...8, id: \.self) { hour in
                    Text(hourLabel(hour)).tag(hour)
                }
            } label: {
                SettingLabel("New day starts at", symbol: "sunrise.fill", color: Tint.today)
            }
        } header: {
            Text("Daily Page")
        } footer: {
            Text("A new day starts at this hour. Today shows what you plan for it; anything left open waits at the top of Today and in Plan.")
                .theoFont(.footnote)
        }
    }

    private var tasksSection: some View {
        Section {
            Picker(selection: $completedRaw) {
                ForEach(CompletedMode.allCases) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            } label: {
                SettingLabel("Finished tasks", symbol: "checkmark", color: Tint.done)
            }
            Picker(selection: $placementRaw) {
                ForEach(NewTaskPlacement.allCases) { placement in
                    Text(placement.title).tag(placement.rawValue)
                }
            } label: {
                SettingLabel("New tasks go to", symbol: "arrow.up.arrow.down", color: accent)
            }
            Picker(selection: $defaultEstimate) {
                Text("No estimate").tag(0.0)
                ForEach([0.1, 0.25, 0.5, 0.75, 1.0], id: \.self) { value in
                    Text(PowerHours.format(value)).tag(value)
                }
            } label: {
                SettingLabel("New tasks start with", symbol: "timer", color: Tint.powerHours)
            }
            Toggle(isOn: $showAge) {
                SettingLabel("Show days carried over", symbol: "arrow.uturn.forward", color: .orange)
            }
            Toggle(isOn: $showNotesPreview) {
                SettingLabel("Show description under the title", symbol: "text.alignleft", color: .gray)
            }
        } header: {
            Text("Tasks")
        } footer: {
            Text("Every new task gets this estimate unless you type or pick another one, or its group sets one. Remove it from a task any time.")
                .theoFont(.footnote)
        }
    }

    #if os(macOS)
    private var quickAddSection: some View {
        Section {
            Picker(selection: $hotKeyRaw) {
                ForEach(HotKeyChoice.allCases) { choice in
                    Text(choice.title).tag(choice.rawValue)
                }
            } label: {
                SettingLabel("Quick Add from any app", symbol: "keyboard", color: .gray)
            }
            if let failed = GlobalHotKey.shared.failed, failed.rawValue == hotKeyRaw {
                Label("Couldn't register \(failed.title): macOS or another app keeps it. Pick another shortcut.",
                      systemImage: "exclamationmark.triangle.fill")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
            Picker(selection: $hotKeyTargetRaw) {
                ForEach(HotKeyTarget.allCases) { target in
                    Text(target.title).tag(target.rawValue)
                }
            } label: {
                SettingLabel("Opens", symbol: "macwindow", color: .gray)
            }
            .disabled(hotKeyRaw == HotKeyChoice.off.rawValue)
            // A notched MacBook's menu bar has little room: the icon can go (or show today's count).
            Picker(selection: $menuBarStyleRaw) {
                ForEach(MenuBarStyle.allCases) { style in
                    Text(style.title).tag(style.rawValue)
                }
            } label: {
                SettingLabel("Menu Bar", symbol: "menubar.rectangle", color: .gray)
            }
            // Theo starts with the Mac (its menu bar list and Quick Add are there from the start).
            Toggle(isOn: Binding(get: { OpenAtLogin.shared.isEnabled || OpenAtLogin.shared.needsApproval },
                                 set: { OpenAtLogin.shared.set($0) })) {
                SettingLabel("Open at Login", symbol: "power", color: .gray)
            }
            .onAppear { OpenAtLogin.shared.refresh() }
            if OpenAtLogin.shared.needsApproval {
                Button("Allow Theo in System Settings → Login Items…") { OpenAtLogin.shared.openLoginItemsSettings() }
                    .theoFont(.footnote)
            }
            if let error = OpenAtLogin.shared.lastError {
                Text("Couldn't change it: \(error)")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
        } header: {
            Text("Quick Add")
        } footer: {
            Text(quickAddFooter)
                .theoFont(.footnote)
        }
    }
    #endif

    private var badgeSection: some View {
        Section {
            Picker(selection: $badgeMode) {
                Text("Off").tag("off")
                Text("Open today").tag("today")
            } label: {
                // Today's colour: the badge counts what's still open on Today.
                SettingLabel("App icon badge", symbol: "app.badge", color: Tint.today)
            }
            if badgeBlocked {
                Text("Notifications are off for Theo, so the badge can't show. Turn them on in the Settings app → Notifications → Theo.")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
                Button("Open Settings") { NotificationAccess.openSystemSettings() }
                    .buttonStyle(.borderless)
                    .theoFont(.footnote, weight: .semibold)
            }
        } footer: {
            #if os(iOS)
            Text("Shows on Theo's icon how many tasks on Today are still open. It uses notification permission; Theo asks when you turn it on.")
                .theoFont(.footnote)
            #else
            Text("Shows on Theo's Dock icon how many tasks on Today are still open.")
                .theoFont(.footnote)
            #endif
        }
    }

    private var reviewSection: some View {
        Section {
            // The same switches as the review's own Show menu, folded away.
            DisclosureGroup {
                Toggle("Power Hours worked", isOn: $reviewPowerHours)
                Toggle("Worked on", isOn: $reviewBreakdown)
                Toggle("Comparison", isOn: $reviewComparison)
                Picker("Compare with", selection: $reviewCompareDays) {
                    ForEach([7, 14, 30], id: \.self) { days in
                        Text("\(days) days before").tag(days)
                    }
                }
                .disabled(!reviewComparison)
                Toggle("Share of the plan done", isOn: $reviewShare)
                Toggle("Finished tasks", isOn: $reviewTasks)
            } label: {
                SettingLabel("What it shows", symbol: "chart.bar.fill", color: Tint.done)
            }
        } header: {
            Text("Day Review")
        } footer: {
            SettingsFootnote(
                "Tap the ring on Today (or press ⌘9 on the Mac) to see what got done, during the day and after.",
                more: "Its Show menu has the same switches, and the finished tasks export as CSV from there."
            )
        }
    }

    private var focusSection: some View {
        Section {
            Picker(selection: $focusMinutes) {
                ForEach([25, 45, 50, 60, 90], id: \.self) { minutes in
                    Text(minutes == 50 ? "50 min (1 PH)" : "\(minutes) min").tag(minutes)
                }
            } label: {
                SettingLabel("Focus", symbol: "scope", color: Tint.powerHours)
            }
            Picker(selection: $breakMinutes) {
                ForEach([5, 10, 15, 20, 30], id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            } label: {
                SettingLabel("Break", symbol: "cup.and.saucer.fill", color: .mint)
            }
            #if os(macOS)
            Toggle(isOn: $breakScreen) {
                SettingLabel("Break Screen", symbol: "rectangle.inset.filled", color: .mint)
            }
            // The stretch that runs gets its banner booked anew (with or without Skip Break).
            .onChange(of: breakScreen) { app.saveFocus() }
            Picker(selection: $keepWorkingMinutes) {
                ForEach(HoldToKeepWorking.choices, id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            } label: {
                SettingLabel("Keep Working", symbol: "hand.raised.fill", color: .mint)
            }
            .disabled(!breakScreen)
            #else
            if UIDevice.current.userInterfaceIdiom == .phone {
                Toggle(isOn: $breaksFromOtherDevices) {
                    SettingLabel("Breaks from Other Devices", symbol: "macbook.and.iphone", color: .mint)
                }
                .onChange(of: breaksFromOtherDevices) { FocusBreakShare.follow(app: app) }
                Toggle(isOn: $breakInMaria) {
                    SettingLabel("Ultra-Rest in Maria", symbol: "figure.mind.and.body", color: .mint)
                }
                .disabled(!MariaLink.isInstalled)
                .onChange(of: breakInMaria) { FocusBreakShare.follow(app: app) }
            }
            #endif
        } header: {
            Text("Focus Timer")
        } footer: {
            Text(focusFooter)
                .theoFont(.footnote)
        }
    }

    private var focusFooter: String {
        let base = "A Power Hour is 50 minutes of focused work. Focus time is booked on the task you start it from."
        #if os(macOS)
        guard breakScreen else { return base + " Break Screen off: a banner says when the break starts." }
        return base + " When a stretch ends, a sound plays and the break screen covers every screen until the break is over. To go on, hold Keep Working for 10 seconds."
        #else
        guard UIDevice.current.userInterfaceIdiom == .phone else { return base }
        let others = " Breaks from Other Devices: this iPhone rings when your Mac\u{2019}s timer gives a break."
        guard MariaLink.isInstalled else {
            return base + others + " With Maria on this iPhone, a break opens its short Ultra-Rest."
        }
        return base + others + " Ultra-Rest in Maria: a break, here or on your Mac, opens Maria\u{2019}s short Ultra-Rest, or the banner asks you to tap for it."
        #endif
    }

    private var syncSection: some View {
        let sync = app.sync
        return Section {
            LabeledContent {
                HStack(spacing: 6) {
                    if let storageStatus {
                        Text(storageStatus)
                            .foregroundStyle(Persistence.storeKind == .memory ? Color.red : Color.orange)
                    } else {
                        // Only once an event has run for a moment, so it doesn't flicker on each save.
                        if sync.showsActivity {
                            ProgressView().controlSize(.small)
                        }
                        TimelineView(.periodic(from: .now, by: 30)) { context in
                            Text(sync.statusText(at: context.date))
                                .foregroundStyle(sync.state.needsAttention ? AnyShapeStyle(Color.orange) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                        }
                    }
                }
            } label: {
                SettingLabel("Status", symbol: "icloud.fill", color: .blue)
            }
            if let detail = sync.detail {
                Text(detail)
                    .theoFont(.footnote)
                    .foregroundStyle(sync.detailIsProblem ? AnyShapeStyle(Color.red) : AnyShapeStyle(HierarchicalShapeStyle.secondary))
                    .textSelection(.enabled)
            }
            // When each direction last worked: "it doesn't sync" usually means one of them.
            if Persistence.storeKind == .cloud || Persistence.isDemo {
                LabeledContent {
                    Text(Self.syncTime(sync.lastImport))
                } label: {
                    SettingLabel("Received from iCloud", symbol: "icloud.and.arrow.down", color: .blue)
                }
                LabeledContent {
                    Text(Self.syncTime(sync.lastExport))
                } label: {
                    SettingLabel("Sent to iCloud", symbol: "icloud.and.arrow.up", color: .blue)
                }
            }
            CopySyncReportButton()
        } header: {
            Text("iCloud Sync")
        } footer: {
            Text("Theo syncs through your private iCloud database, just like Notes. Nothing leaves your Apple account. The sync report holds times and error codes only, no tasks, so it's safe to send.")
                .theoFont(.footnote)
        }
    }

    /// "17 Dec 2026 at 10:42", or "Not yet".
    private static func syncTime(_ date: Date?) -> String {
        date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet"
    }

    /// Theo → Thalia: the switch (the same on every device) and what this device last wrote.
    private var thaliaSection: some View {
        let thalia = ThaliaSettings.shared
        return Section {
            Toggle(isOn: Binding(get: { thalia.deliver }, set: { thalia.setDeliver($0) })) {
                SettingLabel("An Thalia liefern", symbol: "arrow.up.forward.app", color: .indigo)
            }
            .id(Self.thaliaSectionID)
            LabeledContent {
                Text(thalia.lastWritten.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Noch nichts")
            } label: {
                SettingLabel("Zuletzt geschrieben", symbol: "clock.arrow.circlepath", color: .gray)
            }
            // Checked without changes: the files were already right (nothing to write).
            if let checked = thalia.lastChecked {
                LabeledContent {
                    Text(checked.formatted(date: .omitted, time: .shortened))
                } label: {
                    SettingLabel("Zuletzt geprüft", symbol: "checkmark.circle", color: .gray)
                }
            }
            if let problem = thalia.unavailable ?? thalia.lastFailure {
                Label {
                    Text(german: problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .theoFont(.footnote)
                .foregroundStyle(Tint.todayInk)
            }
            if thalia.deliver {
                Button {
                    if thaliaMayBeBehind {
                        confirmsThaliaResend = true
                    } else {
                        ThaliaBridge.resendAll()
                    }
                } label: {
                    SettingLabel(Self.resendTitle(thalia.resend), symbol: Self.resendSymbol(thalia.resend), color: .indigo)
                }
                // While nothing can go to Thalia from here, the line above says why.
                .disabled(thalia.resend == .sending || thalia.unavailable != nil)
            }
        } header: {
            Text("Thalia")
        } footer: {
            SettingsFootnote(
                "Erledigte Aufgaben und ihre Power-Hours gehen an Thalia, je Gruppe in die Thalia-Kategorie aus dem Gruppen-Editor.",
                more: "Der Schalter gilt auf allen Geräten. Thalia übernimmt die Werte, sobald Thalia auf diesem Gerät geöffnet wird. „Alles neu an Thalia senden“ schickt die letzten 62 Tage so, wie sie auf diesem Gerät stehen: am besten auf dem Gerät, das gerade alles hat.",
                german: true
            )
        }
        .confirmationDialog(Text(german: "Dieses Gerät ist vielleicht nicht auf dem neuesten Stand"),
                            isPresented: $confirmsThaliaResend, titleVisibility: .visible) {
            Button("Trotzdem senden") { ThaliaBridge.resendAll() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(german: "Zuletzt Änderungen aus iCloud: \(thaliaLastImport). Die Tage von diesem Gerät ersetzen dann in Thalia die deiner anderen Geräte: Was hier noch fehlt, fehlt danach auch in Thalia.")
        }
    }

    /// When iCloud last brought changes here ("23. Dez. 2026, 09:41"), or "noch nie".
    private var thaliaLastImport: String {
        app.sync.lastImport.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "noch nie"
    }

    /// This device may not have everything yet: iCloud is bringing changes right now, it's
    /// offline, or its last changes from iCloud are over an hour old (or never came).
    private var thaliaMayBeBehind: Bool {
        let sync = app.sync
        return sync.isImporting || !sync.isOnline || sync.lastImport.map { Date().timeIntervalSince($0) > 3600 } ?? true
    }

    /// What "Alles neu an Thalia senden" did, not only that it was tapped.
    private static func resendTitle(_ state: ThaliaSettings.ResendState) -> LocalizedStringKey {
        switch state {
        case .idle, .failed: return "Alles neu an Thalia senden"
        case .sending: return "Wird gesendet …"
        case .sent(let date): return "Alles neu gesendet · \(date.formatted(date: .omitted, time: .shortened))"
        }
    }

    private static func resendSymbol(_ state: ThaliaSettings.ResendState) -> String {
        switch state {
        case .idle, .failed: return "arrow.clockwise"
        case .sending: return "hourglass"
        case .sent: return "checkmark.circle"
        }
    }

    static let thaliaSectionID = "settings.thalia"
    static let calendarSectionID = "settings.calendar"
    static let mailSectionID = "settings.mail"
    static let claudeSectionID = "settings.claude"

    /// What follows `-TheoScreen` (screenshots), if anything.
    private static var launchScreen: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-TheoScreen"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    /// `-TheoScreen settings-thalia` / `settings-calendar` (screenshots): the section Settings
    /// opens at.
    static var launchSection: String? {
        switch launchScreen {
        case "settings-thalia": return thaliaSectionID
        case "settings-calendar": return calendarSectionID
        case "settings-mail": return mailSectionID
        case "settings-claude": return claudeSectionID
        default: return nil
        }
    }

    /// The group that holds the section or page a launch argument asks for: the Mac's tab, the
    /// iPhone's page pushed open (`settings-appearance`: General, which opens with Appearance).
    static var launchPane: SettingsPane? {
        switch launchScreen {
        case "settings-appearance": return .general
        case "settings-thalia", "settings-calendar", "settings-mail", "settings-claude": return .connections
        case "settings-tips": return .backupsHelp
        default: return nil
        }
    }

    /// `-TheoScreen settings-tips` (screenshots): More Tips open.
    static var launchOpensTips: Bool { launchScreen == "settings-tips" }

    private var helpSection: some View {
        Section {
            Button {
                #if os(iOS)
                app.showSettings = false
                let model = app
                Task { @MainActor in
                    // Let the settings sheet finish closing before the tour covers the screen.
                    try? await Task.sleep(for: .milliseconds(450))
                    model.startTour()
                }
                #else
                closeSettingsWindow()
                app.startTour()
                #endif
            } label: {
                ActionLabel("Take the Tour", symbol: "graduationcap")
            }
            moreTipsLink
            Button {
                showWhatsNew()
            } label: {
                ActionLabel("What's New", symbol: "sparkles")
            }
        } header: {
            Text("Help")
        } footer: {
            #if os(macOS)
            Text("The tour shows every feature, hands-on, on a practice page. More Tips explains one at a time, What's New only the latest. Help → Keyboard Shortcuts (⌘/) in the menu bar lists every key.")
                .theoFont(.footnote)
            #else
            Text("The tour shows every feature, hands-on, on a practice page. More Tips explains one at a time, What's New only the latest.")
                .theoFont(.footnote)
            #endif
        }
    }

    /// Every gesture and feature by topic, each a tap away: its words, and Try It on the
    /// practice page.
    @ViewBuilder
    private var moreTipsLink: some View {
        #if os(macOS)
        Button {
            showsTips = true
        } label: {
            ActionLabel("More Tips…", symbol: "lightbulb")
        }
        #else
        NavigationLink {
            MoreTipsView(onTry: tryTip)
        } label: {
            ActionLabel("More Tips", symbol: "lightbulb")
        }
        #endif
    }

    /// One tip on the practice page: Settings steps aside first, as for the whole tour.
    private func tryTip(_ step: TutorialStep) {
        let model = app
        #if os(iOS)
        model.showSettings = false
        Task { @MainActor in
            // Let the settings sheet finish closing before the tour covers the screen.
            try? await Task.sleep(for: .milliseconds(450))
            model.startTour([step])
        }
        #else
        showsTips = false
        Task { @MainActor in
            // The tips sheet first, then the Settings window, then the tour in the main window.
            try? await Task.sleep(for: .milliseconds(350))
            NSApp.keyWindow?.performClose(nil)
            model.startTour([step])
        }
        #endif
    }

    private var backupSection: some View {
        Section {
            LabeledContent {
                // Orange once it's more than two days old, so a stalled backup gets noticed.
                Text(app.backups.lastBackup.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not yet")
                    .foregroundStyle(backupIsStale ? Color.orange : Color.secondary)
            } label: {
                SettingLabel("Last backup", symbol: "externaldrive.fill", color: .gray)
            }
            Button {
                do {
                    try app.backups.backUpNow()
                    app.show("Backed up", symbol: "externaldrive.fill.badge.checkmark")
                    note("Backed up at \(Date().formatted(date: .omitted, time: .shortened))")
                } catch {
                    app.show("Backup failed: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
                    note("Backup failed: \(error.localizedDescription)", failed: true)
                }
            } label: {
                ActionLabel("Back Up Now", symbol: "externaldrive.badge.plus")
            }
            if let backupNote {
                Label(backupNote.text, systemImage: backupNote.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .theoFont(.footnote)
                    .foregroundStyle(backupNote.failed ? Color.orange : Color.green)
                    .transition(.opacity)
            }
            if let latest = app.backups.files.first {
                // Says how fresh it is; Settings makes a new one when the last is over an hour old.
                let made = Backup.date(ofFileName: latest.lastPathComponent).map { $0.formatted(date: .abbreviated, time: .shortened) }
                ShareLink(item: latest) {
                    ActionLabel(LocalizedStringKey(made.map { "Export Backup from \($0)…" } ?? "Export Latest Backup…"), symbol: "square.and.arrow.up")
                }
            }
            if !app.backups.files.isEmpty {
                Menu {
                    ForEach(app.backups.files.prefix(14), id: \.self) { url in
                        Button(Self.backupLabel(url)) {
                            askToRestore(url)
                        }
                    }
                    // The weekly and monthly ones kept for up to two years.
                    if app.backups.files.count > 14 {
                        Menu("Older Backups") {
                            ForEach(app.backups.files.dropFirst(14), id: \.self) { url in
                                Button(Self.backupLabel(url)) {
                                    askToRestore(url)
                                }
                            }
                        }
                    }
                } label: {
                    ActionLabel("Restore a Backup…", symbol: "clock.arrow.circlepath")
                }
            }
            Button {
                pickBackupFile = true
            } label: {
                ActionLabel("Restore from File…", symbol: "doc.badge.arrow.up")
            }
            #if os(macOS)
            Button {
                app.backups.revealInFinder()
            } label: {
                ActionLabel("Show Backups in Finder", symbol: "folder")
            }
            #endif
            if let error = app.backups.lastError {
                Text(error)
                    .theoFont(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Backups")
        } footer: {
            #if os(iOS)
            let device = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
            SettingsFootnote(
                "Besides iCloud, Theo writes a full copy of all tasks and groups every day: one for each of the last 30 days, then one a week for half a year and one a month for two years.",
                more: "They're in Files → On My \(device) → Theo → Backups, and in your \(device)'s own backup. Restoring replaces everything, after one more copy of what's there now."
            )
            #else
            Text("Besides iCloud, Theo writes a full copy of all tasks and groups every day: one for each of the last 30 days, then one a week for half a year and one a month for two years. Restoring replaces everything, after one more copy of what's there now.")
                .theoFont(.footnote)
            #endif
        }
        .confirmationDialog(
            "Restore this backup?",
            isPresented: Binding(get: { restoreCandidate != nil }, set: { if !$0 { restoreCandidate = nil } }),
            titleVisibility: .visible,
            presenting: restoreCandidate
        ) { url in
            Button("Replace Everything with It", role: .destructive) { restore(url) }
            Button("Cancel", role: .cancel) {}
        } message: { url in
            let summary = restoreSummary ?? "“\(url.deletingPathExtension().lastPathComponent)”"
            Text("\(summary). All tasks, groups and views are replaced with this backup on all your devices (through iCloud). What's there now is backed up first, and Recently Deleted stays as it is.")
        }
        .fileImporter(isPresented: $pickBackupFile, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { askToRestore(url) }
        }
    }

    private var dataSection: some View {
        Section("Data") {
            Button {
                #if os(iOS)
                app.showSettings = false
                #else
                closeSettingsWindow()
                #endif
                app.showImport = true
            } label: {
                ActionLabel("Import from Notes…", symbol: "square.and.arrow.down")
            }
        }
    }

    private var versionSection: some View {
        Section {
            LabeledContent("Version", value: Self.version)
        } footer: {
            Text("Theo — your daily page, on steroids.")
                .theoFont(.footnote)
        }
    }

    /// The chosen accent colour.
    private var accent: Color {
        (AccentChoice(rawValue: accentRaw) ?? .standard).color
    }

    #if os(macOS)
    private static let swatchSize: CGFloat = 18
    private static let swatchSpacing: CGFloat = 4
    #else
    private static let swatchSize: CGFloat = 28
    private static let swatchSpacing: CGFloat = 0
    #endif

    #if os(macOS)
    /// What the Quick Add shortcut does, for the setting picked, and what works without the menu
    /// bar icon.
    private var quickAddFooter: String {
        let menuBar = MenuBarStyle(rawValue: menuBarStyleRaw) == .hidden
            ? " With the menu bar icon hidden, the shortcut, the Dock icon and Services → Add to Theo still work."
            : " The menu bar icon works too."
        if HotKeyTarget(rawValue: hotKeyTargetRaw) == .window {
            return "Press it in any app: Theo comes to the front with the cursor in the bar at the bottom, ready for a new task." + menuBar
        }
        return "Press it in any app: a small panel opens in front of it, and Theo stays in the background. Return adds the task, ⇧Return adds it and keeps the panel open for the next one, Esc closes it. Pasted lines become one task each." + menuBar
    }
    #endif

    /// What Settings says instead of the sync status while tasks aren't stored the normal way.
    private var storageStatus: String? {
        guard !Persistence.isDemo else { return nil }
        switch Persistence.storeKind {
        case .cloud: return nil
        case .local: return AppIdentifiers.appCloudKitContainer != nil ? "Not syncing: this device only" : nil
        case .memory: return "Not saved: tasks couldn't be opened"
        }
    }

    private var backupIsStale: Bool {
        guard let last = app.backups.lastBackup else { return false }
        return Date().timeIntervalSince(last) > 2 * 86_400
    }

    /// Replays only the steps added in this version.
    private func showWhatsNew() {
        let steps = TutorialCatalog.steps(newerThan: TutorialCatalog.version - 1)
        guard !steps.isEmpty else {
            app.show("Nothing new to show in this version", symbol: "sparkles")
            return
        }
        #if os(iOS)
        app.showSettings = false
        let model = app
        Task { @MainActor in
            // Let the settings sheet finish closing before the tour covers the screen.
            try? await Task.sleep(for: .milliseconds(450))
            model.tour = TourRequest(steps: steps)
        }
        #else
        closeSettingsWindow()
        app.tour = TourRequest(steps: steps)
        #endif
    }

    /// The badge itself is set by the reminder scheduler on its next run. On iPhone, turning it
    /// on asks for notification permission first (the same request reminders make).
    private func badgeModeChanged(_ mode: String) {
        #if os(iOS)
        guard mode == "today" else {
            Motion.animate(Motion.list) { badgeBlocked = false }
            app.reminders?.scheduleSoon()
            return
        }
        let model = app
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            if await center.notificationSettings().authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            }
            let blocked = await Self.badgesBlocked()
            Motion.animate(Motion.list) { badgeBlocked = blocked }
            model.reminders?.scheduleSoon()
        }
        #else
        app.reminders?.scheduleSoon()
        #endif
    }

    #if os(iOS)
    private static func badgesBlocked() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().badgeSetting != .enabled
    }
    #endif

    /// A backup's name in the Restore menu: when it was made, as this device writes dates
    /// ("23 Dec 2026 at 09:41"), with "(2)" for a second one from the same minute.
    private static func backupLabel(_ url: URL) -> String {
        let name = url.lastPathComponent
        guard let made = Backup.date(ofFileName: name) else { return url.deletingPathExtension().lastPathComponent }
        let label = made.formatted(date: .abbreviated, time: .shortened)
        // "Theo Backup 2026-12-23 0941 2.json": the copy number after the time.
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: " ")
        if parts.count > 4, let copy = parts.last { return "\(label) (\(copy))" }
        return label
    }

    /// Reads the backup before the question, so it can say what's in it; a file that isn't a
    /// backup is turned down right away, in plain words. The restore reads it again.
    private func askToRestore(_ url: URL) {
        // Signed out, iCloud never delivers, so the restore would wait for good; and once
        // signed in, the backup's tasks would come in a second time.
        if Persistence.storeKind == .cloud && !Persistence.isDemo && app.sync.account == .noAccount {
            note(BackupManager.Problem.signedOut.errorDescription ?? "", failed: true)
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            note("Couldn't read “\(url.lastPathComponent)”: \(error.localizedDescription)", failed: true)
            return
        }
        guard let backup = try? Backup.decode(data) else {
            note("“\(url.lastPathComponent)” isn't a Theo backup. Pick a file named “Theo Backup …”.", failed: true)
            return
        }
        let tasks = backup.tasks.count == 1 ? "1 task" : "\(backup.tasks.count.formatted()) tasks"
        let groups = backup.groups.count == 1 ? "1 group" : "\(backup.groups.count.formatted()) groups"
        let contents = backup.groups.isEmpty ? tasks : "\(tasks) in \(groups)"
        restoreSummary = "\(contents), from \(backup.createdAt.formatted(date: .abbreviated, time: .shortened))"
        restoreCandidate = url
    }

    private func restore(_ url: URL) {
        do {
            let count = try app.backups.restore(from: url)
            app.show("Restored \(Counted.text(count, "task"))", symbol: "clock.arrow.circlepath")
            note("Restored \(Counted.text(count, "task")) from “\(url.deletingPathExtension().lastPathComponent)”")
        } catch {
            app.show("Couldn't restore: \(error.localizedDescription)", symbol: "exclamationmark.triangle.fill")
            note("Couldn't restore: \(error.localizedDescription)", failed: true)
        }
    }

    private func note(_ text: String, failed: Bool = false) {
        Motion.animate(Motion.list) { backupNote = (text, failed) }
    }

    private func hourLabel(_ hour: Int) -> String {
        var components = DateComponents()
        components.hour = hour
        components.minute = 0
        let date = Calendar.current.date(from: components) ?? Date()
        return hour == 0 ? "Midnight" : date.formatted(date: .omitted, time: .shortened)
    }

    static var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }
}

#if os(iOS)
/// One of the first page's four groups: its tile, its name, and what's set there in one line.
private struct SettingsPaneRow: View {
    let pane: SettingsPane
    let summary: String

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the tile goes above the words, as in the Settings app: beside
        // it the names broke mid-word ("Re-minders", "Con-nec-tions").
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            IconTile(symbol: pane.tileSymbol, color: pane.tileColor)
            VStack(alignment: .leading, spacing: 2) {
                Text(pane.title)
                Text(summary)
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
            }
            // The line between rows starts under the name, as with the tiles' other rows.
            .alignmentGuide(.listRowSeparatorLeading) { dimensions in dimensions[.leading] }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}
#endif

/// A section's footer that would run long: its first sentence, and the rest behind "More about
/// this" on iPhone and iPad, so the settings around it stay close together. The Mac's wider
/// window shows all of it.
struct SettingsFootnote: View {
    let lead: String
    let more: String
    /// German text (Thalia's): read out in German, and its button says so too.
    let german: Bool

    @State private var expanded = false

    init(_ lead: String, more: String, german: Bool = false) {
        self.lead = lead
        self.more = more
        self.german = german
    }

    var body: some View {
        #if os(macOS)
        text(lead + " " + more)
            .theoFont(.footnote)
        #else
        VStack(alignment: .leading, spacing: 6) {
            text(lead)
            if expanded {
                text(more)
                    .transition(.opacity)
            }
            Button {
                Motion.animate(Motion.list) { expanded.toggle() }
            } label: {
                text(expanded ? (german ? "Weniger" : "Less") : (german ? "Mehr dazu" : "More about this"))
                    .theoFont(.footnote, weight: .semibold)
            }
            .buttonStyle(.borderless)
        }
        .theoFont(.footnote)
        #endif
    }

    private func text(_ string: String) -> Text {
        german ? Text(german: string) : Text(verbatim: string)
    }
}

/// A setting's name with its icon on a coloured tile, the Settings app's way: the tiles stand in
/// one column, so the names line up.
struct SettingLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color

    init(_ title: LocalizedStringKey, symbol: String, color: Color) {
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            IconTile(symbol: symbol, color: color)
        }
    }
}

/// An action in Settings (back up, restore, the tour). On iPhone and iPad the accent's symbol
/// stands in the tiles' column, so its name lines up with the settings around it; the Mac's
/// buttons keep their usual look.
struct ActionLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    init(_ title: LocalizedStringKey, symbol: String) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        #if os(macOS)
        Label(title, systemImage: symbol)
        #else
        Label {
            Text(title)
        } icon: {
            IconTile(symbol: symbol, kind: .bare)
        }
        #endif
    }
}
