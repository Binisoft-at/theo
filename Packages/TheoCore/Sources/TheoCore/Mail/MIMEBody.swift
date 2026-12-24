import Foundation

extension MIME {
    // MARK: - Body

    /// The body as plain text. `headers` are the message's own header fields (Content-Type and
    /// Content-Transfer-Encoding are read from them), `body` is what follows the header block,
    /// possibly cut off by the fetch's byte limit. Multipart mail is walked: in
    /// multipart/alternative the text/plain version wins, in mixed and related the first part that
    /// has text; attachments are skipped. Without a text/plain part, HTML is turned into text.
    /// Transfer encoding and charset are decoded, whitespace tidied (at most one empty line in a
    /// row, lines trimmed), a quoted reply at the very end ("> …" lines) left out, and the result
    /// cut to `limit` characters (no cut when 0 or less).
    public static func bodyText(headers: [(String, String)], body: Data, limit: Int) -> String {
        let found = walk(type: ContentType(field("content-type", in: headers)),
                         encoding: field("content-transfer-encoding", in: headers),
                         body: [UInt8](body)[...], depth: 0)
        var lines = found.plain.map(tidyLines) ?? []
        if lines.isEmpty, let html = found.html { lines = tidyLines(htmlText(html)) }
        return finished(lines, limit: limit)
    }

    /// What a part (and the parts inside it) offers.
    struct FoundText {
        var plain: String?
        var html: String?

        var isEmpty: Bool { plain == nil && html == nil }
    }

    /// A Content-Type value: "multipart/alternative; boundary=…", "text/plain; charset=utf-8".
    struct ContentType {
        var type: String
        var subtype: String
        var parameters: [String: String]

        /// Missing or unreadable means text/plain (RFC 2045); a digest's parts default to
        /// message/rfc822.
        init(_ value: String?, default fallback: (String, String) = ("text", "plain")) {
            type = fallback.0
            subtype = fallback.1
            parameters = [:]
            guard let value else { return }
            let semicolon = value.firstIndex(of: ";") ?? value.endIndex
            let media = MIME.stripComments(String(value[..<semicolon])).trimmingCharacters(in: .whitespaces).lowercased()
            if !media.isEmpty {
                let pieces = media.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
                type = String(pieces[0]).trimmingCharacters(in: .whitespaces)
                subtype = pieces.count > 1 ? String(pieces[1]).trimmingCharacters(in: .whitespaces) : ""
            }
            if semicolon < value.endIndex {
                parameters = MIME.parameters(value[value.index(after: semicolon)...])
            }
        }
    }

    /// `name=value; name="quoted value"` pairs, names lowercased. RFC 2231 forms
    /// (`charset*=utf-8''…`, `boundary*0=…`) are joined and percent-decoded.
    static func parameters(_ text: Substring) -> [String: String] {
        let s = Array(text.unicodeScalars)
        var result: [String: String] = [:]
        var index = 0
        while index < s.count {
            while index < s.count, s[index] == " " || s[index] == "\t" || s[index] == ";" { index += 1 }
            var name = String.UnicodeScalarView()
            while index < s.count, s[index] != "=", s[index] != ";" {
                name.append(s[index])
                index += 1
            }
            guard index < s.count, s[index] == "=" else { continue }
            index += 1
            while index < s.count, s[index] == " " || s[index] == "\t" { index += 1 }
            var value = String.UnicodeScalarView()
            let quoted = index < s.count && s[index] == "\""
            if quoted {
                index += 1
                while index < s.count, s[index] != "\"" {
                    if s[index] == "\\", index + 1 < s.count { index += 1 }
                    value.append(s[index])
                    index += 1
                }
                index += 1
            } else {
                while index < s.count, s[index] != ";" {
                    value.append(s[index])
                    index += 1
                }
            }
            var key = String(name).trimmingCharacters(in: .whitespaces).lowercased()
            var text = String(value)
            if !quoted { text = MIME.stripComments(text).trimmingCharacters(in: .whitespaces) }
            // RFC 2231: "name*" is percent-encoded with a charset in front, "name*1" continues "name*0".
            var continues = false
            if let star = key.firstIndex(of: "*") {
                let suffix = key[key.index(after: star)...]
                continues = !(suffix.hasPrefix("0") || suffix.isEmpty || suffix == "*")
                let extended = key.hasSuffix("*")
                key = String(key[..<star])
                if extended { text = MIME.rfc2231Value(text, first: !continues) }
            }
            guard !key.isEmpty else { continue }
            if continues, let earlier = result[key] {
                result[key] = earlier + text
            } else {
                result[key] = text
            }
        }
        return result
    }

