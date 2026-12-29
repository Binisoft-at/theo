import Foundation
import Testing
@testable import TheoCore

@Suite("Test notes")
struct TestNotesTests {
    let zone = TimeZone(identifier: "Europe/Vienna")!
    /// 29 Dec 2026, 15:30 in Vienna.
    var now: Date { Date(timeIntervalSince1970: 1_798_554_600) }

    func note(_ text: String, minutesAgo: Double, screen: String = "Today", images: [String] = [], version: String = "1.28 (190)",
              handedOver: Date? = nil) -> TestNote {
        TestNote(id: "n\(minutesAgo)", createdAt: now.addingTimeInterval(-minutesAgo * 60), text: text, screen: screen,
                 device: "iPhone · iOS 26.2", version: version, images: images, handedOverAt: handedOver)
    }

    @Test func theTextReadsAsIfTyped() {
        let notes = [
            note("The plus button is hard to reach.\nMaybe lower?", minutesAgo: 20, images: ["a.jpg", "b.png"]),
            note("Settings scrolls back up after a switch.", minutesAgo: 5, screen: "Settings", version: "1.27 (186)"),
        ]
        let text = TestNoteReport.text(notes, from: "iPhone", version: "1.28 (190)", system: "iOS 26.2", now: now, timeZone: zone)
        let expected = """
        Theo test notes: 2 notes from the iPhone (Theo 1.28 (190), iOS 26.2), 29 Dec 2026

        1. Today, 15:10
           The plus button is hard to reach.
           Maybe lower?
           Screenshots: note-01-1.jpg, note-01-2.png

        2. Settings, 15:25 (Theo 1.27 (186))
           Settings scrolls back up after a switch.
        """
        #expect(text == expected)
    }

    @Test func aNoteFromAnotherDayShowsItsDayAndAnEmptyOneSaysSo() {
        let text = TestNoteReport.text([note("  ", minutesAgo: 60 * 24, images: ["x.jpg"])], from: "Mac", version: "1.28 (190)",
                                       system: "macOS 26.2", now: now, timeZone: zone)
        #expect(text.contains("1 note from the Mac"))
        #expect(text.contains("1. Today, 28 Dec, 15:30"))
        #expect(text.contains("(no text, see the screenshots)"))
        #expect(text.contains("   Screenshot: note-01-1.jpg"))
    }

    @Test func newNotesGoFirstOrEveryNoteWhenNoneIsNew() {
        let sent = note("sent", minutesAgo: 30, handedOver: now)
        let newer = note("new", minutesAgo: 10)
        let older = note("old", minutesAgo: 40)
        #expect(TestNoteReport.toHandOver([newer, sent, older]).map(\.text) == ["old", "new"])
        #expect(TestNoteReport.toHandOver([sent]).map(\.text) == ["sent"])
        #expect(TestNoteReport.toHandOver([]).isEmpty)
    }

    @Test func namesForFilesAndFolders() {
        #expect(TestNoteReport.imageName(note: 2, image: 1) == "note-02-1.jpg")
        #expect(TestNoteReport.imageName(note: 12, image: 3, fileExtension: "png") == "note-12-3.png")
        #expect(TestNoteReport.archiveName(now: now, timeZone: zone) == "Theo-Test-Notes-2026-12-29-1530")
        #expect(TestNoteReport.folderName(now: now, timeZone: zone) == "2026-12-29-153000")
        #expect(GitHubInbox.path(folder: "2026-12-29-153000", file: "notes.md") == "theo/2026-12-29-153000/notes.md")
        let log = TestNoteReport.log(notes: [TestNote(createdAt: now, text: "x", screen: "Today", device: "d", version: "v", images: ["a.jpg", "b.jpg"])],
                                     version: "1.28 (190)", device: "iPhone · iOS 26.2", now: now, timeZone: zone)
        #expect(log == "app=theo\nversion=1.28 (190)\ndevice=iPhone · iOS 26.2\nnotes=1\nscreenshots=2\nsent=2026-12-29T15:30:00+01:00\n")
    }

    @Test func theRepositoryIsReadFromItsNameOrAddress() {
        for text in ["someone/notes", " someone/notes ", "https://github.com/someone/notes", "github.com/someone/notes/",
                     "https://github.com/someone/notes.git", "git@github.com:someone/notes.git", "www.github.com/someone/notes"] {
            #expect(GitHubInbox(text) == GitHubInbox(owner: "someone", name: "notes"), "\(text)")
        }
        for text in ["", "notes", "someone/notes/tree/main", "some one/notes", "-x/notes", "someone/..", "someone/nötes"] {
            #expect(GitHubInbox(text) == nil, "\(text)")
        }
    }

