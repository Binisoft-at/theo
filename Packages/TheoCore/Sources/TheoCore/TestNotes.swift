import Foundation

/// What the owner noticed while testing a TestFlight build: the words, the screenshots (file
/// names in the device's notes folder) and where it was. Kept on the device that wrote it, never
/// synced; handed over as text, as a file or to the owner's private GitHub inbox.
public struct TestNote: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var createdAt: Date
    public var text: String
    /// The page or sheet on screen when the note was started ("Today · Task Details").
    public var screen: String
    /// "iPhone · iOS 26.2"
    public var device: String
    /// "1.28 (190)"
    public var version: String
    /// The screenshots' file names in the notes folder, in order.
    public var images: [String]
    /// When it was last sent, copied or shared; nil while it's new.
    public var handedOverAt: Date?

    public init(id: String = UUID().uuidString, createdAt: Date, text: String, screen: String, device: String,
                version: String, images: [String] = [], handedOverAt: Date? = nil) {
        self.id = id
        self.createdAt = createdAt
        self.text = text
        self.screen = screen
        self.device = device
        self.version = version
        self.images = images
        self.handedOverAt = handedOverAt
    }

    public var isNew: Bool { handedOverAt == nil }
}

/// The text and the file names of what is handed over. The text reads as if typed into the
/// chat: a line about where it comes from, then the notes, numbered, each with its page, time
/// and screenshots.
public enum TestNoteReport {
    /// What is handed over: the new notes, or every note when none is new (sent once more).
    public static func toHandOver(_ notes: [TestNote]) -> [TestNote] {
        let new = notes.filter(\.isNew)
        let chosen = new.isEmpty ? notes : new
        return chosen.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// A screenshot's name in the file and the inbox: "note-02-1.jpg" (the second note's first).
    public static func imageName(note: Int, image: Int, fileExtension: String = "jpg") -> String {
        let number = note < 10 ? "0\(note)" : "\(note)"
        return "note-\(number)-\(image).\(fileExtension)"
    }

    /// Each note's screenshots under their names in the report, in the report's order.
    public static func imageNames(_ notes: [TestNote]) -> [[String]] {
        notes.enumerated().map { index, note in
            note.images.indices.map { imageName(note: index + 1, image: $0 + 1, fileExtension: fileExtension(of: note.images[$0])) }
        }
    }

    /// The text: notes in the order given (oldest first, as `toHandOver` gives them). `version`
    /// and `system` are what's installed now; a note written with another version says so.
    public static func text(_ notes: [TestNote], from place: String, version: String, system: String, now: Date,
                            timeZone: TimeZone = .current) -> String {
        let names = imageNames(notes)
        let count = notes.count == 1 ? "1 note" : "\(notes.count) notes"
        let header = "Theo test notes: \(count) from the \(place) (Theo \(version), \(system)), \(day(now, timeZone))"
        var lines = [header]
        for (index, note) in notes.enumerated() {
            lines.append("")
            var title = "\(index + 1). "
            if !note.screen.isEmpty { title += note.screen + ", " }
            title += time(note.createdAt, now: now, timeZone: timeZone)
            if note.version != version { title += " (Theo \(note.version))" }
            lines.append(title)
            let words = note.text.trimmingCharacters(in: .whitespacesAndNewlines)
            for line in (words.isEmpty ? "(no text, see the screenshots)" : words).components(separatedBy: .newlines) {
                lines.append(line.isEmpty ? "" : "   " + line)
            }
            if !names[index].isEmpty {
                let label = names[index].count == 1 ? "Screenshot" : "Screenshots"
                lines.append("   \(label): " + names[index].joined(separator: ", "))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// The file's and the inbox folder's name: "Theo-Test-Notes-2026-12-29-1530".
    public static func archiveName(now: Date, timeZone: TimeZone = .current) -> String {
        "Theo-Test-Notes-" + stamp(now, timeZone)
    }

    /// The folder for one handing over, inside Theo's own (`theo/`): "2026-12-29-153000", as
    /// every Binisoft app names them.
    public static func folderName(now: Date, timeZone: TimeZone = .current) -> String {
        formatter("yyyy-MM-dd-HHmmss", timeZone).string(from: now)
    }

    /// log.txt beside the notes: what sent them, and how many. Counts only, no words of the notes.
    public static func log(notes: [TestNote], app: String = GitHubInbox.app, version: String, device: String,
                           now: Date, timeZone: TimeZone = .current) -> String {
        let pictures = notes.reduce(0) { $0 + $1.images.count }
        return [
            "app=\(app)",
            "version=\(version)",
            "device=\(device)",
            "notes=\(notes.count)",
            "screenshots=\(pictures)",
            "sent=" + formatter("yyyy-MM-dd'T'HH:mm:ssxxx", timeZone).string(from: now),
        ].joined(separator: "\n") + "\n"
    }

    // MARK: - Parts

    static func fileExtension(of name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        return ext.isEmpty ? "jpg" : ext
    }

    private static func formatter(_ format: String, _ timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    static func stamp(_ date: Date, _ timeZone: TimeZone) -> String {
        formatter("yyyy-MM-dd-HHmm", timeZone).string(from: date)
    }

    static func day(_ date: Date, _ timeZone: TimeZone) -> String {
        formatter("d MMM yyyy", timeZone).string(from: date)
    }

    /// "15:30" today, "28 Dec, 15:30" on another day.
    static func time(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let clock = formatter("HH:mm", timeZone).string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return clock }
        return formatter("d MMM", timeZone).string(from: date) + ", " + clock
    }
}

/// The owner's private GitHub repository the notes go to, the same for every Binisoft app: each
/// handing over is a folder `theo/<time>/` in Theo's branch `inbox-theo`, and a comment on the
/// open pull request from that branch tells Claude's session for Theo (which follows that pull
/// request) that they're there.
public struct GitHubInbox: Equatable, Sendable {
    public var owner: String
    public var name: String

    /// This app's name in the shared repository: its folder, its branch's ending, its marker.
    public static let app = "theo"
    public static let branch = "inbox-theo"
    /// Every comment Theo writes starts with this, so it's told apart from the owner's own.
    public static let marker = "<!-- binisoft-test-notes v1 app=theo -->"
    /// GitHub takes comments up to 65,536 characters; the rest of a longer text is in notes.md.
    public static let commentLimit = 60_000
    static let api = "https://api.github.com"

    public init(owner: String, name: String) {
        self.owner = owner
        self.name = name
    }

    /// "owner/name", or the repository's address ("https://github.com/owner/name", with or
    /// without ".git"); nil for anything else.
    public init?(_ text: String) {
        var rest = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://", "www.", "github.com/", "github.com:", "git@"] where rest.lowercased().hasPrefix(prefix) {
            rest = String(rest.dropFirst(prefix.count))
        }
        if rest.lowercased().hasPrefix("github.com/") || rest.lowercased().hasPrefix("github.com:") {
            rest = String(rest.dropFirst("github.com/".count))
        }
        if rest.hasSuffix("/") { rest = String(rest.dropLast()) }
        if rest.lowercased().hasSuffix(".git") { rest = String(rest.dropLast(4)) }
        let parts = rest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let owner = parts[0], name = parts[1]
        let ownerChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-"))
        let nameChars = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard !owner.isEmpty, owner.count <= 39, !owner.hasPrefix("-"),
              owner.unicodeScalars.allSatisfy({ ownerChars.contains($0) && $0.isASCII }),
              !name.isEmpty, name.count <= 100, name != ".", name != "..",
              name.unicodeScalars.allSatisfy({ nameChars.contains($0) && $0.isASCII }) else { return nil }
        self.init(owner: owner, name: name)
    }

    public var slug: String { "\(owner)/\(name)" }

    public var webURL: URL { URL(string: "https://github.com/\(slug)")! }

    /// Where a file of one handing over goes: "theo/2026-12-29-153000/notes.md".
    public static func path(folder: String, file: String) -> String {
        "\(app)/\(folder)/\(file)"
    }

    /// GitHub's page for a new fine-grained token, filled in: its name, the owner it's for and
    /// the two permissions it needs (the repository is picked on the page). One token serves
    /// every Binisoft app.
    public var tokenPageURL: URL {
        var components = URLComponents(string: "https://github.com/settings/personal-access-tokens/new")!
        components.queryItems = [
            URLQueryItem(name: "name", value: "Binisoft test notes"),
            URLQueryItem(name: "description", value: "Binisoft apps send test notes to \(slug)."),
            URLQueryItem(name: "target_name", value: owner),
            URLQueryItem(name: "expires_in", value: "365"),
            URLQueryItem(name: "contents", value: "write"),
            URLQueryItem(name: "pull_requests", value: "write"),
        ]
        return components.url!
    }

    /// The repository itself: Theo sends only once GitHub says it's private.
    public var repositoryURL: URL { URL(string: "\(Self.api)/repos/\(slug)")! }

    /// Whether GitHub's answer about the repository says it's private (nil: unreadable).
    public static func isPrivate(from data: Data) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["private"] as? Bool
    }

    /// A file's address in the repository; each part of the path encoded on its own.
    public func contentsURL(path: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let encoded = path.split(separator: "/").map {
            $0.addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0)
        }.joined(separator: "/")
        return URL(string: "\(Self.api)/repos/\(slug)/contents/\(encoded)")!
    }

    /// A new file: its bytes, the commit's message and the branch (nil: the default branch).
    public static func contentsBody(message: String, data: Data, branch: String?) -> Data {
        var body: [String: String] = ["message": message, "content": data.base64EncodedString()]
        if let branch { body["branch"] = branch }
        return (try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])) ?? Data()
    }

    /// The open pull requests from the inbox branch.
    public var inboxPullsURL: URL {
        var components = URLComponents(string: "\(Self.api)/repos/\(slug)/pulls")!
        components.queryItems = [
            URLQueryItem(name: "state", value: "open"),
            URLQueryItem(name: "head", value: "\(owner):\(Self.branch)"),
        ]
        return components.url!
    }

    public func commentsURL(pullRequest number: Int) -> URL {
        URL(string: "\(Self.api)/repos/\(slug)/issues/\(number)/comments")!
    }

    /// The first open pull request's number in GitHub's list; nil when there's none.
    public static func pullNumber(from data: Data) -> Int? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return list.compactMap { $0["number"] as? Int }.first
    }

    /// The comment: Theo's marker, the notes' text (cut short past GitHub's limit, "@" kept from
    /// calling anyone) and where the files are.
    public static func commentBody(text: String, folder: String) -> Data {
        var notes = text.replacingOccurrences(of: "@", with: "@\u{200B}")
        if notes.count > commentLimit {
            notes = String(notes.prefix(commentLimit)) + "\n\n… (the rest is in notes.md)"
        }
        let body = "\(marker)\n\(notes)\n\nFiles: `\(app)/\(folder)/` in the `\(branch)` branch."
        return (try? JSONSerialization.data(withJSONObject: ["body": body], options: [.sortedKeys])) ?? Data()
    }

    public static func headers(token: String) -> [String: String] {
        [
            "Authorization": "Bearer \(token)",
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "Content-Type": "application/json",
        ]
    }

    /// What an answer's status means; nil for success.
    public static func failure(status: Int, body: Data) -> GitHubFailure? {
        guard !(200..<300).contains(status) else { return nil }
        let message = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["message"] as? String ?? ""
        let lower = message.lowercased()
        switch status {
        case 401:
            return .tokenRefused
        case 403, 429:
            if status == 429 || lower.contains("rate limit") { return .rateLimited }
            return .noPermission
        case 404, 409, 422:
            if lower.contains("branch") { return .branchMissing }
            if status == 404 { return .notFound }
            return .refused(message.isEmpty ? "GitHub said no (\(status))." : message)
        default:
            return .server(status)
        }
    }
}

