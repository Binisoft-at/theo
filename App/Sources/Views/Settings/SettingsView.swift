import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import TheoCore
#if os(macOS)
import AppKit
#endif

struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// For the swatches' check: dark on bright colours, white on the others.
    @Environment(\.self) private var environment

    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceChoice.system.rawValue
    @AppStorage(Prefs.accent) private var accentRaw = AccentChoice.notes.rawValue
    @AppStorage(Prefs.textSize) private var textSizeRaw = TextSizeChoice.platformDefault.rawValue
    @AppStorage(Prefs.dayStartHour) private var dayStartHour = 4
    @AppStorage(Prefs.showAge) private var showAge = true
    @AppStorage(Prefs.showNotesPreview) private var showNotesPreview = true
    @AppStorage(Prefs.completedMode) private var completedRaw = CompletedMode.bottom.rawValue
    @AppStorage(Prefs.newTaskPlacement) private var placementRaw = NewTaskPlacement.bottom.rawValue
    @AppStorage(Prefs.focusMinutes) private var focusMinutes = 50
    @AppStorage(Prefs.breakMinutes) private var breakMinutes = 10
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
    #endif
    @State private var restoreCandidate: URL?
    @State private var pickBackupFile = false
    /// The badge is on but notifications (and so badges) are off for Theo in the system settings.
    @State private var badgeBlocked = false
    /// "Alles neu an Thalia senden" was tapped (until Settings closes).
    @State private var resentToThalia = false
    /// What the last backup action here did ("Backed up at 14:32", "Restored 84 tasks"), shown
    /// in Settings itself: the toast is in the window (or under the sheet) behind it.
    @State private var backupNote: (text: String, failed: Bool)?
    #if os(macOS)
    /// The Mac's Settings window has tabs, like other Mac apps.
    enum Tab: Hashable { case general, reminders, sync, data }
    @State private var tab: Tab = SettingsView.launchSection == nil ? .general : .sync
    #endif

    var body: some View {
        ScrollViewReader { proxy in
            settingsForm
                .task {
                    guard let section = Self.launchSection else { return }
                    try? await Task.sleep(for: .milliseconds(800))
                    proxy.scrollTo(section, anchor: .top)
                }
        }
    }

    /// iPhone and iPad: one long list, like the Settings app. Mac: four tabs.
    @ViewBuilder
    private var settingsContent: some View {
        #if os(macOS)
        TabView(selection: $tab) {
            tabForm {
                appearanceSection
                dailyPageSection
                tasksSection
                quickAddSection
                badgeSection
            }
            .tabItem { Label("General", systemImage: "gearshape") }
            .tag(Tab.general)
            tabForm {
                ReminderSettingsSection()
                focusSection
                reviewSection
            }
            .tabItem { Label("Reminders & Focus", systemImage: "bell.badge") }
            .tag(Tab.reminders)
            tabForm {
                syncSection
                thaliaSection
                CalendarSettingsSection()
            }
            .tabItem { Label("Connections", systemImage: "icloud") }
            .tag(Tab.sync)
            tabForm {
                backupSection
                dataSection
                helpSection
                versionSection
            }
            .tabItem { Label("Backups & Help", systemImage: "externaldrive") }
            .tag(Tab.data)
        }
        #else
        Form {
            appearanceSection
            dailyPageSection
            tasksSection
            badgeSection
            ReminderSettingsSection()
            reviewSection
            focusSection
            syncSection
            thaliaSection
            CalendarSettingsSection()
            helpSection
            backupSection
            dataSection
            versionSection
        }
        .formStyle(.grouped)
        #endif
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
    #endif

    private var settingsForm: some View {
        settingsContent
        .navigationTitle("Settings")
        .onChange(of: dayStartHour) { _, _ in
            app.refreshDay()
        }
        .task {
            // "Export Backup" shares what's there now, not a copy from this morning. Once the
            // sheet has slid up: writing it on the way in made the opening stutter.
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            if let last = app.backups.lastBackup, Date().timeIntervalSince(last) > 3600 {
                try? app.backups.backUpNow()
            }
        }
        .onChange(of: badgeMode) { _, mode in
            badgeModeChanged(mode)
        }
        #if os(macOS)
        .onChange(of: hotKeyRaw) { _, raw in
            GlobalHotKey.shared.apply(HotKeyChoice(rawValue: raw) ?? .standard)
        }
        #else
        .task {
            // Notifications may have been switched off in the Settings app since.
            if badgeMode == "today" {
                let blocked = await Self.badgesBlocked()
                Motion.animate(Motion.list) { badgeBlocked = blocked }
            }
        }
        #endif
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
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
        } header: {
            Text("Appearance")
        } footer: {
            #if os(macOS)
            Text("⌘+ and ⌘− change the text size from anywhere, ⌘0 goes back to Large.")
                .theoFont(.footnote)
            #else
            Text("System follows the text size chosen in the Settings app.")
                .theoFont(.footnote)
            #endif
        }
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
                SettingLabel("Completed tasks", symbol: "checkmark", color: Tint.done)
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
                Label("Couldn't register \(failed.title): another app already uses it. Pick another shortcut.",
                      systemImage: "exclamationmark.triangle.fill")
                    .theoFont(.footnote)
                    .foregroundStyle(.orange)
            }
            Picker(selection: $hotKeyTargetRaw) {
                ForEach(HotKeyTarget.allCases) { target in
                    Text(target.title).tag(target.rawValue)
                }
            } label: {
                SettingLabel("Opens", symbol: "macwindow", color: .gray)
            }
            .disabled(hotKeyRaw == HotKeyChoice.off.rawValue)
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
                    .foregroundStyle(.orange)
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
                    .foregroundStyle(.orange)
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
                Toggle("What it went into", isOn: $reviewBreakdown)
                Toggle("Comparison with other days", isOn: $reviewComparison)
                Picker("Compare with", selection: $reviewCompareDays) {
                    ForEach([7, 14, 30], id: \.self) { days in
                        Text("\(days) days before").tag(days)
                    }
                }
                .disabled(!reviewComparison)
                Toggle("Share of the page done", isOn: $reviewShare)
                Toggle("Finished tasks", isOn: $reviewTasks)
            } label: {
                SettingLabel("What it shows", symbol: "chart.bar.fill", color: Tint.done)
            }
        } header: {
            Text("Day Review")
        } footer: {
            Text("Tap the ring on Today (or press ⌘9 on the Mac) to see what got done, during the day and after. Its Show menu has the same switches, and the finished tasks export as CSV from there.")
                .theoFont(.footnote)
        }
    }

    private var focusSection: some View {
        Section {
            Picker(selection: $focusMinutes) {
                ForEach([25, 45, 50, 60, 90], id: \.self) { minutes in
                    Text(minutes == 50 ? "50 min (1 PH)" : "\(minutes) min").tag(minutes)
                }
            } label: {
                SettingLabel("Focus", symbol: "timer", color: Tint.powerHours)
            }
            Picker(selection: $breakMinutes) {
                ForEach([5, 10, 15, 20, 30], id: \.self) { minutes in
                    Text("\(minutes) min").tag(minutes)
                }
            } label: {
                SettingLabel("Break", symbol: "cup.and.saucer.fill", color: .mint)
            }
        } header: {
            Text("Focus Timer")
        } footer: {
            Text("A Power Hour is 50 minutes of focused work. Focus time is booked on the task you start it from.")
                .theoFont(.footnote)
        }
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
                .foregroundStyle(.orange)
            }
            if thalia.deliver {
                Button {
                    ThaliaBridge.resendAll()
                    resentToThalia = true
                } label: {
                    SettingLabel(resentToThalia ? "Alles neu gesendet" : "Alles neu an Thalia senden",
                                 symbol: resentToThalia ? "checkmark.circle" : "arrow.clockwise", color: .indigo)
                }
                .disabled(resentToThalia)
            }
        } header: {
            Text("Thalia")
        } footer: {
            Text(german: "Erledigte Aufgaben und ihre Power-Hours gehen an Thalia, je Gruppe in die Thalia-Kategorie aus dem Gruppen-Editor. Der Schalter gilt auf allen Geräten. Thalia übernimmt die Werte, sobald Thalia auf diesem Gerät geöffnet wird. „Alles neu an Thalia senden“ schickt die letzten 62 Tage so, wie sie auf diesem Gerät stehen: am besten auf dem Gerät, das gerade alles hat.")
                .theoFont(.footnote)
        }
    }

    static let thaliaSectionID = "settings.thalia"
    static let calendarSectionID = "settings.calendar"
    /// `-TheoScreen settings-thalia` / `settings-calendar` (screenshots): the section Settings
    /// opens at.
    static var launchSection: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-TheoScreen"), index + 1 < args.count else { return nil }
        switch args[index + 1] {
        case "settings-thalia": return thaliaSectionID
        case "settings-calendar": return calendarSectionID
        default: return nil
        }
    }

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
            Button {
                showWhatsNew()
            } label: {
                ActionLabel("What's New", symbol: "sparkles")
            }
        } header: {
            Text("Help")
        } footer: {
            #if os(macOS)
            Text("A hands-on tour of adding, subtasks, priorities, gestures and undo, on a practice page. What's New shows only the latest additions. Keyboard shortcuts are listed at the bottom of the sidebar.")
                .theoFont(.footnote)
            #else
            Text("A hands-on tour of adding, subtasks, priorities, gestures and undo, on a practice page. What's New shows only the latest additions.")
                .theoFont(.footnote)
            #endif
        }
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
                        Button(url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "Theo Backup ", with: "")) {
                            restoreCandidate = url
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
            Text("Besides iCloud, Theo writes a full copy of all tasks and groups every day and keeps the last \(BackupManager.keep). They're in Files → On My iPhone → Theo → Backups, and in your iPhone's own backup. Restoring replaces everything, after one more copy of what's there now.")
                .theoFont(.footnote)
            #else
            Text("Besides iCloud, Theo writes a full copy of all tasks and groups every day and keeps the last \(BackupManager.keep). Restoring replaces everything, after one more copy of what's there now.")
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
            Text("All tasks, groups and views are replaced with “\(url.deletingPathExtension().lastPathComponent)” on all your devices (through iCloud). What's there now is backed up first, and Recently Deleted stays as it is.")
        }
        .fileImporter(isPresented: $pickBackupFile, allowedContentTypes: [.json]) { result in
            if case .success(let url) = result { restoreCandidate = url }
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
        (AccentChoice(rawValue: accentRaw) ?? .notes).color
    }

    #if os(macOS)
    private static let swatchSize: CGFloat = 18
    private static let swatchSpacing: CGFloat = 4
    #else
    private static let swatchSize: CGFloat = 28
    private static let swatchSpacing: CGFloat = 0
    #endif

    #if os(macOS)
    /// What the Quick Add shortcut does, for the setting picked.
    private var quickAddFooter: String {
        if HotKeyTarget(rawValue: hotKeyTargetRaw) == .window {
            return "Press it in any app: Theo comes to the front with the cursor in the bar at the bottom, ready for a new task. The menu bar icon works too."
        }
        return "Press it in any app: a small panel opens in front of it, and Theo stays in the background. Return adds the task, ⇧Return adds it and keeps the panel open for the next one, Esc closes it. Pasted lines become one task each. The menu bar icon works too."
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

    private func restore(_ url: URL) {
        do {
            let count = try app.backups.restore(from: url)
            app.show("Restored \(count) tasks", symbol: "clock.arrow.circlepath")
            note("Restored \(count) tasks from “\(url.deletingPathExtension().lastPathComponent)”")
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

/// A setting's name with its icon on a coloured tile, the Settings app's way: the tiles stand in
/// one column, so the names line up.
private struct SettingLabel: View {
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
private struct ActionLabel: View {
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
