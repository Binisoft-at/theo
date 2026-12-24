import SwiftUI
import SwiftData
import TheoCore

/// "Stand": where a task was left. On top what was noted last time (what was worked on, what's
/// still open), then a new stand: what you worked on or finished, what's still open, and the
/// Power Hours. With Power Hours done the finished part is split off as a task of its own,
/// checked off now (it counts on today's plan, in the day review and in Thalia); the task stays
/// open with the Power Hours still open as its new estimate. Earlier stands below.
///
/// Made to be quick: the cursor waits in the first field, "Did what was open" takes over last
/// time's open point, the hours are one tap (focus time since the last stand is picked already),
/// and ⌘Return or the button above the keyboard saves.
struct StandSheet: View {
    let task: TaskItem

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    private enum Field { case worked, open }

    @State private var worked = ""
    @State private var open = ""
    @State private var doneHours: Double = 0
    @State private var openHours: Double = 0
    /// The Power Hours still open were picked by hand: they no longer follow the done ones.
    @State private var openHoursPicked = false
    @State private var loaded = false
    /// Cancel (or Esc) with something written asks before throwing it away.
    @State private var confirmsDiscard = false
    @FocusState private var field: Field?

    /// The one-tap Power Hours.
    private static let quickHours: [Double] = [0.25, 0.5, 1, 1.5, 2, 3]

    private var entries: [StandEntry] { task.standEntries }
    /// Focus time on the task since its last stand, in Power Hours.
    private var focusHours: Double { TaskStand.focusSinceLastStand(focusSeconds: task.focusSeconds, entries: entries) }
    /// What was open last time, to take over as done in one tap.
    private var lastOpen: String {
        (entries.last?.open ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Something was written (or what was open last time was changed): a swipe doesn't close
    /// the sheet, and Cancel asks first.
    private var hasTypedWork: Bool {
        !worked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || open.trimmingCharacters(in: .whitespacesAndNewlines) != lastOpen
    }

    private var canSave: Bool {
        !StandEntry(at: Date(), worked: worked, open: open, powerHoursDone: doneHours).isEmpty
            || abs(openHours - task.estimate) > 0.001
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    taskHeader
                }
                .theoRows()
                if let latest = entries.last {
                    Section {
                        StandEntryView(entry: latest, prominent: true)
                    } header: {
                        Text("Where you left off")
                    }
                    .theoRows()
                }
                Section {
                    // The one-tap "Did: …" first, above the field being typed in, where the
                    // keyboard's bar never covers it.
                    if !lastOpen.isEmpty {
                        tookOverChip
                    }
                    TextField("What did you work on or finish?", text: $worked, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($field, equals: .worked)
                    TextField("What's still open?", text: $open, axis: .vertical)
                        .lineLimit(1...6)
                        .focused($field, equals: .open)
                } header: {
                    Text("New Stand")
                }
                .theoRows()
                Section {
                    hoursRow("Done", value: doneHours, choices: doneChoices, focus: focusHours) { value in
                        doneHours = value
                    }
                    hoursRow("Still open", value: openHours, choices: openChoices, focus: 0) { value in
                        openHours = value
                        openHoursPicked = true
                    }
                } header: {
                    Text("Power Hours")
                } footer: {
                    Text(footer)
                }
                .theoRows()
                if entries.count > 1 {
                    Section {
                        ForEach(entries.dropLast().reversed()) { entry in
                            StandEntryView(entry: entry, prominent: false)
                        }
                    } header: {
                        Text("Earlier · \(entries.count - 1)")
                    }
                    .theoRows()
                }
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
            #if os(iOS)
            // Right above the keyboard: on to the next field, or save without reaching up. A bar
            // rather than the keyboard's own, so the form keeps the field being typed in clear of
            // it, and the rows that pass beneath fade out instead of running into the buttons.
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if field != nil {
                    HStack {
                        if field == .worked {
                            Button("Still Open") { field = .open }
                                .buttonStyle(.glass)
                        }
                        Spacer()
                        Button("Save", action: save)
                            .fontWeight(.semibold)
                            .buttonStyle(.glassProminent)
                            .disabled(!canSave)
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                }
            }
            #endif
            .navigationTitle("Stand")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if hasTypedWork { confirmsDiscard = true } else { dismiss() }
                    }
                    #if os(iOS)
                    // Esc on an iPad's keyboard, as on the Mac (it asks first too).
                    .keyboardShortcut(.cancelAction)
                    #endif
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(!canSave)
                }
            }
            .confirmationDialog("Discard this stand?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .onAppear(perform: load)
            .task {
                // The cursor waits in the first field, once the sheet is up.
                // (`-TheoNoAutoFocus`: a screenshot of the whole sheet, without the keyboard.)
                guard !ProcessInfo.processInfo.arguments.contains("-TheoNoAutoFocus") else { return }
                try? await Task.sleep(for: .milliseconds(450))
                if field == nil { field = .worked }
            }
            // What's been written isn't lost to a stray swipe: Cancel (which asks) or Save close it.
            .interactiveDismissDisabled(hasTypedWork)
            .onChange(of: doneHours) { _, done in
                guard !openHoursPicked else { return }
                openHours = TaskStand.remaining(estimate: task.estimate, done: done)
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 500, minHeight: 460, idealHeight: 620)
        #endif
        #if os(iOS)
        // Opened over Details, Stand Overview or the focus timer: a reminder, Siri or widget request
        // that waited for this stand goes ahead now (RootView only sees its own sheets close).
        .onDisappear { app.runPendingFromOutsideSoon() }
        #endif
    }

