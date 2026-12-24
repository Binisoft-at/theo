import Foundation
@testable import TheoCore

/// Made-up server traffic and mails for the IMAP and MIME tests. Every person, address and text
/// here is invented (example.com, example.org, example.net).
enum ImapFixture {
    static func data(_ text: String) -> Data { Data(text.utf8) }

    /// An IMAP literal: "{n}\r\n" and the text, n counted in UTF-8 bytes.
    static func literal(_ text: String) -> String { "{\(text.utf8.count)}\r\n" + text }

    static func responses(_ text: String) -> [IMAPResponse] { IMAPReader.responses(in: data(text)) }

    static let headerSection = "BODY[HEADER.FIELDS (FROM TO CC REPLY-TO SUBJECT DATE MESSAGE-ID LIST-ID "
        + "LIST-UNSUBSCRIBE PRECEDENCE AUTO-SUBMITTED DELIVERED-TO X-ORIGINAL-TO CONTENT-TYPE CONTENT-TRANSFER-ENCODING)]"

    /// One FETCH response with the header fields and the body as literals.
    static func fetch(sequence: Int, items: String, header: String, body: String, extra: String = "") -> String {
        "* \(sequence) FETCH (\(items) \(headerSection) \(literal(header)) BODY[TEXT]<0> \(literal(body))\(extra))\r\n"
    }

    // MARK: Gmail: a tutoring request, quoted-printable UTF-8, Gmail's IDs

    static let gmailHeader = """
        Delivered-To: tutor@example.com\r
        Date: Thu, 17 Dec 2026 09:15:02 +0100\r
        From: =?UTF-8?Q?J=C3=B6rg_Beispiel?= <Joerg@Example.org>\r
        To: Tutor Example <tutor@example.com>,\r
         "Example, Bea" <bea@example.net>\r
        Cc: undisclosed-recipients:;\r
        Subject: =?UTF-8?B?TmFjaGhpbGZlIGFtIEZyZWl0YWc=?=\r
        Message-ID: <CAF1234.5678@mail.example.org>\r
        Content-Type: text/plain; charset="UTF-8"\r
        Content-Transfer-Encoding: quoted-printable\r
        \r

        """

    static let gmailBody = """
        Hallo,\r
        \r
        k=C3=B6nnen wir die Stunde am Freitag auf 16 Uhr verschieben? Bitte gib mir bis Mittwo=\r
        ch Bescheid.\r
        \r
        Viele Gr=C3=BC=C3=9Fe\r
        J=C3=B6rg\r
        \r
        Am 15.12.2026 um 10:00 schrieb Tutor Example <tutor@example.com>:\r
        > Passt dir Freitag um 15 Uhr?\r
        > Tutor\r

        """

    static let gmailText = """
        Hallo,

        können wir die Stunde am Freitag auf 16 Uhr verschieben? Bitte gib mir bis Mittwoch Bescheid.

        Viele Grüße
        Jörg
        """

    static let gmailFetch = fetch(
        sequence: 12,
        items: "X-GM-THRID 1790000000000000001 X-GM-MSGID 1790000000000000123 UID 4821 FLAGS (\\Seen $Important) "
            + "INTERNALDATE \"17-Dec-2026 08:15:05 +0000\" RFC822.SIZE 5123",
        header: gmailHeader,
        body: gmailBody)

    // MARK: GMX: a library reminder, multipart/alternative, quoted-printable ISO-8859-1

    static let gmxHeader = """
        Date: Wed, 16 Dec 2026 18:03 +0100\r
        From: "Stadtbibliothek Beispielstadt" <info@bibliothek.example.org>\r
        To: alex.example@example.net\r
        Reply-To: ausleihe@bibliothek.example.org\r
        Subject: =?ISO-8859-1?Q?Erinnerung:_R=FCckgabe_bis_Montag?=\r
        Message-ID: <20261216180300.ABC123@bibliothek.example.org>\r
        Auto-Submitted: auto-generated\r
        Content-Type: multipart/alternative;\r
         boundary="----=_Part_4711_1234.567"\r
        \r

        """

