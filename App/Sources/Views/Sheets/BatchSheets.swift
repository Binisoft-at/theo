import SwiftUI
import SwiftData
import TheoCore
#if os(iOS)
import GameController
#endif

/// Move one or more tasks into a group (or back to Quick Entry). Each group shows its icon on a
/// small disc in its colour, like the lists in Reminders.
struct MoveSheet: View {
    let batch: TaskBatch

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var newGroupName = ""
    /// The keyboard way through the sheet: type a group's name, Return (on the Mac, and on an
    /// iPad or iPhone with a keyboard attached).
    @FocusState private var nameFocused: Bool

    var body: some View {
        let typed = newGroupName.trimmingCharacters(in: .whitespaces)
        let matching = self.matching(typed)
        let target = self.target(matching)
        // Several groups fit what's typed and none is called exactly that: pick one below.
        let undecided = target == nil && !matching.isEmpty
        NavigationStack {
            List {
                // Typing narrows the list below; Return moves into the one group left, or makes
                // a new group when none fits.
                Section("Find or Create") {
                    Label {
                        HStack {
                            TextField("Group name", text: $newGroupName)
                                .onSubmit(createAndMove)
                                .focused($nameFocused)
                            Button(target == nil && matching.isEmpty ? "Create" : "Move", action: createAndMove)
                                .disabled(typed.isEmpty || undecided)
                        }
                    } icon: {
                        MoveSheetGroupDisc(symbol: typed.isEmpty || matching.isEmpty ? "plus" : "magnifyingglass", color: .gray)
                    }
                }
                Section {
                    if typed.isEmpty {
                        row(title: "Quick Entry", symbol: "tray.and.arrow.down.fill", color: .teal, id: nil)
                    }
                    ForEach(matching, id: \.group.uuid) { item in
                        // Narrowed down, a subgroup says where it sits ("Work › Admin").
                        row(title: typed.isEmpty ? item.group.displayName : GroupTree.path(of: item.group, in: groups),
                            symbol: item.group.symbol, color: item.group.color.color, id: item.group.uuid,
                            adds: traits(of: item.group).summary)
                            .padding(.leading, typed.isEmpty ? CGFloat(item.level) * 16 : 0)
                    }
                    // Other groups hold what's typed ("Haushalt" for "Haus"): a group of just
                    // that name can still be made.
                    if !typed.isEmpty && !matching.isEmpty && existingGroup == nil {
                        Button(action: createTyped) {
                            Label {
                                Text("New Group “\(typed)”")
                                    .foregroundStyle(.primary)
                            } icon: {
                                MoveSheetGroupDisc(symbol: "plus", color: .gray)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    if groups.isEmpty {
                        Text(batch.tasks.count == 1
                            ? "No groups yet. Name one above and the task moves into it."
                            : "No groups yet. Name one above and the tasks move into it.")
                    } else if !typed.isEmpty && matching.isEmpty {
                        Text("No group is called that yet. Create makes it.")
                    }
                }
            }
            .navigationTitle(batch.tasks.count == 1 ? "Move Task" : "Move \(batch.tasks.count) Tasks")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        #if os(iOS)
                        // Esc on an iPad's keyboard closes it, as on the Mac.
                        .keyboardShortcut(.cancelAction)
                        #endif
                }
            }
            #if os(macOS)
            // Without Full Keyboard Access, Tab reaches only this field: it has the cursor.
            .onAppear { Task { @MainActor in nameFocused = true } }
            #else
            // With a keyboard attached (⇧⌘M on an iPad) the cursor waits in the field once the
            // sheet is up, as on the Mac. Without one it doesn't, so the on-screen keyboard
            // doesn't cover the sheet. (Right after launch a keyboard can take a moment to show.)
            .task {
                for _ in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    if GCKeyboard.coalesced != nil {
                        nameFocused = true
                        return
                    }
                }
            }
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 360, minHeight: 420)
        #else
        .presentationDetents([.medium, .large])
        .theoSheetBackground()
        #endif
    }

