import SwiftUI
import SwiftData
import TheoCore

struct DayRef: Hashable, Identifiable {
    let start: Date

    var id: Date { start }
}

/// Past daily pages, grouped like the Notes list (Yesterday, Previous 7 Days, months …).
struct HistoryView: View {
    @Environment(AppModel.self) private var app
    // In manual order, as Plan and the group pages read them: each group's history, grouped from
    // it, then reaches `inManualOrder()` already sorted (one linear pass instead of a full sort).
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]

    private struct DaySummary: Identifiable {
        let start: Date
        var done: [TaskItem] = []
        var added = 0
        var id: Date { start }
    }

    /// Every live line by group, once per render: each day's Power Hours read the nesting from
    /// it instead of fetching the groups again for every row.
    private var fullSections: [UUID?: [TaskItem]] {
        Dictionary(grouping: tasks, by: \.groupID)
    }

    private struct Bucket: Identifiable {
        let title: String
        var days: [DaySummary]
        var id: String { title }
    }

    private func summarize() -> [Date: DaySummary] {
        let boundary = DayBoundary.current
        var summaries: [Date: DaySummary] = [:]
        for task in tasks {
            if task.isDone, let completed = task.completedAt {
                let day = boundary.start(of: completed)
                summaries[day, default: DaySummary(start: day)].done.append(task)
            }
            let created = boundary.start(of: task.createdAt)
            summaries[created, default: DaySummary(start: created)].added += 1
        }
        return summaries
    }

    var body: some View {
        let boundary = DayBoundary.current
        let today = app.dayStart
        let summaries = summarize()
        let full = fullSections
        let past = summaries.values.filter { $0.start < today }.sorted { $0.start > $1.start }
        let buckets = Self.bucket(past, today: today)
        let streak = Self.streak(summaries: summaries, today: today)
        let weekDone = summaries.values.filter { $0.start > boundary.dayStart(byAdding: -7, to: today) }.reduce(0) { $0 + $1.done.count }

        List {
            Section {
                StatPair(
                    leading: StatTile(value: "\(streak)", label: "day streak", symbol: "flame.fill", color: .orange),
                    trailing: StatTile(value: "\(weekDone)", label: "done in 7 days", symbol: "checkmark", color: Tint.done)
                )
            }
            .theoRows()
            if buckets.isEmpty {
                FirstSyncGate(kind: .past) {
                    EmptyHint(symbol: "clock.arrow.circlepath", title: "No History Yet",
                              message: "Finished tasks are kept here day by day, like your old daily notes.",
                              buddy: .neutral)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            ForEach(buckets) { bucket in
                Section {
                    ForEach(bucket.days) { day in
                        NavigationLink(value: DayRef(start: day.start)) {
                            dayRow(day, full: full)
                        }
                    }
                } header: {
                    Text(bucket.title)
                        .theoFont(.headline)
                        .foregroundStyle(.primary)
                        .textCase(nil)
                }
                .theoRows()
            }
        }
        .theoGroupedBackground()
        .navigationTitle("History")
    }

    /// The day's date, then "3 done · 0,75 PH" in grey and what got done, lighter.
    private func dayRow(_ day: DaySummary, full: [UUID?: [TaskItem]]) -> some View {
        let line = preview(day, full: full)
        return VStack(alignment: .leading, spacing: 4) {
            Text(DateText.pageTitle(day.start))
                .theoFont(.headline)
            Text("\(Text(line.summary).foregroundStyle(.secondary))\(Text(line.titles).foregroundStyle(.tertiary))")
                .theoFont(.subheadline)
                .lineLimit(2)
                .accessibilityLabel(PowerHours.spoken(line.summary + line.titles))
        }
        .padding(.vertical, 2)
    }

    /// "3 done · 0,75 PH" and " · Water plants, Call the garage, …" (or "2 added" on a day
    /// where nothing got done).
    private func preview(_ day: DaySummary, full: [UUID?: [TaskItem]]) -> (summary: String, titles: String) {
        let titles = day.done.sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
            .map(\.trimmedTitle).filter { !$0.isEmpty }
        if titles.isEmpty { return ("\(day.added) added", "") }
        let powerHours = PageBuilder.estimateTotals(day.done, fullSections: full).done
        let effort = powerHours > 0 ? " · " + PowerHours.format(powerHours) : ""
        return ("\(titles.count) done\(effort)", " · " + titles.prefix(6).joined(separator: ", "))
    }

    private static func bucket(_ days: [DaySummary], today: Date) -> [Bucket] {
        let boundary = DayBoundary.current
        var buckets: [Bucket] = []
        func append(_ title: String, _ day: DaySummary) {
            if let index = buckets.firstIndex(where: { $0.title == title }) {
                buckets[index].days.append(day)
            } else {
                buckets.append(Bucket(title: title, days: [day]))
            }
        }
        let yesterday = boundary.dayStart(byAdding: -1, to: today)
        let week = boundary.dayStart(byAdding: -7, to: today)
        let month = boundary.dayStart(byAdding: -30, to: today)
        for day in days {
            if day.start >= yesterday {
                append("Yesterday", day)
            } else if day.start >= week {
                append("Previous 7 Days", day)
            } else if day.start >= month {
                append("Previous 30 Days", day)
            } else {
                append(day.start.formatted(.dateTime.month(.wide).year()), day)
            }
        }
        return buckets
    }

    private static func streak(summaries: [Date: DaySummary], today: Date) -> Int {
        let boundary = DayBoundary.current
        var count = 0
        var day = today
        if (summaries[day]?.done.isEmpty ?? true) {
            day = boundary.dayStart(byAdding: -1, to: day)
        }
        while let summary = summaries[day], !summary.done.isEmpty {
            count += 1
            day = boundary.dayStart(byAdding: -1, to: day)
        }
        return count
    }
}

/// Two figures side by side on one card, split by a hairline.
struct StatPair: View {
    let leading: StatTile
    let trailing: StatTile

    var body: some View {
        HStack(spacing: 16) {
            leading
            Divider()
            trailing
        }
        .padding(.vertical, 4)
    }
}

/// A figure with its label, and its symbol on a disc of its colour, like a smart list in
/// Reminders. The number is rounded and rolls when it changes.
struct StatTile: View {
    let value: String
    let label: String
    let symbol: String
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(color.gradient))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .theoFont(.title2, weight: .bold, design: .rounded)
                    .modifier(RollingFigures(text: value))
                Text(label)
                    .theoFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// A past day: first what got done, group by group in the order it happened; then, folded
/// away, what was on that day's plan and still open when the day ended (also what was carried
/// over to a later day since; tasks remember the days they were planned for), the ones whose
/// deadline had come by then first.
struct DayPageView: View {
    let day: DayRef

    @Environment(AppModel.self) private var app
    // In manual order, like `HistoryView`'s.
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil }, sort: \TaskItem.sortOrder)
    private var tasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt == nil }, sort: \TaskGroup.sortOrder)
    private var groups: [TaskGroup]
    @State private var showsOpen = false

    var body: some View {
        let start = day.start
        let end = DayBoundary.current.end(ofDayStarting: start)
        let doneThatDay = tasks.filter { task in
            guard task.isDone, let completed = task.completedAt else { return false }
            return completed >= start && completed < end
        }
        let doneSections: [LabeledSection] = Sections.byGroup(doneThatDay, groups: groups)
            .filter { !$0.tasks.isEmpty }
            .map { section -> LabeledSection in
                let byTime = section.tasks.sorted { ($0.completedAt ?? .distantPast) < ($1.completedAt ?? .distantPast) }
                return (key: section.key, title: section.title, symbol: section.symbol, color: section.color, tasks: byTime)
            }
        // On that day's plan and open when the day ended (also what was carried over later), as
        // the day review counts it. An ongoing task never finishes (its logs count as done that
        // day), so it isn't "still open".
        let openAtEnd = tasks.activeOnly(groups).filter { task in
            guard task.createdAt < end, !(task.isOngoing && task.loggedFor == nil), task.wasPlanned(on: start) else { return false }
            if let completed = task.completedAt { return completed >= end }
            return !task.isDone
        }
        let open = Self.ordered(openAtEnd, day: start)
        let overdue = open.filter { Self.wasDue($0, by: start) }
        let overdueIDs = Set(overdue.map(ObjectIdentifier.init))
        let full = Dictionary(grouping: tasks, by: \.groupID)
        let openTitle = overdue.isEmpty
            ? "\(open.count) planned, still open at day's end"
            : "\(open.count) planned, still open at day's end · \(overdue.count) overdue"

        List {
            Section {
                StatPair(
                    leading: StatTile(value: "\(doneThatDay.count)", label: "done", symbol: "checkmark", color: Tint.done),
                    trailing: StatTile(value: "\(open.count)", label: "still open", symbol: "circle.dashed", color: Tint.today)
                )
            }
            .theoRows()
            if doneSections.isEmpty {
                Text("Nothing was checked off that day.")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
                    .theoRows()
            }
            ForEach(doneSections, id: \.key) { section in
                Section {
                    ForEach(section.tasks) { task in
                        HistoryTaskRow(task: task, doneThen: true, dayEnd: end, today: app.dayStart)
                    }
                } header: {
                    sectionHeader(section, full: full)
                }
                .theoRows()
            }
            if !open.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showsOpen.animation(Motion.resolved(Motion.list))) {
                        ForEach(open) { task in
                            HistoryTaskRow(task: task, doneThen: false, dayEnd: end, today: app.dayStart,
                                           dueByThen: overdueIDs.contains(ObjectIdentifier(task)))
                        }
                    } label: {
                        Label(openTitle, systemImage: "circle.dashed")
                            .theoFont(.body)
                            .foregroundStyle(.secondary)
                    }
                }
                .theoRows()
            }
        }
        .theoGroupedBackground()
        .navigationTitle(DateText.pageTitle(start))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    app.reviewDay = day
                } label: {
                    Label("Day Review", systemImage: "chart.bar.xaxis")
                }
            }
            // The text is made only when it's shared, not on every redraw (on the Mac with the
            // system's share menu, see `MacShare`).
            ToolbarItem(placement: .primaryAction) {
                #if os(macOS)
                Button {
                    MacShare.text(markdown(done: doneSections, overdue: overdue))
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                #else
                ShareLink(item: LazyShareText { markdown(done: doneSections, overdue: overdue) },
                          preview: SharePreview(DateText.pageTitle(day.start))) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                #endif
            }
        }
    }

    /// A group's name in the text colour with its icon in the group's colour, and the Power
    /// Hours it got done that day.
    private func sectionHeader(_ section: LabeledSection, full: [UUID?: [TaskItem]]) -> some View {
        let hours = PageBuilder.estimateTotals(section.tasks, fullSections: full).done
        return HStack(spacing: 8) {
            Label {
                Text(section.title)
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: section.symbol)
                    .foregroundStyle(section.color)
            }
            Spacer(minLength: 8)
            if hours > 0 {
                Text("Σ " + PowerHours.format(hours))
                    .theoFont(.subheadline, weight: .semibold, design: .rounded)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(PowerHours.spoken(PowerHours.format(hours) + " done"))
            }
        }
        .theoFont(.headline)
        .textCase(nil)
    }

    /// Its deadline had come by that day (a task due that day and still open at its end counts).
    private static func wasDue(_ task: TaskItem, by start: Date) -> Bool {
        guard let due = task.dueLocal else { return false }
        return DateText.dayDelta(due, today: start) <= 0
    }

    /// The ones whose deadline had come first (earliest deadline first), then the rest ranked
    /// as of that day.
    private static func ordered(_ tasks: [TaskItem], day start: Date) -> [TaskItem] {
        let keyed = tasks.map { (task: $0, due: wasDue($0, by: start), score: $0.matrixScore(today: start)) }
        return keyed.sorted { a, b in
            if a.due != b.due { return a.due }
            if a.due, let dueA = a.task.dueLocal, let dueB = b.task.dueLocal, dueA != dueB { return dueA < dueB }
            if a.score != b.score { return a.score > b.score }
            return a.task.sortOrder < b.task.sortOrder
        }
        .map { $0.task }
    }

    /// What got done, and what was overdue and still open at the day's end.
    private func markdown(done: [LabeledSection], overdue: [TaskItem]) -> String {
        var lines = ["# \(DateText.pageTitle(day.start))", ""]
        for section in done {
            lines.append("## \(section.title)")
            for task in section.tasks {
                lines.append("- [x] \(task.trimmedTitle)")
            }
            lines.append("")
        }
        if !overdue.isEmpty {
            lines.append("## Overdue, still open at the day's end")
            for task in overdue {
                lines.append("- [ ] \(task.trimmedTitle)")
            }
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }
}

