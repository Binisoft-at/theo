import Foundation

/// The IMAP commands Theo sends (RFC 3501). Each returns one full line ending in "\r\n", ready
/// to write to the connection. Theo only reads: it opens the inbox with EXAMINE (read-only) and
/// fetches with BODY.PEEK, so no mail is ever marked as read, moved or changed.
public enum IMAPCommands {
    /// The header fields Theo fetches: enough to sort and show a mail, to tell bulk mail apart,
    /// to see which address it came to, and to decode the body.
    public static let headerFields = [
        "FROM", "TO", "CC", "REPLY-TO", "SUBJECT", "DATE", "MESSAGE-ID", "LIST-ID", "LIST-UNSUBSCRIBE",
        "PRECEDENCE", "AUTO-SUBMITTED", "DELIVERED-TO", "X-ORIGINAL-TO", "CONTENT-TYPE",
        "CONTENT-TRANSFER-ENCODING"
    ]

    public static func capability(tag: String) -> String {
        "\(tag) CAPABILITY\r\n"
    }

    /// AUTHENTICATE PLAIN with the credentials on the same line (SASL-IR, RFC 4959): one round
    /// trip, for servers that list SASL-IR.
    public static func authenticatePlain(tag: String, user: String, password: String) -> String {
        "\(tag) AUTHENTICATE PLAIN \(plainBase64(user: user, password: password))\r\n"
    }

    /// AUTHENTICATE PLAIN without them: the server answers "+", then `plainCredentials` follows.
    public static func authenticatePlainStart(tag: String) -> String {
        "\(tag) AUTHENTICATE PLAIN\r\n"
    }

    /// The line that answers the "+" after `authenticatePlainStart`: base64 of
    /// "\0user\0password" in UTF-8, ending in "\r\n".
    public static func plainCredentials(user: String, password: String) -> String {
        plainBase64(user: user, password: password) + "\r\n"
    }

    /// LOGIN with both values as quoted strings; nil when one can't be quoted (a line break, NUL
    /// or a non-ASCII character needs a literal). Then AUTHENTICATE PLAIN carries it instead,
    /// as UTF-8 inside base64.
    public static func login(tag: String, user: String, password: String) -> String? {
        guard let quotedUser = quoted(user), let quotedPassword = quoted(password) else { return nil }
        return "\(tag) LOGIN \(quotedUser) \(quotedPassword)\r\n"
    }

    /// Opens the inbox read-only.
    public static func examineInbox(tag: String) -> String {
        "\(tag) EXAMINE \"INBOX\"\r\n"
    }

    /// "a4 UID SEARCH SINCE 17-Dec-2026": the mails from that day on, as UIDs. The day is the
    /// one `date` falls on in the calendar's time zone.
    public static func uidSearchSince(tag: String, date: Date, calendar: Calendar) -> String {
        "\(tag) UID SEARCH SINCE \(searchDate(date, calendar: calendar))\r\n"
    }

    /// Fetches the listed mails: UID, flags, arrival date, size, the header fields above and the
    /// first `bodyBytes` bytes of the body (all of it when `bodyBytes` is 0 or less), plus
    /// Gmail's message and thread IDs when `gmail` (the server lists X-GM-EXT-1). Call it with at
    /// least one UID: the app skips the fetch when the search found none.
    public static func uidFetch(tag: String, uids: [UInt32], gmail: Bool, bodyBytes: Int) -> String {
        let fields = headerFields.joined(separator: " ")
        let partial = bodyBytes > 0 ? "<0.\(bodyBytes)>" : ""
        let gmailItems = gmail ? " X-GM-MSGID X-GM-THRID" : ""
        return "\(tag) UID FETCH \(uidSet(uids)) (UID FLAGS INTERNALDATE RFC822.SIZE "
            + "BODY.PEEK[HEADER.FIELDS (\(fields))] BODY.PEEK[TEXT]\(partial)\(gmailItems))\r\n"
    }

    public static func logout(tag: String) -> String {
        "\(tag) LOGOUT\r\n"
    }

    /// A quoted string ("…" with \ and " escaped), or nil when the value has a character a quoted
    /// string can't hold: CR, LF, NUL or anything outside 7-bit ASCII.
    public static func quoted(_ value: String) -> String? {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0, 0x0A, 0x0D, 0x80...: return nil
            case 0x22, 0x5C:
                result.append("\\")
                result.unicodeScalars.append(scalar)
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    /// UIDs as a compact set: sorted, without repeats, runs as ranges ("1:3,7,9:12"). UID 0
    /// doesn't exist and is left out.
    public static func uidSet(_ uids: [UInt32]) -> String {
        let sorted = Array(Set(uids.filter { $0 > 0 })).sorted()
        var parts: [String] = []
        var index = 0
        while index < sorted.count {
            let first = sorted[index]
            var last = first
            while index + 1 < sorted.count, sorted[index + 1] == last + 1 {
                index += 1
                last = sorted[index]
            }
            parts.append(first == last ? "\(first)" : "\(first):\(last)")
            index += 1
        }
        return parts.joined(separator: ",")
    }

    /// An IMAP date: "7-Dec-2026" (English month names whatever the device's language). IMAP
    /// dates are Gregorian, so a calendar of another kind only lends its time zone.
    public static func searchDate(_ date: Date, calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let parts = gregorian.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 1970
        let month = min(max(parts.month ?? 1, 1), 12)
        let day = parts.day ?? 1
        var yearText = String(year)
        while yearText.count < 4 { yearText = "0" + yearText }
        return "\(day)-\(monthNames[month - 1])-\(yearText)"
    }

    static let monthNames = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// SASL PLAIN (RFC 4616) with no authorization identity: "\0user\0password", base64.
    static func plainBase64(user: String, password: String) -> String {
        var bytes: [UInt8] = [0]
        bytes.append(contentsOf: Array(user.utf8))
        bytes.append(0)
        bytes.append(contentsOf: Array(password.utf8))
        return Data(bytes).base64EncodedString()
    }
}
