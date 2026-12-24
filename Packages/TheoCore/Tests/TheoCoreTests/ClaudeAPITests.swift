import Foundation
import Testing
@testable import TheoCore

@Suite("Claude requests")
struct ClaudeRequestTests {
    typealias F = MailCoreFixture

    let schema = #"{"type":"object","properties":{"answer":{"type":"string"}},"required":["answer"],"additionalProperties":false}"#

    @Test func theBodyIsTheMessagesWireFormat() {
        let request = ClaudeRequest(model: "model-a", maxTokens: 16000,
                                    system: [ClaudeSystemBlock(text: "Fixed part", cache: false), ClaudeSystemBlock(text: "Memory", cache: true)],
                                    user: "The batch", jsonSchema: schema, effort: "medium", fallbacks: true)
        let body = F.json(request.body())
        #expect(Set(body.keys) == ["model", "max_tokens", "system", "messages", "output_config", "fallbacks"])
        #expect(body["model"] as? String == "model-a")
        #expect(body["max_tokens"] as? Int == 16000)
        #expect(body["fallbacks"] as? String == "default")

        let system = body["system"] as? [[String: Any]] ?? []
        #expect(system.count == 2)
        #expect(Set(system[0].keys) == ["type", "text"])
        #expect(system[0]["type"] as? String == "text" && system[0]["text"] as? String == "Fixed part")
        #expect(system[1]["text"] as? String == "Memory")
        #expect((system[1]["cache_control"] as? [String: Any])?["type"] as? String == "ephemeral")

        let messages = body["messages"] as? [[String: Any]] ?? []
        #expect(messages.count == 1)
        #expect(messages[0]["role"] as? String == "user" && messages[0]["content"] as? String == "The batch")

        let output = body["output_config"] as? [String: Any] ?? [:]
        #expect(Set(output.keys) == ["effort", "format"])
        #expect(output["effort"] as? String == "medium")
        let format = output["format"] as? [String: Any] ?? [:]
        #expect(format["type"] as? String == "json_schema")
        let inserted = format["schema"] as? [String: Any]
        #expect(inserted?["type"] as? String == "object")
        #expect(inserted?["required"] as? [String] == ["answer"])
        #expect(inserted?["additionalProperties"] as? Bool == false)
    }

    @Test func optionalPartsAreLeftOut() {
        let plain = ClaudeRequest(model: "model-a", maxTokens: 900, system: [ClaudeSystemBlock(text: "Only this")], user: "Hi")
        let body = F.json(plain.body())
        #expect(Set(body.keys) == ["model", "max_tokens", "system", "messages"])
        #expect(body["temperature"] == nil && body["thinking"] == nil)

        let effortOnly = ClaudeRequest(model: "model-a", system: [], user: "Hi", effort: "high")
        let effortBody = F.json(effortOnly.body())
        #expect(effortBody["system"] == nil)
        #expect((effortBody["output_config"] as? [String: Any]).map { Set($0.keys) } == ["effort"])

        let schemaOnly = ClaudeRequest(model: "model-a", system: [ClaudeSystemBlock(text: "")], user: "Hi", jsonSchema: schema)
        let schemaBody = F.json(schemaOnly.body())
        #expect(schemaBody["system"] == nil)
        #expect((schemaBody["output_config"] as? [String: Any]).map { Set($0.keys) } == ["format"])

        let broken = ClaudeRequest(model: "model-a", system: [], user: "Hi", jsonSchema: "not json")
        #expect(F.json(broken.body())["output_config"] == nil)
    }

    @Test func theBodyIsTheSameBytesEveryTime() {
        let request = ClaudeRequest(model: "model-a", system: [ClaudeSystemBlock(text: "a/b", cache: true)], user: "x", jsonSchema: schema,
                                    effort: "low", fallbacks: true)
        let text = String(decoding: request.body(), as: UTF8.self)
        #expect(request.body() == request.body())
        #expect(text.hasPrefix(#"{"fallbacks":"default","max_tokens":16000,"messages":[{"content":"x","role":"user"}],"model":"model-a","#))
        #expect(text.contains(#""text":"a/b""#))
    }

