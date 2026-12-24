import Foundation

// The Claude Messages API as plain values: what a request sends, what a reply says and what
// an error means. There is no SDK for Swift, so the app sends these over HTTPS itself; keeping
// the wire format here means it is tested on every platform. No model is named anywhere: the
// list comes from the API and the owner chooses.

/// A model the key can use, from GET /v1/models.
public struct ClaudeModel: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var displayName: String
    public var createdAt: Date?
    /// The most output tokens a reply may have.
    public var maxTokens: Int?
    /// Whether replies can be held to a JSON schema (`output_config.format`).
    public var structuredOutputs: Bool
    /// The effort levels it takes ("low", "medium", "high"…), in order.
    public var effortLevels: [String]

    public init(id: String, displayName: String? = nil, createdAt: Date? = nil, maxTokens: Int? = nil,
                structuredOutputs: Bool = false, effortLevels: [String] = []) {
        self.id = id
        self.displayName = displayName ?? id
        self.createdAt = createdAt
        self.maxTokens = maxTokens
        self.structuredOutputs = structuredOutputs
        self.effortLevels = effortLevels
    }

    public func supportsEffort(_ level: String) -> Bool { effortLevels.contains(level) }

    /// `cap` output tokens, or fewer when the model allows fewer. A limit the list didn't name,
    /// or one that makes no sense (0 or less), leaves `cap`: "max_tokens": 0 would be refused.
    public func outputLimit(_ cap: Int) -> Int {
        guard let maxTokens, maxTokens > 0 else { return cap }
        return min(cap, maxTokens)
    }

    /// The effort levels in the order the API ranks them; levels it adds later go after these.
    static let knownEffortLevels = ["low", "medium", "high", "xhigh", "max"]

    /// One page of the models list. A model without capabilities has no structured outputs
    /// and no effort levels; an entry without an id is skipped.
    public static func parseList(_ data: Data) throws -> (models: [ClaudeModel], hasMore: Bool, lastID: String?) {
        guard let root = ClaudeJSON.object(data), let entries = ClaudeJSON.array(root["data"]) else {
            throw ClaudeFailure.unparseable
        }
        var models: [ClaudeModel] = []
        for case let entry as [String: Any] in entries {
            guard let id = ClaudeJSON.trimmed(entry["id"]), !id.isEmpty else { continue }
            let capabilities = ClaudeJSON.dictionary(entry["capabilities"]) ?? [:]
            let structured = ClaudeJSON.bool(ClaudeJSON.dictionary(capabilities["structured_outputs"])?["supported"]) ?? false
            var levels: [String] = []
            if let effort = ClaudeJSON.dictionary(capabilities["effort"]), ClaudeJSON.bool(effort["supported"]) ?? true {
                let offered = effort.keys.filter { ClaudeJSON.bool(ClaudeJSON.dictionary(effort[$0])?["supported"]) == true }
                levels = knownEffortLevels.filter(offered.contains) + offered.filter { !knownEffortLevels.contains($0) }.sorted()
            }
            let name = ClaudeJSON.trimmed(entry["display_name"]).flatMap { $0.isEmpty ? nil : $0 }
            models.append(ClaudeModel(id: id, displayName: name, createdAt: ClaudeJSON.string(entry["created_at"]).flatMap(date),
                                      maxTokens: ClaudeJSON.int(entry["max_tokens"]), structuredOutputs: structured,
                                      effortLevels: levels))
        }
        let hasMore = ClaudeJSON.bool(root["has_more"]) ?? false
        let lastID = ClaudeJSON.trimmed(root["last_id"]).flatMap { $0.isEmpty ? nil : $0 }
        return (models, hasMore, lastID)
    }

    /// Newest first, then by name: the order the picker shows.
    public static func sorted(_ models: [ClaudeModel]) -> [ClaudeModel] {
        models.sorted { a, b in
            switch (a.createdAt, b.createdAt) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default:
                if a.displayName != b.displayName { return a.displayName.localizedStandardCompare(b.displayName) == .orderedAscending }
                return a.id < b.id
            }
        }
    }

    /// An RFC 3339 time, with or without fractions of a second.
    static func date(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}

