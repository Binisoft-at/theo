import Foundation
import Testing
@testable import TheoCore

/// Builds made-up bodies for the MIME body tests.
enum MimeBodyFixture {
    static func headers(_ contentType: String?, _ encoding: String? = nil) -> [(String, String)] {
        var fields: [(String, String)] = []
        if let contentType { fields.append(("Content-Type", contentType)) }
        if let encoding { fields.append(("Content-Transfer-Encoding", encoding)) }
        return fields
    }

    static func text(_ body: String, type: String? = "text/plain; charset=utf-8", encoding: String? = nil, limit: Int = 6_000) -> String {
        MIME.bodyText(headers: headers(type, encoding), body: Data(body.utf8), limit: limit)
    }

    static func bytes(_ body: [UInt8], type: String?, encoding: String? = nil) -> String {
        MIME.bodyText(headers: headers(type, encoding), body: Data(body), limit: 6_000)
    }
}

@Suite("MIME bodies")
struct MIMEBodyTests {
    // MARK: Transfer encodings

    @Test func quotedPrintable() {
        let decoded = MIME.quotedPrintableDecode(Array("Gr=C3=BC=c3=9Fe, so=  \r\nft=\n break =3D ok =G1 =\r\n".utf8)[...])
        #expect(String(decoding: decoded, as: UTF8.self) == "Grüße, soft break = ok =G1 ")
        // Cut off in the middle of "=XX" or right after "=".
        #expect(MIME.quotedPrintableDecode(Array("abc=C".utf8)[...]) == Array("abc".utf8))
        #expect(MIME.quotedPrintableDecode(Array("abc=".utf8)[...]) == Array("abc".utf8))
        #expect(MIME.quotedPrintableDecode(Array("abc= ".utf8)[...]) == Array("abc".utf8))
        #expect(MIME.quotedPrintableDecode(Array("a=x".utf8)[...]) == Array("a=x".utf8))
    }

    @Test func base64() {
        #expect(MIME.base64Decode(Array("SGFs\r\nbG8g\n V2Vs dA==".utf8)) == Array("Hallo Welt".utf8))
        // A cut-off tail is dropped; with `completingTail` it is decoded as if padded.
        #expect(MIME.base64Decode(Array("SGFsbG8".utf8)) == Array("Hal".utf8))
        #expect(MIME.base64Decode(Array("SGFsbG8".utf8), completingTail: true) == Array("Hallo".utf8))
        // Pieces glued together, each with its padding.
        #expect(MIME.base64Decode(Array("SGk=SGk=".utf8)) == Array("HiHi".utf8))
        #expect(MIME.base64Decode(Array("".utf8)).isEmpty)
        #expect(MIME.base64Decode(Array("!!!!".utf8)).isEmpty)
    }

    @Test func cutBase64InAMultiByteCharacter() {
        let text = MimeBodyFixture.text(ImapFixture.cutBase64Body, encoding: "base64")
        #expect(text == ImapFixture.cutBase64Text)
        let whole = MimeBodyFixture.text(ImapFixture.noteBase64, encoding: "BASE64")
        #expect(whole.hasSuffix("Grüße aus Wien!"))
    }

    // MARK: Charsets

