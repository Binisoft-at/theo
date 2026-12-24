import Foundation

/// The links behind "Respond": the mail itself in Gmail, the provider's webmail, and replies
/// through the Gmail app or the default mail app. Built here so they are tested; the app only
/// opens them.
public enum MailLinks {
    /// Where "Open" goes: for Gmail the message itself, else the account's webmail page (its
    /// own, else the provider's); nil for an own domain without one.
    public static func open(_ m: MailMessage, account: MailAccount) -> URL? {
        if account.provider.isGmail {
            return gmailMessage(address: account.address, gmailMessageID: m.gmailMessageID, messageID: m.messageID)
        }
        let own = account.webmailURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        let page = (own?.isEmpty ?? true) ? account.provider.defaultWebmail : own
        return page.flatMap(webPage)
    }

    /// A message in Gmail on the web, which the Gmail app also opens when it is installed:
    /// by X-GM-MSGID (its hex form is the id Gmail's own links use), else by searching for the
    /// Message-ID, else the inbox of that account.
    public static func gmailMessage(address: String, gmailMessageID: UInt64?, messageID: String?) -> URL? {
        let mailbox = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !mailbox.isEmpty else { return nil }
        let base = "https://mail.google.com/mail/u/" + escaped(mailbox, keeping: pathCharacters) + "/"
        if let gmailMessageID {
            return URL(string: base + "#all/" + String(gmailMessageID, radix: 16))
        }
        if let id = messageID.map(bareMessageID), !id.isEmpty {
            return URL(string: base + "#search/rfc822msgid%3A" + escaped(id, keeping: unreserved))
        }
        return URL(string: base + "#inbox")
    }

    /// A reply in the Gmail app: googlegmail:///co?to=…&subject=Re%3A%20…
    public static func gmailReply(_ m: MailMessage) -> URL? {
        guard let to = m.replyAddress?.address, !to.isEmpty else { return nil }
        var query = "to=" + escaped(to, keeping: unreserved)
        let subject = replySubject(m.subject)
        if !subject.isEmpty { query += "&subject=" + escaped(subject, keeping: unreserved) }
        return URL(string: "googlegmail:///co?" + query)
    }

    /// A reply in the default mail app: mailto:sender?subject=Re%3A%20…
    public static func mailtoReply(_ m: MailMessage) -> URL? {
        guard let to = m.replyAddress?.address, !to.isEmpty else { return nil }
        var text = "mailto:" + escaped(to, keeping: pathCharacters)
        let subject = replySubject(m.subject)
        if !subject.isEmpty { text += "?subject=" + escaped(subject, keeping: unreserved) }
        return URL(string: text)
    }

    /// "Re: " before the subject, unless it already is a reply ("Re:", or German "AW:").
    public static func replySubject(_ subject: String) -> String {
        let trimmed = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("re:") || lower.hasPrefix("aw:") || lower.hasPrefix("antw:") { return trimmed }
        return "Re: " + trimmed
    }

    /// A typed webmail address as a link ("webmail.example.org" gets https://).
    static func webPage(_ text: String) -> URL? {
        let full = text.contains("://") ? text : "https://" + text
        guard let url = URL(string: full), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    static func bareMessageID(_ text: String) -> String {
        var id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.hasPrefix("<") { id.removeFirst() }
        if id.hasSuffix(">") { id.removeLast() }
        return id
    }

    /// RFC 3986's unreserved characters: everything else is escaped, so "+", "&", "=" and "#"
    /// in a subject survive as themselves.
    static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".unicodeScalars)
    /// What an address may keep in a path ("@" and "+" are fine there).
    static let pathCharacters = unreserved.union("@+".unicodeScalars)

    /// Percent-escapes every UTF-8 byte of a character not in `keeping`.
    static func escaped(_ text: String, keeping allowed: Set<Unicode.Scalar>) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            if allowed.contains(scalar) {
                result.unicodeScalars.append(scalar)
            } else {
                for byte in String(scalar).utf8 {
                    let hex = String(byte, radix: 16, uppercase: true)
                    result += "%" + (hex.count == 1 ? "0" + hex : hex)
                }
            }
        }
        return result
    }
}
