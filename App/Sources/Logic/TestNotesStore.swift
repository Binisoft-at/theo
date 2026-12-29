import Foundation
import ImageIO
import Observation
import TheoCore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The owner's test notes on this device (`TestNote`): what they noticed while testing, with
/// screenshots, kept in Application Support/TestNotes until they're handed over. Never synced,
/// never in a backup, never in the repository: they leave the device only when the owner sends,
/// copies or shares them. Opened from the iPhone's round button (`TestNotesBubble`), the Mac's
/// Help → Add Test Note… (⇧⌘K) and Settings → Backups & Help → Test Notes.
@MainActor
@Observable
final class TestNotesStore {
    static let shared = TestNotesStore()

    /// Newest first.
    private(set) var notes: [TestNote] = []
    /// The note being written (or changed), kept while the sheet or window is closed.
    var draft = TestNoteDraft()
    private(set) var sending: SendState = .idle
    /// The private GitHub inbox, from the keychain (iCloud Keychain brings it to the other devices).
    private(set) var inbox: GitHubInbox?
    private(set) var tokenHint: String?

    enum SendState: Equatable {
        case idle
        case sending(String)
        case sent(Date, toldClaude: Bool)
        case failed(String)

        var isSending: Bool {
            if case .sending = self { return true }
            return false
        }
    }

    private let folder: URL
    private var indexURL: URL { folder.appending(path: "notes.json") }

    private static var keychainService: String { (Bundle.main.bundleIdentifier ?? "theo") + ".testnotes" }
    private static let repoAccount = "github-repository"
    private static let tokenAccount = "github-token"

    private init() {
        let fileManager = FileManager.default
        if Persistence.isDemo {
            // Screenshots: made-up notes in a folder of their own, never the owner's.
            folder = fileManager.temporaryDirectory.appending(path: "TestNotesDemo")
            try? fileManager.removeItem(at: folder)
        } else {
            let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            folder = support.appending(path: "TestNotes")
        }
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
        if Persistence.isDemo { addDemoNotes() }
        reloadSetup()
    }

    // MARK: - This device

    /// "iPhone", "iPad" or "Mac".
    var place: String {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        "Mac"
        #endif
    }

    /// "iOS 26.2"
    var system: String {
        #if os(iOS)
        "iOS \(UIDevice.current.systemVersion)"
        #else
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return "macOS \(version.majorVersion).\(version.minorVersion)\(patch)"
        #endif
    }

