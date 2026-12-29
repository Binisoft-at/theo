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
/// left out of backups, never in the repository: they leave the device only when the owner
/// sends, copies or shares them, and Send to Claude only goes to a private repository. Opened from the iPhone's round button (`TestNotesBubble`), the Mac's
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
    /// The private GitHub repository, from the keychain item every Binisoft app shares (iCloud
    /// Keychain brings it to the other devices).
    private(set) var inbox: GitHubInbox?
    private(set) var tokenHint: String?
    /// The saved note in the writing field as it was opened, to tell whether it was changed.
    private var editBaseline: TestNoteDraft?
    /// A handing over to GitHub that stopped part way: tried again, it goes on in the same
    /// folder instead of sending everything again.
    private var unfinished: UnfinishedSend?

    private struct UnfinishedSend {
        let noteIDs: [String]
        let folder: String
        let text: String
        let date: Date
        var uploaded: Set<String> = []
        var filesDone = false
    }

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

    /// Where an early 1.28 kept them, for Theo alone: moved into the shared item.
    private static var oldKeychainService: String { (Bundle.main.bundleIdentifier ?? "theo") + ".testnotes" }
    private static let oldRepoAccount = "github-repository"
    private static let oldTokenAccount = "github-token"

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
        // Screenshots of the owner's screens stay out of iCloud and Finder backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var marked = folder
        try? marked.setResourceValues(values)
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

    /// Whether the writing field holds something not saved yet: a new note with words or a
    /// picture, or a saved note that was changed.
    var draftHasChanges: Bool {
        if draft.editingID != nil { return draft != editBaseline }
        return !draft.isBlank
    }

    /// A new note begins (the round button, ⇧⌘K): with a picture of the screen, unless a note
    /// is half written or being changed, which then gets the picture added. A saved note opened
    /// but left as it was goes back to the list.
    func begin(screen: String, screenshot: Data?) {
        if draft.editingID != nil && !draftHasChanges {
            discardDraft()
        }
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

    /// Adds the draft as a note, or saves the changes to the note being changed (one opened
    /// and left as it was stays as it was, sent or not).
    func saveDraft() {
        if draft.editingID != nil && !draftHasChanges {
            discardDraft()
            return
        }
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
        editBaseline = nil
        save()
    }

    func discardDraft() {
        draft = TestNoteDraft()
        editBaseline = nil
    }

    /// A saved note back in the writing field, to change it. What was being written is saved
    /// first, so nothing is lost.
    func edit(_ note: TestNote) {
        guard draft.editingID != note.id else { return }
        saveDraft()
        let images = note.images.compactMap { name in imageData(name) }
        draft = TestNoteDraft(text: note.text, images: images, editingID: note.id, screen: note.screen)
        editBaseline = draft
    }

    func delete(_ ids: Set<String>) {
        for note in notes where ids.contains(note.id) { removeFiles(note.images) }
        notes.removeAll { ids.contains($0.id) }
        if let editing = draft.editingID, ids.contains(editing) { discardDraft() }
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

    /// Before handing over: the note in the writing field goes along.
    private func keepDraft() {
        if draftHasChanges { saveDraft() }
    }

    func reportText(_ chosen: [TestNote], now: Date = Date()) -> String {
        TestNoteReport.text(chosen, from: place, version: version, system: system, now: now)
    }

    /// The text for pasting into the chat (the screenshots stay behind).
    func copyText() {
        keepDraft()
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
        keepDraft()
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

    var canSend: Bool { inbox != nil && tokenHint != nil && (!notes.isEmpty || draftHasChanges) && !sending.isSending }

    /// Each handing over is a folder in the inbox branch of the owner's private repository (the
    /// text as notes.md, the screenshots beside it); a comment on the open pull request from
    /// that branch then tells Claude's session, which follows it. Only to a repository GitHub
    /// says is private, and only to the inbox branch, never the main one.
    func send() async {
        guard !sending.isSending else { return }
        keepDraft()
        let chosen = toHandOver
        guard !chosen.isEmpty else { return }
        guard let inbox, let token = TestNotesKeychain.read()?.token else {
            sending = .failed(GitHubFailure.notSetUp.message)
            return
        }
        sending = .sending("Checking the repository…")
        #if os(iOS)
        let work = BackgroundWork.begin("Theo test notes")
        defer { work.end() }
        #endif
        let ids = chosen.map(\.id)
        var job: UnfinishedSend
        if let earlier = unfinished, earlier.noteIDs == ids {
            job = earlier
        } else {
            let now = Date()
            job = UnfinishedSend(noteIDs: ids, folder: TestNoteReport.folderName(now: now),
                                 text: reportText(chosen, now: now), date: now)
        }
        var files: [(name: String, data: Data)] = [("notes.md", Data(job.text.utf8))]
        let log = TestNoteReport.log(notes: chosen, version: version, device: "\(place) · \(system)", now: job.date)
        for (note, names) in zip(chosen, TestNoteReport.imageNames(chosen)) {
            for (stored, shown) in zip(note.images, names) {
                if let data = imageData(stored) { files.append((shown, data)) }
            }
        }
        files.append(("log.txt", Data(log.utf8)))
        let client = GitHubClient(token: token)
        do {
            guard try await client.isPrivate(inbox) else { throw GitHubFailure.notPrivate }
            if !job.filesDone {
                for (index, file) in files.enumerated() where !job.uploaded.contains(file.name) {
                    sending = .sending(files.count == 1 ? "Sending…" : "Sending \(index + 1) of \(files.count)…")
                    try await client.put(inbox, path: GitHubInbox.path(folder: job.folder, file: file.name), data: file.data,
                                         branch: GitHubInbox.branch, message: "Test notes from the \(place): \(file.name)")
                    job.uploaded.insert(file.name)
                    unfinished = job
                }
                job.filesDone = true
                unfinished = job
            }
            var toldClaude = false
            if let number = try await client.inboxPullRequest(inbox) {
                sending = .sending("Telling Claude…")
                try await client.comment(inbox, pullRequest: number, text: job.text, folder: job.folder)
                toldClaude = true
            }
            unfinished = nil
            markHandedOver(chosen, at: job.date)
            sending = .sent(job.date, toldClaude: toldClaude)
        } catch let failure as GitHubFailure {
            sending = .failed(failure.message)
        } catch {
            sending = .failed(GitHubFailure.network(error.localizedDescription).message)
        }
    }

    func clearSendState() {
        if !sending.isSending { sending = .idle }
    }

    /// The repository and the token into the keychain item every Binisoft app shares; nil, or
    /// the reason it didn't work. An empty token keeps the saved one.
    func saveSetup(repository: String, token: String) -> String? {
        guard let parsed = GitHubInbox(repository) else {
            return "That isn't a repository. Write it as owner/name, as in the repository's address."
        }
        let trimmedToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let useToken = trimmedToken.isEmpty ? TestNotesKeychain.read()?.token : trimmedToken else {
            return "Paste the token too."
        }
        guard TestNotesKeychain.write(TestNotesConnection(repository: parsed.slug, token: useToken)) else {
            return "The keychain didn't take it. Try again, or restart Theo."
        }
        reloadSetup()
        return nil
    }

    /// Disconnects every Binisoft app: they share the one item.
    func removeSetup() {
        TestNotesKeychain.delete()
        reloadSetup()
        sending = .idle
    }

    /// From the keychain again (another app or device may have set it up since). An early 1.28's
    /// items of Theo's own move into the shared one.
    func reloadSetup() {
        guard !Persistence.isDemo else { return }
        var connection = TestNotesKeychain.read()
        if connection == nil,
           let repository = MailKeychain.get(service: Self.oldKeychainService, account: Self.oldRepoAccount),
           let token = MailKeychain.get(service: Self.oldKeychainService, account: Self.oldTokenAccount) {
            let moved = TestNotesConnection(repository: repository, token: token)
            if TestNotesKeychain.write(moved) {
                MailKeychain.delete(service: Self.oldKeychainService, account: Self.oldRepoAccount)
                MailKeychain.delete(service: Self.oldKeychainService, account: Self.oldTokenAccount)
            }
            connection = moved
        }
        inbox = connection.flatMap { GitHubInbox($0.repository) }
        tokenHint = connection.map { MailKeychain.hint(for: $0.token) }
    }

    // MARK: - Storage

    private func load() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let read = try? decoder.decode([TestNote].self, from: data) else {
            // Unreadable (a later version's file, a broken write): kept aside, never written over.
            let aside = folder.appending(path: "notes-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: indexURL, to: aside)
            return
        }
        notes = read.sorted { $0.createdAt > $1.createdAt }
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
struct TestNoteDraft: Equatable, Sendable {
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

    /// Whether GitHub says the repository is private; anything else counts as not.
    func isPrivate(_ inbox: GitHubInbox) async throws -> Bool {
        var request = URLRequest(url: inbox.repositoryURL)
        request.httpMethod = "GET"
        return GitHubInbox.isPrivate(from: try await perform(request)) == true
    }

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
    /// The window with its title bar and toolbar. Glass and blur can't be drawn this way, so
    /// they show as the window's plain background: a screenshot (⇧⌘4) dragged in shows them
    /// exactly.
    @MainActor
    static func capture(_ window: NSWindow) -> Data? {
        guard let view = window.contentView?.superview ?? window.contentView else { return nil }
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0, let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        var background = CGColor(gray: 1, alpha: 1)
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            background = NSColor.windowBackgroundColor.cgColor
        }
        guard let drawn = rep.cgImage, let image = opaque(drawn, on: background), let data = jpeg(image) else { return nil }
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
        // A window screenshot's see-through shadow would turn black in a JPEG: white instead.
        return opaque(image, on: CGColor(gray: 1, alpha: 1)).flatMap(jpeg)
    }

    /// The picture over a plain colour where it's see-through; as it is when it isn't.
    static func opaque(_ image: CGImage, on color: CGColor) -> CGImage? {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return image
        default:
            break
        }
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(color)
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage() ?? image
    }

    static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
}
