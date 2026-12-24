import Foundation
import Testing
@testable import TheoCore

@Suite("Mail links")
struct MailLinksTests {
    typealias F = MailCoreFixture

    @Test func gmailLinksUseTheMessageIDInHex() {
        let m = F.mail("a", gmailID: 0x18d4_3e4e_053a_5f79)
        #expect(MailLinks.open(m, account: F.gmail)?.absoluteString == "https://mail.google.com/mail/u/alex@example.com/#all/18d43e4e053a5f79")
        #expect(MailLinks.gmailMessage(address: "Alex+Tag@Example.com", gmailMessageID: 255, messageID: nil)?.absoluteString
                == "https://mail.google.com/mail/u/alex+tag@example.com/#all/ff")
    }

    @Test func withoutTheGmailIDTheyFindTheMessageID() {
        let m = F.mail("a", messageID: "CA+x=y/z@mail.example.com")
        #expect(MailLinks.open(m, account: F.gmail)?.absoluteString
                == "https://mail.google.com/mail/u/alex@example.com/#search/rfc822msgid%3ACA%2Bx%3Dy%2Fz%40mail.example.com")
        #expect(MailLinks.gmailMessage(address: "alex@example.com", gmailMessageID: nil, messageID: "<abc@example.org>")?.absoluteString
                == "https://mail.google.com/mail/u/alex@example.com/#search/rfc822msgid%3Aabc%40example.org")
        #expect(MailLinks.gmailMessage(address: "alex@example.com", gmailMessageID: nil, messageID: nil)?.absoluteString
                == "https://mail.google.com/mail/u/alex@example.com/#inbox")
        #expect(MailLinks.gmailMessage(address: " ", gmailMessageID: 1, messageID: nil) == nil)
        #expect(MailLinks.gmailMessage(address: "a b@example.com", gmailMessageID: 1, messageID: nil)?.absoluteString
                == "https://mail.google.com/mail/u/a%20b@example.com/#all/1")
    }

    @Test func otherAccountsOpenTheirWebmail() {
        let m = F.mail("a", account: F.gmx)
        #expect(MailLinks.open(m, account: F.gmx)?.absoluteString == "https://www.gmx.net/")
        var webDe = F.gmx
        webDe.provider = .webDe
        #expect(MailLinks.open(m, account: webDe)?.absoluteString == "https://web.de/")
        #expect(MailLinks.open(m, account: F.own) == nil)
        var own = F.own
        own.webmailURL = " webmail.example.org/inbox "
        #expect(MailLinks.open(m, account: own)?.absoluteString == "https://webmail.example.org/inbox")
        own.webmailURL = "http://mail.example.org"
        #expect(MailLinks.open(m, account: own)?.absoluteString == "http://mail.example.org")
        own.webmailURL = "ftp://files.example.org"
        #expect(MailLinks.open(m, account: own) == nil)
        own.webmailURL = "  "
        #expect(MailLinks.open(m, account: own) == nil)
    }

    @Test func repliesKeepPlusAndAmpersandInTheSubject() {
        let m = F.mail("a", from: "sam@example.org", subject: "Q&A + Plan: 50% done?")
        #expect(MailLinks.gmailReply(m)?.absoluteString == "googlegmail:///co?to=sam%40example.org&subject=Re%3A%20Q%26A%20%2B%20Plan%3A%2050%25%20done%3F")
        #expect(MailLinks.mailtoReply(m)?.absoluteString == "mailto:sam@example.org?subject=Re%3A%20Q%26A%20%2B%20Plan%3A%2050%25%20done%3F")
    }

    @Test func repliesGoToReplyToAndDontStackRe() {
        let m = F.mail("a", from: "calendar@example.com", replyTo: "person@example.com", subject: "Re: Übermorgen")
        #expect(MailLinks.mailtoReply(m)?.absoluteString == "mailto:person@example.com?subject=Re%3A%20%C3%9Cbermorgen")
        #expect(MailLinks.replySubject("AW: Termin") == "AW: Termin")
        #expect(MailLinks.replySubject("RE: x") == "RE: x")
        #expect(MailLinks.replySubject(" Hello ") == "Re: Hello")
        #expect(MailLinks.replySubject("Rechnung") == "Re: Rechnung")
        let blank = F.mail("b", from: "sam@example.org", subject: "  ")
        #expect(MailLinks.mailtoReply(blank)?.absoluteString == "mailto:sam@example.org")
        #expect(MailLinks.gmailReply(blank)?.absoluteString == "googlegmail:///co?to=sam%40example.org")
    }

    @Test func noSenderNoReply() {
        let m = MailMessage(key: "k", accountID: "acc-g", date: F.now, receivedAt: "alex@example.com")
        #expect(MailLinks.mailtoReply(m) == nil)
        #expect(MailLinks.gmailReply(m) == nil)
    }
}