    /// "1.28 (190)"
    var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        let trimmed = short.hasSuffix(".0") && short.split(separator: ".").count == 3 ? String(short.dropLast(2)) : short
        return "\(trimmed) (\(build))"
    }

    var newCount: Int { notes.filter(\.isNew).count }
    var hasHandedOver: Bool { notes.contains { !$0.isNew } }

    // MARK: - Writing

    /// A new note begins (the round button, ⇧⌘K): with a picture of the screen, unless a note
    /// is half written, which then gets the picture added.
    func begin(screen: String, screenshot: Data?) {
        if draft.isBlank && draft.editingID == nil {
            draft = TestNoteDraft(screen: screen)
        } else if draft.screen.isEmpty {
            draft.screen = screen
        }
        if let screenshot { draft.images.append(screenshot) }
    }

    func addImage(_ data: Data) {
        guard let image = ScreenGrab.normalized(data) else { return }
        draft.images.append(image)
    }

    func removeDraftImage(at index: Int) {
        guard draft.images.indices.contains(index) else { return }
        draft.images.remove(at: index)
    }

    /// Adds the draft as a note, or saves the changes to the note being changed.
    func saveDraft() {
        guard !draft.isBlank else { return }
        let names = draft.images.map { data -> String in
            let name = UUID().uuidString + ".jpg"
            try? data.write(to: folder.appending(path: name), options: .atomic)
            return name
        }
        if let id = draft.editingID, let index = notes.firstIndex(where: { $0.id == id }) {
            removeFiles(notes[index].images)
            notes[index].text = draft.text
            notes[index].images = names
            // Changed after it was handed over: new again.
            notes[index].handedOverAt = nil
        } else {
            let note = TestNote(createdAt: Date(), text: draft.text, screen: draft.screen.isEmpty ? "Theo" : draft.screen,
                                device: "\(place) · \(system)", version: version, images: names)
            notes.insert(note, at: 0)
        }
        draft = TestNoteDraft()
        save()
    }

    func discardDraft() {
        draft = TestNoteDraft()
    }

    /// A saved note back in the writing field, to change it.
    func edit(_ note: TestNote) {
        draft = TestNoteDraft(text: note.text, images: note.images.compactMap(imageData), editingID: note.id, screen: note.screen)
    }

    func delete(_ ids: Set<String>) {
        for note in notes where ids.contains(note.id) { removeFiles(note.images) }
        notes.removeAll { ids.contains($0.id) }
        if let editing = draft.editingID, ids.contains(editing) { draft = TestNoteDraft() }
        save()
    }

    func deleteHandedOver() {
        delete(Set(notes.filter { !$0.isNew }.map(\.id)))
    }

    func imageData(_ name: String) -> Data? {
        try? Data(contentsOf: folder.appending(path: name))
    }

    // MARK: - Handing over

    /// What's handed over next: the new notes, or all when none is new.
    var toHandOver: [TestNote] { TestNoteReport.toHandOver(notes) }

    func reportText(_ chosen: [TestNote], now: Date = Date()) -> String {
        TestNoteReport.text(chosen, from: place, version: version, system: system, now: now)
    }

    /// The text for pasting into the chat (the screenshots stay behind).
    func copyText() {
        let chosen = toHandOver
        guard !chosen.isEmpty else { return }
        let text = reportText(chosen)
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        markHandedOver(chosen)
    }

    /// A ZIP with notes.md and every screenshot under its name in the text, in the caches
    /// folder (the share sheet or the save panel takes it from there).
    func makeArchive() throws -> (url: URL, notes: [TestNote]) {
        let chosen = toHandOver
        let now = Date()
        let name = TestNoteReport.archiveName(now: now)
        let fileManager = FileManager.default
        let exports = fileManager.temporaryDirectory.appending(path: "TestNotesExport")
        try? fileManager.removeItem(at: exports)
        let contents = exports.appending(path: name)
        try fileManager.createDirectory(at: contents, withIntermediateDirectories: true)
        try Data(reportText(chosen, now: now).utf8).write(to: contents.appending(path: "notes.md"))
        for (note, names) in zip(chosen, TestNoteReport.imageNames(chosen)) {
            for (stored, shown) in zip(note.images, names) {
                try? fileManager.copyItem(at: folder.appending(path: stored), to: contents.appending(path: shown))
            }
        }
        let zipURL = exports.appending(path: name + ".zip")
        var coordinatorError: NSError?
        var copyError: Error?
        // The system zips a folder for "uploading"; its copy lasts only inside the block.
        NSFileCoordinator().coordinate(readingItemAt: contents, options: .forUploading, error: &coordinatorError) { zipped in
            do { try fileManager.copyItem(at: zipped, to: zipURL) } catch { copyError = error }
        }
        if let coordinatorError { throw coordinatorError }
        if let copyError { throw copyError }
        return (zipURL, chosen)
    }

    func markHandedOver(_ chosen: [TestNote], at date: Date = Date()) {
        let ids = Set(chosen.map(\.id))
        for index in notes.indices where ids.contains(notes[index].id) {
            notes[index].handedOverAt = date
        }
        save()
    }

    // MARK: - Send to Claude

    var canSend: Bool { inbox != nil && tokenHint != nil && !notes.isEmpty && !sending.isSending }

    /// Each handing over is a folder in the inbox branch of the owner's private repository (the
    /// text as notes.md, the screenshots beside it); a comment on the open pull request from
    /// that branch then tells Claude's session, which follows it.
    func send() async {
        guard !sending.isSending else { return }
        let chosen = toHandOver
        guard !chosen.isEmpty else { return }
        guard let inbox, let token = MailKeychain.get(service: Self.keychainService, account: Self.tokenAccount) else {
            sending = .failed(GitHubFailure.notSetUp.message)
            return
        }
        #if os(iOS)
        let work = BackgroundWork.begin("Theo test notes")
        defer { work.end() }
        #endif
        let now = Date()
        let folderName = TestNoteReport.folderName(now: now, place: place, suffix: UUID().uuidString)
        let text = reportText(chosen, now: now)
        var files: [(name: String, data: Data)] = [("notes.md", Data(text.utf8))]
        for (note, names) in zip(chosen, TestNoteReport.imageNames(chosen)) {
            for (stored, shown) in zip(note.images, names) {
                if let data = imageData(stored) { files.append((shown, data)) }
            }
        }
        let client = GitHubClient(token: token)
        var branch: String? = GitHubInbox.branch
        do {
            for (index, file) in files.enumerated() {
                sending = .sending(files.count == 1 ? "Sending…" : "Sending \(index + 1) of \(files.count)…")
                let path = "inbox/\(folderName)/\(file.name)"
                let message = "Test notes from the \(place): \(file.name)"
                do {
                    try await client.put(inbox, path: path, data: file.data, branch: branch, message: message)
                } catch GitHubFailure.branchMissing where branch != nil {
                    // No inbox branch: the files go to the main branch, and no comment can follow.
                    branch = nil
                    try await client.put(inbox, path: path, data: file.data, branch: nil, message: message)
                }
            }
            var toldClaude = false
            if branch != nil, let number = try await client.inboxPullRequest(inbox) {
                sending = .sending("Telling Claude…")
                try await client.comment(inbox, pullRequest: number, text: text, folder: folderName)
                toldClaude = true
            }
            markHandedOver(chosen, at: now)
            sending = .sent(now, toldClaude: toldClaude)
        } catch let failure as GitHubFailure {
            sending = .failed(failure.message)
        } catch {
            sending = .failed(GitHubFailure.network(error.localizedDescription).message)
        }
    }

    func clearSendState() {
        if !sending.isSending { sending = .idle }
    }

    /// The repository and the token, both into the keychain; false with the reason when the
    /// repository's name isn't one.
    func saveSetup(repository: String, token: String) -> String? {
        guard let parsed = GitHubInbox(repository) else {
            return "That isn't a repository. Write it as owner/name, as in the repository's address."
        }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        MailKeychain.set(parsed.slug, service: Self.keychainService, account: Self.repoAccount)
        if !trimmedToken.isEmpty {
            MailKeychain.set(trimmedToken, service: Self.keychainService, account: Self.tokenAccount)
        }
        reloadSetup()
        return tokenHint == nil ? "Paste the token too." : nil
    }

    func removeSetup() {
        MailKeychain.delete(service: Self.keychainService, account: Self.repoAccount)
        MailKeychain.delete(service: Self.keychainService, account: Self.tokenAccount)
        reloadSetup()
        sending = .idle
    }

    /// From the keychain again (it may have come through iCloud Keychain since).
    func reloadSetup() {
        guard !Persistence.isDemo else { return }
        inbox = MailKeychain.get(service: Self.keychainService, account: Self.repoAccount).flatMap(GitHubInbox.init)
        tokenHint = MailKeychain.get(service: Self.keychainService, account: Self.tokenAccount).map(MailKeychain.hint(for:))
    }

    // MARK: - Storage

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        notes = ((try? decoder.decode([TestNote].self, from: data)) ?? []).sorted { $0.createdAt > $1.createdAt }
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(notes) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }

    private func removeFiles(_ names: [String]) {
        for name in names { try? FileManager.default.removeItem(at: folder.appending(path: name)) }
    }

    /// Screenshots: two made-up notes, one already sent.
    private func addDemoNotes() {
        let now = Date()
        notes = [
            TestNote(createdAt: now.addingTimeInterval(-25 * 60), text: "The weekly review card could show last week\u{2019}s total too.",
                     screen: "Overview", device: "\(place) · \(system)", version: version),
            TestNote(createdAt: now.addingTimeInterval(-3 * 3600), text: "Dragging a task onto Tomorrow felt slow with many tasks.",
                     screen: "Plan", device: "\(place) · \(system)", version: version, handedOverAt: now.addingTimeInterval(-2 * 3600)),
        ]
    }
}

