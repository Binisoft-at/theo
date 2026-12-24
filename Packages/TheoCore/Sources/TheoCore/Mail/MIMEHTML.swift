import Foundation

extension MIME {
    /// HTML mail as readable text: head, styles, scripts and comments dropped, tags removed,
    /// line breaks where the layout breaks lines (<br>, paragraphs, divs, table rows, list items
    /// with a bullet), entities decoded (named ones such as &nbsp; &amp; &auml; &szlig; &euro;
    /// and numeric ones), whitespace tidied. HTML cut off anywhere (in a tag, a comment, a style
    /// block) gives the text up to the cut.
    public static func htmlToText(_ html: String) -> String {
        tidyLines(htmlText(html)).joined(separator: "\n")
    }

    /// The text of an HTML document before tidying: line breaks from tags, whitespace runs as
    /// single spaces (kept inside <pre>). It works on UTF-8 bytes because all markup is ASCII.
    static func htmlText(_ html: String) -> String {
        let b = Array(html.utf8)
        let n = b.count
        var out: [UInt8] = []
        out.reserveCapacity(n / 2)
        var pre = 0
        var i = 0
        let bullet = Array("• ".utf8)
        /// Where the last list bullet ends: a block that opens right after it ("<li><p>…") stays on
        /// the bullet's line instead of leaving the bullet alone above its text, and a block that
        /// closes right after it ("<li></li>") takes the empty item's bullet away.
        var bulletEnd = -1
        /// The tag being handled is a closing one.
        var closingTag = false
        /// Inside a list item a paragraph is one line, as lists from Gmail and Google Docs wrap
        /// every item in <p>.
        var inListItem = false
        /// Closing tags looked for and not found: none comes later either, so the search isn't
        /// repeated for every further opening tag of a broken mail.
        var missing: Set<String> = []

        /// The output ends in a line break (spaces after it don't count).
        func endsLine(_ count: Int) -> Bool {
            var index = out.count - 1
            while index >= 0, out[index] == 0x20 { index -= 1 }
            var found = 0
            while index >= 0, out[index] == 0x0A, found < count {
                found += 1
                index -= 1
                while index >= 0, out[index] == 0x20 { index -= 1 }
            }
            return found >= count || index < 0
        }
        func dropEmptyBullet() {
            guard out.count == bulletEnd else { return }
            out.removeLast(bullet.count)
            bulletEnd = -1
        }
        func breakLine() {
            if out.count == bulletEnd {
                guard closingTag else { return }
                dropEmptyBullet()
            }
            if !endsLine(1) { out.append(0x0A) }
        }
        func breakParagraph() {
            if out.count == bulletEnd, !closingTag { return }
            breakLine()
            if !inListItem, !endsLine(2) { out.append(0x0A) }
        }
        func search(_ text: String, from start: Int) -> Int? {
            guard !missing.contains(text) else { return nil }
            if let found = find(b, text, from: start, ignoringCase: true) { return found }
            missing.insert(text)
            return nil
        }

        while i < n {
            let c = b[i]
            if c == UInt8(ascii: "<") {
                if starts(b, at: i, with: "<!--") {
                    guard let close = find(b, "-->", from: i + 4) else { break }
                    i = close + 3
                    continue
                }
                var j = i + 1
                let closing = j < n && b[j] == UInt8(ascii: "/")
                if closing { j += 1 }
                guard j < n else { break }
                guard isLetter(b[j]) || (!closing && (b[j] == UInt8(ascii: "!") || b[j] == UInt8(ascii: "?"))) else {
                    // "a < b": a plain "<".
                    out.append(c)
                    i += 1
                    continue
                }
                let nameStart = j
                while j < n, isLetter(b[j]) || (b[j] >= 0x30 && b[j] <= 0x39) { j += 1 }
                let name = String(decoding: b[nameStart..<j], as: UTF8.self).lowercased()
                // The tag's end; a ">" inside a quoted attribute value doesn't end it.
                var k = j
                var quote: UInt8 = 0
                var afterEquals = false
                while k < n {
                    let x = b[k]
                    if quote != 0 {
                        if x == quote { quote = 0 }
                    } else if (x == 0x22 || x == 0x27) && afterEquals {
                        quote = x
                    } else if x == UInt8(ascii: ">") {
                        break
                    }
                    if x == UInt8(ascii: "=") { afterEquals = true } else if x != 0x20 { afterEquals = false }
                    k += 1
                }
                guard k < n else { break }
                let selfClosing = k > i && b[k - 1] == UInt8(ascii: "/")
                i = k + 1

                if !closing, !selfClosing, hiddenElements.contains(name) {
                    if let close = search("</" + name, from: i) {
                        i = find(b, ">", from: close).map { $0 + 1 } ?? n
                    } else if name == "head", let body = search("<body", from: i) {
                        i = body
                    } else if name != "head" {
                        // Cut off inside a style or script: nothing readable follows.
                        i = n
                    }
                    continue
                }
                closingTag = closing
                switch name {
                case "br":
                    out.append(0x0A)
                case "hr":
                    breakLine()
                case "li":
                    dropEmptyBullet()
                    breakLine()
                    inListItem = !closing
                    if !closing {
                        out.append(contentsOf: bullet)
                        bulletEnd = out.count
                    }
                case "ul", "ol":
                    breakLine()
                    inListItem = false
                case "p", "h1", "h2", "h3", "h4", "h5", "h6", "blockquote":
                    breakParagraph()
                case "pre":
                    breakLine()
                    pre = closing ? max(pre - 1, 0) : pre + 1
                case "td", "th":
                    // Cells sit side by side; old HTML often leaves out "</td>".
                    if let last = out.last, last != 0x20, last != 0x0A { out.append(0x20) }
                case _ where lineElements.contains(name):
                    breakLine()
                default:
                    break
                }
                continue
            }
            if c == UInt8(ascii: "&"), let (scalar, length) = entity(b, at: i) {
                if scalar == "\u{A0}" {
                    out.append(0x20)
                } else {
                    out.append(contentsOf: Array(String(scalar).utf8))
                }
                i += length
                continue
            }
            if pre == 0, c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D || c == 0x0C {
                if let last = out.last, last != 0x20, last != 0x0A { out.append(0x20) }
                i += 1
                continue
            }
            if c != 0x0D { out.append(c) }
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// Elements whose content is never shown.
    static let hiddenElements: Set<String> = ["head", "style", "script", "title", "xml", "template", "noscript"]

    /// Block elements that start and end a line.
    static let lineElements: Set<String> = [
        "div", "tr", "table", "dl", "dt", "dd", "section", "article", "header", "footer", "nav",
        "aside", "center", "address", "form", "fieldset", "figure", "figcaption", "main", "caption", "tbody", "thead", "tfoot"
    ]

    /// The character of the entity at `start` ("&amp;", "&#228;", "&#xE4;") and its length, or nil
    /// when it isn't one. Named entities need their ";", except the few that old HTML writes
    /// without it.
    static func entity(_ b: [UInt8], at start: Int) -> (Unicode.Scalar, Int)? {
        var index = start + 1
        guard index < b.count else { return nil }
        if b[index] == UInt8(ascii: "#") {
            index += 1
            let hex = index < b.count && (b[index] == UInt8(ascii: "x") || b[index] == UInt8(ascii: "X"))
            if hex { index += 1 }
            var value: UInt32 = 0
            var digits = 0
            while index < b.count, digits < 8 {
                let byte = b[index]
                let digit: UInt32?
                switch byte {
                case 0x30...0x39: digit = UInt32(byte - 0x30)
                case 0x41...0x46 where hex: digit = UInt32(byte - 0x41 + 10)
                case 0x61...0x66 where hex: digit = UInt32(byte - 0x61 + 10)
                default: digit = nil
                }
                guard let digit else { break }
                value = value * (hex ? 16 : 10) + digit
                digits += 1
                index += 1
            }
            guard digits > 0 else { return nil }
            if index < b.count, b[index] == UInt8(ascii: ";") { index += 1 }
            if value >= 0x80, value <= 0x9F { value = windows1252High[Int(value - 0x80)] }
            let scalar = value == 0 ? nil : Unicode.Scalar(value)
            return (scalar ?? "\u{FFFD}", index - start)
        }
        let nameStart = index
        while index < b.count, index - nameStart < 10, isLetter(b[index]) || (b[index] >= 0x30 && b[index] <= 0x39) { index += 1 }
        guard index > nameStart else { return nil }
        let name = String(decoding: b[nameStart..<index], as: UTF8.self)
        if index < b.count, b[index] == UInt8(ascii: ";") {
            guard let value = namedEntities[name], let scalar = Unicode.Scalar(value) else { return nil }
            return (scalar, index + 1 - start)
        }
        guard bareEntities.contains(name), let value = namedEntities[name], let scalar = Unicode.Scalar(value) else { return nil }
        if index < b.count, b[index] == UInt8(ascii: "=") { return nil }
        return (scalar, index - start)
    }

    /// Entities old HTML writes without their ";".
    static let bareEntities: Set<String> = ["amp", "lt", "gt", "quot", "nbsp"]

    /// The named entities mail uses (German umlauts, quotes and dashes, currency, a few symbols).
    static let namedEntities: [String: UInt32] = [
        "nbsp": 0xA0, "amp": 0x26, "lt": 0x3C, "gt": 0x3E, "quot": 0x22, "apos": 0x27,
        "auml": 0xE4, "ouml": 0xF6, "uuml": 0xFC, "Auml": 0xC4, "Ouml": 0xD6, "Uuml": 0xDC, "szlig": 0xDF,
        "euro": 0x20AC, "cent": 0xA2, "pound": 0xA3, "yen": 0xA5, "copy": 0xA9, "reg": 0xAE, "trade": 0x2122,
        "hellip": 0x2026, "mdash": 0x2014, "ndash": 0x2013, "minus": 0x2212, "laquo": 0xAB, "raquo": 0xBB,
        "lsaquo": 0x2039, "rsaquo": 0x203A, "bdquo": 0x201E, "ldquo": 0x201C, "rdquo": 0x201D,
        "sbquo": 0x201A, "lsquo": 0x2018, "rsquo": 0x2019, "bull": 0x2022, "middot": 0xB7, "deg": 0xB0,
        "plusmn": 0xB1, "times": 0xD7, "divide": 0xF7, "para": 0xB6, "sect": 0xA7, "iexcl": 0xA1,
        "iquest": 0xBF, "ordf": 0xAA, "ordm": 0xBA, "sup1": 0xB9, "sup2": 0xB2, "sup3": 0xB3, "micro": 0xB5,
        "frac12": 0xBD, "frac14": 0xBC, "frac34": 0xBE, "dagger": 0x2020, "Dagger": 0x2021, "permil": 0x2030,
        "prime": 0x2032, "larr": 0x2190, "rarr": 0x2192, "uarr": 0x2191, "darr": 0x2193, "hearts": 0x2665,
        "shy": 0xAD, "zwnj": 0x200C, "zwj": 0x200D, "lrm": 0x200E, "rlm": 0x200F,
        "ensp": 0x2002, "emsp": 0x2003, "thinsp": 0x2009,
        "aacute": 0xE1, "agrave": 0xE0, "acirc": 0xE2, "atilde": 0xE3, "aring": 0xE5, "aelig": 0xE6,
        "Aacute": 0xC1, "Agrave": 0xC0, "Acirc": 0xC2, "Aring": 0xC5, "AElig": 0xC6,
        "ccedil": 0xE7, "Ccedil": 0xC7, "eacute": 0xE9, "egrave": 0xE8, "ecirc": 0xEA, "euml": 0xEB,
        "Eacute": 0xC9, "Egrave": 0xC8, "Ecirc": 0xCA, "iacute": 0xED, "igrave": 0xEC, "icirc": 0xEE,
        "iuml": 0xEF, "ntilde": 0xF1, "Ntilde": 0xD1, "oacute": 0xF3, "ograve": 0xF2, "ocirc": 0xF4,
        "otilde": 0xF5, "oslash": 0xF8, "Oslash": 0xD8, "uacute": 0xFA, "ugrave": 0xF9, "ucirc": 0xFB,
        "yacute": 0xFD, "yuml": 0xFF, "OElig": 0x152, "oelig": 0x153, "Scaron": 0x160, "scaron": 0x161,
        "Yuml": 0x178, "fnof": 0x192, "circ": 0x2C6, "tilde": 0x2DC
    ]

    // MARK: - Byte helpers

    static func isLetter(_ byte: UInt8) -> Bool {
        (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
    }

    static func starts(_ b: [UInt8], at index: Int, with text: String) -> Bool {
        let needle = Array(text.utf8)
        guard index + needle.count <= b.count else { return false }
        return b[index..<(index + needle.count)].elementsEqual(needle)
    }

    /// Where `text` next occurs from `start` (ASCII letters without case when asked).
    static func find(_ b: [UInt8], _ text: String, from start: Int, ignoringCase: Bool = false) -> Int? {
        let needle = Array(text.utf8).map { ignoringCase ? lowered($0) : $0 }
        guard let first = needle.first, needle.count <= b.count else { return nil }
        var index = max(start, 0)
        let last = b.count - needle.count
        while index <= last {
            let byte = ignoringCase ? lowered(b[index]) : b[index]
            if byte == first {
                var matched = true
                for offset in 1..<needle.count {
                    let other = ignoringCase ? lowered(b[index + offset]) : b[index + offset]
                    if other != needle[offset] {
                        matched = false
                        break
                    }
                }
                if matched { return index }
            }
            index += 1
        }
        return nil
    }

    static func lowered(_ byte: UInt8) -> UInt8 {
        byte >= 0x41 && byte <= 0x5A ? byte + 0x20 : byte
    }
}
