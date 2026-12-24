import SwiftUI
import UniformTypeIdentifiers
import TheoCore

/// Paste a daily note from Apple Notes (or any Markdown checklist) and turn it into tasks.
struct ImportView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var plainLinesAreHeadings = false
    @State private var skipDone = true
    @State private var replaceAll = false
    @State private var confirmReplace = false
    /// Cancel (or Esc) with a note pasted in asks before throwing it away.
    @State private var confirmsDiscard = false
    @State private var showFilePicker = false
    /// The file picked couldn't be read as text (said under the button).
    @State private var readError: String?

    /// The preview shows this many lines; the import takes them all.
    private static let previewLimit = 60

    private var lines: [NotesImport.Line] {
        NotesImport.parse(text, plainLinesAreHeadings: plainLinesAreHeadings)
    }

    /// A new (or reinstalled) device whose store syncs through iCloud, before iCloud has
    /// delivered the tasks: what's here isn't everything yet. Importing now ("Replace open
    /// tasks" above all) would bring every task and group in twice once iCloud delivers. The
    /// button comes back by itself as soon as the first delivery lands. Signed out of iCloud,
    /// nothing is on its way, so Import isn't held (it would stay off for good).
    private var waitingForICloud: Bool {
        Persistence.storeKind == .cloud && !Persistence.isDemo && !app.sync.firstImportDone
            && app.sync.account != .noAccount
    }

    var body: some View {
        // What the import brings in: the preview, the count and the import all use it.
        let parsed = NotesImport.kept(lines, skipDone: skipDone)
        let headings = parsed.filter(\.isHeading).count
        let tasks = parsed.filter { !$0.isHeading && !$0.isNote }.count

        NavigationStack {
            Form {
                if waitingForICloud {
                    Section {
                        Label {
                            Text("iCloud is still bringing your tasks to this device. Import once it's done, so nothing comes in twice.")
                                .theoFont(.footnote)
                        } icon: {
                            Image(systemName: "icloud.and.arrow.down")
                                .symbolEffect(.pulse)
                                .foregroundStyle(.tint)
                        }
                    }
                    .theoRows()
                }
                Section {
                    TextEditor(text: $text)
                        .theoFont(.body, design: .monospaced)
                        .frame(minHeight: 200)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    Button {
                        readError = nil
                        showFilePicker = true
                    } label: {
                        Label("Choose a Text or Markdown File…", systemImage: "doc.text")
                    }
                    if let readError {
                        Label(readError, systemImage: "exclamationmark.triangle.fill")
                            .theoFont(.footnote)
                            .foregroundStyle(Tint.todayInk)
                    }
                } header: {
                    Text("Paste your note")
                } footer: {
                    Text("In Notes: select all in your daily note, copy, and paste here. Checklist items become tasks, indented items become subtasks, “#” lines become groups and “##” lines subgroups inside them. “(0,5PH)” sets the estimate, “bis 23.12.”, “deadline Freitag” or “📅 2026-11-04” the deadline, “!!” the priority, “∞” makes a task ongoing, and a line starting with “>” is a note for the task above. A line that is only a date, like the note's title, is left out.")
                }
                .theoRows()

                optionsSection
                    .theoRows()

                if !parsed.isEmpty {
                    previewSection(parsed, tasks: tasks, headings: headings)
                        .theoRows()
                }
            }
            .formStyle(.grouped)
            .theoGroupedBackground()
            .fileImporter(isPresented: $showFilePicker, allowedContentTypes: [.plainText, .text, UTType(filenameExtension: "md") ?? .plainText]) { result in
                guard case .success(let url) = result else { return }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if let content = Self.readText(url) {
                    text = content
                    readError = nil
                } else {
                    readError = "Couldn't read “\(url.lastPathComponent)” as text."
                }
            }
            .confirmationDialog("Replace your open tasks?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace with \(Counted.text(tasks, "Task"))", role: .destructive) { runImport(parsed, replacing: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your open tasks move to Recently Deleted, then these are imported into your groups by name. They come in as new tasks: the plans, repeats, reminders and descriptions of the replaced ones stay with those in Recently Deleted. Finished tasks, History and your groups (colours, icons, Thalia categories) stay. A backup is made first; you can also undo right after, or restore from Recently Deleted for 30 days.")
            }
            // A warning tap on iPhone before everything is replaced.
            #if os(iOS)
            .sensoryFeedback(.warning, trigger: confirmReplace) { _, shown in shown }
            #endif
            .navigationTitle("Import from Notes")
            // Pasted text isn't thrown away by a swipe.
            .interactiveDismissDisabled(!text.isEmpty)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if text.isEmpty { dismiss() } else { confirmsDiscard = true }
                    }
                    #if os(iOS)
                    // Esc on an iPad's keyboard, as on the Mac (it asks first too).
                    .keyboardShortcut(.cancelAction)
                    #endif
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Import") {
                        if replaceAll {
                            confirmReplace = true
                        } else {
                            runImport(parsed, replacing: false)
                        }
                    }
                    .disabled(tasks == 0 || waitingForICloud)
                }
            }
            .confirmationDialog("Discard this note?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
            .animation(Motion.resolved(Motion.layout), value: waitingForICloud)
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 620)
        #endif
        .onAppear { fillInDemoNote() }
    }

    /// Screenshots only ("-TheoScreen import"): a made-up note pasted in, so the preview shows
    /// what Theo makes of it.
    private func fillInDemoNote() {
        let args = ProcessInfo.processInfo.arguments
        guard Persistence.isDemo, text.isEmpty, let index = args.firstIndex(of: "-TheoScreen"), index + 1 < args.count,
              args[index + 1] == "import" else { return }
        text = Self.demoNote
        ShotLog.note("import up")
    }

    private static let demoNote = """
    Mittwoch, 23. Dezember
    # Home
    - [ ] Order the birthday cake bis Freitag (0,5PH) !!
        - [ ] Pick a flavour
    - [x] Water the plants
    - [ ] Call the plumber #house
    # Work
    1.\tSend the quarterly report deadline 30.12. (1,5PH)
    2.\tBook the meeting room
        > for the team lunch
    """

    /// How the note is read, and whether it replaces what's there (red: it clears everything).
    private var optionsSection: some View {
        Section {
            Toggle(isOn: $plainLinesAreHeadings) {
                SheetRowLabel("Lines without a checkbox are groups", symbol: "folder")
            }
            Toggle(isOn: $skipDone) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Skip ticked lines")
                        if !skipDone {
                            Text("Ticked lines come in as finished today, without Power Hours, so today's hours and Thalia stay as they are.")
                                .theoFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    SheetRowIcon("checkmark.circle", color: Tint.done)
                }
            }
            Toggle(isOn: $replaceAll) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Replace open tasks")
                        Text("Your open tasks go to Recently Deleted first (kept for 30 days). Finished tasks and your groups stay.")
                            .theoFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    SheetRowIcon("trash", color: Tint.delete)
                }
            }
            .tint(Tint.delete)
        }
    }

    /// What will be imported, with counts that roll as the note is edited.
    private func previewSection(_ parsed: [NotesImport.Line], tasks: Int, headings: Int) -> some View {
        Section {
            ForEach(parsed.prefix(Self.previewLimit)) { line in
                previewLine(line)
            }
        } header: {
            Text("Preview · \(Self.counted(tasks, "task")) · \(Self.counted(headings, "group"))")
                .contentTransition(.numericText())
                .animation(Motion.resolved(Motion.tap), value: tasks * 10_000 + headings)
        } footer: {
            if parsed.count > Self.previewLimit {
                Text("Showing the first \(Self.previewLimit) of \(parsed.count) lines. All of them are imported.")
            }
        }
    }

    /// A text file's content: UTF-8 (most files), the encoding the file says it has (UTF-16 with
    /// its mark, say), or Windows Latin 1 for an older file from Windows.
    private static func readText(_ url: URL) -> String? {
        if let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        var used = String.Encoding.utf8
        if let text = try? String(contentsOf: url, usedEncoding: &used) { return text }
        return try? String(contentsOf: url, encoding: .windowsCP1252)
    }

    /// "1 task", "3 tasks".
    private static func counted(_ count: Int, _ noun: String) -> String {
        count == 1 ? "1 \(noun)" : "\(count) \(noun)s"
    }

    /// One line as it will be imported: groups in bold with a folder, tasks with their
    /// checkbox and title as Theo makes it, with what was read from the line ("due Friday ·
    /// !! · 1,5 PH") small below, notes small under the task they belong to.
    @ViewBuilder
    private func previewLine(_ line: NotesImport.Line) -> some View {
        if line.isHeading {
            Label {
                Text(line.title)
            } icon: {
                Image(systemName: line.level > 1 ? "folder.badge.plus" : "folder")
                    .foregroundStyle(.secondary)
            }
            .theoFont(line.level > 1 ? .subheadline : .headline, weight: .semibold)
            .padding(.leading, CGFloat(max(0, line.level - 1)) * 16)
        } else if line.isNote {
            Text(line.title)
                .theoFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.leading, CGFloat(line.indent) * 20 + 26)
        } else {
            // Read as the import reads it (only the lines shown, at most `previewLimit`).
            let entry = QuickParser.parse(line.title, groups: [], options: NotesImport.parseOptions, now: app.dayStart)
            let understood = Self.understood(entry, done: line.done, today: app.dayStart)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: line.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(line.done ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title)
                    if !understood.isEmpty {
                        Text(understood)
                            .theoFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.leading, CGFloat(line.indent) * 20)
        }
    }

    /// What the import takes from a line besides its title, worded as the bottom bar's
    /// confirmation words it: "due Friday · !! · 1,5 PH · ∞ · #home". A ticked line brings no
    /// Power Hours.
    private static func understood(_ entry: ParsedEntry, done: Bool, today: Date) -> String {
        var text = CaptureSummary.describe(
            groupName: nil,
            due: entry.due,
            dueHasTime: entry.dueHasTime,
            today: today,
            priority: entry.priority,
            estimate: done ? nil : entry.estimate,
            defaultEstimate: PowerHours.defaultForNewTasks,
            recurrence: nil,
            ongoing: entry.ongoing,
            witl: entry.witl && !done
        )
        for tag in entry.tags {
            text += (text.isEmpty ? "#" : " · #") + tag
        }
        return text
    }

    private func runImport(_ lines: [NotesImport.Line], replacing: Bool) {
        // The button is off then; the question may have been open when iCloud's state changed.
        guard !waitingForICloud else { return }
        let store = app.store
        let start = Date()
        if replacing {
            // A copy of everything first, so even after Undo is gone nothing is lost. Without
            // it, nothing is replaced (the question promises it).
            do {
                try app.backups.backUpNow()
            } catch BackupManager.Problem.empty {
                // Nothing there to copy, so nothing to lose.
            } catch BackupManager.Problem.storeNotOpen {
                // A temporary store (the demo): nothing on this device to lose.
            } catch {
                readError = "Couldn't make a backup first, so nothing was replaced: \(error.localizedDescription)"
                return
            }
        }
        let cleared = replacing ? store.clearEverything() : nil
        let result = store.importLines(lines, skipDone: skipDone)
        let count = result.created
        // Lines left out because those tasks are open already (the same note imported again).
        let alreadyThere = result.alreadyThere > 0 ? " · \(result.alreadyThere) already there" : ""
        if let cleared {
            // The groups stay, as the question promises, even those nothing was imported into.
            let imported = store.liveTasks().filter { $0.createdAt >= start }
            let newGroups = store.liveGroups().filter { $0.createdAt >= start }
            app.show("Replaced open tasks · \(Counted.text(count, "task")) imported" + alreadyThere, symbol: "square.and.arrow.down.fill") {
                // Undo: the import goes, what was there before comes back.
                for task in imported { task.deletedAt = Date(); task.touch() }
                for group in newGroups { group.deletedAt = Date(); group.touch() }
                store.undoClear(cleared)
            }
        } else {
            let imported = store.liveTasks().filter { $0.createdAt >= start }
            let newGroups = store.liveGroups().filter { $0.createdAt >= start }
            app.show("Imported \(Counted.text(count, "task"))" + alreadyThere, symbol: "square.and.arrow.down.fill") {
                // Undo: what the import added goes again.
                for task in imported { task.deletedAt = Date(); task.touch() }
                for group in newGroups { group.deletedAt = Date(); group.touch() }
                store.save()
            }
        }
        app.go(.plan)
        dismiss()
    }
}
