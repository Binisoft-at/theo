import Foundation
import Testing
@testable import TheoCore

@Suite("IMAP reader")
struct IMAPReaderTests {
    private func feedAll(_ reader: IMAPReader) -> [IMAPResponse] {
        var responses: [IMAPResponse] = []
        while let response = reader.next() { responses.append(response) }
        return responses
    }

    @Test func statusResponsesAreRead() {
        let responses = ImapFixture.responses(
            "* OK [CAPABILITY IMAP4rev1 SASL-IR] Server ready\r\n"
            + "a1 NO [AUTHENTICATIONFAILED] Invalid credentials (Failure)\r\n"
            + "* BYE Logging out\r\n"
            + "a2 OK\r\n")
        #expect(responses.count == 4)
        #expect(responses[0].tag == nil)
        #expect(responses[0].status == .ok)
        #expect(responses[0].isUntagged)
        #expect(responses[0].text == "[CAPABILITY IMAP4rev1 SASL-IR] Server ready")
        #expect(responses[0].code == "CAPABILITY")
        #expect(responses[1].tag == "a1")
        #expect(responses[1].status == .no)
        #expect(responses[1].text == "[AUTHENTICATIONFAILED] Invalid credentials (Failure)")
        #expect(responses[1].code == "AUTHENTICATIONFAILED")
        #expect(!responses[1].isUntagged)
        #expect(responses[2].status == .bye)
        #expect(responses[3].tag == "a2")
        #expect(responses[3].status == .ok)
        #expect(responses[3].text == "")
        #expect(responses[3].code == nil)
        // The server's own words without the code, for showing to the owner.
        #expect(responses[1].textWithoutCode == "Invalid credentials (Failure)")
        #expect(responses[2].textWithoutCode == "Logging out")
        #expect(responses[3].textWithoutCode == "")
    }

    @Test func dataAndContinuationResponses() {
        let responses = ImapFixture.responses("* 23 EXISTS\r\n+ \r\n+ Ready for literal\r\n* PREAUTH welcome\r\na3 bad what\r\n")
        #expect(responses.count == 5)
        #expect(responses[0].status == nil)
        #expect(responses[0].text == "23 EXISTS")
        #expect(responses[1].isContinuation)
        #expect(responses[1].tag == nil)
        #expect(!responses[1].isUntagged)
        #expect(responses[1].text == "")
        #expect(responses[2].isContinuation)
        #expect(responses[2].text == "Ready for literal")
        #expect(responses[3].status == .preauth)
        #expect(responses[4].status == .bad)
        #expect(responses[4].text == "what")
    }

    @Test func rawKeepsTheWholeResponse() {
        let text = "* 1 FETCH (UID 7 BODY[TEXT] {5}\r\nab\r\nc)\r\n"
        let responses = ImapFixture.responses(text + "a1 OK done\r\n")
        #expect(responses.count == 2)
        #expect(responses[0].raw == ImapFixture.data(text))
        #expect(responses[0].text == "1 FETCH (UID 7 BODY[TEXT] {5}")
    }

    @Test func literalsAnywhereInALine() {
        // Two literals in one response, one holding a line break, a ")" and something that looks
        // like a literal of its own; a literal8 as well.
        let text = "* 3 FETCH (BODY[HEADER] {12}\r\nA: bc\r\n{3}\r\n) X ~{4}\r\n)\r\n) BODY[TEXT] {0}\r\n)\r\n"
        let responses = ImapFixture.responses(text + "* 4 EXISTS\r\n")
        #expect(responses.count == 2)
        #expect(responses[0].raw == ImapFixture.data(text))
        #expect(responses[1].text == "4 EXISTS")
    }

    @Test func bytesMayArriveInAnyPieces() {
        let stream = ImapFixture.gmailFetch + "a5 OK Success\r\n"
        let bytes = Array(stream.utf8)
        let whole = IMAPReader.responses(in: Data(bytes))
        #expect(whole.count == 2)

        // One byte at a time.
        let reader = IMAPReader()
        var single: [IMAPResponse] = []
        for byte in bytes {
            reader.feed(Data([byte]))
            single.append(contentsOf: feedAll(reader))
        }
        #expect(single == whole)

        // Pieces of 7 bytes, so cuts fall inside the literal markers and the CRLFs.
        let chunked = IMAPReader()
        var pieces: [IMAPResponse] = []
        var index = 0
        while index < bytes.count {
            let end = min(index + 7, bytes.count)
            chunked.feed(Data(bytes[index..<end]))
            pieces.append(contentsOf: feedAll(chunked))
            index = end
        }
        #expect(pieces == whole)
    }

    @Test func nothingUntilTheResponseIsComplete() {
        let reader = IMAPReader()
        reader.feed(ImapFixture.data("* 1 FETCH (BODY[TEXT] {10}\r\nabcde"))
        #expect(reader.next() == nil)
        reader.feed(ImapFixture.data("fghij"))
        #expect(reader.next() == nil)
        reader.feed(ImapFixture.data(")\r"))
        #expect(reader.next() == nil)
        reader.feed(ImapFixture.data("\n* 2 EXISTS"))
        let first = reader.next()
        #expect(first?.raw == ImapFixture.data("* 1 FETCH (BODY[TEXT] {10}\r\nabcdefghij)\r\n"))
        #expect(reader.next() == nil)
        reader.feed(ImapFixture.data("\r\n"))
        #expect(reader.next()?.text == "2 EXISTS")
        #expect(reader.next() == nil)
    }

    @Test func aLongSessionKeepsWorking() {
        // Many responses through one reader: old bytes are dropped on the way, answers stay right.
        let reader = IMAPReader()
        let body = String(repeating: "x", count: 3_000)
        for round in 1...60 {
            reader.feed(ImapFixture.data("* \(round) FETCH (UID \(round) BODY[TEXT] \(ImapFixture.literal(body)))\r\n"))
        }
        for round in 1...60 {
            let response = reader.next()
            #expect(response?.text == "\(round) FETCH (UID \(round) BODY[TEXT] {3000}")
            #expect(response?.raw.count == "* \(round) FETCH (UID \(round) BODY[TEXT] {3000}\r\n".utf8.count + 3_000 + 3)
        }
        #expect(reader.next() == nil)
    }

    @Test func bareLineFeedsAndOddLinesDontStopIt() {
        let responses = ImapFixture.responses("* OK hello\n\r\n{abc}\r\n* SEARCH 1\r\n")
        #expect(responses.count == 4)
        #expect(responses[0].text == "hello")
        #expect(responses[3].text == "SEARCH 1")
    }

    @Test func literalSizesAreCheckedStrictly() {
        let bytes = Array("x {12}\r\nab{}\r\n{+}\r\n{99999999999}\r\n".utf8)
        let lineFeeds = bytes.indices.filter { bytes[$0] == 0x0A }
        #expect(IMAPReader.literalSize(bytes, from: 0, to: lineFeeds[0]) == 12)
        #expect(IMAPReader.literalSize(bytes, from: lineFeeds[0] + 1, to: lineFeeds[1]) == nil)
        #expect(IMAPReader.literalSize(bytes, from: lineFeeds[1] + 1, to: lineFeeds[2]) == nil)
        #expect(IMAPReader.literalSize(bytes, from: lineFeeds[2] + 1, to: lineFeeds[3]) == nil)
        let plus = Array("a {5+}\r\n".utf8)
        #expect(IMAPReader.literalSize(plus, from: 0, to: plus.count - 1) == 5)
    }
}
