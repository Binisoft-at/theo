import Foundation

/// Mail keys: how analyses, decisions, memory and tasks refer to one mail. A key is
/// "<account id>|<message id>", so it is the same on every device (the Message-ID header is
/// global); a mail without one falls back to its IMAP UID, which only that mailbox knows.
public enum MailKey {
    public static func make(accountID: String, messageID: String?, uidValidity: UInt32, uid: UInt32) -> String {
        if let id = messageID.map(normalizedMessageID), !id.isEmpty {
            return accountID + "|" + id
        }
        return accountID + "|uid:" + String(uidValidity) + ":" + String(uid)
    }

    /// A Message-ID as keys use it: trimmed, without angle brackets, lowercased.
    public static func normalizedMessageID(_ text: String) -> String {
        var id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.hasPrefix("<") { id.removeFirst() }
        if id.hasSuffix(">") { id.removeLast() }
        return id.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// A short fixed-length form of a key for a task's extras: FNV-1a (64 bit) over the UTF-8
    /// bytes as 16 lowercase hex digits. Written by hand because Swift's own hashing is seeded
    /// per process, and the value must be the same on every device and every launch.
    public static func hash(_ key: String) -> String {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01b3
        }
        let hex = String(value, radix: 16)
        return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }
}

/// One mail as Theo keeps it: the headers it shows and sorts by, the address it came to and
/// its text. Kept in the local cache only (not synced); everything synced refers to `key`.
public struct MailMessage: Codable, Sendable, Identifiable, Equatable {
    public var key: String
    public var accountID: String
    public var uid: UInt32
    public var uidValidity: UInt32
    /// The Message-ID without angle brackets, as sent (for Gmail's search link).
    public var messageID: String?
    public var gmailMessageID: UInt64?
    public var gmailThreadID: UInt64?
    public var date: Date
    public var from: MailAddress?
    public var replyTo: MailAddress?
    public var to: [MailAddress]
    public var cc: [MailAddress]
    /// The address the mail came to, for the account chip: an alias or second address when
    /// the headers show one, else the account's own address.
    public var receivedAt: String
    public var subject: String
    public var listID: String?
    public var isAutomated: Bool
    public var text: String

    public var id: String { key }

    public init(key: String, accountID: String, uid: UInt32 = 0, uidValidity: UInt32 = 0, messageID: String? = nil,
                gmailMessageID: UInt64? = nil, gmailThreadID: UInt64? = nil, date: Date, from: MailAddress? = nil,
                replyTo: MailAddress? = nil, to: [MailAddress] = [], cc: [MailAddress] = [], receivedAt: String,
                subject: String = "", listID: String? = nil, isAutomated: Bool = false, text: String = "") {
        self.key = key
        self.accountID = accountID
        self.uid = uid
        self.uidValidity = uidValidity
        self.messageID = messageID
        self.gmailMessageID = gmailMessageID
        self.gmailThreadID = gmailThreadID
        self.date = date
        self.from = from
        self.replyTo = replyTo
        self.to = to
        self.cc = cc
        self.receivedAt = receivedAt
        self.subject = subject
        self.listID = listID
        self.isAutomated = isAutomated
        self.text = text
    }

    /// A fetched mail of an account. `now` stands in for a mail without any usable date, and no
    /// date lies more than a day ahead of it: a mail dated in the future would sit on top for good.
    public init(fetched: FetchedMail, account: MailAccount, uidValidity: UInt32, now: Date = Date()) {
        self.init(key: MailKey.make(accountID: account.id, messageID: fetched.messageID, uidValidity: uidValidity, uid: fetched.uid),
                  accountID: account.id, uid: fetched.uid, uidValidity: uidValidity, messageID: fetched.messageID,
                  gmailMessageID: fetched.gmailMessageID, gmailThreadID: fetched.gmailThreadID,
                  date: min(fetched.date ?? now, now.addingTimeInterval(86_400)),
                  from: fetched.from, replyTo: fetched.replyTo, to: fetched.to, cc: fetched.cc,
                  receivedAt: MailMessage.receivedAddress(fetched: fetched, account: account), subject: fetched.subject,
                  listID: fetched.listID, isAutomated: fetched.isAutomated, text: fetched.text)
    }

    /// Who sent it, for showing and for sender bundles: From, or Reply-To when there is no From.
    public var sender: MailAddress? { from ?? replyTo }

    /// Who a reply goes to: Reply-To when the mail names one, else From.
    public var replyAddress: MailAddress? { replyTo ?? from }

    /// The address a fetched mail came to. Delivered-To wins when it names another address than
    /// the mailbox (the server wrote it, and it shows an alias or a forwarded address); then
    /// To/Cc naming the account itself; then the first To address at the account's domain (an
    /// alias on an own domain); else the account address. Many servers write the mailbox itself
    /// as Delivered-To once they have resolved an alias, so that alone says nothing.
    static func receivedAddress(fetched: FetchedMail, account: MailAccount) -> String {
        let own = account.address.lowercased()
        if let delivered = fetched.deliveredTo.flatMap(plainAddress), delivered != own { return delivered }
        let named = fetched.to + fetched.cc
        if named.contains(where: { $0.address == own }) { return own }
        let domain = MailAddress(address: own).domain
        if !domain.isEmpty, let alias = fetched.to.first(where: { $0.domain == domain }) { return alias.address }
        return own
    }

