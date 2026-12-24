import SwiftUI
import SwiftData
import EventKit
import TheoCore

/// Settings → Calendar: tasks with a time as appointments in a picked calendar (one device
/// adds them), then whether Theo asks about finished appointments, which calendars it reads
/// (this device), how far back, and the remembered answers ("Nachhilfe…" → Nachhilfe), which
/// are the same on every device.
struct CalendarSettingsSection: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    @State private var newKeyword = ""
    @State private var showsCalendars = false
    /// Redraws the calendar switches after one changes (EventKit's calendars aren't observable).
    @State private var calendarTicks = 0

    var body: some View {
        // The screenshots and links scroll to the first of the two.
        exportSection
            .id(SettingsView.calendarSectionID)
        appointmentsSection
    }

    // MARK: - Tasks into the calendar

    private var exportSection: some View {
        let export = app.calendarExport
        let _ = export.ticks
        return Section {
            Toggle(isOn: Binding(get: { export.isEnabled }, set: { export.setEnabled($0) })) {
                label("Add Tasks with a Time", symbol: "calendar.badge.plus", color: .red)
            }
            if export.isEnabled && export.showsCalendar {
                exportCalendarPicker
            }
            if export.isEnabled && export.showsCalendar && export.calendarMissing {
                Text("The calendar Theo added to isn't on this device anymore (deleted, or its account was removed). Pick one above: Theo then adds every upcoming task with a time there.")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
            if !export.isEnabled, let note = export.otherWriterNote {
                Text(note)
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            if export.isEnabled, let problem = export.problem {
                Text("The calendar didn't take a change: \(problem)")
                    .theoFont(.footnote)
                    .foregroundStyle(Tint.todayInk)
            }
            if export.isEnabled && export.isDenied {
                allowAccessButton
            }
        } header: {
            Text("Calendar")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Every task with a date and a time shows in this calendar, as long as its Power Hours (an hour each, else 30 minutes). It follows the task's changes, gets a ✓ when the task is done and goes when the task or its time does. It has no alert of its own: Theo's reminders ring.")
                Text("One device adds them; the calendar brings them to your other devices and to Google on the web.")
                Text(CalendarSetupView.googleHint)
                if export.isEnabled && export.isDenied {
                    Text(CalendarSetupView.deniedHint)
                        .foregroundStyle(Tint.todayInk)
                }
            }
            .theoFont(.footnote)
        }
    }

    /// The calendar the tasks go to, by account ("name@gmail.com", "iCloud", …).
    @ViewBuilder
    private var exportCalendarPicker: some View {
        let export = app.calendarExport
        let accounts = export.writableCalendars()
        if accounts.isEmpty {
            LabeledContent {
                Text(export.calendarName ?? "None")
            } label: {
                label("Calendar", symbol: "calendar", color: .red)
            }
        } else {
            Picker(selection: Binding(get: { export.calendarID ?? "" }, set: { export.setCalendar($0) })) {
                ForEach(accounts) { account in
                    Section(account.name.isEmpty ? "On This Device" : account.name) {
                        ForEach(account.calendars, id: \.calendarIdentifier) { calendar in
                            Text(calendar.title)
                                .tag(calendar.calendarIdentifier)
                        }
                    }
                }
            } label: {
                label("Calendar", symbol: "calendar", color: .red)
            }
            if let name = export.calendarName {
                Text("Adding to \(name)")
                    .theoFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Appointments into Theo

    private var appointmentsSection: some View {
        let bridge = app.calendar
        return Section {
            Toggle(isOn: Binding(get: { bridge.isEnabled }, set: { turnOn($0) })) {
                label("Ask About Appointments", symbol: "calendar.badge.clock", color: .red)
            }
            if bridge.isEnabled && bridge.access == .denied {
                allowAccessButton
            }
            if bridge.isEnabled && bridge.access == .granted {
                calendarsList
                Stepper(value: Binding(get: { bridge.days }, set: { bridge.setDays($0) }), in: 1...31) {
                    label(bridge.days == 1 ? "Look Back 1 Day" : "Look Back \(bridge.days) Days", symbol: "clock.arrow.circlepath", color: .indigo)
                }
                rulesList
            }
        } header: {
            Text("Appointments")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("Theo asks what your finished appointments were. Work becomes a finished task in its group on its day, counted in lessons: 50 minutes are 1 PH, a double lesson of 100 minutes 2 PH.")
                if bridge.isEnabled && bridge.access == .denied {
                    Text(CalendarSetupView.deniedHint)
                        .foregroundStyle(Tint.todayInk)
                }
            }
            .theoFont(.footnote)
        }
    }

    private func turnOn(_ on: Bool) {
        let bridge = app.calendar
        bridge.setEnabled(on)
        if on && bridge.access == .notAsked {
            Task { await bridge.requestAccess() }
        }
    }

    /// Calendar access was refused: straight to the system's page where it's allowed.
    private var allowAccessButton: some View {
        Button {
            CalendarBridge.openPrivacySettings()
        } label: {
            label("Allow Calendar Access…", symbol: "lock.open", color: .red)
        }
    }

    private func label(_ title: String, symbol: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            IconTile(symbol: symbol, color: color)
        }
    }

    // MARK: - Calendars

    /// Every calendar of this device, by account, each with its switch.
    @ViewBuilder
    private var calendarsList: some View {
        let accounts = app.calendar.calendarsByAccount()
        let all = accounts.flatMap { $0.calendars }
        let read = all.filter { app.calendar.isRead($0) }.count
        if !all.isEmpty {
            calendarsGroup(accounts, read: read, total: all.count)
        }
    }

    private func calendarsGroup(_ accounts: [CalendarBridge.Account], read: Int, total: Int) -> some View {
        DisclosureGroup(isExpanded: $showsCalendars) {
            ForEach(accounts) { account in
                if !account.name.isEmpty {
                    Text(account.name)
                        .theoFont(.caption, weight: .semibold)
                        .foregroundStyle(.secondary)
                }
                ForEach(account.calendars, id: \.calendarIdentifier) { calendar in
                    Toggle(isOn: Binding(get: { _ = calendarTicks; return app.calendar.isRead(calendar) },
                                         set: { app.calendar.setRead(calendar, $0); calendarTicks += 1 })) {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(calendar.cgColor.map { Color(cgColor: $0) } ?? Color.secondary)
                                .frame(width: 10, height: 10)
                            Text(calendar.title)
                        }
                    }
                }
            }
        } label: {
            LabeledContent {
                Text("\(read) of \(total)")
                    .monospacedDigit()
            } label: {
                label("Calendars", symbol: "calendar", color: .red)
            }
        }
    }

    // MARK: - Remembered answers

    private var rulesList: some View {
        Group {
            ForEach(app.calendar.rules) { rule in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("“\(rule.keyword)…”")
                        Text(targetName(rule.target))
                            .theoFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(role: .destructive) {
                        Motion.animate(Motion.list) { app.calendar.forget(rule) }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Forget “\(rule.keyword)”")
                }
            }
            HStack {
                TextField("Words in the title, e.g. Nachhilfe", text: $newKeyword)
                Menu {
                    ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                        Button {
                            addRule(.group(item.group.uuid))
                        } label: {
                            Label(GroupTree.path(of: item.group, in: groups), systemImage: item.group.symbol)
                        }
                    }
                    Button {
                        addRule(.group(nil))
                    } label: {
                        Label("Quick Entry", systemImage: "tray.and.arrow.down")
                    }
                    Divider()
                    Button {
                        addRule(.ignore)
                    } label: {
                        Label("Not Work", systemImage: "xmark.circle")
                    }
                } label: {
                    Text("Add Rule")
                }
                .fixedSize()
                .disabled(CalendarAssign.words(newKeyword).isEmpty)
            }
        }
    }

    private func addRule(_ target: CalendarAssign.Target) {
        let keyword = newKeyword
        Motion.animate(Motion.list) {
            app.calendar.addRule(keyword, as: target)
            newKeyword = ""
        }
    }

    /// "→ Nachhilfe", "→ Quick Entry", "→ not work".
    private func targetName(_ target: CalendarAssign.Target) -> String {
        switch target {
        case .ignore: return "→ not work"
        case .group(let id):
            guard let id else { return "→ Quick Entry" }
            // Gone (deleted, or not on this device yet): `CalendarAssign.automatic` skips it.
            guard let group = groups.first(where: { $0.uuid == id }) else { return "→ a deleted group (Theo asks instead)" }
            return "→ " + GroupTree.path(of: group, in: groups)
        }
    }
}