    @Test func aSchemasPropertiesKeepTheirOrder() {
        // JSON outputs write the properties in the schema's order, so the body must not sort them.
        let ordered = #"{"type":"object","properties":{"zeta":{"type":"string"},"alpha":{"type":"number"}},"required":["zeta","alpha"],"additionalProperties":false}"#
        let request = ClaudeRequest(model: "model-a", system: [ClaudeSystemBlock(text: "Fixed")], user: "x", jsonSchema: ordered)
        let text = String(decoding: request.body(), as: UTF8.self)
        #expect(text.contains(#""properties":{"zeta":{"type":"string"},"alpha":{"type":"number"}}"#))
        #expect(text.contains(#""required":["zeta","alpha"]"#))
        #expect(!F.json(request.body()).isEmpty)
        #expect(request.body() == request.body())
        // Everything else is sorted as before.
        #expect(text.hasPrefix(#"{"max_tokens":16000,"messages":[{"content":"x","role":"user"}],"model":"model-a","output_config":{"format":{"schema":{"additionalProperties":false,"properties":"#))
    }

    @Test func headersCarryKeyVersionAndTheBetaOnlyWithFallbacks() {
        let with = ClaudeRequest(model: "m", system: [], user: "x", fallbacks: true).headers(apiKey: " sk-test ")
        #expect(with == ["content-type": "application/json", "x-api-key": "sk-test", "anthropic-version": "2026-10-21",
                         "anthropic-beta": "server-side-fallback-2026-07-01"])
        let without = ClaudeRequest(model: "m", system: [], user: "x").headers(apiKey: "sk-test")
        #expect(without["anthropic-beta"] == nil)
        #expect(without.count == 3)
        #expect(ClaudeRequest.headers(apiKey: "k") == ["x-api-key": "k", "anthropic-version": "2026-10-21"])
    }

    @Test func endpoints() {
        #expect(ClaudeRequest.messagesURL.absoluteString == "https://api.anthropic.com/v1/messages")
        #expect(ClaudeRequest.modelsURL.absoluteString == "https://api.anthropic.com/v1/models")
        #expect(ClaudeRequest.modelsURL(afterID: nil).absoluteString == "https://api.anthropic.com/v1/models?limit=100")
        #expect(ClaudeRequest.modelsURL(afterID: "model-b").absoluteString == "https://api.anthropic.com/v1/models?limit=100&after_id=model-b")
    }
}

@Suite("Claude replies")
struct ClaudeReplyTests {
    typealias F = MailCoreFixture