    @Test func charsets() {
        let latin1: [UInt8] = [0x47, 0x72, 0xFC, 0xDF, 0x65, 0x20, 0x80]
        #expect(MIME.decode(Data(latin1), charset: "ISO-8859-1") == "Grüße €")
        #expect(MIME.decode(Data(latin1), charset: "latin1") == "Grüße €")
        #expect(MIME.decode(Data([0x84, 0x48, 0x93, 0x96, 0x99]), charset: "windows-1252") == "„H“–™")
        #expect(MIME.decode(Data([0x84, 0x48, 0x93]), charset: "\"cp1252\"") == "„H“")
        #expect(MIME.decode(Data([0xA4, 0xBD, 0xA6, 0xE4]), charset: "iso-8859-15") == "€œŠä")
        #expect(MIME.decode(Data([0xA4, 0xE4]), charset: "ISO_8859-1") == "¤ä")
        #expect(MIME.decode(Data("Grüße".utf8), charset: "UTF-8") == "Grüße")
        #expect(MIME.decode(Data("Grüße".utf8), charset: "utf8") == "Grüße")
        // US-ASCII or none with 8-bit bytes: UTF-8 when it is valid UTF-8, else Windows-1252.
        #expect(MIME.decode(Data("Grüße".utf8), charset: "us-ascii") == "Grüße")
        #expect(MIME.decode(Data(latin1), charset: "us-ascii") == "Grüße €")
        #expect(MIME.decode(Data(latin1), charset: nil) == "Grüße €")
        // Unknown charsets: UTF-8 with invalid bytes replaced.
        #expect(MIME.decode(Data("plain".utf8), charset: "koi8-r") == "plain")
        #expect(MIME.decode(Data([0x61, 0xFF, 0x62]), charset: "x-mystery") == "a\u{FFFD}b")
        // A character cut off at the end is dropped, not replaced.
        #expect(MIME.decode(Data([0x47, 0x72, 0xC3]), charset: "utf-8") == "Gr")
        #expect(MIME.decode(Data([0x61, 0xE2, 0x82]), charset: "utf-8") == "a")
        #expect(MIME.decode(Data([0x61, 0xF0, 0x9F, 0x98]), charset: "utf-8") == "a")
        #expect(MIME.decode(Data([0x61, 0xF0, 0x9F, 0x98, 0x80]), charset: "utf-8") == "a😀")
        #expect(MIME.decode(Data(), charset: "utf-8") == "")
    }

    @Test func otherLatinCharsetsKeepGermanLetters() {
        // ISO-8859-2, Windows-1250 and their kin have ä, ö, ü and ß at Latin-1's bytes.
        let latin: [UInt8] = [0x47, 0x72, 0xFC, 0xDF, 0x65]
        #expect(MIME.decode(Data(latin), charset: "iso-8859-2") == "Grüße")
        #expect(MIME.decode(Data(latin), charset: "Windows-1250") == "Grüße")
        #expect(MIME.decode(Data(latin), charset: "latin2") == "Grüße")
        // Mislabelled UTF-8 still reads as UTF-8.
        #expect(MIME.decode(Data("Grüße".utf8), charset: "iso-8859-2") == "Grüße")
    }

    @Test func aQuotedTransferEncodingName() {
        #expect(MimeBodyFixture.text("SGFsbG8=", encoding: "\"base64\"") == "Hallo")
        #expect(MimeBodyFixture.text("Gr=C3=BC=C3=9Fe", encoding: " 'Quoted-Printable' ") == "Grüße")
    }

    // MARK: Structure

    @Test func plainTextWithFormatFlowed() {
        let body = "Das ist ein langer \r\nSatz, der weitergeht.\r\n Leerzeichen vorne\r\n-- \r\nAlex\r\n"
        let text = MimeBodyFixture.text(body, type: "text/plain; charset=utf-8; format=flowed")
        #expect(text == "Das ist ein langer Satz, der weitergeht.\nLeerzeichen vorne\n--\nAlex")
        let deleting = MimeBodyFixture.text("zusammen\r\ngeschrieben \r\nWort\r\n", type: "text/plain; format=flowed; delsp=yes")
        #expect(deleting == "zusammen\ngeschriebenWort")
    }

    @Test func flowedTextKeepsItsQuoteDepth() {
        // Lines only flow into lines of the same quote depth, so a quote stays a quote.
        let reply = "Antwort hier \r\n> Zitat eins \r\n> Zitat zwei\r\n"
        #expect(MimeBodyFixture.text(reply, type: "text/plain; format=flowed") == "Antwort hier")
        let between = "> Frage \r\n> weiter\r\nAntwort\r\n"
        #expect(MimeBodyFixture.text(between, type: "text/plain; format=flowed") == "> Frage weiter\nAntwort")
        let nested = ">> alt \r\n>> noch\r\n> neu\r\nText\r\n"
        #expect(MimeBodyFixture.text(nested, type: "text/plain; format=flowed") == ">> alt noch\n> neu\nText")
        // The signature separator ends a flowed paragraph.
        #expect(MimeBodyFixture.text("Gruß \r\n-- \r\nAlex\r\n", type: "text/plain; format=flowed") == "Gruß\n--\nAlex")
    }