struct HistoryTaskRow: View {
    let task: TaskItem
    let doneThen: Bool
    let dayEnd: Date
    let today: Date
    /// Still open then, with a deadline that had come by that day.
    var dueByThen = false

    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: doneThen ? "checkmark.circle.fill" : "circle")
                .theoFont(.title3)
                .foregroundStyle(doneThen ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(task.trimmedTitle.isEmpty ? "Untitled" : task.trimmedTitle)
                        .theoBodyFont()
                        .strikethrough(doneThen, color: .secondary)
                        .foregroundStyle(doneThen ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                    if task.loggedFor != nil {
                        // A logged round of an ongoing task.
                        Image(systemName: "infinity")
                            .theoFont(.caption, weight: .semibold)
                            .foregroundStyle(Tint.ongoing)
                            .accessibilityLabel("Ongoing")
                    }
                }
                if !doneThen {
                    statusLine
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { app.detailTask = task }
    }

    /// What became of it, quietly: green once done later, the calm overdue orange for a
    /// deadline that had come by then, grey for still open.
    private var statusLine: some View {
        HStack(spacing: 8) {
            if let completed = task.completedAt {
                Text("Done later · \(DateText.shortDay(completed))")
                    .foregroundStyle(Tint.doneInk)
            } else {
                Text("Still open")
                    .foregroundStyle(.secondary)
            }
            if dueByThen, let due = task.dueLocal {
                HStack(spacing: 3) {
                    Image(systemName: "calendar")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                    Text("Due \(DateText.shortDay(due))")
                }
                .foregroundStyle(Tint.todayInk)
            }
        }
        .theoFont(.caption)
    }
}