    /// `adds`: what the group's traits give the tasks moved in (shown under its name).
    private func row(title: String, symbol: String, color: Color, id: UUID?, adds: [String] = []) -> some View {
        let current = batch.tasks.allSatisfy { $0.groupID == id }
        return Button {
            // app.move shows "Moved to …" with Undo.
            Motion.animate(Motion.list) { app.move(batch.tasks, toGroup: id) }
            // On the Mac the list moves the selection on to the next line itself.
            #if os(iOS)
            app.endSelection()
            #endif
            dismiss()
        } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).foregroundStyle(.primary)
                        if !adds.isEmpty && !current {
                            Text("Adds: " + adds.joined(separator: " · "))
                                .theoFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    MoveSheetGroupDisc(symbol: symbol, color: color)
                }
                Spacer()
                if current {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current ? .isSelected : [])
    }

    /// A group's traits with what it inherits from the groups it sits in (like
    /// `TaskStore.traits(of:)`, from the groups this sheet already has).
    private func traits(of group: TaskGroup) -> GroupTraits {
        var result = group.ownTraits
        var seen: Set<UUID> = [group.uuid]
        var current = group
        while let parentID = current.parentUUID, !seen.contains(parentID), let parent = groups.first(where: { $0.uuid == parentID }) {
            result = result.inheriting(from: parent.ownTraits)
            seen.insert(parentID)
            current = parent
        }
        return result
    }

    /// The group already called what's typed (any case or spacing): Return moves there instead
    /// of making a second group of that name.
    private var existingGroup: QuickParser.GroupRef? {
        let refs = groups.map { QuickParser.GroupRef(id: $0.uuid, name: $0.displayName, parentID: $0.parentUUID) }
        return GroupNames.existing(named: newGroupName, in: refs)
    }

    /// The groups whose name, or the name of a group they sit in, has every word typed (the
    /// rule of every search); all of them while nothing is typed.
    private func matching(_ typed: String) -> [(group: TaskGroup, level: Int)] {
        let tree = GroupTree.ordered(groups)
        guard !typed.isEmpty else { return tree }
        return tree.filter { TaskSearch.matches(typed, title: GroupTree.path(of: $0.group, in: groups)) }
    }

    /// Where Return moves the tasks: the group called exactly what's typed, else the one group
    /// that fits; nil when none or several do.
    private func target(_ matching: [(group: TaskGroup, level: Int)]) -> UUID? {
        if let existing = existingGroup { return existing.id }
        return matching.count == 1 ? matching.first?.group.uuid : nil
    }

    private func createAndMove() {
        let name = newGroupName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let matching = self.matching(name)
        let target: UUID
        if let found = self.target(matching) {
            target = found
        } else if matching.isEmpty {
            target = newGroup(named: name)
        } else {
            // Several fit: the list shows them to pick from.
            return
        }
        finish(movingTo: target)
    }

    /// The list's "New Group “…”": a group called exactly what's typed, also while other
    /// groups' names hold the words, and the tasks in it.
    private func createTyped() {
        let name = newGroupName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        finish(movingTo: newGroup(named: name))
    }

    private func newGroup(named name: String) -> UUID {
        app.store.addGroup(name: name, symbol: "list.bullet", color: TheoColor.forTag(name.lowercased())).uuid
    }

    private func finish(movingTo target: UUID) {
        Motion.animate(Motion.list) { app.move(batch.tasks, toGroup: target) }
        #if os(iOS)
        app.endSelection()
        #endif
        dismiss()
    }
}

/// A group's icon in white on a small disc in its colour.
private struct MoveSheetGroupDisc: View {
    let symbol: String
    let color: Color

    #if os(macOS)
    @Environment(\.textScale) private var textScale
    private var size: CGFloat { 20 * textScale }
    #else
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 28
    #endif

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(color.gradient))
            .accessibilityHidden(true)
    }
}