/// The note being written: its words, its pictures (JPEG) and, while a saved note is changed,
/// that note's id.
struct TestNoteDraft: Equatable {
    var text = ""
    var images: [Data] = []
    var editingID: String?
    var screen = ""

    var isBlank: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && images.isEmpty
    }
}

/// The few calls to GitHub's API the inbox needs; every failure comes out as a `GitHubFailure`.
private struct GitHubClient {
    let token: String

    func put(_ inbox: GitHubInbox, path: String, data: Data, branch: String?, message: String) async throws {
        var request = URLRequest(url: inbox.contentsURL(path: path))
        request.httpMethod = "PUT"
        request.httpBody = GitHubInbox.contentsBody(message: message, data: data, branch: branch)
        _ = try await perform(request)
    }

    func inboxPullRequest(_ inbox: GitHubInbox) async throws -> Int? {
        var request = URLRequest(url: inbox.inboxPullsURL)
        request.httpMethod = "GET"
        return GitHubInbox.pullNumber(from: try await perform(request))
    }

    func comment(_ inbox: GitHubInbox, pullRequest: Int, text: String, folder: String) async throws {
        var request = URLRequest(url: inbox.commentsURL(pullRequest: pullRequest))
        request.httpMethod = "POST"
        request.httpBody = GitHubInbox.commentBody(text: text, folder: folder)
        _ = try await perform(request)
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        var request = request
        request.timeoutInterval = 90
        for (name, value) in GitHubInbox.headers(token: token) { request.setValue(value, forHTTPHeaderField: name) }
        let answer: (Data, URLResponse)
        do {
            answer = try await URLSession.shared.data(for: request)
        } catch {
            throw GitHubFailure.network(error.localizedDescription)
        }
        let status = (answer.1 as? HTTPURLResponse)?.statusCode ?? 0
        if let failure = GitHubInbox.failure(status: status, body: answer.0) { throw failure }
        return answer.0
    }
}

/// Pictures for the notes: the window as it is, and any image made a JPEG no larger than
/// 2400 pixels on its longest side (small enough to send, sharp enough to read).
enum ScreenGrab {
    static let longestSide: CGFloat = 2400

    #if os(iOS)
    /// The window with everything in it (sheets included), without the round button, which has
    /// a window of its own.
    @MainActor
    static func capture(_ window: UIWindow) -> Data? {
        let bounds = window.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(window.traitCollection.displayScale, longestSide / max(bounds.width, bounds.height))
        format.opaque = true
        let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        return image.cgImage.flatMap(jpeg)
    }
    #else
    /// The window with its title bar and toolbar. Some glass may look plainer than on screen: a
    /// screenshot (⇧⌘4) dragged in shows it exactly.
    @MainActor
    static func capture(_ window: NSWindow) -> Data? {
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        guard let image = rep.cgImage, let data = jpeg(image) else { return nil }
        let longest = CGFloat(max(image.width, image.height))
        return longest > longestSide ? normalized(data) : data
    }
    #endif

    /// Any picture (PNG, HEIC, a photo) as a JPEG, turned upright and made smaller if needed;
    /// nil when the data isn't a picture.
    static func normalized(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longestSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return jpeg(image)
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