    @Test func theLastTextBlockAndTheUsageAreRead() throws {
        let body = #"""
        {"id":"msg_1","type":"message","role":"assistant","model":"model-a",
         "content":[{"type":"thinking","thinking":""},{"type":"text","text":"first"},{"type":"text","text":"{\"answer\":\"ok\"}"}],
         "stop_reason":"end_turn","usage":{"input_tokens":1200,"output_tokens":340,"cache_read_input_tokens":900,"cache_creation_input_tokens":0}}
        """#
        let reply = try ClaudeReply.parse(Data(body.utf8))
        #expect(reply.text == #"{"answer":"ok"}"#)
        #expect(reply.stopReason == "end_turn" && reply.model == "model-a")
        #expect(reply.inputTokens == 1200 && reply.outputTokens == 340 && reply.cacheReadTokens == 900 && reply.cacheWriteTokens == 0)
        #expect(reply.failure == nil)
        #expect(reply.json() == #"{"answer":"ok"}"#)
    }

    @Test func missingUsageCountsAsZero() throws {
        let reply = try ClaudeReply.parse(Data(#"{"content":[],"stop_reason":"refusal"}"#.utf8))
        #expect(reply.text == "" && reply.inputTokens == 0 && reply.cacheWriteTokens == 0)
        #expect(reply.failure == .refusal)
    }

    @Test func stopReasonsMeanSomething() {
        #expect(ClaudeReply(stopReason: "max_tokens").failure == .truncated)
        #expect(ClaudeReply(stopReason: "pause_turn").failure == .truncated)
        #expect(ClaudeReply(stopReason: "schema_enforcement_failed").failure == .schemaFailed)
        #expect(ClaudeReply(stopReason: "model_context_window_exceeded").failure == .truncated)
        #expect(ClaudeReply(stopReason: "stop_sequence").failure == nil)
        #expect(ClaudeReply(stopReason: nil).failure == nil)
    }

    @Test func bodiesThatArentMessagesThrow() {
        #expect(throws: ClaudeFailure.unparseable) { try ClaudeReply.parse(Data("nope".utf8)) }
        #expect(throws: ClaudeFailure.unparseable) { try ClaudeReply.parse(Data(#"{"type":"message"}"#.utf8)) }
        #expect(throws: ClaudeFailure.badKey) {
            try ClaudeReply.parse(Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8))
        }
    }

    @Test func jsonIsFoundInsideProseAndFences() {
        func json(_ text: String) -> String? { ClaudeReply(text: text).json() }
        #expect(json("Here you go:\n```json\n{\"a\":{\"b\":1}}\n```\nDone.") == #"{"a":{"b":1}}"#)
        #expect(json(#"{"text":"a } inside and a { too","n":2} trailing"#) == #"{"text":"a } inside and a { too","n":2}"#)
        #expect(json(#"{"quote":"she said \"}\" loudly"}"#) == #"{"quote":"she said \"}\" loudly"}"#)
        #expect(json("Use {curly} words, then {\"real\":true}") == #"{"real":true}"#)
        #expect(json("Only {curly} words") == "{curly}")
        #expect(json("{\"open\":") == nil)
        #expect(json("no braces") == nil)
    }

    @Test func usageAddsUpAndStartsOverEachMonth() {
        var usage = ClaudeUsage()
        let reply = ClaudeReply(inputTokens: 100, outputTokens: 20, cacheReadTokens: 50, cacheWriteTokens: 5)
        usage.add(reply, now: F.now, calendar: F.utc)
        usage.add(reply, now: F.now, calendar: F.utc)
        #expect(usage == ClaudeUsage(month: "2026-12", requests: 2, inputTokens: 200, outputTokens: 40, cacheReadTokens: 100, cacheWriteTokens: 10))
        let january = F.now.addingTimeInterval(10 * 86400)
        #expect(usage.current(now: january, calendar: F.utc) == ClaudeUsage(month: "2027-01"))
        #expect(usage.current(now: F.now, calendar: F.utc) == usage)
        usage.add(reply, now: january, calendar: F.utc)
        #expect(usage == ClaudeUsage(month: "2027-01", requests: 1, inputTokens: 100, outputTokens: 20, cacheReadTokens: 50, cacheWriteTokens: 5))
    }
}

@Suite("Claude errors")
struct ClaudeFailureTests {
    func classify(_ status: Int, _ type: String = "", _ message: String = "", code: String? = nil, retryAfter: String? = nil) -> ClaudeFailure? {
        var error: [String: Any] = ["type": type, "message": message]
        if let code { error["details"] = ["error_code": code] }
        let body = try? JSONSerialization.data(withJSONObject: ["type": "error", "error": error])
        return ClaudeFailure.classify(status: status, body: body ?? Data(), retryAfter: retryAfter)
    }

    @Test func statusesAndTypesMapToWhatTheAppDoes() {
        #expect(classify(200) == nil)
        #expect(classify(204) == nil)
        #expect(classify(400, "invalid_request_error", "fallbacks: not supported for this model") == .fallbacksUnsupported)
        #expect(classify(400, "invalid_request_error", "Unexpected value for anthropic-beta: server-side-fallback") == .fallbacksUnsupported)
        #expect(classify(400, "invalid_request_error", "max_tokens: too large") == .badRequest("max_tokens: too large"))
        #expect(classify(400, "invalid_request_error", "Your credit balance is too low") == .noCredit)
        #expect(classify(401, "authentication_error", "invalid x-api-key") == .badKey)
        #expect(classify(403, "permission_error", "no access") == .badKey)
        #expect(classify(402, "billing_error", "pay up") == .noCredit)
        #expect(classify(429, "rate_limit_error", "slow down", code: "enforced_spend_limit_reached") == .noCredit)
        #expect(classify(429, "rate_limit_error", "slow down", retryAfter: "12") == .rateLimited(retryAfter: 12))
        #expect(classify(429, "rate_limit_error", "slow down", retryAfter: "Wed, 21 Oct 2026 07:28:00 GMT") == .rateLimited(retryAfter: nil))
        #expect(classify(529, "overloaded_error", "busy", retryAfter: "3") == .overloaded(retryAfter: 3))
        #expect(classify(503, "overloaded_error", "busy") == .overloaded(retryAfter: nil))
        #expect(classify(500, "api_error", "oops") == .server(500))
        #expect(classify(502) == .server(502))
        #expect(classify(504) == .server(504))
        // A retired model points at the picker; anything else not found stays a bad request.
        #expect(classify(404, "not_found_error", "model: model-x") == .modelGone)
        #expect(classify(404, "not_found_error", "nothing here") == .badRequest("nothing here"))
        #expect(classify(400, "invalid_request_error", "model: model-x is not supported") == .badRequest("model: model-x is not supported"))
        #expect(classify(413, "request_too_large", "") == .badRequest("HTTP 413"))
        #expect(ClaudeFailure.classify(status: 500, body: Data("<html>".utf8), retryAfter: nil) == .server(500))
        #expect(ClaudeFailure.classify(status: 400, body: Data(), retryAfter: nil) == .badRequest("HTTP 400"))
    }

    @Test func onlyPassingTroubleIsRetried() {
        let retried: [ClaudeFailure] = [.rateLimited(retryAfter: nil), .overloaded(retryAfter: 2), .server(503), .network("offline")]
        let final: [ClaudeFailure] = [.badKey, .noCredit, .badRequest("x"), .fallbacksUnsupported, .timedOut, .refusal, .schemaFailed,
                                      .truncated, .unparseable, .noModel, .modelGone]
        #expect(retried.allSatisfy { $0.isRetryable })
        #expect(!final.contains { $0.isRetryable })
    }

    @Test func messagesTellTheOwnerWhatToDo() {
        #expect(ClaudeFailure.badKey.message == "Claude didn't accept the key. Check it in Settings → Connections → Claude.")
        #expect(ClaudeFailure.noModel.message == "Choose the Claude model Theo uses in Settings → Connections → Claude.")
        #expect(ClaudeFailure.server(502).message.contains("502"))
        #expect(ClaudeFailure.badRequest(String(repeating: "x", count: 500)).message.count < 220)
        let all: [ClaudeFailure] = [.badKey, .noCredit, .rateLimited(retryAfter: 1), .overloaded(retryAfter: nil), .server(500), .badRequest("b"),
                                    .fallbacksUnsupported, .network("n"), .timedOut, .refusal, .schemaFailed, .truncated, .unparseable,
                                    .noModel, .modelGone]
        #expect(all.allSatisfy { !$0.message.isEmpty })
        #expect(ClaudeFailure.modelGone.message.contains("Settings → Connections → Claude"))
    }
}

@Suite("Claude model list")
struct ClaudeModelListTests {
    let page = #"""
    {"data":[
      {"type":"model","id":"model-b","display_name":"Model B","created_at":"2026-11-02T00:00:00Z","max_tokens":128000,
       "capabilities":{"structured_outputs":{"supported":true},"effort":{"supported":true,"low":{"supported":true},"medium":{"supported":true},
       "high":{"supported":true},"max":{"supported":false},"turbo":{"supported":true}}}},
      {"type":"model","id":"model-a","display_name":"Model A","created_at":"2026-05-14T09:30:00.123Z","max_tokens":64000,
       "capabilities":{"structured_outputs":{"supported":false},"effort":{"supported":false,"low":{"supported":true}}}},
      {"type":"model","id":"model-c","created_at":"not a date"},
      {"type":"model","display_name":"No id"}
    ],"has_more":true,"first_id":"model-b","last_id":"model-c"}
    """#

    @Test func aPageOfModelsIsRead() throws {
        let (models, hasMore, lastID) = try ClaudeModel.parseList(Data(page.utf8))
        #expect(models.map(\.id) == ["model-b", "model-a", "model-c"])
        #expect(hasMore && lastID == "model-c")
        let b = models[0]
        #expect(b.displayName == "Model B" && b.maxTokens == 128000 && b.structuredOutputs)
        #expect(b.effortLevels == ["low", "medium", "high", "turbo"])
        #expect(b.supportsEffort("medium") && !b.supportsEffort("max"))
        #expect(b.createdAt == Date(timeIntervalSince1970: 1_793_577_600))
        let a = models[1]
        #expect(!a.structuredOutputs && a.effortLevels.isEmpty)
        #expect(a.createdAt.map { abs($0.timeIntervalSince1970 - 1_778_751_000.123) < 0.01 } == true)
        let c = models[2]
        #expect(c.displayName == "model-c" && c.createdAt == nil && c.maxTokens == nil && !c.structuredOutputs && c.effortLevels.isEmpty)
    }

    @Test func aLastPageAndBadBodies() throws {
        let (models, hasMore, lastID) = try ClaudeModel.parseList(Data(#"{"data":[],"has_more":false,"last_id":null}"#.utf8))
        #expect(models.isEmpty && !hasMore && lastID == nil)
        #expect(throws: ClaudeFailure.unparseable) { try ClaudeModel.parseList(Data("[]".utf8)) }
        #expect(throws: ClaudeFailure.unparseable) { try ClaudeModel.parseList(Data(#"{"error":{}}"#.utf8)) }
    }

    @Test func sortedNewestFirstThenByName() {
        let day = 86400.0
        let models = [ClaudeModel(id: "x", displayName: "Zed", createdAt: Date(timeIntervalSince1970: 10 * day)),
                      ClaudeModel(id: "y", displayName: "Alpha"),
                      ClaudeModel(id: "z", displayName: "Beta", createdAt: Date(timeIntervalSince1970: 20 * day)),
                      ClaudeModel(id: "w", displayName: "Alpha 2", createdAt: Date(timeIntervalSince1970: 10 * day))]
        #expect(ClaudeModel.sorted(models).map(\.id) == ["z", "w", "x", "y"])
    }
}