/// One block of the system prompt. `cache` puts a cache breakpoint after it, so everything up
/// to it is read from the prompt cache next time.
public struct ClaudeSystemBlock: Sendable, Equatable {
    public var text: String
    public var cache: Bool

    public init(text: String, cache: Bool = false) {
        self.text = text
        self.cache = cache
    }
}

/// One Messages API request: a system prompt, one user turn and, when the model offers it, a
/// JSON schema the answer must follow.
public struct ClaudeRequest: Sendable, Equatable {
    public var model: String
    public var maxTokens: Int
    public var system: [ClaudeSystemBlock]
    public var user: String
    /// The answer's JSON schema as JSON text; nil asks in words only.
    public var jsonSchema: String?
    public var effort: String?
    /// Lets the API answer with another model when this one declines ("fallbacks": "default").
    public var fallbacks: Bool

    public static let messagesURL = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let modelsURL = URL(string: "https://api.anthropic.com/v1/models")!
    public static let apiVersion = "2026-10-21"
    public static let fallbackBeta = "server-side-fallback-2026-07-01"

    public init(model: String, maxTokens: Int = 16000, system: [ClaudeSystemBlock], user: String, jsonSchema: String? = nil,
                effort: String? = nil, fallbacks: Bool = false) {
        self.model = model
        self.maxTokens = maxTokens
        self.system = system
        self.user = user
        self.jsonSchema = jsonSchema
        self.effort = effort
        self.fallbacks = fallbacks
    }

    /// The next page of the models list (100 a page).
    public static func modelsURL(afterID: String?) -> URL {
        var text = modelsURL.absoluteString + "?limit=100"
        if let afterID, !afterID.isEmpty { text += "&after_id=" + MailLinks.escaped(afterID, keeping: MailLinks.unreserved) }
        return URL(string: text) ?? modelsURL
    }

    /// The JSON body. Keys are sorted so the same request is the same bytes (the prompt cache
    /// matches by prefix); a schema's properties keep their order, which is the order Claude
    /// writes them in. No temperature and no thinking settings: the model's defaults.
    public func body() -> Data {
        var root: [String: Any] = ["model": model, "max_tokens": maxTokens]
        let blocks: [[String: Any]] = system.filter { !$0.text.isEmpty }.map { block in
            var item: [String: Any] = ["type": "text", "text": block.text]
            if block.cache { item["cache_control"] = ["type": "ephemeral"] }
            return item
        }
        if !blocks.isEmpty { root["system"] = blocks }
        root["messages"] = [["role": "user", "content": user]]
        var output: [String: Any] = [:]
        if let effort, !effort.isEmpty { output["effort"] = effort }
        if let jsonSchema, let schema = ClaudeJSON.object(jsonSchema) {
            output["format"] = ["type": "json_schema", "schema": schema]
        }
        if !output.isEmpty { root["output_config"] = output }
        if fallbacks { root["fallbacks"] = "default" }
        // Only the schema has "properties"; everything else comes out sorted as before.
        return Data(ClaudeJSON.schemaText(root).utf8)
    }

    public func headers(apiKey: String) -> [String: String] {
        var headers = ClaudeRequest.headers(apiKey: apiKey)
        headers["content-type"] = "application/json"
        if fallbacks { headers["anthropic-beta"] = ClaudeRequest.fallbackBeta }
        return headers
    }

    /// The headers every call needs, also GET /v1/models.
    public static func headers(apiKey: String) -> [String: String] {
        ["x-api-key": apiKey.trimmingCharacters(in: .whitespacesAndNewlines), "anthropic-version": apiVersion]
    }
}

/// What Claude cost this month, as a rough hint in Settings.
public struct ClaudeUsage: Codable, Sendable, Equatable {
    /// "yyyy-MM".
    public var month: String
    public var requests: Int
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int

    public init(month: String = "", requests: Int = 0, inputTokens: Int = 0, outputTokens: Int = 0,
                cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0) {
        self.month = month
        self.requests = requests
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
    }

