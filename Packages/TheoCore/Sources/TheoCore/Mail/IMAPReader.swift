import Foundation

/// One complete response from an IMAP server: a tagged result ("a3 OK …"), an untagged line
/// ("* 12 EXISTS", "* 3 FETCH (…)") or a continuation request ("+ …"). A response can span
/// several lines when it carries literals; `raw` holds all of it.
public struct IMAPResponse: Sendable, Equatable {
    public enum Status: String, Sendable {
        case ok = "OK", no = "NO", bad = "BAD", bye = "BYE", preauth = "PREAUTH"
    }

    /// "a3" for a tagged response; nil for "*" and "+".
    public var tag: String?
    /// "+ …": the server waits for more from the client (AUTHENTICATE, literals).
    public var isContinuation: Bool
    /// The status of a tagged or untagged status response; nil for data such as "* 3 EXISTS".
    public var status: Status?
    /// The first line after the status ("[AUTHENTICATIONFAILED] Invalid credentials"); for
    /// untagged data the line after "* " ("3 EXISTS", "CAPABILITY IMAP4rev1 …"); for a
    /// continuation the line after "+ ". Without the line end.
    public var text: String
    /// The whole response, literals and the final line end included.
    public var raw: Data

    public init(tag: String?, isContinuation: Bool = false, status: Status?, text: String, raw: Data) {
        self.tag = tag
        self.isContinuation = isContinuation
        self.status = status
        self.text = text
        self.raw = raw
    }

    /// Reads a complete response as `IMAPReader` cuts it from the stream. Only the first line
    /// is looked at here; the rest stays in `raw` for `IMAPParse`.
    public init(raw: Data) {
        self.raw = raw
        let bytes = [UInt8](raw)
        var end = bytes.firstIndex(of: 0x0A) ?? bytes.count
        if end > 0, bytes[end - 1] == 0x0D { end -= 1 }
        let line = String(decoding: bytes[0..<end], as: UTF8.self)

        let (first, afterFirst) = IMAPResponse.word(line)
        switch first {
        case "+":
            tag = nil
            isContinuation = true
            status = nil
            text = afterFirst
        case "*":
            tag = nil
            isContinuation = false
            let (second, afterSecond) = IMAPResponse.word(afterFirst)
            if let known = Status(rawValue: second.uppercased()) {
                status = known
                text = afterSecond
            } else {
                status = nil
                text = afterFirst
            }
        default:
            tag = first.isEmpty ? nil : first
            isContinuation = false
            let (second, afterSecond) = IMAPResponse.word(afterFirst)
            if let known = Status(rawValue: second.uppercased()) {
                status = known
                text = afterSecond
            } else {
                status = nil
                text = afterFirst
            }
        }
    }

    /// An untagged response ("* …").
    public var isUntagged: Bool { tag == nil && !isContinuation }

    /// `text` without its response code: "Invalid credentials" for "[AUTHENTICATIONFAILED]
    /// Invalid credentials", for showing the server's own words to the owner.
    public var textWithoutCode: String {
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return text }
        return text[text.index(after: close)...].trimmingCharacters(in: .whitespaces)
    }

    /// The response code's name, uppercased: "AUTHENTICATIONFAILED" for
    /// "[AUTHENTICATIONFAILED] Invalid credentials", "UIDVALIDITY" for "[UIDVALIDITY 42] …".
    /// Servers use it to say why a command failed, so the app can tell a wrong password from
    /// a server problem.
    public var code: String? {
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return nil }
        let inside = text[text.index(after: text.startIndex)..<close]
        let name = inside.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        return name.isEmpty ? nil : name.uppercased()
    }

    /// The first space-separated word and what follows the space after it.
    private static func word(_ text: String) -> (String, String) {
        guard let space = text.firstIndex(of: " ") else { return (text, "") }
        return (String(text[..<space]), String(text[text.index(after: space)...]))
    }
}

