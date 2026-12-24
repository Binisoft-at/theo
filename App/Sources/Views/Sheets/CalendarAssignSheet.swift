import SwiftUI
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#endif

/// "What were these appointments?" The calendar's finished appointments that nobody answered
/// yet, by day. Each gets a group (it becomes a finished task there, its length as Power
/// Hours, its description as notes) or "Not Work". Appointments that start alike ("Tutoring
/// Max", "Tutoring Anna") are offered together, and the answer can be remembered, so the next
/// ones are assigned on their own. Select picks several at once.
struct CalendarAssignSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]

    /// Select mode: the keys of the picked appointments (nil = not selecting).
    @State private var picked: Set<String>?
    /// An answer waiting for "only this one, or the others too?" / "remember it?".
    @State private var question: Question?
    @State private var ticks = 0

    /// An answer that has something to ask first.
    private struct Question: Identifiable {
        let id = UUID()
        /// What was picked.
        let events: [CalendarAssign.Event]
        /// Others like them, offered as well.
        let others: [CalendarAssign.Event]
        let target: CalendarAssign.Target
        /// The words a remembered answer would look for ("Tutoring").
        let keyword: String
    }

    private var bridge: CalendarBridge { app.calendar }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Appointments")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                            #if os(iOS)
                            // Esc on an iPad's keyboard closes it, as on the Mac.
                            .keyboardShortcut(.cancelAction)
                            #endif
                    }
                    if !bridge.pending.isEmpty {
                        ToolbarItem(placement: .primaryAction) {
                            Button(picked == nil ? "Select" : "Cancel") {
                                Motion.animate(Motion.list) { picked = picked == nil ? [] : nil }
                            }
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if let picked, !picked.isEmpty {
                        selectionBar(picked)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .confirmationDialog(questionTitle, isPresented: Binding(get: { question != nil }, set: { if !$0 { question = nil } }),
                                    titleVisibility: .visible, presenting: question) { question in
                    questionButtons(question)
                } message: { question in
                    Text(questionMessage(question))
                }
                .sensoryFeedback(.success, trigger: ticks)
                .onAppear { bridge.refresh() }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 560, minHeight: 480, idealHeight: 640)
        #endif
    }

    @ViewBuilder
    private var content: some View {
        if !bridge.isEnabled || bridge.access != .granted {
            CalendarSetupView()
        } else if bridge.pending.isEmpty {
            ContentUnavailableView {
                Label("All Answered", systemImage: "calendar.badge.checkmark")
            } description: {
                Text("Every finished appointment of the last \(bridge.days) days has a place. New ones show up here when they're over.")
            }
        } else {
            list
        }
    }

    // MARK: - The list

    private var list: some View {
        let events = bridge.pending
        let days = Dictionary(grouping: events) { Calendar.current.startOfDay(for: DayBoundary.current.start(of: $0.start)) }
        let series = seriesWithSeveral(events)
        return List {
            Section {
                Text("Theo turns work into finished tasks: in the group you pick, on the appointment's day, counted in lessons (50 minutes: 1 PH, 100 minutes: 2 PH), with its description as notes.")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .theoRows()
            if picked == nil && !series.isEmpty {
                Section {
                    ForEach(series, id: \.key) { item in
                        seriesRow(item.key, events: item.events)
                    }
                } header: {
                    SectionHeading("Several Times", symbol: "square.stack.3d.up", color: Tint.planned)
                }
                .theoRows()
            }
            ForEach(days.keys.sorted(by: >), id: \.self) { day in
                let items = days[day, default: []].sorted { $0.start < $1.start }
                Section {
                    ForEach(items) { event in
                        row(event)
                    }
                } header: {
                    SectionHeading(DateText.pageTitle(day), symbol: "calendar", color: Tint.today) {
                        Text(PowerHours.format(items.reduce(0) { $0 + $1.powerHours }))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .theoRows()
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #endif
        .theoGroupedBackground()
        .animation(Motion.resolved(Motion.list), value: events.map(\.key))
    }

    /// First words shared by two or more waiting appointments, most first.
    private func seriesWithSeveral(_ events: [CalendarAssign.Event]) -> [(key: String, events: [CalendarAssign.Event])] {
        Dictionary(grouping: events) { CalendarAssign.seriesKey($0.title) }
            .filter { !$0.key.isEmpty && $0.value.count > 1 }
            .map { (key: $0.key, events: $0.value.sorted { $0.start < $1.start }) }
            .sorted { ($0.events.count, $1.key) > ($1.events.count, $0.key) }
    }

    /// "Tutoring · 3 appointments · 2,83 PH" and a menu that answers them all. No "…" after
    /// either: it read as text cut off.
    private func seriesRow(_ key: String, events: [CalendarAssign.Event]) -> some View {
        let keyword = CalendarAssign.keyword(for: events.map(\.title))
        let hours = PowerHours.format(events.reduce(0) { $0 + $1.powerHours })
        return HStack(spacing: Space.m) {
            IconTile(symbol: "repeat", color: Tint.planned, kind: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(keyword)
                    .theoFont(.body, weight: .semibold)
                    .lineLimit(1)
                Text(Counted.text(events.count, "appointment") + " · " + hours)
                    .theoFont(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: Space.s)
            targetMenu(title: "All \(events.count)", menuGlyph: true) { target in
                question = Question(events: events, others: [], target: target, keyword: keyword)
            }
        }
    }

    /// One appointment: its time, title, description, and what it was.
    private func row(_ event: CalendarAssign.Event) -> some View {
        let isPicked = picked?.contains(event.key) ?? false
        return HStack(alignment: .top, spacing: Space.m) {
            if picked != nil {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .theoFont(.title3)
                    .foregroundStyle(isPicked ? Color.accentColor : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .padding(.top, 2)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(event.shownTitle)
                    .theoFont(.body, weight: .medium)
                HStack(spacing: 6) {
                    Text(event.start.formatted(date: .omitted, time: .shortened) + "–" + event.end.formatted(date: .omitted, time: .shortened))
                        .monospacedDigit()
                    if !event.calendar.isEmpty {
                        Text("· " + event.calendar)
                            .lineLimit(1)
                    }
                }
                .theoFont(.caption)
                .foregroundStyle(.secondary)
                if !event.taskNotes.isEmpty {
                    Text(event.taskNotes)
                        .theoFont(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Space.s)
            VStack(alignment: .trailing, spacing: Space.xs) {
                Text(PowerHours.format(event.powerHours))
                    .theoFont(.caption, weight: .semibold)
                    .monospacedDigit()
                    .foregroundStyle(Tint.powerHours)
                if picked == nil {
                    targetMenu(title: "What was it?") { target in
                        answer([event], target: target)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard var set = picked else { return }
            if set.contains(event.key) { set.remove(event.key) } else { set.insert(event.key) }
            Motion.animate(Motion.tap) { picked = set }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(picked != nil ? .isButton : [])
    }

    /// The bar under the list while selecting: what the picked ones were.
    private func selectionBar(_ keys: Set<String>) -> some View {
        let events = bridge.pending.filter { keys.contains($0.key) }
        return HStack {
            Text("\(events.count) picked · " + PowerHours.format(events.reduce(0) { $0 + $1.powerHours }))
                .theoFont(.subheadline, weight: .semibold)
                .monospacedDigit()
            Spacer()
            targetMenu(title: "Assign…") { target in
                let keyword = CalendarAssign.keyword(for: events.map(\.title))
                let shared = events.count > 1 && events.allSatisfy { CalendarAssign.matches($0.title, keyword: keyword) }
                if shared {
                    question = Question(events: events, others: [], target: target, keyword: keyword)
                } else {
                    finish(events, target: target, remember: nil)
                }
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .glassEffect(.regular, in: Capsule())
        .padding(.horizontal, Space.l)
        .padding(.bottom, Space.s)
    }

    /// Not Work, then the groups to pick from (with Quick Entry).
    private func targetMenu(title: String, menuGlyph: Bool = false, pick: @escaping (CalendarAssign.Target) -> Void) -> some View {
        Menu {
            // The most common answer first, not at the end of a long list of groups.
            Button {
                pick(.ignore)
            } label: {
                Label("Not Work", systemImage: "xmark.circle")
            }
            Divider()
            Section("Work for") {
                ForEach(GroupTree.ordered(groups), id: \.group.uuid) { item in
                    Button {
                        pick(.group(item.group.uuid))
                    } label: {
                        Label(GroupTree.path(of: item.group, in: groups), systemImage: item.group.symbol)
                    }
                }
                Button {
                    pick(.group(nil))
                } label: {
                    Label("Quick Entry", systemImage: "tray.and.arrow.down")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(title)
                if menuGlyph {
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                }
            }
            .theoFont(.subheadline, weight: .semibold)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        // Not Work stays on top also when the menu opens upward from a low row.
        .menuOrder(.fixed)
        .fixedSize()
    }

    // MARK: - Answering

    /// One appointment answered: with others like it waiting, ask whether they go too.
    private func answer(_ events: [CalendarAssign.Event], target: CalendarAssign.Target) {
        guard let first = events.first else { return }
        let others = CalendarAssign.similar(to: first, in: bridge.pending).filter { other in !events.contains { $0.key == other.key } }
        if others.isEmpty {
            finish(events, target: target, remember: nil)
        } else {
            let keyword = CalendarAssign.keyword(for: (events + others).map(\.title))
            question = Question(events: events, others: others, target: target, keyword: keyword)
        }
    }

    private func finish(_ events: [CalendarAssign.Event], target: CalendarAssign.Target, remember keyword: String?) {
        Motion.animate(Motion.list) {
            bridge.assign(events, as: target, remember: keyword)
            if picked != nil { picked = [] }
        }
        ticks += 1
    }

    private var questionTitle: String {
        guard let question else { return "" }
        return question.others.isEmpty ? "Always like this?" : "Also the other \(question.others.count)?"
    }

    private func questionMessage(_ question: Question) -> String {
        let place = targetName(question.target)
        if question.others.isEmpty {
            return "Should Theo assign appointments called “\(question.keyword)…” \(place) from now on, as soon as they're over?"
        }
        return "\(question.others.count) more appointments start with “\(question.keyword)”. Assign them \(place) too? Theo can also remember it for the next ones."
    }

    @ViewBuilder
    private func questionButtons(_ question: Question) -> some View {
        let all = question.events + question.others
        if question.others.isEmpty {
            Button("Always") { finish(all, target: question.target, remember: question.keyword) }
            Button("Just These") { finish(all, target: question.target, remember: nil) }
        } else {
            Button("All \(all.count), and Always") { finish(all, target: question.target, remember: question.keyword) }
            Button("All \(all.count)") { finish(all, target: question.target, remember: nil) }
            Button(question.events.count == 1 ? "Only This One" : "Only These") {
                finish(question.events, target: question.target, remember: nil)
            }
        }
        Button("Cancel", role: .cancel) {}
    }

    /// "to Tutoring", "to Quick Entry", "as not work".
    private func targetName(_ target: CalendarAssign.Target) -> String {
        switch target {
        case .ignore: return "as not work"
        case .group(let id):
            let name = groups.first { $0.uuid == id }.map { GroupTree.path(of: $0, in: groups) } ?? "Quick Entry"
            return "to " + name
        }
    }
}

/// Turning the calendar on: what it does, the permission, and where Google calendars come from.
/// In the sheet before it's set up, and in Settings.
struct CalendarSetupView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let bridge = app.calendar
        ContentUnavailableView {
            Label("Your Calendar", systemImage: "calendar")
        } description: {
            VStack(spacing: Space.m) {
                Text("Theo asks what your finished appointments were. Work becomes a finished task in its group on its day, counted in lessons (50 minutes: 1 PH, 100 minutes: 2 PH). Answers you choose to remember assign the next ones on their own.")
                Text(Self.googleHint)
                    .theoFont(.footnote)
                if bridge.access == .denied {
                    Text(Self.deniedHint)
                        .theoFont(.footnote)
                        .foregroundStyle(Tint.overdue)
                }
            }
        } actions: {
            if bridge.access == .denied {
                Button("Open Settings") {
                    CalendarBridge.openPrivacySettings()
                }
                .buttonStyle(.glassProminent)
            } else {
                Button("Use My Calendar") {
                    bridge.setEnabled(true)
                    Task { await bridge.requestAccess() }
                }
                .buttonStyle(.glassProminent)
            }
        }
    }

    #if os(macOS)
    static let googleHint = "Google calendars come along once your Google account is added on this Mac: System Settings → Internet Accounts → Google, with Calendars on."
    static let deniedHint = "Theo may not read your calendar yet: System Settings → Privacy & Security → Calendars → turn on Theo (Full Access)."
    #else
    static let googleHint = "Google calendars come along once your Google account is on this device: Settings → Apps → Calendar → Calendar Accounts → Add Account → Google."
    static let deniedHint = "Theo may not read your calendar yet: Settings → Apps → Theo → Calendars → Full Access."
    #endif
}
