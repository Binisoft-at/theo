import Foundation

/// Mail format decoding (RFC 5322, 2045–2047): header fields, encoded words, address lists,
/// dates, and the body as plain text (in MIMEBody.swift). Everything here is forgiving: real mail
/// breaks the rules often, and a body fetched with a byte limit can stop anywhere. Nothing
/// throws or traps; what can't be read is left as it is or skipped.
public enum MIME {
    // MARK: - Header fields

    /// The fields of a header block, in order, folded lines joined (RFC 5322 unfolding keeps the
    /// leading space of a continuation line). Values are as written: encoded words stay
    /// encoded, so address lists can be split before names are decoded. The block ends at its
    /// first empty line. Raw 8-bit text is read as UTF-8 (RFC 6532), else as Windows-1252, line by
    /// line: one field with a stray Latin-1 byte (a list's tag, an old relay) mustn't turn the
    /// UTF-8 of every other field into "GrÃ¼ÃŸe".
    public static func headerFields(_ data: Data) -> [(String, String)] {
        let lines = [UInt8](data).split(separator: 0x0A, omittingEmptySubsequences: false).flatMap { piece in
            let bytes = piece.last == 0x0D ? piece.dropLast() : piece
            // A lone CR (old Mac line ends) still ends a line.
            return normalizedLineEnds(decode(Data(bytes), charset: nil)).split(separator: "\n", omittingEmptySubsequences: false)
        }
        var fields: [(String, String)] = []
        for line in lines {
            if line.isEmpty {
                if fields.isEmpty { continue }
                break
            }
            if let first = line.first, first == " " || first == "\t" {
                if !fields.isEmpty { fields[fields.count - 1].1 += line }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, !name.contains(" ") else { continue }
            fields.append((name, String(line[line.index(after: colon)...])))
        }
        return fields.map { ($0.0, $0.1.trimmingCharacters(in: .whitespaces)) }
    }

    /// The first value of a field, by name without case.
    public static func field(_ name: String, in headers: [(String, String)]) -> String? {
        headers.first { $0.0.caseInsensitiveCompare(name) == .orderedSame }?.1
    }

    /// Every value of a field, in order (a sloppy sender can repeat To or Cc).
    public static func fields(_ name: String, in headers: [(String, String)]) -> [String] {
        headers.filter { $0.0.caseInsensitiveCompare(name) == .orderedSame }.map(\.1)
    }

    // MARK: - Encoded words (RFC 2047)

    /// A header value as text: folded lines joined, encoded words ("=?UTF-8?B?…?=",
    /// "=?iso-8859-1?Q?…?=") decoded, whitespace runs made one space. Space between two encoded
    /// words is dropped (that's how long text is split into words), space next to plain text is
    /// kept. Neighbouring words in the same charset are decoded together, because senders split
    /// a multi-byte character across two words. A malformed word stays as written.
    public static func decodeHeader(_ value: String) -> String {
        let scalars = Array(unfold(value).unicodeScalars)
        var output = String.UnicodeScalarView()
        var run: (charset: String, bytes: [UInt8])?
        var gap = String.UnicodeScalarView()
        var afterWord = false

        func flush() {
            guard let pending = run else { return }
            output.append(contentsOf: decode(Data(pending.bytes), charset: pending.charset).unicodeScalars)
            run = nil
        }

        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "=", index + 1 < scalars.count, scalars[index + 1] == "?",
               let word = encodedWord(scalars, at: index) {
                if afterWord {
                    gap = String.UnicodeScalarView()
                }
                if let pending = run, pending.charset == word.charset {
                    run?.bytes.append(contentsOf: word.bytes)
                } else {
                    flush()
                    run = (word.charset, word.bytes)
                }
                afterWord = true
                index = word.end
                continue
            }
            if afterWord, scalar == " " || scalar == "\t" {
                gap.append(scalar)
                index += 1
                continue
            }
            flush()
            if afterWord {
                output.append(contentsOf: gap)
                gap = String.UnicodeScalarView()
                afterWord = false
            }
            output.append(scalar)
            index += 1
        }
        flush()
        output.append(contentsOf: gap)
        return collapsedSpaces(String(output))
    }