    @Test func noContentTypeIsPlainText() {
        #expect(MimeBodyFixture.text("Hallo  Welt  \r\n\r\n\r\n\r\n  zweite Zeile", type: nil) == "Hallo Welt\n\nzweite Zeile")
        #expect(MimeBodyFixture.bytes([0x47, 0x72, 0xFC, 0xDF, 0x65], type: nil) == "Grüße")
        #expect(MimeBodyFixture.text("", type: nil) == "")
    }

    @Test func otherTypesGiveNoText() {
        #expect(MimeBodyFixture.text("BEGIN:VCALENDAR\r\nEND:VCALENDAR\r\n", type: "text/calendar") == "")
        #expect(MimeBodyFixture.text("iVBORw0KGgo=", type: "image/png", encoding: "base64") == "")
    }

    @Test func nestedMultipart() {
        let body = """
            --outer\r
            Content-Type: multipart/alternative; boundary="outer-alt"\r
            \r
            --outer-alt\r
            Content-Type: text/plain; charset=utf-8\r
            Content-Transfer-Encoding: base64\r
            \r
            SGFsbG8gQWxleCwgYW5iZWkgZGllIFJlY2hudW5nLg==\r
            --outer-alt\r
            Content-Type: multipart/related; boundary=rel\r
            \r
            --rel\r
            Content-Type: text/html\r
            \r
            <p>HTML-Fassung</p>\r
            --rel\r
            Content-Type: image/png\r
            \r
            iVBORw0KGgo=\r
            --rel--\r
            --outer-alt--\r
            --outer\r
            Content-Type: text/plain; name="rechnung.txt"\r
            Content-Disposition: attachment; filename="rechnung.txt"\r
            \r
            Anhang, nicht zeigen\r
            --outer--\r
            Epilog, nicht zeigen\r
            """
        let text = MimeBodyFixture.text(body, type: "multipart/mixed; boundary=outer")
        #expect(text == "Hallo Alex, anbei die Rechnung.")
    }

    @Test func htmlInsideRelatedInsideAlternative() {
        let body = """
            --a\r
            Content-Type: text/plain; charset=utf-8\r
            \r
            \r
            --a\r
            Content-Type: multipart/related; boundary="r"\r
            \r
            --r\r
            Content-Type: text/html; charset=iso-8859-1\r
            Content-Transfer-Encoding: quoted-printable\r
            \r
            <div>Termin am Montag</div><div>Gr=FC=DFe</div>\r
            --r--\r
            --a--\r
            """
        // The plain part is empty, so the HTML is used.
        #expect(MimeBodyFixture.text(body, type: "multipart/alternative; boundary=a") == "Termin am Montag\nGrüße")
    }

    @Test func mixedTakesTheFirstPartWithText() {
        // An HTML body with a list footer as its own text/plain part: the body comes first.
        let body = """
            --m\r
            Content-Type: text/html\r
            \r
            <p>Neue Kursdaten</p>\r
            --m\r
            Content-Type: text/plain\r
            Content-Disposition: inline\r
            \r
            Abmelden: https://list.example.org\r
            --m--\r
            """
        #expect(MimeBodyFixture.text(body, type: "multipart/mixed; boundary=m") == "Neue Kursdaten")
    }

    @Test func boundariesThatStartAlike() {
        let body = """
            --b1\r
            Content-Type: multipart/alternative; boundary=b1-inner\r
            \r
            --b1-inner\r
            Content-Type: text/plain\r
            \r
            Innen\r
            --b1-inner--\r
            --b1--\r
            """
        #expect(MimeBodyFixture.text(body, type: "multipart/mixed; boundary=b1") == "Innen")
    }