    @Test func requestsGoWhereGitHubWantsThem() throws {
        let inbox = GitHubInbox(owner: "someone", name: "notes")
        #expect(inbox.contentsURL(path: "inbox/2026 x/note-01-1.jpg").absoluteString
                == "https://api.github.com/repos/someone/notes/contents/inbox/2026%20x/note-01-1.jpg")
        #expect(inbox.inboxPullsURL.absoluteString == "https://api.github.com/repos/someone/notes/pulls?state=open&head=someone:inbox-theo")
        #expect(inbox.commentsURL(pullRequest: 3).absoluteString == "https://api.github.com/repos/someone/notes/issues/3/comments")
        let body = try JSONSerialization.jsonObject(with: GitHubInbox.contentsBody(message: "m", data: Data("hi".utf8), branch: "inbox")) as? [String: String]
        #expect(body == ["message": "m", "content": "aGk=", "branch": "inbox"])
        let noBranch = try JSONSerialization.jsonObject(with: GitHubInbox.contentsBody(message: "m", data: Data(), branch: nil)) as? [String: String]
        #expect(noBranch?["branch"] == nil)
        #expect(GitHubInbox.headers(token: "t")["Authorization"] == "Bearer t")
        let page = inbox.tokenPageURL.absoluteString
        #expect(page.hasPrefix("https://github.com/settings/personal-access-tokens/new?"))
        #expect(page.contains("target_name=someone"))
        #expect(page.contains("contents=write"))
        #expect(page.contains("pull_requests=write"))
    }

    @Test func theCommentCarriesTheMarkerAndStaysUnderTheLimit() throws {
        let body = try JSONSerialization.jsonObject(with: GitHubInbox.commentBody(text: "1. Today\n   Hello", folder: "f")) as? [String: String]
        let text = try #require(body?["body"])
        #expect(text.hasPrefix("<!-- binisoft-test-notes v1 app=theo -->\n1. Today"))
        #expect(text.hasSuffix("Files: `theo/f/` in the `inbox-theo` branch."))
        let mention = try JSONSerialization.jsonObject(with: GitHubInbox.commentBody(text: "ask @someone", folder: "f")) as? [String: String]
        #expect(mention?["body"]?.contains("@someone") == false)
        #expect(mention?["body"]?.contains("@\u{200B}someone") == true)
        let long = String(repeating: "a", count: GitHubInbox.commentLimit + 500)
        let cut = try JSONSerialization.jsonObject(with: GitHubInbox.commentBody(text: long, folder: "f")) as? [String: String]
        let cutText = try #require(cut?["body"])
        #expect(cutText.count < 65_536)
        #expect(cutText.contains("the rest is in notes.md"))
    }

    @Test func theConnectionIsTheJSONEveryAppReads() throws {
        let connection = TestNotesConnection(repository: "Some-Org/test-notes", token: "github_pat_x")
        let json = try #require(connection.json)
        #expect(String(decoding: json, as: UTF8.self) == #"{"repository":"Some-Org/test-notes","token":"github_pat_x"}"#)
        #expect(TestNotesConnection(json: json) == connection)
        #expect(TestNotesConnection(json: Data(#"{"repository":"a/b","token":""}"#.utf8)) == nil)
        #expect(TestNotesConnection(json: Data("nope".utf8)) == nil)
    }

    @Test func answersAreReadForTheOwner() {
        func body(_ message: String) -> Data { Data("{\"message\":\"\(message)\"}".utf8) }
        #expect(GitHubInbox.failure(status: 201, body: Data()) == nil)
        #expect(GitHubInbox.failure(status: 401, body: body("Bad credentials")) == .tokenRefused)
        #expect(GitHubInbox.failure(status: 403, body: body("Resource not accessible by personal access token")) == .noPermission)
        #expect(GitHubInbox.failure(status: 403, body: body("API rate limit exceeded")) == .rateLimited)
        #expect(GitHubInbox.failure(status: 404, body: body("Not Found")) == .notFound)
        #expect(GitHubInbox.failure(status: 404, body: body("Branch inbox not found")) == .branchMissing)
        #expect(GitHubInbox.failure(status: 422, body: body("Invalid request")) == .refused("Invalid request"))
        #expect(GitHubInbox.failure(status: 502, body: Data()) == .server(502))
        #expect(GitHubInbox.pullNumber(from: Data("[{\"number\":7},{\"number\":9}]".utf8)) == 7)
        #expect(GitHubInbox.pullNumber(from: Data("[]".utf8)) == nil)
        #expect(GitHubInbox.isPrivate(from: Data("{\"private\":true,\"name\":\"n\"}".utf8)) == true)
        #expect(GitHubInbox.isPrivate(from: Data("{\"private\":false}".utf8)) == false)
        #expect(GitHubInbox.isPrivate(from: Data("[]".utf8)) == nil)
        #expect(GitHubInbox(owner: "o", name: "n").repositoryURL.absoluteString == "https://api.github.com/repos/o/n")
        #expect(GitHubFailure.notPrivate.message.contains("public"))
        #expect(!GitHubFailure.noPermission.message.isEmpty)
    }
}
