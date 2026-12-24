import Foundation
import Testing
@testable import TheoCore

@Suite("IMAP commands")
struct IMAPCommandsTests {
    @Test func simpleCommands() {
        #expect(IMAPCommands.capability(tag: "a1") == "a1 CAPABILITY\r\n")
        #expect(IMAPCommands.examineInbox(tag: "a3") == "a3 EXAMINE \"INBOX\"\r\n")
        #expect(IMAPCommands.logout(tag: "a9") == "a9 LOGOUT\r\n")
        #expect(IMAPCommands.authenticatePlainStart(tag: "a2") == "a2 AUTHENTICATE PLAIN\r\n")
    }

    @Test func loginQuotesItsValues() {
        #expect(IMAPCommands.login(tag: "a2", user: "alex@example.com", password: "geheim")
                == "a2 LOGIN \"alex@example.com\" \"geheim\"\r\n")
        #expect(IMAPCommands.login(tag: "a2", user: "alex@example.com", password: "pa\"ss\\word 1")
                == "a2 LOGIN \"alex@example.com\" \"pa\\\"ss\\\\word 1\"\r\n")
        #expect(IMAPCommands.login(tag: "a2", user: "", password: "")
                == "a2 LOGIN \"\" \"\"\r\n")
    }

    @Test func loginRefusesWhatOnlyALiteralCouldCarry() {
        #expect(IMAPCommands.login(tag: "a2", user: "alex@example.com", password: "pässwort") == nil)
        #expect(IMAPCommands.login(tag: "a2", user: "alex@example.com", password: "line\nbreak") == nil)
        #expect(IMAPCommands.login(tag: "a2", user: "alex@example.com", password: "car\rriage") == nil)
        #expect(IMAPCommands.login(tag: "a2", user: "al\u{0}ex", password: "x") == nil)
        #expect(IMAPCommands.login(tag: "a2", user: "jörg@example.org", password: "x") == nil)
        #expect(IMAPCommands.quoted("Grüße") == nil)
        #expect(IMAPCommands.quoted("tab\tis fine") == "\"tab\tis fine\"")
    }

    @Test func authenticatePlainSendsBase64() {
        #expect(IMAPCommands.authenticatePlain(tag: "a2", user: "alex@example.com", password: "geheim")
                == "a2 AUTHENTICATE PLAIN AGFsZXhAZXhhbXBsZS5jb20AZ2VoZWlt\r\n")
        #expect(IMAPCommands.plainCredentials(user: "alex@example.com", password: "geheim")
                == "AGFsZXhAZXhhbXBsZS5jb20AZ2VoZWlt\r\n")
        // Non-ASCII passwords go as UTF-8.
        #expect(IMAPCommands.plainCredentials(user: "alex@example.com", password: "pässwört")
                == "AGFsZXhAZXhhbXBsZS5jb20AcMOkc3N3w7ZydA==\r\n")
        let line = IMAPCommands.plainCredentials(user: "alex@example.com", password: "pässwört")
        let decoded = Data(base64Encoded: line.trimmingCharacters(in: .newlines))
        #expect(decoded == Data([0] + Array("alex@example.com".utf8) + [0] + Array("pässwört".utf8)))
    }

    @Test func uidSetsAreCompact() {
        #expect(IMAPCommands.uidSet([9, 1, 2, 3, 7, 10, 11, 12, 3]) == "1:3,7,9:12")
        #expect(IMAPCommands.uidSet([5]) == "5")
        #expect(IMAPCommands.uidSet([4, 6]) == "4,6")
        #expect(IMAPCommands.uidSet([0, 4, 5]) == "4:5")
        #expect(IMAPCommands.uidSet([]) == "")
        #expect(IMAPCommands.uidSet([UInt32.max, UInt32.max - 1]) == "4294967294:4294967295")
    }

    private func calendar(_ zone: String, _ identifier: Calendar.Identifier = .gregorian, locale: String = "de_AT") -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.locale = Locale(identifier: locale)
        return calendar
    }

    @Test func searchDatesUseTheCalendarsDay() {
        // 2026-12-17 06:00 UTC: already the 17th in Vienna, still the 16th in Honolulu.
        let date = Date(timeIntervalSince1970: 1_797_487_200)
        #expect(IMAPCommands.uidSearchSince(tag: "a4", date: date, calendar: calendar("Europe/Vienna"))
                == "a4 UID SEARCH SINCE 17-Dec-2026\r\n")
        #expect(IMAPCommands.uidSearchSince(tag: "a4", date: date, calendar: calendar("Pacific/Honolulu"))
                == "a4 UID SEARCH SINCE 16-Dec-2026\r\n")
    }

    @Test func searchDatesHaveEnglishMonthsAndNoLeadingZero() {
        let vienna = calendar("Europe/Vienna")
        var expected: [String] = []
        var found: [String] = []
        for month in 1...12 {
            let date = vienna.date(from: DateComponents(year: 2027, month: month, day: 3, hour: 12))!
            found.append(IMAPCommands.searchDate(date, calendar: vienna))
            expected.append("3-\(IMAPCommands.monthNames[month - 1])-2027")
        }
        #expect(found == expected)
        #expect(found[2] == "3-Mar-2027")
        #expect(found[4] == "3-May-2027")
        #expect(found[9] == "3-Oct-2027")
        #expect(found[11] == "3-Dec-2027")
    }

    @Test func searchDatesAreGregorianInAnyCalendar() {
        let date = Date(timeIntervalSince1970: 1_797_487_200)
        let buddhist = calendar("Europe/Vienna", .buddhist, locale: "th_TH")
        #expect(IMAPCommands.searchDate(date, calendar: buddhist) == "17-Dec-2026")
    }

    @Test func fetchAsksForExactlyWhatTheoReads() {
        let plain = IMAPCommands.uidFetch(tag: "a5", uids: [3, 1, 2, 9], gmail: false, bodyBytes: 20_000)
        #expect(plain == "a5 UID FETCH 1:3,9 (UID FLAGS INTERNALDATE RFC822.SIZE BODY.PEEK[HEADER.FIELDS (FROM TO CC "
                + "REPLY-TO SUBJECT DATE MESSAGE-ID LIST-ID LIST-UNSUBSCRIBE PRECEDENCE AUTO-SUBMITTED DELIVERED-TO "
                + "X-ORIGINAL-TO CONTENT-TYPE CONTENT-TRANSFER-ENCODING)] BODY.PEEK[TEXT]<0.20000>)\r\n")
        let gmail = IMAPCommands.uidFetch(tag: "a5", uids: [42], gmail: true, bodyBytes: 20_000)
        #expect(gmail.hasPrefix("a5 UID FETCH 42 (UID FLAGS "))
        #expect(gmail.hasSuffix("BODY.PEEK[TEXT]<0.20000> X-GM-MSGID X-GM-THRID)\r\n"))
        let whole = IMAPCommands.uidFetch(tag: "a5", uids: [42], gmail: false, bodyBytes: 0)
        #expect(whole.hasSuffix(" BODY.PEEK[TEXT])\r\n"))
        // Read-only: every body part is a PEEK.
        #expect(!plain.replacingOccurrences(of: "BODY.PEEK[", with: "").contains("BODY["))
    }
}