    @Test func multipartCutOff() {
        // Cut inside the plain part, before any closing boundary.
        let cutInText = "preamble\r\n--x\r\nContent-Type: text/plain\r\n\r\nErste Zeile\r\nZweite Ze"
        #expect(MimeBodyFixture.text(cutInText, type: "multipart/alternative; boundary=x") == "Erste Zeile\nZweite Ze")
        // Cut inside the second part's header: the first part still counts.
        let cutInHeader = "--x\r\nContent-Type: text/plain\r\n\r\nVollständig\r\n--x\r\nContent-Type: text/ht"
        #expect(MimeBodyFixture.text(cutInHeader, type: "multipart/alternative; boundary=x") == "Vollständig")
        // Cut inside the only part's header: nothing to show.
        #expect(MimeBodyFixture.text("--x\r\nContent-Ty", type: "multipart/mixed; boundary=x") == "")
    }

    @Test func multipartWithoutBoundaryParameter() {
        let body = "--found\r\nContent-Type: text/plain\r\n\r\nGefunden\r\n--found--\r\n"
        #expect(MimeBodyFixture.text(body, type: "multipart/mixed") == "Gefunden")
        #expect(MimeBodyFixture.text("no parts at all", type: "multipart/mixed") == "")
    }

    @Test func partWithoutHeaders() {
        let body = "--p\r\n\r\nOhne Kopf\r\n--p\r\nGleich Text ohne Leerzeile\r\n--p--\r\n"
        #expect(MimeBodyFixture.text(body, type: "multipart/mixed; boundary=p") == "Ohne Kopf")
        let second = "--p\r\nGleich Text ohne Leerzeile\r\n--p--\r\n"
        #expect(MimeBodyFixture.text(second, type: "multipart/mixed; boundary=p") == "Gleich Text ohne Leerzeile")
    }

    @Test func forwardedMessage() {
        let body = """
            --f\r
            Content-Type: message/rfc822\r
            \r
            From: kim@example.org\r
            Subject: Original\r
            Content-Type: text/plain; charset=utf-8\r
            Content-Transfer-Encoding: quoted-printable\r
            \r
            Die urspr=C3=BCngliche Nachricht\r
            --f--\r
            """
        #expect(MimeBodyFixture.text(body, type: "multipart/mixed; boundary=f") == "Die ursprüngliche Nachricht")
        let digest = "--d\r\n\r\nSubject: Eins\r\n\r\nErster Beitrag\r\n--d--\r\n"
        #expect(MimeBodyFixture.text(digest, type: "multipart/digest; boundary=d") == "Erster Beitrag")
    }

    @Test func contentTypeParameters() {
        let parameters = MIME.parameters("boundary=\"a;b=c\" ; Charset=UTF-8 (comment); name*=utf-8''Gr%C3%BC%C3%9Fe.txt; t*0=one; t*1=two"[...])
        #expect(parameters["boundary"] == "a;b=c")
        #expect(parameters["charset"] == "UTF-8")
        #expect(parameters["name"] == "Grüße.txt")
        #expect(parameters["t"] == "onetwo")
        let type = MIME.ContentType("Text/HTML ; charset=\"iso-8859-1\"")
        #expect(type.type == "text")
        #expect(type.subtype == "html")
        #expect(type.parameters["charset"] == "iso-8859-1")
        #expect(MIME.ContentType("/").type == "")
        #expect(MIME.ContentType(nil).subtype == "plain")
    }

    // MARK: Tidying, quotes, limit

    @Test func invisiblePaddingAndSpacesAreTidied() {
        let body = "\u{FEFF}Vorschau\u{200C}\u{00A0}\u{034F}\u{00AD} text\u{2003}hier\r\n\t \r\nZeile\u{2028}Neue Zeile\u{0007}"
        #expect(MimeBodyFixture.text(body) == "Vorschau text hier\n\nZeile\nNeue Zeile")
    }

