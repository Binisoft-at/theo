import Foundation
@testable import TheoCore

/// Made-up accounts and mails for the mail and AI tests (example domains only).
enum MailCoreFixture {
    /// Wednesday, 2026-12-23, 04:26:40 UTC.
    static let now = Date(timeIntervalSince1970: 1_798_000_000)

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    static func ago(minutes: Double) -> Date { now.addingTimeInterval(-minutes * 60) }

    static let gmail = MailAccount(id: "acc-g", label: "Gmail", address: "alex@example.com", provider: .gmail, host: "imap.gmail.com",
                                   username: "alex@example.com", colorIndex: 0, updatedAt: now)
    static let gmx = MailAccount(id: "acc-x", label: "GMX", address: "alex@example.net", provider: .gmx, host: "imap.gmx.net",
                                 username: "alex@example.net", colorIndex: 1, updatedAt: now)
    static let own = MailAccount(id: "acc-o", label: "example.org", address: "hello@example.org", provider: .custom,
                                 host: "imap.example.org", username: "hello@example.org", colorIndex: 2, updatedAt: now)

    static func mail(_ name: String, account: MailAccount = gmail, minutesAgo: Double = 10, from: String = "sam@example.org",
                     fromName: String? = nil, replyTo: String? = nil, subject: String = "Hello", text: String = "Some text.",
                     listID: String? = nil, automated: Bool = false, gmailID: UInt64? = nil, messageID: String? = nil) -> MailMessage {
        let id = messageID ?? (name + "@mail.example.org")
        return MailMessage(key: MailKey.make(accountID: account.id, messageID: id, uidValidity: 7, uid: 1), accountID: account.id,
                           uid: 1, uidValidity: 7, messageID: id, gmailMessageID: gmailID, date: ago(minutes: minutesAgo),
                           from: MailAddress(name: fromName, address: from), replyTo: replyTo.map { MailAddress(address: $0) },
                           to: [MailAddress(address: account.address)], receivedAt: account.address, subject: subject,
                           listID: listID, isAutomated: automated, text: text)
    }

    /// An analysis as Claude writes it now; `topic: nil` for one from before topics existed (1.25).
    static func analysis(_ m: MailMessage, _ category: MailCategory, task: TaskSuggestion? = nil, topic: MailTopic? = .info,
                         sender: String? = nil) -> MailAnalysis {
        MailAnalysis(key: m.key, category: category, confidence: 0.8, summary: "Summary of " + m.subject, reason: "A reason.",
                     task: task, topic: topic, sender: sender, analyzedAt: now)
    }

    static func correction(_ id: String, from: String, to category: MailCategory, mail: String? = nil, daysAgo: Double = 1) -> MailMemoryItem {
        MailMemoryItem(id: id, kind: .correction, date: now.addingTimeInterval(-daysAgo * 86400), mailKey: mail ?? ("k-" + id),
                       from: from, subject: "Subject " + id, aiCategory: .normal, ownerCategory: category)
    }

    static func json(_ data: Data) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]) ?? [:]
    }

    static func json(_ text: String) -> [String: Any] { json(Data(text.utf8)) }

    /// Every object in a schema (also inside arrays and anyOf), with its path.
    static func schemaObjects(_ node: Any, path: String = "$") -> [(String, [String: Any])] {
        var found: [(String, [String: Any])] = []
        if let dict = node as? [String: Any] {
            let types = (dict["type"] as? [String]) ?? (dict["type"] as? String).map { [$0] } ?? []
            if types.contains("object") { found.append((path, dict)) }
            for (key, value) in dict { found += schemaObjects(value, path: path + "." + key) }
        } else if let list = node as? [Any] {
            for (index, value) in list.enumerated() { found += schemaObjects(value, path: path + "[\(index)]") }
        }
        return found
    }

    /// Every keyword used anywhere in a schema (property names excluded).
    static func schemaKeywords(_ node: Any) -> Set<String> {
        var found: Set<String> = []
        if let dict = node as? [String: Any] {
            for (key, value) in dict {
                found.insert(key)
                if key == "properties", let properties = value as? [String: Any] {
                    for property in properties.values { found.formUnion(schemaKeywords(property)) }
                } else {
                    found.formUnion(schemaKeywords(value))
                }
            }
        } else if let list = node as? [Any] {
            for value in list { found.formUnion(schemaKeywords(value)) }
        }
        return found
    }

    /// Problems with a structured-outputs schema: objects without `additionalProperties: false`
    /// or with properties that aren't all required, and keywords outside the allowed few.
    static func schemaProblems(_ text: String) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) else { return ["not JSON"] }
        var problems: [String] = []
        for (path, object) in schemaObjects(root) {
            if (object["additionalProperties"] as? Bool) != false { problems.append(path + ": additionalProperties") }
            let keys = Set(((object["properties"] as? [String: Any]) ?? [:]).keys)
            let required = Set((object["required"] as? [String]) ?? [])
            if keys != required { problems.append(path + ": required \(required.sorted()) vs \(keys.sorted())") }
        }
        let allowed: Set<String> = ["type", "properties", "required", "additionalProperties", "enum", "items", "description", "anyOf"]
        let extra = schemaKeywords(root).subtracting(allowed)
        if !extra.isEmpty { problems.append("keywords \(extra.sorted())") }
        return problems
    }
}
