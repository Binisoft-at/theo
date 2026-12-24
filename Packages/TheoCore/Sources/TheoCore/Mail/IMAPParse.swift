import Foundation

/// Reads what Theo needs from the server's responses: capabilities, the inbox's UIDVALIDITY and
/// size, search results and fetched mails.
public enum IMAPParse {
    /// Every capability the server named, uppercased: from "* CAPABILITY …" lines and from
    /// "[CAPABILITY …]" codes (servers often put them in the greeting or the login's OK).
    public static func capabilities(_ responses: [IMAPResponse]) -> Set<String> {
        var result: Set<String> = []
        for response in responses {
            if response.isUntagged, response.status == nil {
                let words = response.text.split(separator: " ")
                if words.first?.uppercased() == "CAPABILITY" {
                    for word in words.dropFirst() { result.insert(word.uppercased()) }
                }
            }
            if response.status != nil, response.code == "CAPABILITY", let close = response.text.firstIndex(of: "]") {
                let inside = response.text[response.text.index(after: response.text.startIndex)..<close]
                for word in inside.split(separator: " ").dropFirst() { result.insert(word.uppercased()) }
            }
        }
        return result
    }

    /// The inbox's UIDVALIDITY from "[UIDVALIDITY n]" (the last one, if several).
    public static func uidValidity(_ responses: [IMAPResponse]) -> UInt32? {
        var result: UInt32?
        for response in responses where response.status != nil && response.code == "UIDVALIDITY" {
            if let value = codeArgument(response.text).flatMap({ UInt32($0) }) { result = value }
        }
        return result
    }

    /// The number of mails in the opened mailbox: "* n EXISTS" (the last one).
    public static func messageCount(_ responses: [IMAPResponse]) -> Int? {
        var result: Int?
        for response in responses where response.isUntagged && response.status == nil {
            let words = response.text.split(separator: " ")
            if words.count >= 2, words[1].uppercased() == "EXISTS", let count = Int(words[0]) { result = count }
        }
        return result
    }

    /// The UIDs a search found, ascending and without repeats: from "* SEARCH 4 7 9" (an empty
    /// "* SEARCH" means none) and from an ESEARCH "ALL 4,7:9" if the server sends that instead.
    public static func searchUIDs(_ responses: [IMAPResponse]) -> [UInt32] {
        var found: Set<UInt32> = []
        for response in responses where response.isUntagged && response.status == nil {
            let words = response.text.split(separator: " ")
            guard let first = words.first?.uppercased() else { continue }
            if first == "SEARCH" {
                for word in words.dropFirst() {
                    if let uid = UInt32(word), uid > 0 { found.insert(uid) }
                }
            } else if first == "ESEARCH" {
                if let all = words.firstIndex(where: { $0.uppercased() == "ALL" }), all + 1 < words.count {
                    expand(String(words[all + 1]), into: &found)
                }
            }
        }
        return found.sorted()
    }

    /// The mails in the FETCH responses, ascending by UID. Responses for the same message are
    /// merged (a server may send its data in pieces); responses without a UID are skipped. The
    /// body is decoded and cut to `bodyLimit` characters (no cut when 0 or less).
    public static func fetchedMails(_ responses: [IMAPResponse], bodyLimit: Int) -> [FetchedMail] {
        var order: [UInt32] = []
        var items: [UInt32: [String: IMAPValue]] = [:]
        for response in responses where response.isUntagged && response.status == nil {
            let words = response.text.split(separator: " ", maxSplits: 2)
            guard words.count >= 2, words[1].uppercased().hasPrefix("FETCH"), UInt32(words[0]) != nil else { continue }
            let values = IMAPSyntax.values([UInt8](response.raw))
            guard values.count >= 4, case .atom(let number) = values[1], let sequence = UInt32(number),
                  case .atom(let word) = values[2], word.uppercased() == "FETCH",
                  case .list(let list) = values[3] else { continue }
            if items[sequence] == nil { order.append(sequence) }
            var attributes = items[sequence] ?? [:]
            var index = 0
            while index + 1 < list.count {
                if case .atom(let name) = list[index] {
                    attributes[name.uppercased()] = list[index + 1]
                }
                index += 2
            }
            items[sequence] = attributes
        }
        var mails: [FetchedMail] = []
        var seen: Set<UInt32> = []
        for sequence in order {
            guard let attributes = items[sequence], let mail = mail(attributes, bodyLimit: bodyLimit),
                  !seen.contains(mail.uid) else { continue }
            seen.insert(mail.uid)
            mails.append(mail)
        }
        return mails.sorted { $0.uid < $1.uid }
    }

