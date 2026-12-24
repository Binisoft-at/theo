import Foundation

/// One mailbox address as a mail header names it: "Alex Example <alex@example.com>".
/// `address` is lowercased and trimmed; `name` is the decoded display name, if any.
public struct MailAddress: Codable, Sendable, Equatable, Hashable {
    public var name: String?
    public var address: String

    public init(name: String? = nil, address: String) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = (trimmed?.isEmpty ?? true) ? nil : trimmed
        self.address = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The part after "@" ("example.com"), or "" when there is none.
    public var domain: String {
        guard let at = address.lastIndex(of: "@") else { return "" }
        return String(address[address.index(after: at)...])
    }

    /// The name when there is one, else the address.
    public var shown: String { name ?? address }
}

/// One mail as an IMAP fetch delivers it, already decoded: the headers Theo reads and the
/// body as plain text. The IMAP layer (`IMAPParse.fetchedMails`) makes these; the mail model
/// (`MailMessage`) is built from them.
public struct FetchedMail: Sendable, Equatable {
    public var uid: UInt32
    /// The Message-ID header without its angle brackets, or nil when the mail has none.
    public var messageID: String?
    /// Gmail's X-GM-MSGID and X-GM-THRID (only when the server offers X-GM-EXT-1).
    public var gmailMessageID: UInt64?
    public var gmailThreadID: UInt64?
    /// The Date header; the server's INTERNALDATE when the header is missing, unreadable, more
    /// than a day after the INTERNALDATE or before 2001.
    public var date: Date?
    public var from: MailAddress?
    public var replyTo: MailAddress?
    public var to: [MailAddress]
    public var cc: [MailAddress]
    /// Delivered-To or X-Original-To, lowercased (the address the mail was delivered to).
    public var deliveredTo: String?
    /// The decoded Subject ("" when there is none).
    public var subject: String
    /// The List-Id value without angle brackets ("news.example.com"), or nil.
    public var listID: String?
    /// True for bulk, list and machine-sent mail: Precedence bulk/list/junk, an
    /// Auto-Submitted other than "no", or a List-Unsubscribe header.
    public var isAutomated: Bool
    /// IMAP flags as the server sent them ("\\Seen", "\\Flagged"…).
    public var flags: [String]
    /// RFC822.SIZE, when sent.
    public var size: Int?
    /// The body as plain text: the first text/plain part, else text/html turned into text;
    /// transfer encoding and charset decoded, whitespace tidied, cut to the fetch's limit.
    public var text: String

    public init(uid: UInt32, messageID: String? = nil, gmailMessageID: UInt64? = nil, gmailThreadID: UInt64? = nil,
                date: Date? = nil, from: MailAddress? = nil, replyTo: MailAddress? = nil, to: [MailAddress] = [],
                cc: [MailAddress] = [], deliveredTo: String? = nil, subject: String = "", listID: String? = nil,
                isAutomated: Bool = false, flags: [String] = [], size: Int? = nil, text: String = "") {
        self.uid = uid
        self.messageID = messageID
        self.gmailMessageID = gmailMessageID
        self.gmailThreadID = gmailThreadID
        self.date = date
        self.from = from
        self.replyTo = replyTo
        self.to = to
        self.cc = cc
        self.deliveredTo = deliveredTo
        self.subject = subject
        self.listID = listID
        self.isAutomated = isAutomated
        self.flags = flags
        self.size = size
        self.text = text
    }
}