/// Deadline picker with quick choices. Blue, the deadline's colour everywhere.
struct DateSheet: View {
    let batch: TaskBatch

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date()
    @State private var withTime = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(QuickDate.allCases) { quick in
                                let day = quick.date(from: app.dayStart)
                                ChipButton(title: quick.title, symbol: quick.symbol, color: Tint.deadline, isOn: allDue(on: day)) {
                                    // A quick day keeps a time the deadline has.
                                    Motion.animate(Motion.list) { app.store.setDue(batch.tasks, day) }
                                    dismiss()
                                }
                            }
                        }
                    }
                    .scrollClipDisabled()
                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                }
                .theoRows()
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: withTime ? [.date, .hourAndMinute] : [.date])
                        .datePickerStyle(.graphical)
                        .tint(Tint.deadline)
                    Toggle(isOn: $withTime.animation(Motion.resolved(Motion.list))) {
                        SheetRowLabel("Include Time", symbol: "clock", color: Tint.deadline)
                    }
                    .onChange(of: withTime) { _, on in
                        // A time that can remind (the next full hour today, 9:00 on other days),
                        // not the 0:00 or 4:00 the day starts with.
                        guard on else { return }
                        let suggested = DeadlineTime.suggested(for: Calendar.current.startOfDay(for: date), today: app.dayStart, now: Date())
                        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                        let hour = time.hour ?? 0
                        if time.minute ?? 0 == 0 && (hour == 0 || hour == DayBoundary.current.startHour) {
                            date = suggested
                        }
                    }
                }
                .theoRows()
                if batch.tasks.contains(where: { $0.dueLocal != nil }) {
                    Section {
                        Button(role: .destructive) {
                            // The selection stays, so more changes can follow.
                            app.removeDeadline(batch.tasks)
                            dismiss()
                        } label: {
                            Label("Remove Deadline", systemImage: "calendar.badge.minus")
                        }
                    }
                    .theoRows()
                }
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
            .navigationTitle("Deadline")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        #if os(iOS)
                        // An iPad's keyboard: Esc closes it, Return sets the day, as on the Mac.
                        .keyboardShortcut(.cancelAction)
                        #endif
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") { apply(date, time: withTime) }
                        #if os(iOS)
                        .keyboardShortcut(.defaultAction)
                        #endif
                }
            }
            .onAppear {
                if let existing = batch.tasks.first?.dueLocal {
                    date = existing
                    withTime = batch.tasks.first?.dueHasTime ?? false
                } else {
                    date = Calendar.current.date(byAdding: .day, value: 1, to: app.dayStart) ?? Date()
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 520)
        #else
        .presentationDetents([.large])
        #endif
    }

    /// Every task is already due that day: its chip shows it.
    private func allDue(on day: Date) -> Bool {
        guard !batch.tasks.isEmpty else { return false }
        return batch.tasks.allSatisfy { task in
            task.dueLocal.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false
        }
    }

    private func apply(_ date: Date, time: Bool) {
        // A day picked without "Include Time" here means no time.
        Motion.animate(Motion.list) { app.store.setDue(batch.tasks, date, hasTime: time, keepTime: false) }
        dismiss()
    }
}

/// Add or remove tags on tasks.
struct TagSheet: View {
    let batch: TaskBatch

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil && $0.isDone == false })
    private var openTasks: [TaskItem]
    @State private var newTag = ""
    /// Counts tag taps, for the iPhone's selection tick.
    @State private var pickTick = 0

    var body: some View {
        let known = Sections.tags(in: openTasks)
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "number").foregroundStyle(.secondary)
                        TextField("New tag", text: $newTag)
                            .onSubmit(addNew)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            #endif
                        Button("Add", action: addNew)
                            .disabled(Tags.clean(newTag).isEmpty)
                    }
                }
                if known.isEmpty {
                    Section {
                        EmptyHint(symbol: "number", title: "No Tags Yet",
                                  message: "Add one above. The tags on your open tasks show up here, one tap to add or remove.")
                            .listRowBackground(Color.clear)
                    }
                } else {
                    Section("Tags") {
                        ForEach(known, id: \.self) { tag in
                            tagRow(tag)
                        }
                    }
                }
            }
            #if os(iOS)
            .sensoryFeedback(.selection, trigger: pickTick)
            #endif
            .navigationTitle("Tags")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        // A tag typed but not added yet counts: Done adds it.
                        if !Tags.clean(newTag).isEmpty { addNew() }
                        app.endSelection()
                        dismiss()
                    }
                    // Esc closes it too (a tap on a tag is kept at once; there's nothing to
                    // cancel). Return in the field still adds the tag typed.
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 340, minHeight: 400)
        #else
        .presentationDetents([.medium, .large])
        .theoSheetBackground()
        #endif
    }

    /// A tag in its colour, with a check when every task has it. A tap adds or removes it.
    private func tagRow(_ tag: String) -> some View {
        let all = batch.tasks.allSatisfy { $0.tags.contains(tag) }
        return Button {
            pickTick += 1
            Motion.animate(Motion.tap) { toggle(tag, on: !all) }
        } label: {
            HStack {
                TagChip(tag: tag, compact: false)
                Spacer()
                if all {
                    Image(systemName: "checkmark")
                        .fontWeight(.semibold)
                        .foregroundStyle(.tint)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(all ? .isSelected : [])
    }

    private func addNew() {
        let tag = Tags.clean(newTag)
        guard !tag.isEmpty else { return }
        Motion.animate(Motion.list) { toggle(tag, on: true) }
        newTag = ""
    }

    private func toggle(_ tag: String, on: Bool) {
        for task in batch.tasks {
            task.tags = on ? task.tags + [tag] : task.tags.filter { $0 != tag }
            task.touch()
        }
        app.store.save()
    }
}
