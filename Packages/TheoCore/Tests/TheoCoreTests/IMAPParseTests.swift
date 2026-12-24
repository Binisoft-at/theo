import Foundation
import Testing
@testable import TheoCore

@Suite("IMAP parsing")
struct IMAPParseTests {
    private func utc(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    @Test func capabilitiesFromLinesAndCodes() {
        let responses = ImapFixture.responses(
            "* OK [CAPABILITY IMAP4rev1 SASL-IR AUTH=PLAIN] Server ready\r\n"
            + "* CAPABILITY IMAP4rev1 x-gm-ext-1 UIDPLUS\r\n"
            + "a1 OK [CAPABILITY IMAP4rev1 IDLE] Logged in\r\n"
            + "* OK [UIDVALIDITY 7] fine\r\n")
        #expect(IMAPParse.capabilities(responses) == ["IMAP4REV1", "SASL-IR", "AUTH=PLAIN", "X-GM-EXT-1", "UIDPLUS", "IDLE"])
        #expect(IMAPParse.capabilities(ImapFixture.responses("* OK ready\r\n")).isEmpty)
    }

    @Test func mailboxFacts() {
        let responses = ImapFixture.responses(
            "* FLAGS (\\Answered \\Flagged \\Deleted \\Seen \\Draft)\r\n"
            + "* OK [PERMANENTFLAGS ()] Read-only\r\n"
            + "* OK [UIDVALIDITY 3857529045] UIDs valid\r\n"
            + "* 1234 EXISTS\r\n"
            + "* 0 RECENT\r\n"
            + "* OK [UIDNEXT 9001] Predicted next UID\r\n"
            + "a3 OK [READ-ONLY] EXAMINE completed\r\n")
        #expect(IMAPParse.uidValidity(responses) == 3_857_529_045)
        #expect(IMAPParse.messageCount(responses) == 1234)
        #expect(IMAPParse.uidValidity(ImapFixture.responses("* OK [UIDVALIDITY x] odd\r\n")) == nil)
        #expect(IMAPParse.messageCount(ImapFixture.responses("* 5 RECENT\r\n")) == nil)
    }

    @Test func searchResults() {
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* SEARCH 4 9 7 4\r\na4 OK done\r\n")) == [4, 7, 9])
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* SEARCH\r\na4 OK done\r\n")) == [])
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* SEARCH \r\n")) == [])
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* SEARCH 1 2\r\n* SEARCH 3\r\n")) == [1, 2, 3])
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* ESEARCH (TAG \"a4\") UID ALL 3:5,9\r\n")) == [3, 4, 5, 9])
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* ESEARCH (TAG \"a4\") UID\r\n")) == [])
        // Other untagged data isn't a search result.
        #expect(IMAPParse.searchUIDs(ImapFixture.responses("* 3 EXISTS\r\n* OK [UIDNEXT 9] x\r\n")) == [])
    }

    @Test func gmailFetchWithLiteralsAndIDs() {
        let responses = ImapFixture.responses(ImapFixture.gmailFetch + "a5 OK Success\r\n")
        let mails = IMAPParse.fetchedMails(responses, bodyLimit: 6_000)
        #expect(mails.count == 1)
        let mail = mails[0]
        #expect(mail.uid == 4821)
        #expect(mail.gmailMessageID == 1_790_000_000_000_000_123)
        #expect(mail.gmailThreadID == 1_790_000_000_000_000_001)
        #expect(mail.flags == ["\\Seen", "$Important"])
        #expect(mail.size == 5123)
        #expect(mail.messageID == "CAF1234.5678@mail.example.org")
        #expect(mail.date == utc("2026-12-17T08:15:02Z"))
        #expect(mail.from == MailAddress(name: "Jörg Beispiel", address: "joerg@example.org"))
        #expect(mail.replyTo == nil)
        #expect(mail.to == [MailAddress(name: "Tutor Example", address: "tutor@example.com"),
                            MailAddress(name: "Example, Bea", address: "bea@example.net")])
        #expect(mail.cc == [])
        #expect(mail.deliveredTo == "tutor@example.com")
        #expect(mail.subject == "Nachhilfe am Freitag")
        #expect(mail.listID == nil)
        #expect(!mail.isAutomated)
        #expect(mail.text == ImapFixture.gmailText)
    }

    @Test func gmxMultipartWithLatin1() {
        let fetch = ImapFixture.fetch(sequence: 3, items: "UID 77 FLAGS () RFC822.SIZE 2048",
                                      header: ImapFixture.gmxHeader, body: ImapFixture.gmxBody)
        let mails = IMAPParse.fetchedMails(ImapFixture.responses(fetch), bodyLimit: 6_000)
        #expect(mails.count == 1)
        let mail = mails[0]
        #expect(mail.uid == 77)
        #expect(mail.flags == [])
        #expect(mail.gmailMessageID == nil)
        #expect(mail.subject == "Erinnerung: Rückgabe bis Montag")
        #expect(mail.date == utc("2026-12-16T17:03:00Z"))
        #expect(mail.from == MailAddress(name: "Stadtbibliothek Beispielstadt", address: "info@bibliothek.example.org"))
        #expect(mail.replyTo == MailAddress(address: "ausleihe@bibliothek.example.org"))
        #expect(mail.to == [MailAddress(address: "alex.example@example.net")])
        #expect(mail.deliveredTo == nil)
        #expect(mail.isAutomated)
        #expect(mail.text == ImapFixture.gmxText)
    }

    @Test func htmlNewsletter() {
        let fetch = ImapFixture.fetch(sequence: 5, items: "UID 90", header: ImapFixture.newsletterHeader,
                                      body: ImapFixture.newsletterBody)
        let mail = IMAPParse.fetchedMails(ImapFixture.responses(fetch), bodyLimit: 6_000).first
        #expect(mail?.listID == "news.shop.example.com")
        #expect(mail?.isAutomated == true)
        #expect(mail?.subject == "Unsere Angebote der Woche")
        #expect(mail?.date == utc("2026-12-15T07:30:00Z"))
        #expect(mail?.text == ImapFixture.newsletterText)
    }

    @Test func cutBase64Body() {
        let header = "From: alex@example.com\r\nSubject: Danke\r\nContent-Type: text/plain; charset=utf-8\r\n"
            + "Content-Transfer-Encoding: base64\r\n\r\n"
        let fetch = ImapFixture.fetch(sequence: 1, items: "UID 5", header: header, body: ImapFixture.cutBase64Body)
        let mail = IMAPParse.fetchedMails(ImapFixture.responses(fetch), bodyLimit: 6_000).first
        #expect(mail?.text == ImapFixture.cutBase64Text)
    }

    @Test func bodyLimitCutsTheText() {
        let mails = IMAPParse.fetchedMails(ImapFixture.responses(ImapFixture.gmailFetch), bodyLimit: 19)
        #expect(mails.first?.text == "Hallo,\n\nkönnen wir")
    }

    @Test func internalDateWhenTheDateHeaderIsMissing() {
        let header = "From: alex@example.com\r\nDate: someday\r\n\r\n"
        let fetch = ImapFixture.fetch(sequence: 2, items: "UID 8 INTERNALDATE \" 7-Dec-2026 10:42:00 +0100\"",
                                      header: header, body: "Hi\r\n")
        let mail = IMAPParse.fetchedMails(ImapFixture.responses(fetch), bodyLimit: 100).first
        #expect(mail?.date == utc("2026-12-07T09:42:00Z"))
        #expect(mail?.subject == "")
        #expect(mail?.messageID == nil)
        #expect(mail?.text == "Hi")
    }

    @Test func sectionsAsQuotedStringsOrNil() {
        // A one-line section may come as a quoted string, an empty body as NIL.
        let text = "* 1 FETCH (UID 11 BODY[HEADER.FIELDS (FROM)] \"From: bo@example.com\" BODY[TEXT]<0> NIL)\r\n"
        let mail = IMAPParse.fetchedMails(ImapFixture.responses(text), bodyLimit: 100).first
        #expect(mail?.uid == 11)
        #expect(mail?.from?.address == "bo@example.com")
        #expect(mail?.text == "")
        let quoted = "* 1 FETCH (UID 12 BODY[HEADER.FIELDS (SUBJECT)] \"Subject: Kurz\" BODY[TEXT]<0> \"Hallo \\\"du\\\"\")\r\n"
        let second = IMAPParse.fetchedMails(ImapFixture.responses(quoted), bodyLimit: 100).first
        #expect(second?.subject == "Kurz")
        #expect(second?.text == "Hallo \"du\"")
    }

    @Test func piecesOfOneMessageAreMerged() {
        let text = "* 4 FETCH (FLAGS (\\Seen))\r\n"
            + ImapFixture.fetch(sequence: 4, items: "UID 30", header: "Subject: Teil\r\n\r\n", body: "Text\r\n")
            + "* 9 FETCH (FLAGS (\\Flagged))\r\n"
            + ImapFixture.fetch(sequence: 2, items: "UID 20 FLAGS (\\Answered)", header: "Subject: Zwei\r\n\r\n", body: "B\r\n")
            + "* 3 EXPUNGE\r\n"
            + "a5 OK done\r\n"
        let mails = IMAPParse.fetchedMails(ImapFixture.responses(text), bodyLimit: 100)
        // Sorted by UID; the FETCH without a UID (sequence 9) is left out.
        #expect(mails.map(\.uid) == [20, 30])
        #expect(mails[1].subject == "Teil")
        #expect(mails[0].flags == ["\\Answered"])
    }

    @Test func automatedMailIsRecognized() {
        func automated(_ header: String) -> Bool {
            IMAPParse.isAutomated(MIME.headerFields(ImapFixture.data(header + "\r\n\r\n")))
        }
        #expect(automated("Precedence: bulk"))
        #expect(automated("Precedence: List"))
        #expect(automated("Precedence: junk"))
        #expect(!automated("Precedence: first-class"))
        #expect(automated("Auto-Submitted: auto-replied"))
        #expect(!automated("Auto-Submitted: no"))
        #expect(!automated("Auto-Submitted: No (written by a person)"))
        #expect(automated("List-Unsubscribe: <mailto:leave@example.org>"))
        #expect(!automated("List-Unsubscribe: "))
        #expect(!automated("From: alex@example.com"))
    }

    @Test func smallFieldHelpers() {
        #expect(IMAPParse.messageID("  <a.b@example.com> ") == "a.b@example.com")
        #expect(IMAPParse.messageID("<first@example.com> <second@example.com>") == "first@example.com")
        #expect(IMAPParse.messageID("bare@example.com") == "bare@example.com")
        #expect(IMAPParse.messageID("<>") == nil)
        #expect(IMAPParse.messageID("two words") == nil)
        #expect(IMAPParse.listID("plain.list.example.org") == "plain.list.example.org")
        #expect(IMAPParse.listID("\"Name <odd>\" <List.Example.org>") == "list.example.org")
        #expect(IMAPParse.deliveredTo("<Alias@Example.com>") == "alias@example.com")
    }

    @Test func fetchValuesAsNestedLists() {
        let raw = Array("* 1 FETCH (FLAGS (\\Seen (nested \"q\\\"s\")) X NIL Y ~{3}\r\nabc BODY[HEADER.FIELDS (A B)]<0> {2}\r\nxy)\r\n".utf8)
        let values = IMAPSyntax.values(raw)
        #expect(values.count == 4)
        guard values.count == 4, case .list(let items) = values[3] else { return }
        #expect(items == [
            .atom("FLAGS"), .list([.atom("\\Seen"), .list([.atom("nested"), .string(Data("q\"s".utf8))])]),
            .atom("X"), .nilValue,
            .atom("Y"), .string(Data("abc".utf8)),
            .atom("BODY[HEADER.FIELDS (A B)]<0>"), .string(Data("xy".utf8))
        ])
    }

    @Test func cutOffResponsesNeverCrash() {
        // The Gmail fetch cut at every byte: whatever is complete is read, nothing traps.
        let bytes = Array((ImapFixture.gmailFetch + "a5 OK Success\r\n").utf8)
        var complete = 0
        for length in 0...bytes.count {
            let piece = Data(bytes[0..<length])
            let responses = IMAPReader.responses(in: piece)
            if !IMAPParse.fetchedMails(responses, bodyLimit: 6_000).isEmpty { complete += 1 }
            // The raw bytes cut anywhere, parsed as if they were a whole response.
            _ = IMAPParse.fetchedMails([IMAPResponse(raw: piece)], bodyLimit: 6_000)
        }
        #expect(complete == bytes.count - ImapFixture.gmailFetch.utf8.count + 1)
    }
}