    /// Counts a reply; a new month starts from zero.
    public mutating func add(_ reply: ClaudeReply, now: Date, calendar: Calendar) {
        let current = ClaudeUsage.month(of: now, calendar: calendar)
        if current != month { self = ClaudeUsage(month: current) }
        requests += 1
        inputTokens += reply.inputTokens
        outputTokens += reply.outputTokens
        cacheReadTokens += reply.cacheReadTokens
        cacheWriteTokens += reply.cacheWriteTokens
    }

    /// The counts for the month of `now` (zero when they are from an earlier month).
    public func current(now: Date, calendar: Calendar) -> ClaudeUsage {
        let current = ClaudeUsage.month(of: now, calendar: calendar)
        return current == month ? self : ClaudeUsage(month: current)
    }

    public static func month(of date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month], from: date)
        return MailText.padded(c.year ?? 0, 4) + "-" + MailText.padded(c.month ?? 0, 2)
    }
}

/// A Messages API reply as Theo needs it.
public struct ClaudeReply: Sendable, Equatable {
    /// end_turn, max_tokens, refusal, schema_enforcement_failed, stop_sequence, pause_turn…
    public var stopReason: String?
    /// The last text block: with thinking or tools in front, the answer comes last.
    public var text: String
    /// The model that answered (another one when a fallback stepped in).
    public var model: String?
    public var inputTokens: Int
    public var outputTokens: Int
    public var cacheReadTokens: Int
    public var cacheWriteTokens: Int

    public init(stopReason: String? = nil, text: String = "", model: String? = nil, inputTokens: Int = 0, outputTokens: Int = 0,
                cacheReadTokens: Int = 0, cacheWriteTokens: Int = 0) {
        self.stopReason = stopReason
        self.text = text
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.cacheWriteTokens = cacheWriteTokens
    }

    /// A successful reply's body. An error body throws what it means; anything else that
    /// isn't a message throws `unparseable`.
    public static func parse(_ data: Data) throws -> ClaudeReply {
        guard let root = ClaudeJSON.object(data) else { throw ClaudeFailure.unparseable }
        if ClaudeJSON.string(root["type"]) == "error" {
            let type = ClaudeJSON.string(ClaudeJSON.dictionary(root["error"])?["type"]) ?? ""
            throw ClaudeFailure.classify(status: ClaudeFailure.status(forType: type), body: data, retryAfter: nil) ?? .unparseable
        }
        guard let content = ClaudeJSON.array(root["content"]) else { throw ClaudeFailure.unparseable }
        let texts = content.compactMap { block -> String? in
            guard let block = ClaudeJSON.dictionary(block), ClaudeJSON.string(block["type"]) == "text" else { return nil }
            return ClaudeJSON.string(block["text"])
        }
        let usage = ClaudeJSON.dictionary(root["usage"]) ?? [:]
        return ClaudeReply(stopReason: ClaudeJSON.string(root["stop_reason"]), text: texts.last ?? "",
                           model: ClaudeJSON.string(root["model"]), inputTokens: ClaudeJSON.int(usage["input_tokens"]) ?? 0,
                           outputTokens: ClaudeJSON.int(usage["output_tokens"]) ?? 0,
                           cacheReadTokens: ClaudeJSON.int(usage["cache_read_input_tokens"]) ?? 0,
                           cacheWriteTokens: ClaudeJSON.int(usage["cache_creation_input_tokens"]) ?? 0)
    }

    /// The JSON object in the text, for models that answer without a schema.
    public func json() -> String? {
        ClaudeJSON.outermostObject(in: text)
    }

    /// What the stop reason means for Theo: nil when the answer is complete.
    public var failure: ClaudeFailure? {
        switch stopReason {
        case "refusal"?: .refusal
        case "max_tokens"?, "pause_turn"?, "model_context_window_exceeded"?: .truncated
        case "schema_enforcement_failed"?: .schemaFailed
        default: nil
        }
    }
}

/// Everything that can go wrong with a Claude call, as the app reacts to it.
public enum ClaudeFailure: Error, Sendable, Equatable {
    case badKey
    case noCredit
    case rateLimited(retryAfter: Double?)
    case overloaded(retryAfter: Double?)
    case server(Int)
    case badRequest(String)
    /// The model or account doesn't take fallbacks: send again without them.
    case fallbacksUnsupported
    case network(String)
    /// No answer in time. Unlike other network trouble it isn't sent again by itself: Claude may
    /// have worked on it (and billed it) all the same.
    case timedOut
    case refusal
    case schemaFailed
    case truncated
    case unparseable
    case noModel
    /// The chosen model isn't offered any more (retired).
    case modelGone

