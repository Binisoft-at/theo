import SwiftUI
import UserNotifications

/// Settings → Reminders: a warning with a way into the system settings when notifications are
/// off for Theo, whether this device reminds ("Remind on this device", so a reminder needn't
/// ring on the Mac and the iPhone both), and the morning summary with its time. All of it is
/// this device's own choice.
struct ReminderSettingsSection: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ReminderPrefs.thisDeviceKey) private var remindHere = true
    @AppStorage(ReminderPrefs.summaryKey) private var summaryOn = false
    @AppStorage(ReminderPrefs.summaryTimeKey) private var summaryMinutes = ReminderPrefs.defaultSummaryMinutes

    private var access: NotificationAccess { NotificationAccess.shared }

    var body: some View {
        Section {
            if access.isDenied {
                NotificationsOffNote()
            } else if access.status == .notDetermined && (remindHere || summaryOn) {
                Button {
                    changed(asking: true)
                } label: {
                    ReminderSettingLabel("Allow Notifications", symbol: "bell.badge.fill", color: .red)
                }
            }
            Toggle(isOn: $remindHere) {
                ReminderSettingLabel("Remind on this device", symbol: "bell.fill", color: .red)
            }
            Toggle(isOn: $summaryOn) {
                ReminderSettingLabel("Morning summary", symbol: "sun.horizon.fill", color: Tint.today)
            }
            if summaryOn {
                DatePicker(selection: summaryTime, displayedComponents: .hourAndMinute) {
                    ReminderSettingLabel("Summary at", symbol: "clock.fill", color: Tint.today)
                }
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text("Each device reminds on its own: turn “Remind on this device” off on the Mac to be reminded only on your iPhone, or the other way round. The morning summary tells you what's planned and due today, names the deadlines without a time, and sets the app icon's number when the badge is on.")
                .theoFont(.footnote)
        }
        .task {
            await access.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            // Notifications may have been switched on or off in the system settings meanwhile.
            guard phase == .active else { return }
            Task { await access.refresh() }
        }
        .onChange(of: remindHere) { _, on in
            changed(asking: on)
        }
        .onChange(of: summaryOn) { _, on in
            changed(asking: on)
        }
        .onChange(of: summaryMinutes) { _, _ in
            app.reminders?.scheduleSoon()
        }
    }

    /// The summary's time as a date today, for the picker.
    private var summaryTime: Binding<Date> {
        Binding(
            get: {
                Calendar.current.date(bySettingHour: summaryMinutes / 60, minute: summaryMinutes % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                summaryMinutes = (parts.hour ?? 8) * 60 + (parts.minute ?? 0)
            }
        )
    }

    /// Turning something on that notifies asks for permission right then (when Theo never
    /// asked), so the question comes with a reason; then the reminders are rebuilt.
    private func changed(asking: Bool) {
        let model = app
        let access = NotificationAccess.shared
        Task { @MainActor in
            if asking {
                _ = await access.isAllowed(asking: true)
            } else {
                await access.refresh()
            }
            model.reminders?.scheduleSoon()
        }
    }
}

/// "Notifications are off for Theo" with a button into the system settings. In Settings →
/// Reminders, and it fits the details sheet's reminders too (`ReminderPermissionNote`).
struct NotificationsOffNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text("Notifications are off for Theo, so reminders and the morning summary can't appear.")
            } icon: {
                Image(systemName: "bell.slash.fill")
            }
            .foregroundStyle(Tint.todayInk)
            .theoFont(.footnote)
            Button("Open Settings") {
                NotificationAccess.openSystemSettings()
            }
            .buttonStyle(.borderless)
            .theoFont(.footnote, weight: .semibold)
        }
    }
}

/// For the details sheet's reminders: says why a reminder set there won't come on this device
/// (notifications off for Theo, or "Remind on this device" off). Shows nothing otherwise.
struct ReminderPermissionNote: View {
    @AppStorage(ReminderPrefs.thisDeviceKey) private var remindHere = true

    var body: some View {
        if NotificationAccess.shared.isDenied {
            NotificationsOffNote()
        } else if !remindHere {
            Label {
                Text("Reminders are off on this device. Turn them on in Settings → Reminders & Focus.")
            } icon: {
                Image(systemName: "bell.slash")
            }
            .theoFont(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}

/// A setting's name with its icon on a coloured tile, like the other rows in Settings.
private struct ReminderSettingLabel: View {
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