    @Test func aQuotedReplyAtTheEndIsDropped() {
        let reply = """
            Ja, Freitag passt.\r
            \r
            On Tue, 15 Dec 2026 at 10:00, Tutor Example <tutor@example.com>\r
            wrote:\r
            \r
            > Passt Freitag?\r
            >\r
            > > Ältere Frage\r
            \r
            """
        #expect(MimeBodyFixture.text(reply) == "Ja, Freitag passt.")
        // Quotes with answers between them stay.
        let inline = "> Frage eins?\r\nAntwort eins.\r\n> Frage zwei?\r\nAntwort zwei.\r\n"
        #expect(MimeBodyFixture.text(inline) == "> Frage eins?\nAntwort eins.\n> Frage zwei?\nAntwort zwei.")
        // A trailing quote without an attribution line goes too; the line before it stays.
        #expect(MimeBodyFixture.text("Siehe unten:\r\n> alt\r\n") == "Siehe unten:")
        // Nothing but quote: kept, so the mail isn't empty.
        #expect(MimeBodyFixture.text("> nur Zitat\r\n> noch mehr\r\n") == "> nur Zitat\n> noch mehr")
    }

    @Test func aLastLineThatStartsLikeAnAttributionStays() {
        // The mail's own last line begins like an attribution ("Am …", "On …"): only the
        // attribution below it goes with the quote.
        let german = "Den Termin nehme ich gerne\r\nAm 17.12.2026 um 10:42 schrieb Bo Example <bo@example.com>:\r\n> Passt Freitag?\r\n"
        #expect(MimeBodyFixture.text(german) == "Den Termin nehme ich gerne")
        let english = "On Friday I can come\r\nOn Tue, 15 Dec 2026 at 10:00, Bo Example <bo@example.com> wrote:\r\n> Friday?\r\n"
        #expect(MimeBodyFixture.text(english) == "On Friday I can come")
        // An attribution without "On"/"Am" in front goes alone.
        #expect(MimeBodyFixture.text("Danke!\r\nBo Example wrote:\r\n> Frage\r\n") == "Danke!")
        #expect(MimeBodyFixture.text("Am Freitag passt es\r\nBo Example schrieb:\r\n> Frage\r\n") == "Am Freitag passt es")
    }

    @Test func attributionsWrappedInsideTheBrackets() {
        // Gmail wraps a long attribution after the "<" of the address.
        let german = "Ja, passt.\r\n\r\nAm Di., 15. Dez. 2026 um 10:00 Uhr schrieb Tutor Example <\r\ntutor@example.com>:\r\n\r\n> Passt Freitag?\r\n"
        #expect(MimeBodyFixture.text(german) == "Ja, passt.")
        let english = "Yes.\r\n\r\nOn Tue, Dec 15, 2026 at 10:00 AM Tutor Example <\r\ntutor@example.com> wrote:\r\n\r\n> Friday?\r\n"
        #expect(MimeBodyFixture.text(english) == "Yes.")
    }

    @Test func limitCutsTheText() {
        #expect(MimeBodyFixture.text("Eins zwei drei vier", limit: 9) == "Eins zwei")
        #expect(MimeBodyFixture.text("Eins zwei drei vier", limit: 10) == "Eins zwei")
        #expect(MimeBodyFixture.text("Grüße 😀 aus Wien", limit: 7) == "Grüße 😀")
        #expect(MimeBodyFixture.text("Eins zwei", limit: 0) == "Eins zwei")
    }

    // MARK: HTML

    @Test func htmlEntities() {
        #expect(MIME.htmlToText("K&auml;se &amp; Brot f&uuml;r 5&nbsp;&euro; &ndash; &Ouml;l &szlig;") == "Käse & Brot für 5 € – Öl ß")
        #expect(MIME.htmlToText("&#228;&#xE4;&#XC4;&#8364;&#128;&#39;") == "ääÄ€€'")
        #expect(MIME.htmlToText("&lt;b&gt; &quot;x&quot; &apos;y&apos;") == "<b> \"x\" 'y'")
        #expect(MIME.htmlToText("Fish &amp chips &nbsp; x") == "Fish & chips x")
        #expect(MIME.htmlToText("&unknown; &amp &#; &#xZZ; & so") == "&unknown; & &#; &#xZZ; & so")
        #expect(MIME.htmlToText("&#0; &#x110000;") == "\u{FFFD} \u{FFFD}")
        #expect(MIME.htmlToText("a&shy;b&zwnj;c") == "abc")
    }