/// Cuts the byte stream of one IMAP connection into complete responses. Bytes arrive in pieces
/// of any size (TLS records split wherever they like), and a response may carry literals:
/// `{n}` at the end of a line, then exactly n bytes that can hold anything, line breaks
/// included, after which the line goes on. So a response ends at the first line end that isn't
/// followed by a literal, and a literal's bytes are counted, never searched. `~{n}` (literal8)
/// works the same way.
///
/// One reader per connection; it isn't thread-safe.
public final class IMAPReader {
    private var buffer: [UInt8] = []
    /// The first byte of the response being read.
    private var start = 0
    /// The first byte of the current line piece: the response's start or just after a literal.
    private var segment = 0
    /// Where the search for the next line feed goes on, so bytes are looked at once.
    private var scan = 0
    /// Bytes of a literal that haven't arrived yet.
    private var literalLeft = 0

    /// Literals larger than this aren't believed: the line is taken as a plain line.
    private static let largestLiteral = 1 << 30

    public init() {}

    /// Appends bytes as they come from the connection.
    public func feed(_ bytes: Data) {
        buffer.append(contentsOf: bytes)
    }

    /// The next complete response, in the order the server sent them; nil until more bytes
    /// have arrived.
    public func next() -> IMAPResponse? {
        compact()
        while true {
            if literalLeft > 0 {
                let available = buffer.count - scan
                if available < literalLeft {
                    literalLeft -= available
                    scan = buffer.count
                    return nil
                }
                scan += literalLeft
                literalLeft = 0
                segment = scan
            }
            guard scan < buffer.count, let lineFeed = buffer[scan...].firstIndex(of: 0x0A) else {
                scan = buffer.count
                return nil
            }
            if let size = IMAPReader.literalSize(buffer, from: segment, to: lineFeed) {
                scan = lineFeed + 1
                segment = scan
                literalLeft = size
                continue
            }
            let raw = Data(buffer[start...lineFeed])
            start = lineFeed + 1
            segment = start
            scan = start
            return IMAPResponse(raw: raw)
        }
    }

    /// Every complete response in one piece of data (for tests and one-off parsing).
    public static func responses(in data: Data) -> [IMAPResponse] {
        let reader = IMAPReader()
        reader.feed(data)
        var responses: [IMAPResponse] = []
        while let response = reader.next() { responses.append(response) }
        return responses
    }

    /// Drops bytes of responses already handed out, now and then, so a long session doesn't
    /// keep everything it ever received.
    private func compact() {
        guard start > 0 else { return }
        if start == buffer.count {
            buffer.removeAll(keepingCapacity: true)
        } else if start >= 1 << 16 {
            buffer.removeFirst(start)
        } else {
            return
        }
        segment -= start
        scan -= start
        start = 0
    }

    /// The size of a literal announced at the end of the line piece `bytes[from..<to]` (`to`
    /// is the line feed): "{123}", "{123+}" or "~{123}" right before the line end.
    static func literalSize(_ bytes: [UInt8], from: Int, to lineFeed: Int) -> Int? {
        var end = lineFeed
        if end > from, bytes[end - 1] == 0x0D { end -= 1 }
        guard end > from, bytes[end - 1] == UInt8(ascii: "}") else { return nil }
        var i = end - 1
        if i > from, bytes[i - 1] == UInt8(ascii: "+") { i -= 1 }
        var digits = 0
        // 64-bit, so ten digits can't overflow where Int has 32 bits (the watch builds this too).
        var value: Int64 = 0
        var place: Int64 = 1
        while i > from, bytes[i - 1] >= 0x30, bytes[i - 1] <= 0x39 {
            i -= 1
            digits += 1
            guard digits <= 10 else { return nil }
            value += Int64(bytes[i] - 0x30) * place
            place *= 10
        }
        guard digits > 0, i > from, bytes[i - 1] == UInt8(ascii: "{") else { return nil }
        return value <= Int64(largestLiteral) ? Int(value) : nil
    }
}