    // MARK: - One mail

    static func mail(_ attributes: [String: IMAPValue], bodyLimit: Int) -> FetchedMail? {
        guard let uid = attributes["UID"]?.number.flatMap({ UInt32(exactly: $0) }), uid > 0 else { return nil }

        // The header fields and the body come as their own sections; a whole message (BODY[]
        // or RFC822) is split, in case a server or a later fetch sends that instead.
        var header: Data?
        var body: Data?
        for (name, value) in attributes.sorted(by: { $0.key < $1.key }) {
            if header == nil, name.hasPrefix("BODY[HEADER") || name == "RFC822.HEADER" { header = value.data }
            if body == nil, name.hasPrefix("BODY[TEXT]") || name == "RFC822.TEXT" { body = value.data }
        }
        // Sorted, so the choice doesn't depend on the dictionary's order (it differs per process).
        if header == nil || body == nil,
           let whole = attributes.sorted(by: { $0.key < $1.key })
               .first(where: { $0.key.hasPrefix("BODY[]") || $0.key == "RFC822" })?.value.data {
            let (wholeHeader, wholeBody) = MIME.splitHeader([UInt8](whole)[...])
            if header == nil { header = Data(wholeHeader) }
            if body == nil { body = Data(wholeBody) }
        }

        let headers = MIME.headerFields(header ?? Data())
        func field(_ name: String) -> String? { MIME.field(name, in: headers) }

        var mail = FetchedMail(uid: uid)
        mail.messageID = field("message-id").flatMap(messageID)
        mail.gmailMessageID = attributes["X-GM-MSGID"]?.number
        mail.gmailThreadID = attributes["X-GM-THRID"]?.number
        let written = field("date").flatMap(MIME.date)
        let arrival = attributes["INTERNALDATE"]?.text.flatMap(MIME.date)
        // The sender's clock writes the Date header. One more than a day after the server got the
        // mail, or before 2001 (a clock that was never set), is wrong: the server's time counts
        // then. An older header with a new arrival stays (mail collected or imported from elsewhere).
        if let written, let arrival,
           written > arrival.addingTimeInterval(86_400) || written < Date(timeIntervalSince1970: 978_307_200) {
            mail.date = arrival
        } else {
            mail.date = written ?? arrival
        }
        mail.from = field("from").flatMap { MIME.addresses($0).first }
        mail.replyTo = field("reply-to").flatMap { MIME.addresses($0).first }
        mail.to = MIME.fields("to", in: headers).flatMap(MIME.addresses)
        mail.cc = MIME.fields("cc", in: headers).flatMap(MIME.addresses)
        // The topmost of the two is the last server's: Postfix writes X-Original-To (the alias)
        // above its Delivered-To (the mailbox); ones further down come from list servers on the way.
        mail.deliveredTo = headers.first { ["delivered-to", "x-original-to"].contains($0.0.lowercased()) }
            .flatMap { deliveredTo($0.1) }
        mail.subject = field("subject").map(MIME.decodeHeader) ?? ""
        mail.listID = field("list-id").flatMap(listID)
        mail.isAutomated = isAutomated(headers)
        if case .list(let flags) = attributes["FLAGS"] {
            mail.flags = flags.compactMap { $0.text }
        }
        mail.size = attributes["RFC822.SIZE"]?.number.flatMap { Int(exactly: $0) }
        mail.text = MIME.bodyText(headers: headers, body: body ?? Data(), limit: bodyLimit)
        return mail
    }

    /// Bulk, list and machine-sent mail: Precedence bulk/list/junk, an Auto-Submitted other
    /// than "no" (RFC 3834), or a List-Unsubscribe header.
    static func isAutomated(_ headers: [(String, String)]) -> Bool {
        func token(_ name: String) -> String? {
            guard let value = MIME.field(name, in: headers) else { return nil }
            let first = value.split(whereSeparator: { $0 == ";" || $0 == "(" }).first ?? ""
            let word = first.trimmingCharacters(in: .whitespaces).lowercased()
            return word.isEmpty ? nil : word
        }
        if let precedence = token("precedence"), ["bulk", "list", "junk"].contains(precedence) { return true }
        if let submitted = token("auto-submitted"), submitted != "no" { return true }
        if let unsubscribe = MIME.field("list-unsubscribe", in: headers),
           !unsubscribe.trimmingCharacters(in: .whitespaces).isEmpty { return true }
        return false
    }

