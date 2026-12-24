import Foundation
import Testing
@testable import TheoCore

@Suite("MIME headers")
struct MIMEHeaderTests {
    private func utc(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    @Test func headerFieldsAreUnfolded() {
        let block = "Subject: Ein langer\r\n Betreff\r\nTo: a@example.com,\r\n\tb@example.com\r\nX-Empty:\r\n"
            + "no colon here\r\nFrom:alex@example.com\r\n\r\nBody: not a header\r\n"
        let fields = MIME.headerFields(ImapFixture.data(block))
        #expect(fields.map(\.0) == ["Subject", "To", "X-Empty", "From"])
        #expect(fields[0].1 == "Ein langer Betreff")
        #expect(fields[1].1 == "a@example.com,\tb@example.com")
        #expect(fields[2].1 == "")
        #expect(fields[3].1 == "alex@example.com")
        #expect(MIME.field("SUBJECT", in: fields) == "Ein langer Betreff")
        #expect(MIME.field("cc", in: fields) == nil)
        #expect(MIME.fields("to", in: [("To", "a"), ("Cc", "b"), ("TO", "c")]) == ["a", "c"])
    }

    @Test func rawEightBitHeaders() {
        // UTF-8 as RFC 6532 allows, and Latin-1 bytes from a sloppy sender.
        let utf8 = MIME.headerFields(Data("Subject: Grüße\r\n\r\n".utf8))
        #expect(utf8.first?.1 == "Grüße")
        let latin1 = MIME.headerFields(Data([0x53, 0x3A, 0x20, 0x47, 0x72, 0xFC, 0xDF, 0x65, 0x0D, 0x0A]))
        #expect(latin1.first?.1 == "Grüße")
    }

    @Test func eightBitIsReadLineByLine() {
        // A stray Latin-1 field doesn't spoil the UTF-8 of the others.
        var block = Array("Subject: Grüße aus Wien\r\nX-Tag: ".utf8)
        block += [0x47, 0x72, 0xFC, 0xDF, 0x65]
        block += Array("\r\nFrom: alex@example.com\r\n\r\n".utf8)
        let fields = MIME.headerFields(Data(block))
        #expect(fields.map(\.1) == ["Grüße aus Wien", "Grüße", "alex@example.com"])
        // Old Mac line ends (a lone CR) still separate the fields.
        #expect(MIME.headerFields(Data("A: 1\rB: 2\r\r".utf8)).map(\.0) == ["A", "B"])
    }

    @Test func encodedWords() {
        #expect(MIME.decodeHeader("=?UTF-8?B?SGFsbG8gV2VsdA==?=") == "Hallo Welt")
        #expect(MIME.decodeHeader("=?utf-8?b?SGFsbG8?=") == "Hallo")
        #expect(MIME.decodeHeader("=?utf-8?q?Gr=C3=BC=C3=9Fe_aus_Wien?=") == "Grüße aus Wien")
        #expect(MIME.decodeHeader("=?UTF-8?Q?gr=c3=bc=c3=9fe?=") == "grüße")
        #expect(MIME.decodeHeader("=?ISO-8859-1?Q?Pr=FCfung?=") == "Prüfung")
        #expect(MIME.decodeHeader("=?windows-1252?Q?=84Hallo=93?=") == "„Hallo“")
        #expect(MIME.decodeHeader("=?iso-8859-15?q?Preis_5_=A4?=") == "Preis 5 €")
        #expect(MIME.decodeHeader("=?UTF-8*de?Q?Hallo?=") == "Hallo")
        #expect(MIME.decodeHeader("=?x-unknown?Q?abc?=") == "abc")
        #expect(MIME.decodeHeader("Plain text stays") == "Plain text stays")
        #expect(MIME.decodeHeader("") == "")
    }

    @Test func spaceBetweenWords() {
        // Between two encoded words it is dropped; next to plain text it stays.
        #expect(MIME.decodeHeader("=?UTF-8?Q?a?= =?UTF-8?Q?b?=") == "ab")
        #expect(MIME.decodeHeader("=?UTF-8?Q?a?=  \t =?ISO-8859-1?Q?b?=") == "ab")
        #expect(MIME.decodeHeader("=?UTF-8?Q?a_?= =?UTF-8?Q?b?=") == "a b")
        #expect(MIME.decodeHeader("Re: =?ISO-8859-1?Q?Pr=FCfung?= morgen") == "Re: Prüfung morgen")
        #expect(MIME.decodeHeader("=?UTF-8?Q?Pr=C3=BCfung?=, morgen") == "Prüfung, morgen")
        #expect(MIME.decodeHeader("=?UTF-8?Q?a?=\r\n =?UTF-8?Q?b?=") == "ab")
        #expect(MIME.decodeHeader("Ein langer\r\n\tBetreff") == "Ein langer Betreff")
    }

    @Test func aCharacterSplitAcrossWords() {
        // "ü" is C3 BC; the sender put the two bytes in two words.
        #expect(MIME.decodeHeader("=?UTF-8?Q?Gr=C3?= =?UTF-8?Q?=BC=C3=9Fe?=") == "Grüße")
        #expect(MIME.decodeHeader("=?UTF-8?B?R3LD?= =?UTF-8?B?vMOfZQ==?=") == "Grüße")
    }

    @Test func malformedWordsStayAsWritten() {
        #expect(MIME.decodeHeader("=?UTF-8?X?abc?=") == "=?UTF-8?X?abc?=")
        #expect(MIME.decodeHeader("=?UTF-8?Q?abc") == "=?UTF-8?Q?abc")
        #expect(MIME.decodeHeader("a =? b") == "a =? b")
        #expect(MIME.decodeHeader("=??Q?abc?=") == "=??Q?abc?=")
        #expect(MIME.decodeHeader("100% =?") == "100% =?")
    }

    @Test func addressLists() {
        #expect(MIME.addresses("Alex Example <Alex@Example.com>") == [MailAddress(name: "Alex Example", address: "alex@example.com")])
        #expect(MIME.addresses("\"Example, Bea\" <bea@example.net>, carl@example.org") == [
            MailAddress(name: "Example, Bea", address: "bea@example.net"),
            MailAddress(address: "carl@example.org")
        ])
        #expect(MIME.addresses("carl@example.org (Carl Example)") == [MailAddress(name: "Carl Example", address: "carl@example.org")])
        #expect(MIME.addresses("<dana@example.com>") == [MailAddress(address: "dana@example.com")])
        #expect(MIME.addresses("Alex (Büro) <alex@example.com>") == [MailAddress(name: "Alex", address: "alex@example.com")])
        #expect(MIME.addresses("\"Alex \\\"AJ\\\" Example\" <aj@example.com>") == [MailAddress(name: "Alex \"AJ\" Example", address: "aj@example.com")])
        #expect(MIME.addresses("Alex Example\r\n <alex@example.com>") == [MailAddress(name: "Alex Example", address: "alex@example.com")])
    }

    @Test func groupsAndEmptyLists() {
        #expect(MIME.addresses("undisclosed-recipients:;") == [])
        #expect(MIME.addresses("") == [])
        #expect(MIME.addresses("Alex Example") == [])
        #expect(MIME.addresses("<>") == [])
        #expect(MIME.addresses("Team: dana@example.com, Eli <eli@example.com>;, fynn@example.com") == [
            MailAddress(address: "dana@example.com"),
            MailAddress(name: "Eli", address: "eli@example.com"),
            MailAddress(address: "fynn@example.com")
        ])
        #expect(MIME.addresses("Leer:;, gil@example.com") == [MailAddress(address: "gil@example.com")])
    }

    @Test func encodedAndSloppyNames() {
        #expect(MIME.addresses("=?UTF-8?Q?J=C3=B6rg_Beispiel?= <joerg@example.org>") == [MailAddress(name: "Jörg Beispiel", address: "joerg@example.org")])
        #expect(MIME.addresses("\"=?UTF-8?B?SsO2cmc=?=\" <joerg@example.org>") == [MailAddress(name: "Jörg", address: "joerg@example.org")])
        // An encoded name with a comma inside doesn't split the list.
        #expect(MIME.addresses("=?UTF-8?Q?Beispiel=2C_J=C3=B6rg?= <joerg@example.org>, hana@example.com").count == 2)
        #expect(MIME.addresses("Example, Alex <alex@example.com>") == [MailAddress(name: "Example, Alex", address: "alex@example.com")])
        #expect(MIME.addresses("'Alex Example' <alex@example.com>") == [MailAddress(name: "Alex Example", address: "alex@example.com")])
        #expect(MIME.addresses("\"alex@example.com\" <alex@example.com>") == [MailAddress(address: "alex@example.com")])
        #expect(MIME.addresses("<mailto:Alex@example.com>") == [MailAddress(address: "alex@example.com")])
        #expect(MIME.addresses("<@relay.example.net:ines@example.com>") == [MailAddress(address: "ines@example.com")])
    }

    @Test func namesInFrontOfABareAddress() {
        // Without angle brackets the whole address is the address, the words before it the name.
        #expect(MIME.addresses("Alex Example alex@example.com") == [MailAddress(name: "Alex Example", address: "alex@example.com")])
        #expect(MIME.addresses("\"Alex\" alex@example.com, bo@example.org") == [
            MailAddress(name: "Alex", address: "alex@example.com"),
            MailAddress(address: "bo@example.org")
        ])
        // An address split around its "@" is joined, as before.
        #expect(MIME.addresses("\"alex.example\"@example.com") == [MailAddress(address: "\"alex.example\"@example.com")])
        #expect(MIME.addresses("alex @ example.com") == [MailAddress(address: "alex@example.com")])
    }

    @Test func standardDates() {
        let expected = utc("2026-12-17T09:42:00Z")
        #expect(MIME.date("Thu, 17 Dec 2026 10:42:00 +0100") == expected)
        #expect(MIME.date("17 Dec 2026 10:42:00 +0100") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 10:42 +0100") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 10:42:00 +0100 (CET)") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 10:42:00 CET") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 09:42:00 GMT") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 09:42:00 UT") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 09:42:00") == expected)
        #expect(MIME.date("Thursday, 17 December 2026 10:42:00 +0100") == expected)
        #expect(MIME.date("Thu,17 Dec 2026 10:42:00 +01:00") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 10:42:00.250 +0100") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 04:42:00 -0500") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 01:42:00 PST") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 11:42:00 CEST") == expected)
    }

    @Test func sloppyDates() {
        let expected = utc("2026-12-17T09:42:00Z")
        #expect(MIME.date("Thu, 17 Dec 26 04:42:00 -0500") == expected)
        #expect(MIME.date("Thu Dec 17 09:42:00 2026") == expected)
        #expect(MIME.date("17-Dec-2026 10:42:00 +0100") == expected)
        #expect(MIME.date("Do, 17 Dez. 2026 10:42:00 +0100") == expected)
        #expect(MIME.date("2026-12-17 09:42:00") == expected)
        #expect(MIME.date("2026-12-17T04:42:00-05:00") == expected)
        #expect(MIME.date("2026-12-17T09:42:00Z") == expected)
        #expect(MIME.date("Thu, 17 Dec 2026 10:42:00+0100") == expected)
        #expect(MIME.date(" 7-Mar-2027 08:00:00 +0000") == utc("2027-03-07T08:00:00Z"))
        #expect(MIME.date("1 Jan 99 00:00:00 +0000") == utc("1999-01-01T00:00:00Z"))
        #expect(MIME.date("29 Feb 2028 12:00:00 +0000") == utc("2028-02-29T12:00:00Z"))
        #expect(MIME.date("Fri, 31 Dec 2027 23:59:60 +0000") == utc("2027-12-31T23:59:59Z"))
        #expect(MIME.date("Do, 17. Dezember 2026 um 10:42 MEZ") == expected)
    }

    @Test func twelveHourTimes() {
        #expect(MIME.date("Thu, 17 Dec 2026 09:42:00 PM +0000") == utc("2026-12-17T21:42:00Z"))
        #expect(MIME.date("Thu, 17 Dec 2026 9:42pm +0000") == utc("2026-12-17T21:42:00Z"))
        #expect(MIME.date("Thu, 17 Dec 2026 12:05 AM +0000") == utc("2026-12-17T00:05:00Z"))
        #expect(MIME.date("Dec 17, 2026 12:30 p.m.") == utc("2026-12-17T12:30:00Z"))
        // A 24-hour time ignores a stray "am" (German "am" before a day name, say).
        #expect(MIME.date("17 Dec 2026 14:00 am +0000") == utc("2026-12-17T14:00:00Z"))
    }

    @Test func impossibleDates() {
        #expect(MIME.date("") == nil)
        #expect(MIME.date("gestern") == nil)
        #expect(MIME.date("Thu, 17 2026 10:42:00 +0100") == nil)
        #expect(MIME.date("31 Feb 2026 10:00:00 +0000") == nil)
        #expect(MIME.date("29 Feb 2027 10:00:00 +0000") == nil)
        #expect(MIME.date("17 Dec 2026 25:00:00 +0000") == nil)
        #expect(MIME.date("17 Dec 2026 10:61:00 +0000") == nil)
        #expect(MIME.date("2026-13-17 10:00:00") == nil)
        // Numbers too large for a date don't overflow anything.
        #expect(MIME.date("17 Dec 99999999999999999 10:00:00 +0000") == nil)
        #expect(MIME.date("17 Dec 2026 99999999999999999:00:00 +0000") == nil)
        #expect(MIME.date("9999999999999-12-17 10:00:00") == nil)
    }
}
