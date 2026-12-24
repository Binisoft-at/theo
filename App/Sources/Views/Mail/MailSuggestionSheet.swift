import SwiftUI
import TheoCore

/// The task Theo suggests for a mail, to change before it's added to the group "Mails": its
/// title, a deadline (or none) and the Power Hours. What's changed teaches Theo too.
struct MailSuggestionSheet: View {
    let mailKey: String

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var hasDeadline = false
    @State private var deadline = Date()
    @State private var powerHours: Double = PowerHours.defaultForNewTasks
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Task", text: $title, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("Task")
                } footer: {
                    if let message = app.mail.message(key: mailKey) {
                        Text(verbatim: "From " + (message.sender?.shown ?? "an unknown sender") + " · " + message.subject)
                            .theoFont(.footnote)
                            .lineLimit(2)
                    }
                }
                Section {
                    Toggle("Deadline", isOn: $hasDeadline.animation())
                    if hasDeadline {
                        DatePicker("Due", selection: $deadline, displayedComponents: .date)
                    }
                }
                Section {
                    FlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(TaskSuggestion.powerHourSteps, id: \.self) { step in
                            ChipButton(title: PowerHours.format(step), color: Tint.powerHours, isOn: abs(powerHours - step) < 0.001) {
                                powerHours = step
                            }
                        }
                    }
                    .padding(.vertical, 2)
                } header: {
                    Text("Power Hours")
                }
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
            .navigationTitle("Suggested Task")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add to Mails", action: add)
                        .disabled(trimmedTitle.isEmpty)
                }
            }
            .onAppear(perform: load)
        }
    }

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The suggestion as Theo made it (still there while the sheet is open).
    private var original: TaskSuggestion? {
        app.mail.entry(key: mailKey)?.suggestion ?? app.mail.analyses[mailKey]?.task
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let suggestion = original else { return }
        title = suggestion.title
        if let due = suggestion.deadlineDate(calendar: MailLook.dayCalendar) {
            hasDeadline = true
            deadline = due
        }
        powerHours = TaskSuggestion.nearestPowerHours(suggestion.powerHours)
    }

    private func add() {
        var edited = original ?? TaskSuggestion(title: trimmedTitle)
        edited.title = trimmedTitle
        edited.deadline = hasDeadline ? Self.day(deadline) : nil
        edited.powerHours = powerHours
        _ = app.mail.addTask(for: mailKey, edited: edited)
        dismiss()
    }

    /// A day as a suggestion stores it: "2026-12-27" (Gregorian, whatever calendar the device
    /// shows).
    static func day(_ date: Date, calendar: Calendar = MailLook.dayCalendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        func padded(_ number: Int, _ width: Int) -> String {
            let digits = String(number)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return padded(parts.year ?? 2000, 4) + "-" + padded(parts.month ?? 1, 2) + "-" + padded(parts.day ?? 1, 2)
    }
}