    /// "utf-8'de'Gr%C3%BC%C3%9Fe" → "Grüße" (the charset only on the first piece).
    static func rfc2231Value(_ text: String, first: Bool) -> String {
        var charset: String?
        var encoded = Substring(text)
        if first {
            let pieces = text.split(separator: "'", maxSplits: 2, omittingEmptySubsequences: false)
            if pieces.count == 3 {
                charset = String(pieces[0])
                encoded = pieces[2]
            }
        }
        var bytes: [UInt8] = []
        let scalars = Array(encoded.unicodeScalars)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "%", index + 2 < scalars.count,
               let high = hexValue(scalars[index + 1]), let low = hexValue(scalars[index + 2]) {
                bytes.append(high << 4 | low)
                index += 3
                continue
            }
            bytes.append(contentsOf: Array(String(scalars[index]).utf8))
            index += 1
        }
        return decode(Data(bytes), charset: charset ?? "utf-8")
    }

    /// The text a part offers. Parts nest at most 16 deep, so a hostile mail can't recurse for ever.
    static func walk(type: ContentType, encoding: String?, body: ArraySlice<UInt8>, depth: Int) -> FoundText {
        guard depth < 16 else { return FoundText() }
        switch type.type {
        case "multipart":
            var boundary = type.parameters["boundary"] ?? ""
            if boundary.isEmpty { boundary = sniffedBoundary(body) ?? "" }
            guard !boundary.isEmpty else { return FoundText() }
            let childDefault = type.subtype == "digest" ? ("message", "rfc822") : ("text", "plain")
            var result = FoundText()
            for part in parts(of: body, boundary: Array(boundary.utf8)) {
                let (headerBytes, partBody) = splitHeader(part.bytes, complete: part.complete)
                let headers = headerFields(Data(headerBytes))
                if let disposition = field("content-disposition", in: headers),
                   disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment") { continue }
                let child = walk(type: ContentType(field("content-type", in: headers), default: childDefault),
                                 encoding: field("content-transfer-encoding", in: headers),
                                 body: partBody, depth: depth + 1)
                if type.subtype == "alternative" {
                    // The same content in several forms: plain text is preferred.
                    if result.plain == nil { result.plain = child.plain }
                    if result.html == nil { result.html = child.html }
                    if result.plain != nil { break }
                } else if !child.isEmpty {
                    // Parts one after another: the first with text is the message.
                    return child
                }
            }
            return result
        case "message":
            guard type.subtype == "rfc822" || type.subtype == "global" else { return FoundText() }
            let decoded = transferDecoded(body, encoding: encoding)
            let (headerBytes, inner) = splitHeader(decoded[...])
            let headers = headerFields(Data(headerBytes))
            return walk(type: ContentType(field("content-type", in: headers)),
                        encoding: field("content-transfer-encoding", in: headers),
                        body: inner, depth: depth + 1)
        case "text":
            let subtype = type.subtype
            guard subtype == "plain" || subtype == "html" || subtype.isEmpty else { return FoundText() }
            let bytes = transferDecoded(body, encoding: encoding)
            var text = decode(Data(bytes), charset: type.parameters["charset"])
            if subtype == "html" { return FoundText(plain: nil, html: text) }
            if type.parameters["format"]?.lowercased() == "flowed" {
                text = unflowed(text, deleteSpace: type.parameters["delsp"]?.lowercased() == "yes")
            }
            // An empty text part (some senders add one beside the HTML) doesn't count.
            let hasText = text.unicodeScalars.contains { !($0.properties.isWhitespace || $0.value < 0x20) }
            return FoundText(plain: hasText ? text : nil, html: nil)
        default:
            return FoundText()
        }
    }

    /// The parts between the boundary lines ("--boundary", the last "--boundary--"). The line
    /// break before a boundary belongs to it. A body cut off before its closing boundary keeps its
    /// last part as far as it goes, marked as not complete.
    static func parts(of body: ArraySlice<UInt8>, boundary: [UInt8]) -> [(bytes: ArraySlice<UInt8>, complete: Bool)] {
        let delimiter = [UInt8(ascii: "-"), UInt8(ascii: "-")] + boundary
        var parts: [(bytes: ArraySlice<UInt8>, complete: Bool)] = []
        var partStart: Int?
        var lineStart = body.startIndex
        while lineStart < body.endIndex {
            let lineFeed = body[lineStart...].firstIndex(of: 0x0A)
            let lineEnd = lineFeed ?? body.endIndex
            if body[lineStart..<lineEnd].starts(with: delimiter) {
                var rest = body[(lineStart + delimiter.count)..<lineEnd]
                let closing = rest.starts(with: [UInt8(ascii: "-"), UInt8(ascii: "-")])
                if closing { rest = rest.dropFirst(2) }
                if rest.allSatisfy({ $0 == 0x20 || $0 == 0x09 || $0 == 0x0D }) {
                    if let start = partStart {
                        var end = lineStart
                        if end > start, body[end - 1] == 0x0A { end -= 1 }
                        if end > start, body[end - 1] == 0x0D { end -= 1 }
                        parts.append((body[start..<end], true))
                    }
                    if closing { return parts }
                    partStart = min(lineEnd + 1, body.endIndex)
                }
            }
            guard let lineFeed else { break }
            lineStart = lineFeed + 1
        }
        if let start = partStart, start < body.endIndex { parts.append((body[start..<body.endIndex], false)) }
        return parts
    }

    /// A multipart body without a boundary parameter: the first "--something" line names it.
    static func sniffedBoundary(_ body: ArraySlice<UInt8>) -> String? {
        var lineStart = body.startIndex
        var lines = 0
        while lineStart < body.endIndex, lines < 200 {
            let lineEnd = body[lineStart...].firstIndex(of: 0x0A) ?? body.endIndex
            let line = String(decoding: body[lineStart..<lineEnd], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("--"), line.count > 2, !line.contains(" ") {
                var name = String(line.dropFirst(2))
                if name.hasSuffix("--") { name = String(name.dropLast(2)) }
                return name.isEmpty ? nil : name
            }
            lineStart = lineEnd + 1
            lines += 1
        }
        return nil
    }

    /// A part's header block and its body, split at the first empty line. A part that starts with
    /// an empty line, or with a line that is no header field, has no header. A part cut off
    /// (`complete` false) before its empty line is all header: its body never arrived.
    static func splitHeader(_ part: ArraySlice<UInt8>, complete: Bool = true) -> (header: ArraySlice<UInt8>, body: ArraySlice<UInt8>) {
        var lineStart = part.startIndex
        while lineStart < part.endIndex {
            guard let lineFeed = part[lineStart...].firstIndex(of: 0x0A) else { break }
            var lineEnd = lineFeed
            if lineEnd > lineStart, part[lineEnd - 1] == 0x0D { lineEnd -= 1 }
            if lineEnd == lineStart {
                return (part[part.startIndex..<lineStart], part[(lineFeed + 1)...])
            }
            if lineStart == part.startIndex, !looksLikeField(part[lineStart..<lineEnd]) {
                return (part[part.startIndex..<part.startIndex], part)
            }
            lineStart = lineFeed + 1
        }
        // No empty line: a header cut off, or a complete part that is all text.
        let firstLineEnd = part.firstIndex(of: 0x0A) ?? part.endIndex
        if complete, !looksLikeField(part[part.startIndex..<firstLineEnd]) {
            return (part[part.startIndex..<part.startIndex], part)
        }
        return (part, part[part.endIndex...])
    }

    /// "Name: value", with a name of printable characters and no spaces.
    static func looksLikeField(_ line: ArraySlice<UInt8>) -> Bool {
        guard let colon = line.firstIndex(of: UInt8(ascii: ":")), colon > line.startIndex else { return false }
        return line[line.startIndex..<colon].allSatisfy { $0 > 0x20 && $0 < 0x7F }
    }

    /// The bytes after the Content-Transfer-Encoding: quoted-printable and base64 decoded, the
    /// rest (7bit, 8bit, binary, unknown) as they are.
    static func transferDecoded(_ body: ArraySlice<UInt8>, encoding: String?) -> [UInt8] {
        // Some senders quote the value ("base64"), which RFC 2045 doesn't allow but mail readers accept.
        let name = encoding.map {
            stripComments($0).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'"))).lowercased()
        } ?? ""
        switch name {
        case "quoted-printable": return quotedPrintableDecode(body)
        case "base64": return base64Decode(body)
        default: return Array(body)
        }
    }

    /// Quoted-printable (RFC 2045): "=XX" is a byte (lowercase hex too), "=" at a line end joins
    /// the lines. A broken "=" stays; one cut off at the very end is dropped.
    static func quotedPrintableDecode(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        var index = bytes.startIndex
        let end = bytes.endIndex
        while index < end {
            let byte = bytes[index]
            guard byte == UInt8(ascii: "=") else {
                output.append(byte)
                index += 1
                continue
            }
            var next = index + 1
            while next < end, bytes[next] == 0x20 || bytes[next] == 0x09 { next += 1 }
            if next == end { break }
            if bytes[next] == 0x0D {
                index = next + 1 < end && bytes[next + 1] == 0x0A ? next + 2 : next + 1
                continue
            }
            if bytes[next] == 0x0A {
                index = next + 1
                continue
            }
            if index + 2 >= end {
                // "=" and one character at the very end: cut off in the middle of "=XX".
                if bytes[(index + 1)...].allSatisfy({ hexValue(Unicode.Scalar($0)) != nil }) { break }
            } else if let high = hexValue(Unicode.Scalar(bytes[index + 1])), let low = hexValue(Unicode.Scalar(bytes[index + 2])) {
                output.append(high << 4 | low)
                index += 3
                continue
            }
            output.append(byte)
            index += 1
        }
        return output
    }

    /// Base64 that ignores line breaks, spaces and anything else outside its alphabet. Padding ends
    /// a group (so pieces glued together still decode). A tail of fewer than four characters is
    /// dropped, as a body cut off by the fetch's limit ends mid-group; `completingTail` decodes it
    /// as if padded instead, for encoded words whose sender left out the "=".
    static func base64Decode<C: Collection>(_ input: C, completingTail: Bool = false) -> [UInt8] where C.Element == UInt8 {
        var output: [UInt8] = []
        output.reserveCapacity(input.count * 3 / 4)
        var group: UInt32 = 0
        var count = 0
        for byte in input {
            let value: UInt32
            switch byte {
            case 0x41...0x5A: value = UInt32(byte - 0x41)
            case 0x61...0x7A: value = UInt32(byte - 0x61 + 26)
            case 0x30...0x39: value = UInt32(byte - 0x30 + 52)
            case UInt8(ascii: "+"): value = 62
            case UInt8(ascii: "/"): value = 63
            case UInt8(ascii: "="):
                appendPartial(group, count, to: &output)
                group = 0
                count = 0
                continue
            default:
                continue
            }
            group = group << 6 | value
            count += 1
            if count == 4 {
                output.append(UInt8(truncatingIfNeeded: group >> 16))
                output.append(UInt8(truncatingIfNeeded: group >> 8))
                output.append(UInt8(truncatingIfNeeded: group))
                group = 0
                count = 0
            }
        }
        if completingTail { appendPartial(group, count, to: &output) }
        return output
    }

    /// The bytes of a group of two or three characters (one or two bytes).
    private static func appendPartial(_ group: UInt32, _ count: Int, to output: inout [UInt8]) {
        if count == 2 {
            output.append(UInt8(truncatingIfNeeded: group >> 4))
        } else if count == 3 {
            output.append(UInt8(truncatingIfNeeded: group >> 10))
            output.append(UInt8(truncatingIfNeeded: group >> 2))
        }
    }

    /// format=flowed (RFC 3676): a line ending in a space goes on in the next line; a leading
    /// space added for transport is removed. Quoted lines ("> …", ">> …") only join lines of the
    /// same quote depth, and keep their ">" in front: otherwise a quote would run into the text
    /// above it ("Antwort > Zitat") and no longer be recognised as a quote.
    static func unflowed(_ text: String, deleteSpace: Bool) -> String {
        var lines: [String] = []
        var current = ""
        var depth = 0
        var open = false
        func close() {
            lines.append((depth == 0 ? "" : String(repeating: ">", count: depth) + " ") + current)
            current = ""
            open = false
        }
        for piece in normalizedLineEnds(text).split(separator: "\n", omittingEmptySubsequences: false) {
            var line = piece
            var lineDepth = 0
            while line.first == ">" {
                lineDepth += 1
                line = line.dropFirst()
            }
            if line.first == " " { line = line.dropFirst() }
            var content = String(line)
            // A flowed line followed by one of another depth, or by the signature separator,
            // ends its paragraph there.
            if open, lineDepth != depth || content == "-- " { close() }
            depth = lineDepth
            if content.hasSuffix(" "), content != "-- " {
                if deleteSpace { content.removeLast() }
                current += content
                open = true
            } else {
                current += content
                close()
            }
        }
        if open { close() }
        return lines.joined(separator: "\n")
    }

    // MARK: - Charsets

    /// Bytes as text in the named charset: UTF-8, US-ASCII, ISO-8859-1, ISO-8859-15 and
    /// Windows-1252 are decoded here, the same on every platform. ISO-8859-1 is read as
    /// Windows-1252, as browsers do: mail labelled Latin-1 often has € or curly quotes in the
    /// 0x80–0x9F range, which Latin-1 leaves to control characters. US-ASCII or no charset with
    /// 8-bit bytes is read as UTF-8 when it is valid UTF-8, else as Windows-1252. The other
    /// Latin-script single-byte charsets (ISO-8859-2, -9, Windows-1250 …) are read the same way:
    /// they keep ä, ö, ü, ß and most other Western letters at Latin-1's bytes, so German text
    /// comes out right where an exact table is missing. Anything else is read as UTF-8, invalid
    /// bytes replaced. A multi-byte character cut off at the end is dropped.
    public static func decode(_ data: Data, charset: String?) -> String {
        let bytes = [UInt8](data)
        if !bytes.contains(where: { $0 >= 0x80 }) { return String(decoding: bytes, as: UTF8.self) }
        switch charsetKind(charset) {
        case .utf8, .unknown:
            return String(decoding: withoutCutCharacter(bytes), as: UTF8.self)
        case .ascii, .latinLike:
            let trimmed = withoutCutCharacter(bytes)
            return isValidUTF8(trimmed) ? String(decoding: trimmed, as: UTF8.self) : windows1252(bytes)
        case .windows1252:
            return windows1252(bytes)
        case .latin9:
            return latin9(bytes)
        }
    }

    enum CharsetKind { case utf8, ascii, windows1252, latin9, latinLike, unknown }

    static func charsetKind(_ name: String?) -> CharsetKind {
        guard let name else { return .ascii }
        let key = String(name.lowercased().unicodeScalars.filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") })
        switch key {
        case "utf8", "unicode11utf8", "xunicode20utf8": return .utf8
        case "", "usascii", "ascii", "ansix341968", "iso646us", "us": return .ascii
        case "iso88591", "latin1", "l1", "cp819", "ibm819", "isoir100", "iso885911987",
             "windows1252", "cp1252", "xcp1252", "win1252": return .windows1252
        case "iso885915", "latin9", "l9", "latin0": return .latin9
        case "iso88592", "iso88593", "iso88594", "iso88599", "iso885910", "iso885913", "iso885914", "iso885916",
             "latin2", "latin3", "latin4", "latin5", "latin6", "latin7", "latin8", "latin10",
             "windows1250", "windows1254", "windows1257", "cp1250", "cp1254", "cp1257", "xcp1250":
            return .latinLike
        default: return .unknown
        }
    }

    /// Windows-1252's characters for 0x80–0x9F (the five unused codes stay as they are).
    static let windows1252High: [UInt32] = [
        0x20AC, 0x81, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x8D, 0x017D, 0x8F,
        0x90, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x9D, 0x017E, 0x0178
    ]

    static func windows1252(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            let value = byte >= 0x80 && byte <= 0x9F ? windows1252High[Int(byte - 0x80)] : UInt32(byte)
            if let scalar = Unicode.Scalar(value) { scalars.append(scalar) }
        }
        return String(scalars)
    }

    /// ISO-8859-15: Latin-1 with eight changes (€, Š, š, Ž, ž, Œ, œ, Ÿ).
    static func latin9(_ bytes: [UInt8]) -> String {
        var scalars = String.UnicodeScalarView()
        for byte in bytes {
            let value: UInt32
            switch byte {
            case 0xA4: value = 0x20AC
            case 0xA6: value = 0x0160
            case 0xA8: value = 0x0161
            case 0xB4: value = 0x017D
            case 0xB8: value = 0x017E
            case 0xBC: value = 0x0152
            case 0xBD: value = 0x0153
            case 0xBE: value = 0x0178
            default: value = UInt32(byte)
            }
            if let scalar = Unicode.Scalar(value) { scalars.append(scalar) }
        }
        return String(scalars)
    }

    /// The bytes without a UTF-8 character that the end cuts in two.
    static func withoutCutCharacter(_ bytes: [UInt8]) -> ArraySlice<UInt8> {
        var index = bytes.count - 1
        var continuation = 0
        while index >= 0, continuation < 4 {
            let byte = bytes[index]
            if byte & 0xC0 == 0x80 {
                continuation += 1
                index -= 1
                continue
            }
            if byte >= 0xC0 {
                let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : 2
                if bytes.count - index < length { return bytes[..<index] }
            }
            break
        }
        return bytes[...]
    }

    static func isValidUTF8(_ bytes: ArraySlice<UInt8>) -> Bool {
        var iterator = bytes.makeIterator()
        var codec = UTF8()
        while true {
            switch codec.decode(&iterator) {
            case .scalarValue: continue
            case .emptyInput: return true
            case .error: return false
            }
        }
    }

    // MARK: - Tidying

    /// Lines with their whitespace tidied: trimmed, runs of spaces made one, invisible padding
    /// (zero-width spaces, soft hyphens, the joiners newsletters stuff their preview text with) and
    /// control characters removed, at most one empty line in a row, none at the ends.
    static func tidyLines(_ text: String) -> [String] {
        var lines: [String] = []
        var afterBlank = true
        let pieces = normalizedLineEnds(text).split(omittingEmptySubsequences: false) {
            $0 == "\n" || $0 == "\u{2028}" || $0 == "\u{2029}"
        }
        for piece in pieces {
            let line = tidyLine(piece)
            if line.isEmpty {
                if !afterBlank { lines.append("") }
                afterBlank = true
            } else {
                lines.append(line)
                afterBlank = false
            }
        }
        if lines.last == "" { lines.removeLast() }
        return lines
    }

    static func tidyLine(_ line: Substring) -> String {
        var result = String.UnicodeScalarView()
        var space = false
        for scalar in line.unicodeScalars {
            switch scalar.value {
            case 0x09, 0x0B, 0x0C, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x202F, 0x205F, 0x3000:
                space = !result.isEmpty
            case 0xAD, 0x034F, 0x061C, 0x180E, 0x200B, 0x200C, 0x200E, 0x200F, 0x2060, 0xFEFF:
                continue
            case 0..<0x20, 0x7F...0x9F:
                continue
            default:
                if space {
                    result.append(" ")
                    space = false
                }
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// The tidied lines as one text: a quoted reply at the very end is left out (the mail's own
    /// words come first), then the text is cut to `limit` characters.
    static func finished(_ lines: [String], limit: Int) -> String {
        var text = withoutTrailingQuote(lines).joined(separator: "\n")
        if limit > 0, text.count > limit {
            text = String(text.prefix(limit))
            while let last = text.unicodeScalars.last, last.properties.isWhitespace { text.unicodeScalars.removeLast() }
        }
        return text
    }

    /// Drops "> …" lines at the end, with the "On …, Alex wrote:" line before them. Quotes in the
    /// middle (answers between quoted lines) stay, and so does a mail that is nothing but quote.
    static func withoutTrailingQuote(_ lines: [String]) -> [String] {
        var start = lines.count
        while start > 0, lines[start - 1].hasPrefix(">") || lines[start - 1].isEmpty { start -= 1 }
        guard lines[start...].contains(where: { $0.hasPrefix(">") }) else { return lines }
        var before = start
        while before > 0, lines[before - 1].isEmpty { before -= 1 }
        let keep = before - attributionLines(lines[..<before])
        var kept = Array(lines[..<keep])
        while kept.last == "" { kept.removeLast() }
        return kept.isEmpty ? lines : kept
    }

    /// How many lines at the end of `lines` say who wrote the quote below them: 1 for "On …, Alex
    /// wrote:", 2 when the mailer wrapped that line ("On …, Alex Example <" / "alex@example.com>
    /// wrote:", or Gmail's German "Am … schrieb Alex Example <" / "alex@example.com>:"), else 0.
    /// The mail's own last line can start the same way ("Am Freitag passt es"), so it is only
    /// taken as the first half when the second half doesn't open an attribution itself and the
    /// first half has the date's digits.
    static func attributionLines(_ lines: ArraySlice<String>) -> Int {
        guard let last = lines.last, last.hasSuffix(":") else { return 0 }
        if opensAttribution(last) { return mentionsWriting(last) ? 1 : 0 }
        if lines.count >= 2 {
            let previous = lines[lines.endIndex - 2]
            if opensAttribution(previous), previous.contains(where: \.isNumber), let end = previous.last,
               !".!?:".contains(end), mentionsWriting(previous + " " + last) {
                return 2
            }
        }
        return mentionsWriting(last) ? 1 : 0
    }

    static func mentionsWriting(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["wrote", "writes", "schrieb", "geschrieben", "écrit", "escribió", "scritto", "skrev", "schreef"]
            .contains { lower.contains($0) }
    }

    static func opensAttribution(_ line: String) -> Bool {
        let lower = line.lowercased()
        return ["on ", "am ", "le ", "el ", "il ", "op ", "den "].contains { lower.hasPrefix($0) }
    }
}