    @Test func htmlLineBreaks() {
        let html = "<DIV>Eins</DIV><div>Zwei<br/>Drei<BR>Vier</div><p>Absatz</p><p>Noch einer</p>"
            + "<table><tr><td>A</td><td>B</td></tr><tr><th>C</th></tr></table><ol><li>x<li>y</ol><hr>Ende"
        #expect(MIME.htmlToText(html) == "Eins\nZwei\nDrei\nVier\n\nAbsatz\n\nNoch einer\n\nA B\nC\n• x\n• y\nEnde")
    }

    @Test func listItemsWrappedInBlocks() {
        // Gmail and Google Docs put every item in a <p>: the bullet stays with its text.
        #expect(MIME.htmlToText("<ul><li><p>Eins</p></li><li><p dir=\"ltr\"><span>Zwei</span></p></li></ul>") == "• Eins\n• Zwei")
        #expect(MIME.htmlToText("<ol><li><div>Drei</div></li></ol>") == "• Drei")
        // Empty items leave no bullet behind.
        #expect(MIME.htmlToText("<ul><li></li><li>Eins</li><li></ul><p>Danach</p>") == "• Eins\n\nDanach")
        #expect(MIME.htmlToText("<ul><li><ul><li>Innen</li></ul></li></ul>") == "• Innen")
    }

    @Test func cellsWithoutClosingTags() {
        #expect(MIME.htmlToText("<table><tr><td>A<td>B<tr><td>C<td>D</table>") == "A B\nC D")
    }

    @Test func htmlHiddenPartsAndOddMarkup() {
        let html = """
            <html><head><meta charset="utf-8"><style>a > b { x: "</p>" }</style></head>
            <body>a < b and c<d <img src="x.png" alt="Bild"> <a href='x' title="1 > 0">Link</a>
            <script type="text/javascript">document.write("<p>nein</p>")</script><!-- versteckt -->
            <noscript>auch nicht</noscript><pre>  zwei
              Zeilen</pre></body></html>
            """
        #expect(MIME.htmlToText(html) == "a < b and c Link\nzwei\nZeilen")
    }

    @Test func htmlWithoutClosingHead() {
        #expect(MIME.htmlToText("<head><title>T</title><body>Inhalt</body>") == "Inhalt")
        #expect(MIME.htmlToText("<head><meta x>Text ohne body") == "Text ohne body")
    }

    @Test func htmlCutOffAnywhere() {
        #expect(MIME.htmlToText("<p>Hallo</p><a href=\"https://example.com/lang") == "Hallo")
        #expect(MIME.htmlToText("<p>Hallo</p><!-- Kommentar ohne Ende") == "Hallo")
        #expect(MIME.htmlToText("<p>Hallo</p><style>p { color") == "Hallo")
        #expect(MIME.htmlToText("<p>Hallo</p><") == "Hallo")
        #expect(MIME.htmlToText("<p>Hallo &am") == "Hallo &am")
        // The newsletter cut at every byte: no trap, and each cut gives a beginning of the text.
        let bytes = Array(ImapFixture.newsletterBody.utf8)
        var growing = true
        var previous = ""
        for length in 0...bytes.count {
            let text = MIME.htmlToText(String(decoding: bytes[0..<length], as: UTF8.self))
            let start = text.split(separator: "\n").first.map(String.init) ?? ""
            if !previous.isEmpty, !start.hasPrefix(previous.prefix(8)) { growing = false }
            if !start.isEmpty { previous = start }
        }
        #expect(growing)
        #expect(MIME.htmlToText(ImapFixture.newsletterBody) == ImapFixture.newsletterText)
    }

    @Test func multipartCutAtEveryByteNeverTraps() {
        let headers = MIME.headerFields(ImapFixture.data(ImapFixture.gmxHeader))
        let bytes = Array(ImapFixture.gmxBody.utf8)
        for length in 0...bytes.count {
            _ = MIME.bodyText(headers: headers, body: Data(bytes[0..<length]), limit: 6_000)
        }
        #expect(MIME.bodyText(headers: headers, body: Data(bytes), limit: 6_000) == ImapFixture.gmxText)
    }
}