    /// "<abc@example.com>" → "abc@example.com"; the first one when there are several.
    static func messageID(_ value: String) -> String? {
        if let open = value.firstIndex(of: "<"), let close = value[open...].firstIndex(of: ">") {
            let inside = value[value.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            return inside.isEmpty ? nil : inside
        }
        let bare = value.trimmingCharacters(in: .whitespaces)
        guard !bare.isEmpty, !bare.contains(" ") else { return nil }
        return bare
    }

    /// The list's identifier inside the angle brackets of `"News" <news.example.com>`, lowercased
    /// (RFC 2919 compares them without case).
    static func listID(_ value: String) -> String? {
        var id = value
        if let open = value.lastIndex(of: "<"), let close = value[open...].firstIndex(of: ">") {
            id = String(value[value.index(after: open)..<close])
        }
        let trimmed = id.trimmingCharacters(in: .whitespaces).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The address in Delivered-To / X-Original-To, lowercased.
    static func deliveredTo(_ value: String) -> String? {
        if let address = MIME.addresses(value).first?.address { return address }
        let trimmed = value.trimmingCharacters(in: .whitespaces).lowercased()
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "42" from "[UIDVALIDITY 42] UIDs valid".
    static func codeArgument(_ text: String) -> String? {
        guard text.hasPrefix("["), let close = text.firstIndex(of: "]") else { return nil }
        let inside = text[text.index(after: text.startIndex)..<close].split(separator: " ")
        return inside.count >= 2 ? String(inside[1]) : nil
    }

    /// Adds the UIDs of a sequence set ("4,7:9") to `found`. Ranges are capped, so a broken
    /// answer can't make Theo count to four billion.
    static func expand(_ set: String, into found: inout Set<UInt32>) {
        for part in set.split(separator: ",") {
            let bounds = part.split(separator: ":")
            if bounds.count == 1, let uid = UInt32(bounds[0]), uid > 0 {
                found.insert(uid)
            } else if bounds.count == 2, let a = UInt32(bounds[0]), let b = UInt32(bounds[1]) {
                let low = max(min(a, b), 1)
                let high = max(a, b)
                guard high >= low, high - low < 100_000 else { continue }
                for uid in low...high { found.insert(uid) }
            }
        }
    }
}

/// A value in an IMAP response's data: an atom (also numbers and flags), a string (quoted or a
/// literal, as bytes), NIL or a parenthesized list.
indirect enum IMAPValue: Equatable {
    case atom(String)
    case string(Data)
    case nilValue
    case list([IMAPValue])

    /// The bytes of a string; an atom's text as bytes; nothing for NIL and lists.
    var data: Data? {
        switch self {
        case .string(let data): return data
        case .atom(let text): return Data(text.utf8)
        case .nilValue, .list: return nil
        }
    }

    /// A string or an atom as text (UTF-8; anything else as Windows-1252).
    var text: String? {
        switch self {
        case .string(let data): return MIME.decode(data, charset: nil)
        case .atom(let text): return text
        case .nilValue, .list: return nil
        }
    }

    /// An unsigned number ("4821", Gmail's 64-bit IDs).
    var number: UInt64? {
        guard let text = text?.trimmingCharacters(in: .whitespaces) else { return nil }
        return UInt64(text)
    }
}

/// Reads IMAP response data as nested values. A FETCH's attribute names hold spaces and
/// parentheses inside their brackets ("BODY[HEADER.FIELDS (FROM TO)]"), so brackets are read as
/// part of the name; literals are taken by their byte count. Broken or cut-off data ends a list
/// early instead of failing: whatever came before is kept.
struct IMAPSyntax {
    let bytes: [UInt8]
    var index = 0
    /// How many lists are open. Real responses nest a few levels; one nesting deeper than
    /// `deepestList` is cut there, as each level is a nested call and a hostile or broken server
    /// could otherwise nest until the stack runs out.
    var depth = 0
    static let deepestList = 64

    /// The top-level values of one response ("*", "12", "FETCH", (…)).
    static func values(_ bytes: [UInt8]) -> [IMAPValue] {
        var reader = IMAPSyntax(bytes: bytes)
        var result: [IMAPValue] = []
        while true {
            reader.skipSpaces()
            guard reader.index < bytes.count, !reader.atLineEnd else { break }
            if bytes[reader.index] == UInt8(ascii: ")") {
                reader.index += 1
                continue
            }
            guard let value = reader.value() else { break }
            result.append(value)
        }
        return result
    }

    private var atLineEnd: Bool {
        bytes[index] == 0x0D || bytes[index] == 0x0A
    }

    private mutating func skipSpaces() {
        while index < bytes.count, bytes[index] == 0x20 || bytes[index] == 0x09 { index += 1 }
    }

    private mutating func value() -> IMAPValue? {
        guard index < bytes.count else { return nil }
        switch bytes[index] {
        case UInt8(ascii: "("):
            guard depth < IMAPSyntax.deepestList else {
                index = bytes.count
                return nil
            }
            index += 1
            depth += 1
            defer { depth -= 1 }
            return .list(list())
        case UInt8(ascii: "\""):
            return .string(quoted())
        case UInt8(ascii: "{"):
            if let literal = literal() { return .string(literal) }
            return atom()
        case UInt8(ascii: "~") where index + 1 < bytes.count && bytes[index + 1] == UInt8(ascii: "{"):
            let before = index
            index += 1
            if let literal = literal() { return .string(literal) }
            index = before
            return atom()
        default:
            return atom()
        }
    }

    private mutating func list() -> [IMAPValue] {
        var items: [IMAPValue] = []
        while true {
            skipSpaces()
            guard index < bytes.count, !atLineEnd else { return items }
            if bytes[index] == UInt8(ascii: ")") {
                index += 1
                return items
            }
            guard let item = value() else { return items }
            items.append(item)
        }
    }

    /// "…" with backslash escapes; an unclosed one runs to the line end.
    private mutating func quoted() -> Data {
        index += 1
        var result: [UInt8] = []
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\"") {
                index += 1
                return Data(result)
            }
            if byte == 0x0D || byte == 0x0A { return Data(result) }
            if byte == UInt8(ascii: "\\"), index + 1 < bytes.count {
                result.append(bytes[index + 1])
                index += 2
                continue
            }
            result.append(byte)
            index += 1
        }
        return Data(result)
    }

    /// "{n}\r\n" and n bytes (fewer when the data is cut off); nil (nothing read) when the
    /// braces don't hold a number.
    private mutating func literal() -> Data? {
        var cursor = index + 1
        // 64-bit, so ten digits can't overflow where Int has 32 bits (the watch builds this too).
        var size: Int64 = 0
        var digits = 0
        while cursor < bytes.count, bytes[cursor] >= 0x30, bytes[cursor] <= 0x39, digits < 10 {
            size = size * 10 + Int64(bytes[cursor] - 0x30)
            digits += 1
            cursor += 1
        }
        if cursor < bytes.count, bytes[cursor] == UInt8(ascii: "+") { cursor += 1 }
        guard digits > 0, cursor < bytes.count, bytes[cursor] == UInt8(ascii: "}") else { return nil }
        cursor += 1
        if cursor < bytes.count, bytes[cursor] == 0x0D { cursor += 1 }
        if cursor < bytes.count, bytes[cursor] == 0x0A { cursor += 1 }
        let end = Int(min(Int64(cursor) + size, Int64(bytes.count)))
        index = end
        return Data(bytes[cursor..<end])
    }

    /// An atom, number or flag, with any "[…]" section and "<…>" origin it carries.
    private mutating func atom() -> IMAPValue {
        let start = index
        var depth = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x0D || byte == 0x0A { break }
            if depth > 0 {
                if byte == UInt8(ascii: "]") { depth -= 1 }
                index += 1
                continue
            }
            if byte == UInt8(ascii: "[") {
                depth += 1
                index += 1
                continue
            }
            if byte == 0x20 || byte == 0x09 || byte == UInt8(ascii: "(") || byte == UInt8(ascii: ")")
                || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "{") {
                break
            }
            index += 1
        }
        if index == start {
            // A character no value starts with: step over it so reading goes on.
            index += 1
            return .atom(String(decoding: bytes[start..<index], as: UTF8.self))
        }
        let text = String(decoding: bytes[start..<index], as: UTF8.self)
        return text.uppercased() == "NIL" ? .nilValue : .atom(text)
    }
}