public enum GitHubFailure: Error, Equatable, Sendable {
    case notSetUp
    case tokenRefused
    case noPermission
    case notFound
    case branchMissing
    case notPrivate
    case rateLimited
    case refused(String)
    case server(Int)
    case network(String)

    /// For the owner, in plain words.
    public var message: String {
        switch self {
        case .notSetUp:
            return "Add the repository and the token first."
        case .tokenRefused:
            return "GitHub didn't accept the token. It may have expired: make a new one and paste it in."
        case .noPermission:
            return "The token may not write there. Give it Contents and Pull requests (Read and write) for this repository."
        case .notFound:
            return "GitHub doesn't know this repository, or the token can't see it. Check the name and the token's repository."
        case .branchMissing:
            return "The repository has no inbox-theo branch yet. Ask Claude in Theo\u{2019}s chat to set it up."
        case .notPrivate:
            return "This repository is public: anyone could read the notes and screenshots there. Use a private one."
        case .rateLimited:
            return "GitHub asks to wait a little. Try again in a few minutes."
        case .refused(let message):
            return "GitHub said: \(message)"
        case .server(let status):
            return "GitHub had a problem (\(status)). Try again later."
        case .network(let message):
            return "No connection to GitHub: \(message)"
        }
    }
}

/// Send to Claude's repository and token, shared by every Binisoft app: one keychain item whose
/// value is this JSON, `{"repository":"owner/name","token":"…"}`.
public struct TestNotesConnection: Codable, Equatable, Sendable {
    public var repository: String
    public var token: String

    public init(repository: String, token: String) {
        self.repository = repository
        self.token = token
    }

    /// Nil unless both are there.
    public init?(json: Data) {
        guard let read = try? JSONDecoder().decode(Self.self, from: json),
              !read.repository.trimmingCharacters(in: .whitespaces).isEmpty,
              !read.token.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        self = read
    }

    public var json: Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(self)
    }
}