    /// The task's ID, title and group, so it's clear which one this is.
    private var taskHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let id = task.idLabel {
                    Text(id)
                        .theoFont(.caption, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Text(task.trimmedTitle.isEmpty ? "Untitled" : task.trimmedTitle)
                    .theoFont(.headline)
            }
            HStack(spacing: 8) {
                if let group = task.group, group.deletedAt == nil {
                    Label {
                        Text(GroupTree.path(of: group, in: groups))
                    } icon: {
                        Image(systemName: group.symbol)
                            .foregroundStyle(group.color.color)
                    }
                    .labelStyle(CompactLabelStyle())
                }
                if task.estimate > 0 {
                    Text(PowerHours.format(task.estimate) + " estimated")
                }
                let summary = TaskStand.summary(entries)
                if summary.powerHoursDone > 0 {
                    Text(PowerHours.format(summary.powerHoursDone) + " booked so far")
                }
            }
            .theoFont(.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// "Did what was open": last time's open point becomes what was done, nothing is open.
    /// Tapped again, it goes back.
    private var tookOverChip: some View {
        let on = worked.trimmingCharacters(in: .whitespacesAndNewlines) == lastOpen
        return ScrollView(.horizontal, showsIndicators: false) {
            ChipButton(title: on ? "Did what was open" : "Did: \(lastOpen.replacingOccurrences(of: "\n", with: " "))",
                       symbol: "checkmark", color: Tint.done, isOn: on) {
                Motion.animate(Motion.tap) {
                    if on {
                        worked = ""
                        open = lastOpen
                    } else {
                        worked = lastOpen
                        open = ""
                        if !openHoursPicked && doneHours == 0 { openHours = 0 }
                    }
                }
                field = .open
            }
            .lineLimit(1)
        }
        .accessibilityHint("Takes what was open last time as done")
    }

    /// A label and its Power Hours as one-tap chips, every chosen one in the same Power Hours
    /// colour; "…" offers the rest. On iPhone the chips scroll out to the card's edge.
    private func hoursRow(_ title: String, value: Double, choices: [Double], focus: Double,
                          pick: @escaping (Double) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text(value == 0 ? "None" : PowerHours.format(value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                    .accessibilityLabel(PowerHours.spoken(value == 0 ? "None" : PowerHours.format(value)))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ChipButton(title: "None", color: Tint.powerHours, isOn: value == 0) { tap { pick(0) } }
                    if focus > 0 {
                        ChipButton(title: "Focus " + PowerHours.format(focus), symbol: "scope", color: Tint.powerHours,
                                   isOn: abs(value - focus) < 0.001) { tap { pick(focus) } }
                            .accessibilityLabel(PowerHours.spoken("Focus " + PowerHours.format(focus)))
                    }
                    ForEach(choices, id: \.self) { choice in
                        ChipButton(title: PowerHours.format(choice), color: Tint.powerHours,
                                   isOn: abs(value - choice) < 0.001) { tap { pick(choice) } }
                            .accessibilityLabel(PowerHours.spoken(PowerHours.format(choice)))
                    }
                    Menu {
                        ForEach(allChoices(including: value), id: \.self) { choice in
                            Button(choice == 0 ? "None" : PowerHours.format(choice)) { tap { pick(choice) } }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 28, height: 24)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.borderless)
                    .menuIndicator(.hidden)
                    .accessibilityLabel("More " + title)
                }
                .padding(.vertical, 1)
            }
            #if os(iOS)
            // Runs on to the card's edge instead of cutting a chip mid-word at its inset; the
            // last chip still ends at the inset.
            .contentMargins(.trailing, 16, for: .scrollContent)
            .padding(.trailing, -16)
            #endif
        }
        .padding(.vertical, 2)
    }

    private func tap(_ change: () -> Void) {
        Motion.animate(Motion.tap, change)
    }

    /// The quick ones, plus the value at hand when it isn't one of them.
    private var doneChoices: [Double] { Self.quickHours.with(doneHours, unless: focusHours) }
    /// The quick ones, plus what's left of the estimate and the value at hand.
    private var openChoices: [Double] {
        Self.quickHours.with(TaskStand.remaining(estimate: task.estimate, done: doneHours), unless: 0).with(openHours, unless: 0)
    }

    private var footer: String {
        guard doneHours > 0 else {
            return "Without Power Hours done the stand is only noted. With them, the finished part becomes a task of its own, checked off now, and this one stays open with what's left."
        }
        let part = TaskStand.partTitle(task: task.title, worked: worked)
        let left = openHours > 0 ? PowerHours.format(openHours) : "no Power Hours"
        return "“\(part)” is checked off now with \(PowerHours.format(doneHours)): it counts in the Day Review and in Thalia. This task stays open with \(left)."
    }

    /// The usual Power Hours plus the value at hand (an estimate like 2,5 that isn't a preset).
    private func allChoices(including value: Double) -> [Double] {
        var values = Set([0, 0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 8])
        values.insert((value * 100).rounded() / 100)
        values.insert((task.estimate * 100).rounded() / 100)
        return values.sorted()
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        // What was open last time is where most stands start.
        open = lastOpen
        // Focus time since the last stand is what was done, most of the time.
        doneHours = focusHours
        openHours = focusHours > 0
            ? TaskStand.remaining(estimate: task.estimate, done: focusHours)
            : (task.estimate * 100).rounded() / 100
    }

    private func save() {
        guard canSave else { return }
        let estimate = task.estimate
        let part = Motion.animate(Motion.list) {
            app.store.recordStand(task, worked: worked, open: open, powerHoursDone: doneHours,
                                  powerHoursOpen: abs(openHours - estimate) > 0.001 || doneHours > 0 ? openHours : nil)
        }
        let entryID = task.standEntries.last?.id
        let standTask = self.task
        let store = app.store
        let message = part == nil ? "Stand noted" : "Stand noted · \(PowerHours.format(doneHours)) checked off"
        app.show(message, symbol: "flag.checkered") {
            guard let entryID else { return }
            Motion.animate(Motion.list) { store.undoStand(standTask, entryID: entryID, part: part, estimate: estimate) }
        }
        dismiss()
    }
}

private extension Array where Element == Double {
    /// The values with `value` added in order (rounded to 0,01) unless it's 0, `unless`, or
    /// there already.
    func with(_ value: Double, unless skip: Double) -> [Double] {
        let value = (value * 100).rounded() / 100
        guard value > 0, abs(value - skip) > 0.001, !contains(where: { abs($0 - value) < 0.001 }) else { return self }
        return (self + [value]).sorted()
    }
}

/// One stand: when, what was worked on (with the Power Hours booked), what's still open.
struct StandEntryView: View {
    let entry: StandEntry
    /// The latest one, read first: a little larger.
    var prominent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                // "Today 10:27 PM", "Yesterday …", "Dec 15 …": the year only for another year.
                Text(DateText.due(entry.at, hasTime: true, today: Date()))
                if entry.powerHoursDone > 0 {
                    Text("· " + PowerHours.format(entry.powerHoursDone) + " done")
                        .foregroundStyle(Tint.powerHours)
                }
            }
            .theoFont(.caption, weight: .semibold)
            .foregroundStyle(.secondary)
            if !entry.worked.isEmpty {
                Label {
                    Text(entry.worked)
                        .theoFont(prominent ? .body : .subheadline)
                } icon: {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(Tint.done)
                }
                .accessibilityLabel("Worked on: \(entry.worked)")
            }
            if !entry.open.isEmpty {
                Label {
                    Text(entry.open)
                        .theoFont(prominent ? .body : .subheadline)
                } icon: {
                    Image(systemName: "circle.dashed")
                        .foregroundStyle(.orange)
                }
                .accessibilityLabel("Still open: \(entry.open)")
            }
        }
        .padding(.vertical, 2)
    }
}