    /// The encoded word starting at `start` ("=?charset?B|Q?text?="): its charset (lowercased,
    /// without an RFC 2231 language), its bytes and the index after it.
    static func encodedWord(_ s: [Unicode.Scalar], at start: Int) -> (charset: String, bytes: [UInt8], end: Int)? {
        var index = start + 2
        var charset = String.UnicodeScalarView()
        while index < s.count, s[index] != "?" {
            guard s[index] != " ", s[index] != "\t", charset.count < 64 else { return nil }
            charset.append(s[index])
            index += 1
        }
        guard !charset.isEmpty, index + 2 < s.count, s[index + 2] == "?" else { return nil }
        let encoding = s[index + 1]
        guard encoding == "B" || encoding == "b" || encoding == "Q" || encoding == "q" else { return nil }
        index += 3
        let textStart = index
        while index < s.count, s[index] != "?" {
            if s[index] == "\n" { return nil }
            index += 1
        }
        guard index + 1 < s.count, s[index + 1] == "=" else { return nil }
        let text = Array(s[textStart..<index])
        var name = String(charset).lowercased()
        if let star = name.firstIndex(of: "*") { name = String(name[..<star]) }
        let bytes: [UInt8]
        if encoding == "B" || encoding == "b" {
            bytes = base64Decode(text.map { $0.isASCII ? UInt8($0.value) : 0x20 }, completingTail: true)
        } else {
            bytes = qDecode(text)
        }
        return (name, bytes, index + 2)
    }

    /// The Q encoding of RFC 2047: "_" is a space, "=XX" a byte.
    static func qDecode(_ text: [Unicode.Scalar]) -> [UInt8] {
        var bytes: [UInt8] = []
        var index = 0
        while index < text.count {
            let scalar = text[index]
            if scalar == "_" {
                bytes.append(0x20)
            } else if scalar == "=", index + 2 < text.count,
                      let high = hexValue(text[index + 1]), let low = hexValue(text[index + 2]) {
                bytes.append(high << 4 | low)
                index += 3
                continue
            } else if scalar.isASCII {
                bytes.append(UInt8(scalar.value))
            } else {
                bytes.append(contentsOf: Array(String(scalar).utf8))
            }
            index += 1
        }
        return bytes
    }

    static func hexValue(_ scalar: Unicode.Scalar) -> UInt8? {
        switch scalar.value {
        case 0x30...0x39: return UInt8(scalar.value - 0x30)
        case 0x41...0x46: return UInt8(scalar.value - 0x41 + 10)
        case 0x61...0x66: return UInt8(scalar.value - 0x61 + 10)
        default: return nil
        }
    }

    // MARK: - Addresses

    /// The mailboxes of an address list (From, To, Cc, Reply-To): `Alex Example <alex@example.com>`,
    /// `"Example, Alex" <alex@example.com>`, `alex@example.com (Alex Example)`, a bare address,
    /// and groups (`Team: a@example.com, b@example.com;`, `undisclosed-recipients:;`, which has
    /// none). Names are decoded (encoded words, quotes); addresses lowercased. Entries without an
    /// address are dropped; an unquoted "Example, Alex" in front of an address is kept as its name.
    public static func addresses(_ value: String) -> [MailAddress] {
        let s = Array(unfold(value).unicodeScalars)
        var result: [MailAddress] = []
        var phrase: [String] = []
        var bare: [String] = []
        var word = String.UnicodeScalarView()
        var angle: String?
        var comment: String?
        var carried: [String] = []

        func endWord() {
            guard !word.isEmpty else { return }
            let text = String(word)
            phrase.append(text)
            bare.append(text)
            word = String.UnicodeScalarView()
        }

        func finish(atComma: Bool) {
            endWord()
            defer {
                phrase = []
                bare = []
                angle = nil
                comment = nil
            }
            if let inner = angle {
                let address = angleAddress(inner)
                let words = carried + phrase
                carried = []
                guard !address.isEmpty else { return }
                let name = words.isEmpty ? comment : words.joined(separator: " ")
                result.append(mailbox(name: name, address: address))
                return
            }
            // Without angle brackets a whole address among other words ("Alex Example
            // alex@example.com", "\"Alex\" alex@example.com") is the address and the rest its
            // name. An "@" at a word's edge means the address itself was split ("alex @
            // example.com", "\"alex.example\"@example.com"), so then the words are joined.
            if bare.count > 1, let whole = bare.lastIndex(where: isWholeAddress) {
                let words = carried + phrase.indices.filter { $0 != whole }.map { phrase[$0] }
                carried = []
                result.append(mailbox(name: words.isEmpty ? comment : words.joined(separator: " "), address: bare[whole]))
                return
            }
            let address = bare.joined()
            if address.contains("@") {
                carried = []
                result.append(mailbox(name: comment, address: address))
            } else if atComma, !phrase.isEmpty {
                // "Example, Alex <alex@example.com>" without quotes: the part before the comma
                // belongs to the next name.
                carried = carried + [phrase.joined(separator: " ") + ","]
            } else {
                carried = []
            }
        }

        var index = 0
        while index < s.count {
            let scalar = s[index]
            switch scalar {
            case "\"":
                endWord()
                var text = String.UnicodeScalarView()
                index += 1
                while index < s.count, s[index] != "\"" {
                    if s[index] == "\\", index + 1 < s.count { index += 1 }
                    text.append(s[index])
                    index += 1
                }
                phrase.append(String(text))
                bare.append("\"" + String(text) + "\"")
            case "(":
                endWord()
                var depth = 1
                var text = String.UnicodeScalarView()
                index += 1
                while index < s.count {
                    let c = s[index]
                    if c == "\\", index + 1 < s.count {
                        text.append(s[index + 1])
                        index += 2
                        continue
                    }
                    if c == "(" { depth += 1 }
                    if c == ")" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    text.append(c)
                    index += 1
                }
                let trimmed = String(text).trimmingCharacters(in: .whitespaces)
                if comment == nil, !trimmed.isEmpty { comment = trimmed }
            case "<":
                endWord()
                var text = String.UnicodeScalarView()
                index += 1
                while index < s.count, s[index] != ">" {
                    text.append(s[index])
                    index += 1
                }
                angle = String(text)
            case ",":
                finish(atComma: true)
            case ":" where angle == nil:
                // A group's name: its members follow, the name itself is no mailbox.
                word = String.UnicodeScalarView()
                phrase = []
                bare = []
                carried = []
            case ";":
                finish(atComma: false)
            case " ", "\t", "\r", "\n":
                endWord()
            default:
                word.append(scalar)
            }
            index += 1
        }
        finish(atComma: false)
        return result
    }