    static let gmxBody = """
        This is a multi-part message in MIME format.\r
        \r
        ------=_Part_4711_1234.567\r
        Content-Type: text/plain; charset=ISO-8859-1\r
        Content-Transfer-Encoding: quoted-printable\r
        \r
        Guten Tag,\r
        \r
        die ausgeliehenen B=FCcher m=FCssen bis Montag, 21.12., zur=FCckgegeben werden.=\r
         Bitte denken Sie daran.\r
        \r
        \r
        \r
        Mit freundlichen Gr=FC=DFen\r
        Ihre Stadtbibliothek\r
        ------=_Part_4711_1234.567\r
        Content-Type: text/html; charset=ISO-8859-1\r
        Content-Transfer-Encoding: quoted-printable\r
        \r
        <html><body><p>Guten Tag,</p><p>HTML-Fassung</p></body></html>\r
        ------=_Part_4711_1234.567--\r

        """

    static let gmxText = """
        Guten Tag,

        die ausgeliehenen Bücher müssen bis Montag, 21.12., zurückgegeben werden. Bitte denken Sie daran.

        Mit freundlichen Grüßen
        Ihre Stadtbibliothek
        """

    // MARK: A newsletter: HTML only, List-Unsubscribe, raw UTF-8

    static let newsletterHeader = """
        From: Beispiel Shop <newsletter@shop.example.com>\r
        To: alex@example.com\r
        Subject: Unsere Angebote der Woche\r
        Date: Tue, 15 Dec 2026 07:30:00 GMT\r
        List-Id: Beispiel Shop News <News.Shop.Example.com>\r
        List-Unsubscribe: <https://shop.example.com/unsubscribe?id=123>,\r
         <mailto:unsubscribe@shop.example.com>\r
        Message-ID: <news-2026-51@shop.example.com>\r
        Content-Type: text/html; charset=utf-8\r
        Content-Transfer-Encoding: 8bit\r
        \r

        """

    static let newsletterBody = """
        <!DOCTYPE html>
        <html><head><title>Angebote</title><style>p { color: red; } .x > a { }</style></head>
        <BODY>
        <!--[if mso]><table><tr><td>Nur f&uuml;r Outlook</td></tr></table><![endif]-->
        <h1>Angebote   der
        Woche</h1>
        <p>Hallo Alex,<br>diese Woche gibt es K&auml;se &amp; Brot f&uuml;r 5&nbsp;&euro;.</p>
        <ul><li>Gr&ouml;&szlig;e M</li><li>Farbe: &#x201E;Blau&#8220;</li></ul>
        <table><tr><td>Preis</td><td>9,99&nbsp;&euro;</td></tr><tr><td>Versand</td><td>gratis</td></tr></table>
        <p><a href="https://shop.example.com/abmelden?a=1&amp;b=2" title="Abmelden > hier">Abmelden</a></p>
        <script>var x = "<p>nicht zeigen</p>";</script>
        </BODY></html>
        """

    static let newsletterText = """
        Angebote der Woche

        Hallo Alex,
        diese Woche gibt es Käse & Brot für 5 €.

        • Größe M
        • Farbe: „Blau“
        Preis 9,99 €
        Versand gratis

        Abmelden
        """

    // MARK: A thank-you note in base64 UTF-8, cut off by the fetch's byte limit

    /// The full base64 of a German note (no line breaks).
    static let noteBase64 = "TGllYmUgQWxleCwKCnZpZWxlbiBEYW5rIGbDvHIgZGllIHNjaMO2bmUgU3R1bmRlLiBEaWUgw5xi"
        + "dW5nZW4gZsO8ciBuw6RjaHN0ZSBXb2NoZTogQnLDvGNoZSBrw7xyemVuLCBQcm96ZW50cmVjaG51"
        + "bmcgdW5kIEdsZWljaHVuZ2VuLiBHcsO8w59lIGF1cyBXaWVuIQo="

    /// The note cut after 117 base64 characters, with a line break after 76 as mailers write it:
    /// the last whole group ends inside "ü", and one character of the next group is left over.
    static let cutBase64Body: String = {
        let cut = noteBase64.prefix(117)
        return String(cut.prefix(76)) + "\r\n" + String(cut.dropFirst(76))
    }()

    static let cutBase64Text = "Liebe Alex,\n\nvielen Dank für die schöne Stunde. Die Übungen für nächste Woche: Br"
}