    /// The address inside a Delivered-To value. Some providers write more than the address
    /// ("GMX delivery to alex@example.net"), so this takes the one word with an "@".
    static func plainAddress(_ value: String) -> String? {
        let words = value.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," || $0 == ";" })
        guard let word = words.last(where: { $0.contains("@") }) else { return nil }
        let cleaned = word.trimmingCharacters(in: CharacterSet(charactersIn: "<>\"'()"))
        let address = MailAddress(address: cleaned)
        return address.domain.isEmpty ? nil : address.address
    }

    /// The notes of a task made from this mail: the summary (or the suggestion's own notes),
    /// then where it came from, so the task still makes sense once the mail is gone.
    public func taskNotes(summary: String?, suggestionNotes: String = "", calendar: Calendar) -> String {
        var parts: [String] = []
        let summaryText = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !summaryText.isEmpty { parts.append(summaryText) }
        let extra = suggestionNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty && extra != summaryText { parts.append(extra) }
        var origin: [String] = []
        if let sender {
            origin.append("From: " + (sender.name.map { $0 + " <" + sender.address + ">" } ?? sender.address))
        }
        let subjectText = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if !subjectText.isEmpty { origin.append("Subject: " + subjectText) }
        origin.append("Received: " + MailText.dayAndTime(date, calendar: calendar))
        parts.append(origin.joined(separator: " · "))
        return parts.joined(separator: "\n")
    }
}

extension MailMessage {
    /// One copy of a mail that reached several of the owner's accounts (sent to two of his
    /// addresses, or forwarded from one to another): the same Message-ID. Without this each copy
    /// is listed, paid for and suggested on its own. The higher `rank` stays: the copy the owner
    /// decided on beats one Theo analysed, which beats an unknown one, so a twin arriving a run
    /// later never brings a handled suggestion back; on a tie the one of the account whose id
    /// sorts first, the same on every device. Mails without a Message-ID all stay; the order is
    /// kept.
    public static func withoutTwins(_ list: [MailMessage], rank: (String) -> Int = { _ in 0 }) -> [MailMessage] {
        func twinID(_ m: MailMessage) -> String? {
            guard let id = m.messageID.map(MailKey.normalizedMessageID), !id.isEmpty else { return nil }
            return id
        }
        var kept: [String: MailMessage] = [:]
        for m in list {
            guard let id = twinID(m) else { continue }
            guard let other = kept[id] else {
                kept[id] = m
                continue
            }
            let ro = rank(other.key), rm = rank(m.key)
            let keepOther = ro != rm ? ro > rm : (other.accountID, other.key) <= (m.accountID, m.key)
            if !keepOther { kept[id] = m }
        }
        return list.filter { m in twinID(m).map { kept[$0]?.key == m.key } ?? true }
    }

    /// The owner's decisions (by mail key), with what he chose for a copy of the same mail in
    /// another of `accountIDs` filled in for each of `messages`. A device keeps one copy
    /// (`withoutTwins`) and never fetches the other again, while a device that had only the
    /// other account's password listed and decided on that one. The message's own choice wins
    /// field by field; of several copies' decisions the newest counts.
    public static func decisionsWithTwins(_ decisions: [String: MailDecision], messages: [MailMessage],
                                          accountIDs: [String]) -> [String: MailDecision] {
        guard !decisions.isEmpty else { return decisions }
        let others = Array(Set(accountIDs)).sorted()
        var result = decisions
        for m in messages {
            guard let id = m.messageID.map(MailKey.normalizedMessageID), !id.isEmpty else { continue }
            let twins = others.filter { $0 != m.accountID }.compactMap { account -> MailDecision? in
                guard let d = decisions[MailKey.make(accountID: account, messageID: m.messageID, uidValidity: 0, uid: 0)],
                      !d.deleted else { return nil }
                return d
            }
            guard let twin = twins.max(by: { $0.updatedAt != $1.updatedAt ? $0.updatedAt < $1.updatedAt : $0.key < $1.key })
            else { continue }
            guard var own = decisions[m.key], !own.deleted else {
                result[m.key] = twin
                continue
            }
            if own.category == nil { own.category = twin.category }
            if own.topic == nil { own.topic = twin.topic }
            if own.task == nil {
                own.task = twin.task
                own.taskID = twin.taskID
            }
            result[m.key] = own
        }
        return result
    }
}

/// Small text helpers shared by the mail and AI code. Dates are written by hand (not with a
/// formatter) so they read the same on every platform and in every region.
enum MailText {
    static let weekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    static func padded(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }

    /// "2026-12-22".
    static func day(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return padded(c.year ?? 0, 4) + "-" + padded(c.month ?? 0, 2) + "-" + padded(c.day ?? 0, 2)
    }

    /// "2026-12-22 09:14".
    static func dayAndTime(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return day(date, calendar: calendar) + " " + padded(c.hour ?? 0, 2) + ":" + padded(c.minute ?? 0, 2)
    }

    /// "Tuesday" (in English, as the prompts are).
    static func weekday(_ date: Date, calendar: Calendar) -> String {
        let index = calendar.component(.weekday, from: date) - 1
        return weekdays.indices.contains(index) ? weekdays[index] : ""
    }

    /// One line: newlines and runs of spaces become one space, cut to `limit` with "…".
    static func oneLine(_ text: String, limit: Int) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        let line = words.joined(separator: " ")
        guard line.count > limit else { return line }
        return String(line.prefix(max(0, limit - 1))) + "…"
    }

    /// A number as the prompts write it: at most two decimals, no trailing zeros ("0.25", "1").
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let rounded = (value * 100).rounded() / 100
        if rounded == rounded.rounded(), abs(rounded) < 1e15 { return String(Int64(rounded)) }
        return String(rounded)
    }
}
