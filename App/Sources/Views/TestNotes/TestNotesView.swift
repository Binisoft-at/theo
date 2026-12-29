import PhotosUI
import SwiftUI
import TheoCore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Test Notes: a note being written on top (with the picture of the screen it was started on),
/// the notes collected so far, and the ways to hand them over: Send to Claude (the owner's
/// private GitHub inbox), Copy as Text (for the chat) and a ZIP with every screenshot. The same
/// on iPhone and iPad (a sheet over everything) and on the Mac (a window of its own).
struct TestNotesView: View {
    let store: TestNotesStore
    /// iPhone and iPad: closes the sheet. The Mac's window has its own close button.
    var onClose: (() -> Void)?

    @FocusState private var writing: Bool
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var confirmsDeleteSent = false
    @State private var confirmsRemoveSetup = false
    @State private var handOverNote: String?
    @State private var repository = ""
    @State private var token = ""
    @State private var setupProblem: String?
    @State private var showsSetup = false
    #if os(macOS)
    @State private var choosesFiles = false
    #endif

    var body: some View {
        NavigationStack {
            Form {
                composer
                notesSection
                handOverSection
                setupSection
            }
            .formStyle(.grouped)
            .navigationTitle("Test Notes")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if let onClose {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: onClose)
                    }
                }
            }
        }
        .onAppear {
            store.reloadSetup()
            repository = store.inbox?.slug ?? ""
            // Begun from the button or ⇧⌘K: straight to typing.
            if !store.draft.images.isEmpty || !store.draft.text.isEmpty { writing = true }
            ShotLog.note("test notes on screen")
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            photoItems = []
            Task {
                for item in items {
                    if let data = try? await item.loadTransferable(type: Data.self) { store.addImage(data) }
                }
            }
        }
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { providers in takeDrop(providers) }
        #if os(macOS)
        .fileImporter(isPresented: $choosesFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            for url in urls {
                let scoped = url.startAccessingSecurityScopedResource()
                if let data = try? Data(contentsOf: url) { store.addImage(data) }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
        }
        #endif
        .confirmationDialog("Delete the sent notes?", isPresented: $confirmsDeleteSent, titleVisibility: .visible) {
            Button("Delete Sent Notes", role: .destructive) { store.deleteHandedOver() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They and their screenshots go from this device. What was sent stays where it went.")
        }
        .confirmationDialog("Stop sending to Claude?", isPresented: $confirmsRemoveSetup, titleVisibility: .visible) {
            Button("Remove Repository and Token", role: .destructive) {
                store.removeSetup()
                repository = ""
                token = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The repository and token go from the keychain on every device, for every Binisoft app: they share them. The notes stay.")
        }
    }

    // MARK: - Writing

    private var composer: some View {
        @Bindable var store = store
        return Section {
            // No label beside it (the Mac's forms would put one there and push the text right).
            TextField("Note", text: $store.draft.text, prompt: Text("What did you notice?"), axis: .vertical)
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .lineLimit(3...12)
                .focused($writing)
            pictures
            HStack(spacing: 10) {
                Button {
                    store.saveDraft()
                    handOverNote = nil
                    store.clearSendState()
                } label: {
                    Text(store.draft.editingID == nil ? "Add Note" : "Save Changes")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(store.draft.isBlank)
                if store.draft.editingID != nil || !store.draft.isBlank {
                    Button(store.draft.editingID == nil ? "Discard" : "Cancel") {
                        store.discardDraft()
                    }
                    .buttonStyle(.glass)
                }
            }
        } header: {
            Text(store.draft.editingID == nil ? "New Note" : "Change Note")
        } footer: {
            #if os(macOS)
            Text(verbatim: context + "\n" + "Glass may look plain in the picture of the window. For an exact one: \u{21E7}\u{2318}4, Space, click the window, then drag the picture in.")
                .theoFont(.footnote)
            #else
            Text(verbatim: context)
                .theoFont(.footnote)
            #endif
        }
    }

    /// "Today · iPhone · iOS 26.2 · Theo 1.28 (190)": what goes with the note by itself.
    private var context: String {
        let screen = store.draft.screen.isEmpty ? "" : store.draft.screen + " · "
        return screen + "\(store.place) · \(store.system) · Theo \(store.version)"
    }

    private var pictures: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(store.draft.images.enumerated()), id: \.offset) { index, data in
                    NoteThumbnail(data: data, height: 132)
                        .overlay(alignment: .topTrailing) {
                            Button {
                                store.removeDraftImage(at: index)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                                    .font(.title3)
                            }
                            .buttonStyle(.plain)
                            .padding(4)
                            .accessibilityLabel("Remove Picture")
                        }
                }
                VStack(alignment: .leading, spacing: 8) {
                    PhotosPicker(selection: $photoItems, maxSelectionCount: 8, matching: .images) {
                        Label("Photos", systemImage: "photo.on.rectangle")
                    }
                    #if os(macOS)
                    Button {
                        choosesFiles = true
                    } label: {
                        Label("Choose File…", systemImage: "folder")
                    }
                    Button {
                        if let data = TestNotesWindow.captureFrontWindow() { store.draft.images.append(data) }
                    } label: {
                        Label("Picture of Window", systemImage: "macwindow")
                    }
                    #endif
                    Button(action: pasteImage) {
                        Label("Paste Picture", systemImage: "doc.on.clipboard")
                    }
                }
                .buttonStyle(.borderless)
                .labelStyle(.titleAndIcon)
                .theoFont(.subheadline)
            }
            .padding(.vertical, 4)
        }
    }

    private func pasteImage() {
        #if os(iOS)
        if let image = UIPasteboard.general.image, let data = image.jpegData(compressionQuality: 0.9) { store.addImage(data) }
        #else
        let board = NSPasteboard.general
        if let data = board.data(forType: .png) ?? board.data(forType: .tiff) {
            store.addImage(data)
        } else if let url = board.readObjects(forClasses: [NSURL.self])?.first as? URL, let data = try? Data(contentsOf: url) {
            store.addImage(data)
        }
        #endif
    }

    /// Pictures or picture files dropped on the sheet or window.
    private func takeDrop(_ providers: [NSItemProvider]) -> Bool {
        var took = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                took = true
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in store.addImage(data) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                took = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, let data = try? Data(contentsOf: url) else { return }
                    Task { @MainActor in store.addImage(data) }
                }
            }
        }
        return took
    }

    // MARK: - The notes

    private var notesSection: some View {
        Section {
            if store.notes.isEmpty {
                Text("Nothing collected yet. Write down whatever you notice while you test: each note keeps a picture of the screen it was started on.")
                    .theoFont(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.notes) { note in
                NoteRow(note: note, store: store, isBeingChanged: store.draft.editingID == note.id)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        store.edit(note)
                        writing = true
                    }
                    .contextMenu {
                        Button("Change", systemImage: "pencil") {
                            store.edit(note)
                            writing = true
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            store.delete([note.id])
                        }
                    }
                    #if os(iOS)
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            store.delete([note.id])
                        }
                    }
                    #endif
            }
        } header: {
            Text(store.notes.isEmpty ? "Notes" : "Notes · \(store.notes.count)")
        }
    }

    // MARK: - Handing over

    private var handOverSection: some View {
        Section {
            Button {
                handOverNote = nil
                Task { await store.send() }
            } label: {
                HStack(spacing: 8) {
                    ActionLabel("Send to Claude", symbol: "paperplane.fill")
                    if store.sending.isSending {
                        Spacer(minLength: 4)
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(!store.canSend)
            Button {
                store.copyText()
                store.clearSendState()
                handOverNote = "Copied. Paste it into the chat (the screenshots are in the file)."
            } label: {
                ActionLabel("Copy as Text", symbol: "doc.on.doc")
            }
            .disabled(store.notes.isEmpty && !store.draftHasChanges)
            Button(action: handOverFile) {
                #if os(iOS)
                ActionLabel("Share as File…", symbol: "square.and.arrow.up")
                #else
                ActionLabel("Save as File…", symbol: "square.and.arrow.down")
                #endif
            }
            .disabled(store.notes.isEmpty && !store.draftHasChanges)
            if let status = statusText {
                Text(verbatim: status.text)
                    .theoFont(.footnote)
                    .foregroundStyle(status.isProblem ? Tint.todayInk : Tint.doneInk)
            }
            if store.hasHandedOver {
                Button(role: .destructive) {
                    confirmsDeleteSent = true
                } label: {
                    ActionLabel("Delete Sent Notes", symbol: "trash")
                }
            }
        } header: {
            Text("Hand Over")
        } footer: {
            Text(verbatim: handOverFooter)
                .theoFont(.footnote)
        }
    }

    private var statusText: (text: String, isProblem: Bool)? {
        switch store.sending {
        case .idle:
            return handOverNote.map { ($0, false) }
        case .sending(let progress):
            return (progress, false)
        case .sent(let date, let toldClaude):
            let time = date.formatted(date: .omitted, time: .shortened)
            return toldClaude
                ? ("Sent at \(time). Claude has them.", false)
                : ("Sent at \(time), but the repository has no open pull request from its inbox branch, so Claude wasn't told. Say so in the chat.", true)
        case .failed(let message):
            return (message, true)
        }
    }

    private var handOverFooter: String {
        let chosen = store.toHandOver
        var which: String
        if store.draftHasChanges && store.draft.editingID == nil {
            which = store.newCount == 0 ? "The note being written goes. " : "The note being written and the new ones go. "
        } else if chosen.isEmpty {
            which = ""
        } else if store.newCount > 0 {
            which = store.newCount == 1 ? "The new note goes. " : "The \(store.newCount) new notes go. "
        } else {
            which = chosen.count == 1 ? "No new note: the sent one goes again. " : "No new notes: all \(chosen.count) go again. "
        }
        let send = store.inbox == nil
            ? "Send to Claude needs setting up once (below)."
            : "Send to Claude puts text and screenshots into \(store.inbox?.slug ?? "the inbox") and tells Claude."
        #if os(iOS)
        let file = "The file (ZIP) holds the text and every screenshot: attach it in the chat."
        #else
        let file = "The file (ZIP) holds the text and every screenshot: drag it into the chat."
        #endif
        return which + send + " Copy as Text is for pasting into the chat. " + file
    }

    private func handOverFile() {
        handOverNote = nil
        store.clearSendState()
        let made: (url: URL, notes: [TestNote])
        do {
            made = try store.makeArchive()
        } catch {
            handOverNote = "The file couldn't be made: \(error.localizedDescription)"
            return
        }
        #if os(iOS)
        TestNotesPresenter.share(made.url) { completed in
            guard completed else { return }
            store.markHandedOver(made.notes)
            handOverNote = "Shared."
        }
        #else
        let panel = NSSavePanel()
        panel.nameFieldStringValue = made.url.lastPathComponent
        panel.allowedContentTypes = [.zip]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let target = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: made.url, to: target)
            store.markHandedOver(made.notes)
            handOverNote = "Saved. Drag it into the chat."
            NSWorkspace.shared.activateFileViewerSelecting([target])
        } catch {
            handOverNote = "The file couldn't be saved: \(error.localizedDescription)"
        }
        #endif
    }

    // MARK: - Setting up Send to Claude

    @ViewBuilder
    private var setupSection: some View {
        Section {
            if let inbox = store.inbox, store.tokenHint != nil, !showsSetup {
                LabeledContent("Repository") {
                    Text(verbatim: inbox.slug)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Token") {
                    Text(verbatim: store.tokenHint ?? "")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                HStack(spacing: 14) {
                    Button("Change") {
                        repository = inbox.slug
                        token = ""
                        showsSetup = true
                    }
                    Button("Remove", role: .destructive) {
                        confirmsRemoveSetup = true
                    }
                }
                .buttonStyle(.borderless)
            } else {
                TextField("Repository", text: $repository, prompt: Text(verbatim: "Binisoft-at/test-notes"))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()
                SecureField("Token", text: $token, prompt: Text(verbatim: store.tokenHint.map { "Saved (\($0))" } ?? "github_pat_…"))
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
                if let inbox = GitHubInbox(repository) {
                    Link(destination: inbox.tokenPageURL) {
                        ActionLabel("Make a Token on GitHub", symbol: "key.fill")
                    }
                }
                HStack(spacing: 14) {
                    Button("Save") {
                        setupProblem = store.saveSetup(repository: repository, token: token)
                        if setupProblem == nil {
                            token = ""
                            showsSetup = false
                        }
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(repository.trimmingCharacters(in: .whitespaces).isEmpty)
                    if showsSetup {
                        Button("Cancel") {
                            showsSetup = false
                            setupProblem = nil
                        }
                        .buttonStyle(.borderless)
                    }
                }
                if let setupProblem {
                    Text(verbatim: setupProblem)
                        .theoFont(.footnote)
                        .foregroundStyle(Tint.todayInk)
                }
            }
        } header: {
            Text("Send to Claude")
        } footer: {
            Text("Once for every Binisoft app: a private GitHub repository (Claude sets up Theo\u{2019}s inbox-theo branch and pull request in it) and a token for just that repository with Contents and Pull requests set to Read and write. Make a Token on GitHub fills in the rest; pick the repository there. Both stay in the keychain, shared with the other Binisoft apps and your other devices through iCloud Keychain. Remove disconnects every app. Theo sends only to a private repository.")
                .theoFont(.footnote)
        }
    }
}

/// A saved note: its words, where and when, its screenshots and whether it went.
private struct NoteRow: View {
    let note: TestNote
    let store: TestNotesStore
    let isBeingChanged: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: note.text.isEmpty ? "(Screenshots only)" : note.text)
                .lineLimit(4)
                .foregroundStyle(note.text.isEmpty ? .secondary : .primary)
            if !note.images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(note.images.prefix(4), id: \.self) { name in
                        NoteThumbnail(data: store.imageData(name), height: 64)
                    }
                    if note.images.count > 4 {
                        Text(verbatim: "+\(note.images.count - 4)")
                            .theoFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 6) {
                Text(verbatim: details)
                if isBeingChanged {
                    Text("· being changed")
                } else if let sent = note.handedOverAt {
                    Label {
                        Text("Sent \(sent.formatted(.relative(presentation: .named)))")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill")
                    }
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Tint.doneInk)
                }
            }
            .theoFont(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .opacity(note.isNew ? 1 : 0.7)
        .accessibilityElement(children: .combine)
    }

    /// "Today · 15:30 · 2 screenshots"
    private var details: String {
        var parts = [note.screen]
        let calendar = Calendar.current
        parts.append(calendar.isDateInToday(note.createdAt)
                     ? note.createdAt.formatted(date: .omitted, time: .shortened)
                     : note.createdAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
        if !note.images.isEmpty { parts.append(note.images.count == 1 ? "1 screenshot" : "\(note.images.count) screenshots") }
        return parts.joined(separator: " · ")
    }
}

/// A picture made small, with rounded corners; a gray tile while it can't be read.
struct NoteThumbnail: View {
    let data: Data?
    let height: CGFloat

    var body: some View {
        Group {
            if let image {
                image
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .aspectRatio(0.6, contentMode: .fit)
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.separator, lineWidth: 0.5))
        .accessibilityLabel("Screenshot")
    }

    private var image: Image? {
        guard let data else { return nil }
        #if os(iOS)
        return UIImage(data: data).map { Image(uiImage: $0) }
        #else
        return NSImage(data: data).map { Image(nsImage: $0) }
        #endif
    }
}