    /// What an HTTP status and error body mean; nil for success. The error type and code are
    /// read where the API gives them; the message text only where nothing else tells.
    public static func classify(status: Int, body: Data, retryAfter: String?) -> ClaudeFailure? {
        if (200..<300).contains(status) { return nil }
        let error = ClaudeJSON.object(body).flatMap { ClaudeJSON.dictionary($0["error"]) } ?? [:]
        let type = ClaudeJSON.string(error["type"]) ?? ""
        let message = ClaudeJSON.trimmed(error["message"]) ?? ""
        let code = ClaudeJSON.string(ClaudeJSON.dictionary(error["details"])?["error_code"]) ?? ""
        let wait = retryAfter.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let lower = message.lowercased()

        if status == 402 || type == "billing_error" || code == "enforced_spend_limit_reached" { return .noCredit }
        // A retired model (or one that never existed): "model: …". Other things not found stay
        // a bad request, so only this one points at the model picker.
        if status == 404 || type == "not_found_error", lower.hasPrefix("model") { return .modelGone }
        switch status {
        case 400:
            if lower.contains("fallback") { return .fallbacksUnsupported }
            if lower.contains("credit balance") { return .noCredit }
            return .badRequest(message.isEmpty ? "HTTP 400" : message)
        case 401, 403:
            return .badKey
        case 429:
            return .rateLimited(retryAfter: wait)
        case 529:
            return .overloaded(retryAfter: wait)
        case 500...599:
            return type == "overloaded_error" ? .overloaded(retryAfter: wait) : .server(status)
        default:
            if type == "overloaded_error" { return .overloaded(retryAfter: wait) }
            if type == "authentication_error" || type == "permission_error" { return .badKey }
            return .badRequest(message.isEmpty ? "HTTP " + String(status) : message)
        }
    }

    /// The HTTP status an error type comes with, for an error that arrives without one (inside
    /// a 200 body or a stream).
    public static func status(forType type: String) -> Int {
        switch type {
        case "authentication_error": 401
        case "permission_error": 403
        case "billing_error": 402
        case "not_found_error": 404
        case "request_too_large": 413
        case "rate_limit_error": 429
        case "overloaded_error": 529
        case "api_error": 500
        case "timeout_error": 504
        default: 400
        }
    }

    /// Worth trying again after a wait.
    public var isRetryable: Bool {
        switch self {
        case .rateLimited, .overloaded, .server, .network: true
        default: false
        }
    }

    /// For the owner, in the app's English.
    public var message: String {
        switch self {
        case .badKey: "Claude didn't accept the key. Check it in Settings → Connections → Claude."
        case .noCredit: "Your Claude credit is used up. Add credit at platform.claude.com → Settings → Billing."
        case .rateLimited: "Claude got too many requests at once. Theo tries again in a moment."
        case .overloaded: "Claude is overloaded right now. Theo tries again later."
        case .server(let status): "Claude had a problem (error \(status)). Theo tries again later."
        case .badRequest(let text): "Claude didn't take the request: " + MailText.oneLine(text, limit: 160)
        case .fallbacksUnsupported: "This model can't hand over to another one; Theo asks it alone."
        case .network(let text): "Couldn't reach Claude: " + MailText.oneLine(text, limit: 120)
        case .timedOut: "Claude took too long to answer. Theo tries again later."
        case .refusal: "Claude declined to look at this."
        case .schemaFailed: "Claude's answer didn't come out in the expected form. Theo tries again."
        case .truncated: "Claude's answer was cut off. Theo tries again with less at once."
        case .unparseable: "Claude's answer couldn't be read."
        case .noModel: "Choose the Claude model Theo uses in Settings → Connections → Claude."
        case .modelGone: "The Claude model chosen in Settings → Connections → Claude is no longer offered. Choose another one there."
        }
    }
}