/// Recently Deleted, like in Notes: restore or remove for good. Items expire after 30 days.
/// Subtasks deleted together with their parent show under it and come back with it. Logs of
/// ongoing tasks (taken back when their check was undone) stay out of the list.
struct TrashView: View {
    @Environment(AppModel.self) private var app
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt != nil })
    private var tasks: [TaskItem]
    /// The tasks still there, to tell where each deleted line sat in its list.
    @Query(filter: #Predicate<TaskItem> { $0.deletedAt == nil })
    private var liveTasks: [TaskItem]
    @Query(filter: #Predicate<TaskGroup> { $0.deletedAt != nil })
    private var groups: [TaskGroup]
    @State private var confirmEmpty = false
    @State private var confirmRestoreAll = false
    /// A group about to be deleted for good: asked first, as it takes every task deleted from it.
    @State private var groupToPurge: TaskGroup?

    /// A deleted task, how deep it sits under lines deleted with it, and the lines shown under
    /// it (they come back and go away with it).
    private struct TrashRow: Identifiable {
        let task: TaskItem
        let depth: Int
        var block: [TaskItem]

        var id: ObjectIdentifier { ObjectIdentifier(task) }
    }

    /// Newest delete first. Within one delete (same list, same moment) the lines keep their
    /// list order and a subtask sits under its parent when the parent went with it: what
    /// `TaskStore.restoreWithBlock` brings back together.
    private func trashRows() -> [TrashRow] {
        let visible = tasks.filter { !$0.trimmedTitle.isEmpty && $0.loggedFor == nil }
        var batches: [[TaskItem]] = []
        for inList in Dictionary(grouping: visible, by: { $0.group?.uuid }).values {
            var current: [TaskItem] = []
            for task in inList.sorted(by: { ($0.deletedAt ?? .distantPast) < ($1.deletedAt ?? .distantPast) }) {
                if let head = current.first?.deletedAt, let deletedAt = task.deletedAt, deletedAt.timeIntervalSince(head) >= 1 {
                    batches.append(current)
                    current = []
                }
                current.append(task)
            }
            if !current.isEmpty { batches.append(current) }
        }
        let live = Dictionary(grouping: liveTasks, by: \.groupID)
        var deletes: [(deletedAt: Date, list: String, rows: [TrashRow])] = []
        for batch in batches {
            guard let first = batch.first else { continue }
            // The list as it was: what's still there plus what went in this delete.
            let listIsLive = first.group == nil || first.group?.deletedAt == nil
            let layout = SectionLayout((listIsLive ? (live[first.groupID] ?? []) : []) + batch)
            let inBatch = Set(batch.map(ObjectIdentifier.init))
            var shownDepth: [ObjectIdentifier: Int] = [:]
            var ancestors: [Int] = []
            var rows: [TrashRow] = []
            for index in layout.items.indices {
                let depth = layout.depths[index]
                while let last = ancestors.last, layout.depths[last] >= depth { ancestors.removeLast() }
                let item = layout.items[index]
                if inBatch.contains(ObjectIdentifier(item)) {
                    // Under its parent when that went in the same delete, else at the top.
                    let parentDepth = ancestors.last.flatMap { shownDepth[ObjectIdentifier(layout.items[$0])] }
                    let shown = parentDepth.map { $0 + 1 } ?? 0
                    shownDepth[ObjectIdentifier(item)] = shown
                    rows.append(TrashRow(task: item, depth: shown, block: [item]))
                }
                ancestors.append(index)
            }
            for i in rows.indices {
                var j = i + 1
                while j < rows.count, rows[j].depth > rows[i].depth {
                    rows[i].block.append(rows[j].task)
                    j += 1
                }
            }
            deletes.append((deletedAt: first.deletedAt ?? .distantPast, list: first.group?.uuid.uuidString ?? "", rows: rows))
        }
        // Deletes at the same moment (a group's lists) keep a fixed order between redraws.
        return deletes.sorted { ($0.deletedAt, $1.list) > ($1.deletedAt, $0.list) }.flatMap { $0.rows }
    }

    var body: some View {
        let items = trashRows()
        List {
            if !groups.isEmpty {
                Section("Groups") {
                    ForEach(groups) { group in
                        HStack {
                            Label {
                                Text(group.displayName)
                            } icon: {
                                Image(systemName: group.symbol)
                                    .foregroundStyle(group.color.color)
                            }
                            .theoFont(.body)
                            Spacer()
                            Text(remaining(group.deletedAt))
                                .theoFont(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                app.store.restoreGroup(group)
                            } label: {
                                Label("Restore", systemImage: "arrow.uturn.backward")
                            }
                            .tint(.green)
                        }
                        // No full swipe: deleting here is for good, without Undo. It asks first,
                        // so no destructive role: that would slide the row away before the answer.
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button {
                                groupToPurge = group
                            } label: {
                                Label("Delete for Good", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                        .contextMenu {
                            Button("Restore") { app.store.restoreGroup(group) }
                            Button("Delete Permanently", role: .destructive) { groupToPurge = group }
                        }
                    }
                }
                .theoRows()
            }
            Section(groups.isEmpty ? "" : "Tasks") {
                ForEach(items) { row in
                    let task = row.task
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if row.depth > 0 {
                            Image(systemName: "arrow.turn.down.right")
                                .theoFont(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.trimmedTitle)
                                .theoFont(.body)
                                .foregroundStyle(row.depth > 0 ? HierarchicalShapeStyle.secondary : HierarchicalShapeStyle.primary)
                            if row.depth == 0, let line = caption(row) {
                                Text(line)
                                    .theoFont(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if row.depth == 0 {
                            Text(remaining(task.deletedAt))
                                .theoFont(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, CGFloat(row.depth) * 18)
                    .swipeActions(edge: .leading) {
                        Button {
                            restore(task)
                        } label: {
                            Label("Restore", systemImage: "arrow.uturn.backward")
                        }
                        .tint(.green)
                    }
                    // No full swipe: deleting here is for good, without Undo.
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            app.store.purge(row.block)
                        } label: {
                            Label("Delete for Good", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button("Restore") { restore(task) }
                        Button("Delete Permanently", role: .destructive) { app.store.purge(row.block) }
                    }
                }
            }
            .theoRows()
        }
        .theoGroupedBackground()
        .overlay {
            if items.isEmpty && groups.isEmpty {
                PageEmptyState(title: "No Recently Deleted Items", symbol: "trash", color: Color.secondary,
                               message: "Deleted tasks stay here for 30 days.")
            }
        }
        .navigationTitle("Recently Deleted")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                // Asks first: it also brings back what was deleted on purpose, without Undo.
                Button("Restore All") { confirmRestoreAll = true }
                    .disabled(items.isEmpty && groups.isEmpty)
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Empty", role: .destructive) { confirmEmpty = true }
                    .disabled(items.isEmpty && groups.isEmpty)
            }
        }
        // A warning tap as the destructive question comes up.
        .sensoryFeedback(.warning, trigger: confirmEmpty) { _, asking in asking }
        .confirmationDialog("Delete everything in Recently Deleted for good?", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) {
                app.store.purge(Array(tasks))
                app.store.purge(Array(groups))
            }
        } message: {
            Text("\(trashContents(taskCount: items.count)) will be gone from all your devices. This can't be undone.")
        }
        .confirmationDialog("Restore everything in Recently Deleted?", isPresented: $confirmRestoreAll, titleVisibility: .visible) {
            // What's in the trash as the button is pressed.
            Button("Restore All") { restoreAll(trashRows()) }
        } message: {
            Text("Everything deleted in the last 30 days goes back to its list, including what you deleted on purpose. Tasks added since then stay. To go back to before an import, restore the backup made just before it (Settings → Backups & Help).")
        }
        // A group for good takes every task deleted from it, also those listed on their own.
        .sensoryFeedback(.warning, trigger: groupToPurge != nil) { _, asking in asking }
        .confirmationDialog(
            purgeTitle,
            isPresented: purgeAsked,
            titleVisibility: .visible,
            presenting: groupToPurge
        ) { group in
            Button(purgeButtonTitle(group), role: .destructive) {
                // Let go of it first: nothing reads the group once it's gone for good.
                groupToPurge = nil
                app.store.purge([group])
            }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            Text(purgeMessage(group))
        }
    }

    /// The question before a group is deleted for good.
    private var purgeTitle: String {
        "Delete “\(groupToPurge?.displayName ?? "")” for good?"
    }

    /// Whether that question is up (a group is waiting for the answer).
    private var purgeAsked: Binding<Bool> {
        Binding(get: { groupToPurge != nil }, set: { if !$0 { groupToPurge = nil } })
    }

    /// The deleted tasks a group takes with it when it's deleted for good (`TaskStore.purge`),
    /// as this page lists them.
    private func trashedCount(_ group: TaskGroup) -> Int {
        (group.tasks ?? []).filter { $0.deletedAt != nil && !$0.trimmedTitle.isEmpty && $0.loggedFor == nil }.count
    }

    /// "Delete Group", or "Delete Group and 3 tasks" when it takes deleted tasks with it.
    private func purgeButtonTitle(_ group: TaskGroup) -> String {
        let count = trashedCount(group)
        return count == 0 ? "Delete Group" : "Delete Group and \(Counted.text(count, "task"))"
    }

    /// What deleting a group for good takes with it, also the tasks listed here on their own.
    private func purgeMessage(_ group: TaskGroup) -> String {
        if trashedCount(group) == 0 { return "Gone from all your devices. This can't be undone." }
        return "Gone from all your devices, with every task deleted from it, also those deleted earlier. This can't be undone. To keep one, restore it first."
    }

    /// What Empty deletes for good: "3 tasks and 1 group", "1 task", "2 groups".
    private func trashContents(taskCount: Int) -> String {
        var parts: [String] = []
        if taskCount > 0 { parts.append(Counted.text(taskCount, "task")) }
        if !groups.isEmpty { parts.append(Counted.text(groups.count, "group")) }
        return parts.isEmpty ? "Everything here" : parts.joined(separator: " and ")
    }

    /// One task back (with the lines deleted along with it), and where it went: its group, or
    /// Quick Entry when that group is still deleted.
    private func restore(_ task: TaskItem) {
        app.store.restoreWithBlock([task])
        guard task.deletedAt == nil else { return }
        app.show(task.group.map { "Restored to \($0.displayName)" } ?? "Restored to Quick Entry", symbol: "arrow.uturn.backward")
    }

    /// Everything back at once (after a regretted "Replace open tasks", say): the groups first,
    /// so their tasks return into them, then every task with the lines deleted along with it.
    /// The newest delete is undone first, so a subgroup deleted after its parent nests in it again.
    private func restoreAll(_ rows: [TrashRow]) {
        let deletedGroups = groups.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        for group in deletedGroups { app.store.restoreGroup(group) }
        // What came back with its group is already live and isn't restored twice.
        let tops = rows.filter { $0.depth == 0 }.map(\.task).filter { $0.deletedAt != nil }
        if !tops.isEmpty { app.store.restoreWithBlock(tops) }
        let taskCount = rows.count == 1 ? "1 task" : "\(rows.count) tasks"
        let groupCount = deletedGroups.count == 1 ? "1 group" : "\(deletedGroups.count) groups"
        let message: String
        if !rows.isEmpty && !deletedGroups.isEmpty {
            message = "Restored \(taskCount) and \(groupCount)"
        } else if !rows.isEmpty {
            message = "Restored \(taskCount)"
        } else {
            message = "Restored \(groupCount)"
        }
        app.show(message, symbol: "arrow.uturn.backward")
    }

    /// "Work · with 3 subtasks" under a top line.
    private func caption(_ row: TrashRow) -> String? {
        var parts: [String] = []
        if let group = row.task.group { parts.append(group.displayName) }
        let subtasks = row.block.count - 1
        if subtasks > 0 { parts.append(subtasks == 1 ? "with 1 subtask" : "with \(subtasks) subtasks") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func remaining(_ deletedAt: Date?) -> String {
        guard let deletedAt else { return "" }
        let days = max(0, 30 - (Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0))
        return days == 1 ? "1 day left" : "\(days) days left"
    }
}