    /// "alex@example.com": an "@" with something on both sides, not a quoted name.
    static func isWholeAddress(_ word: String) -> Bool {
        guard let at = word.firstIndex(of: "@"), !word.hasPrefix("\"") else { return false }
        return at != word.startIndex && word.index(after: at) != word.endIndex
    }

    /// The address inside "<…>": without a source route ("@relay.example:") or a "mailto:".
    static func angleAddress(_ inner: String) -> String {
        var address = inner.trimmingCharacters(in: .whitespaces)
        if let colon = address.lastIndex(of: ":") { address = String(address[address.index(after: colon)...]) }
        return address.replacingOccurrences(of: " ", with: "")
    }

    static func mailbox(name: String?, address: String) -> MailAddress {
        var shown = name.map(decodeHeader) ?? ""
        if shown.count >= 2, let first = shown.first, let last = shown.last,
           (first == "'" && last == "'") || (first == "\"" && last == "\"") {
            shown = String(shown.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        let lowered = address.lowercased()
        if shown.lowercased() == lowered { shown = "" }
        return MailAddress(name: shown.isEmpty ? nil : shown, address: lowered)
    }

    // MARK: - Dates

    /// A mail date: RFC 5322 ("Tue, 17 Dec 2026 10:42:00 +0100") and the forms seen in real mail:
    /// no day name, no seconds, two-digit years, zone names (GMT, UTC, CET, CEST, EST…) or none
    /// (UTC), "+01:00", a comment after the zone, the month before the day, IMAP's
    /// "17-Dec-2026 10:42:00 +0100" and "2026-12-17 10:42". Nil when no day, month and year are
    /// found or they make no date.
    public static func date(_ value: String) -> Date? {
        var reader = DateReader()
        for raw in stripComments(value).split(whereSeparator: { $0 == " " || $0 == "," || $0 == "\t" || $0 == "\n" || $0 == "\r" }) {
            reader.read(String(raw))
        }
        return reader.date
    }

    /// Collects a date's parts token by token, whatever order they come in.
    struct DateReader {
        var day: Int?, month: Int?, year: Int?
        var hour = 0, minute = 0, second = 0
        var numericOffset: Int?
        var namedOffset: Int?
        /// "am" or "pm" after a twelve-hour time, as a few mailers write it.
        var meridiem: String?
        /// A time that couldn't be read: the date isn't trusted then (IMAP has INTERNALDATE to fall back on).
        var brokenTime = false

        mutating func read(_ token: String) {
            guard !token.isEmpty else { return }
            let lower = token.lowercased()
            let dashed = lower.split(separator: "-", omittingEmptySubsequences: false)

            // 2026-12-17, maybe with "T10:42:00Z" after it.
            if dashed.count >= 3, dashed[0].count == 4, dashed[0].allSatisfy(\.isASCII), dashed[0].allSatisfy(\.isNumber),
               dashed[1].count <= 2, dashed[1].allSatisfy(\.isNumber) {
                let dayAndTime = dashed[2...].joined(separator: "-").split(separator: "t", maxSplits: 1)
                year = Int(dashed[0])
                month = Int(dashed[1])
                day = dayAndTime.first.flatMap { Int($0) }
                if dayAndTime.count == 2 { read(String(dayAndTime[1])) }
                return
            }
            // 17-Dec-2026, as IMAP writes it.
            if dashed.count == 3, let first = dashed[0].first, first.isNumber {
                for part in dashed { read(String(part)) }
                return
            }
            if let sign = lower.unicodeScalars.first, sign == "+" || sign == "-" {
                if let offset = MIME.zoneOffset(String(lower.dropFirst()), negative: sign == "-"), numericOffset == nil {
                    numericOffset = offset
                }
                return
            }
            if lower.contains(":") {
                // A time, maybe glued to its zone: "10:42:00+0100", "10:42Z".
                var time = Substring(lower)
                if time.hasSuffix("am") || time.hasSuffix("pm") {
                    meridiem = String(time.suffix(2))
                    time = time.dropLast(2)
                }
                if let sign = time.firstIndex(where: { $0 == "+" || $0 == "-" }) {
                    read(String(time[sign...]))
                    time = time[..<sign]
                } else if time.hasSuffix("z") {
                    read("z")
                    time = time.dropLast()
                }
                let parts = time.split(separator: ":", omittingEmptySubsequences: false)
                guard parts.count >= 2, parts[0].count <= 2, parts[1].count <= 2,
                      let h = Int(parts[0]), let m = Int(parts[1]) else {
                    brokenTime = true
                    return
                }
                hour = h
                minute = m
                if parts.count >= 3 { second = Int(parts[2].prefix(while: \.isNumber).prefix(2)) ?? 0 }
                return
            }
            // A number, maybe with the dot German dates put after the day ("17. Dez").
            let digits = lower.hasSuffix(".") ? String(lower.dropLast()) : lower
            if !digits.isEmpty, digits.unicodeScalars.allSatisfy({ $0 >= "0" && $0 <= "9" }), digits.count <= 6,
               let number = Int(digits) {
                if digits.count >= 3 || number > 31 {
                    if year == nil { year = number }
                } else if day == nil {
                    day = number
                } else if year == nil {
                    year = number
                }
                return
            }
            let word = lower.hasSuffix(".") ? String(lower.dropLast()) : lower
            if word == "am" || word == "pm" || word == "a.m" || word == "p.m" {
                meridiem = word.hasPrefix("p") ? "pm" : "am"
                return
            }
            if word.count >= 3, word.allSatisfy(\.isLetter), month == nil,
               let index = MIME.monthKeys.firstIndex(where: { $0.contains(String(word.prefix(3))) }) {
                month = index + 1
                return
            }
            if let offset = MIME.namedZones[word.uppercased()], namedOffset == nil {
                namedOffset = offset
            }
        }

        var date: Date? {
            guard let d = day, let m = month, var y = year, !brokenTime else { return nil }
            if y < 50 { y += 2000 } else if y < 1000 { y += 1900 }
            // Only a twelve-hour time takes "am"/"pm"; a stray word next to "14:00" changes nothing.
            var hour = hour
            if meridiem == "pm", (1...11).contains(hour) { hour += 12 }
            if meridiem == "am", hour == 12 { hour = 0 }
            guard (1...9999).contains(y), (1...12).contains(m), d >= 1, d <= MIME.daysIn(month: m, year: y),
                  (0...23).contains(hour), (0...59).contains(minute), (0...60).contains(second) else { return nil }
            let offset = numericOffset ?? namedOffset ?? 0
            let days = MIME.daysFromCivil(year: y, month: m, day: d)
            // 64-bit, so dates after 2038 don't overflow where Int has 32 bits.
            let seconds = Int64(days) * 86_400 + Int64(hour * 3_600 + minute * 60 + min(second, 59) - offset)
            return Date(timeIntervalSince1970: TimeInterval(seconds))
        }
    }

    /// "+0100", "-0500", "+01:00", "+01" → seconds east of UTC.
    static func zoneOffset(_ digits: String, negative: Bool) -> Int? {
        let plain = digits.replacingOccurrences(of: ":", with: "")
        guard !plain.isEmpty, plain.allSatisfy(\.isNumber), plain.count == 4 || plain.count == 2 else { return nil }
        let value = Int(plain) ?? 0
        let hours = plain.count == 4 ? value / 100 : value
        let minutes = plain.count == 4 ? value % 100 : 0
        guard hours <= 18, minutes < 60 else { return nil }
        let seconds = hours * 3_600 + minutes * 60
        return negative ? -seconds : seconds
    }

    /// Month names, English and the German forms some mailers write, by month.
    static let monthKeys: [Set<String>] = [
        ["jan"], ["feb"], ["mar", "mär", "mrz"], ["apr"], ["may", "mai"], ["jun"], ["jul"], ["aug"],
        ["sep"], ["oct", "okt"], ["nov"], ["dec", "dez"]
    ]

    /// Zone names seen in Date headers, in seconds east of UTC. Ambiguous ones (IST) are left out.
    static let namedZones: [String: Int] = [
        "UT": 0, "UTC": 0, "GMT": 0, "Z": 0, "WET": 0,
        "BST": 3_600, "WEST": 3_600, "CET": 3_600, "MET": 3_600, "MEZ": 3_600,
        "CEST": 7_200, "MEST": 7_200, "MESZ": 7_200, "EET": 7_200, "EEST": 10_800, "MSK": 10_800,
        "EST": -18_000, "EDT": -14_400, "CST": -21_600, "CDT": -18_000,
        "MST": -25_200, "MDT": -21_600, "PST": -28_800, "PDT": -25_200,
        "AKST": -32_400, "AKDT": -28_800, "HST": -36_000,
        "JST": 32_400, "KST": 32_400, "AEST": 36_000, "AEDT": 39_600
    ]

    static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return (year % 4 == 0 && year % 100 != 0) || year % 400 == 0 ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    /// Days since 1970-01-01 of a Gregorian date (the civil-from-days algorithm in reverse),
    /// so no calendar or time zone setting can change the result.
    static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let shiftedMonth = (month + 9) % 12
        let dayOfYear = (153 * shiftedMonth + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    // MARK: - Small text helpers

    /// Removes the line breaks of folded header lines (the space after them stays).
    static func unfold(_ value: String) -> String {
        guard value.unicodeScalars.contains(where: { $0 == "\r" || $0 == "\n" }) else { return value }
        var result = String.UnicodeScalarView()
        for scalar in value.unicodeScalars where scalar != "\r" && scalar != "\n" { result.append(scalar) }
        return String(result)
    }

    /// Tabs, line breaks and other control characters become spaces, runs of spaces one, ends trimmed.
    static func collapsedSpaces(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        var lastWasSpace = true
        for scalar in text.unicodeScalars {
            if scalar.value < 0x20 || scalar == " " || scalar.value == 0x7F || scalar.value == 0xA0 {
                if !lastWasSpace {
                    result.append(" ")
                    lastWasSpace = true
                }
            } else {
                result.append(scalar)
                lastWasSpace = false
            }
        }
        if lastWasSpace, !result.isEmpty { result.removeLast() }
        return String(result)
    }

    /// Text without "(comments)", which dates and some fields carry ("+0100 (CET)").
    static func stripComments(_ value: String) -> String {
        guard value.contains("(") else { return value }
        var result = String.UnicodeScalarView()
        var depth = 0
        for scalar in value.unicodeScalars {
            if scalar == "(" {
                depth += 1
            } else if scalar == ")", depth > 0 {
                depth -= 1
                if depth == 0 { result.append(" ") }
            } else if depth == 0 {
                result.append(scalar)
            }
        }
        return String(result)
    }

    /// "\r\n" and lone "\r" as "\n". (A String treats "\r\n" as one character, so splitting at
    /// "\n" alone would miss it.)
    static func normalizedLineEnds(_ text: String) -> String {
        guard text.unicodeScalars.contains("\r") else { return text }
        var result = String.UnicodeScalarView()
        var afterCR = false
        for scalar in text.unicodeScalars {
            if scalar == "\r" {
                result.append("\n")
                afterCR = true
                continue
            }
            if scalar == "\n", afterCR {
                afterCR = false
                continue
            }
            afterCR = false
            result.append(scalar)
        }
        return String(result)
    }
}
