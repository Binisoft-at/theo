import Foundation
import TheoCore

/// Sends TheoCore's `ClaudeRequest`s over HTTPS (there is no SDK for Swift). It waits and tries
/// again when Claude is busy, sends a request once more without fallbacks when the model doesn't
/// take them, and reads the models list page by page. Every failure comes out as a
/// `ClaudeFailure`, whose `message` is for the owner. The key is only ever put in a header.
struct ClaudeClient {
    let apiKey: String

    /// A non-streaming answer sends nothing until it's done, so this is the whole answer's time
    /// (the official SDKs allow 10 minutes). Cut off sooner, a long answer is paid for and lost.
    static let messagesTimeout: TimeInterval = 600
    static let modelsTimeout: TimeInterval = 30
    /// The waits before the tries after a busy answer, when Claude doesn't say how long.
    static let retryWaits: [Double] = [2, 8, 20]

    /// Models that refused `fallbacks` once (by id): asked without them from then on.
    private static let noFallbacksKey = "claude.noFallbacks"

    /// Whether requests to this model ask for server-side fallbacks.
    static func fallbacksAllowed(for modelID: String) -> Bool {
        !(UserDefaults.standard.stringArray(forKey: noFallbacksKey) ?? []).contains(modelID)
    }

    private static func rememberNoFallbacks(for modelID: String) {
        var ids = UserDefaults.standard.stringArray(forKey: noFallbacksKey) ?? []
        guard !ids.contains(modelID) else { return }
        ids.append(modelID)
        UserDefaults.standard.set(ids, forKey: noFallbacksKey)
    }

    /// One Messages API call. The reply may still say it was cut off or refused
    /// (`ClaudeReply.failure`): what to do then is the caller's choice.
    func send(_ request: ClaudeRequest) async throws -> ClaudeReply {
        var request = request
        var waits = 0
        while true {
            do {
                let data = try await perform(urlRequest(for: request))
                return try ClaudeReply.parse(data)
            } catch let failure as ClaudeFailure {
                if failure == .fallbacksUnsupported, request.fallbacks {
                    // Once: the next try goes without them, and so does every later request.
                    ClaudeClient.rememberNoFallbacks(for: request.model)
                    request.fallbacks = false
                    continue
                }
                guard failure.isRetryable, waits < ClaudeClient.retryWaits.count else { throw failure }
                try await Task.sleep(for: .seconds(ClaudeClient.wait(after: failure, attempt: waits)))
                waits += 1
            }
        }
    }

    /// Every model the key can use (all pages), newest first.
    func models() async throws -> [ClaudeModel] {
        var all: [ClaudeModel] = []
        var after: String?
        // A list longer than this many pages would be a loop, not a list.
        for _ in 0..<20 {
            var request = URLRequest(url: ClaudeRequest.modelsURL(afterID: after))
            request.httpMethod = "GET"
            request.timeoutInterval = ClaudeClient.modelsTimeout
            for (name, value) in ClaudeRequest.headers(apiKey: apiKey) { request.setValue(value, forHTTPHeaderField: name) }
            let data = try await performRetrying(request)
            let page = try ClaudeModel.parseList(data)
            all.append(contentsOf: page.models)
            guard page.hasMore, let last = page.lastID, last != after else { break }
            after = last
        }
        // The same model on two pages (the list changed between them) is listed once.
        var seen = Set<String>()
        let unique = all.filter { seen.insert($0.id).inserted }
        return ClaudeModel.sorted(unique)
    }

    // MARK: - HTTP

    private func urlRequest(for request: ClaudeRequest) -> URLRequest {
        var urlRequest = URLRequest(url: ClaudeRequest.messagesURL)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = ClaudeClient.messagesTimeout
        for (name, value) in request.headers(apiKey: apiKey) { urlRequest.setValue(value, forHTTPHeaderField: name) }
        urlRequest.httpBody = request.body()
        return urlRequest
    }

    private func performRetrying(_ request: URLRequest) async throws -> Data {
        var waits = 0
        while true {
            do {
                return try await perform(request)
            } catch let failure as ClaudeFailure {
                // The models list is free to ask for: a request that timed out may be sent again.
                guard failure.isRetryable || failure == .timedOut, waits < ClaudeClient.retryWaits.count else { throw failure }
                try await Task.sleep(for: .seconds(ClaudeClient.wait(after: failure, attempt: waits)))
                waits += 1
            }
        }
    }

    /// The body of a successful answer; an error status throws what it means.
    private func perform(_ request: URLRequest) async throws -> Data {
        let answer: (Data, URLResponse)
        do {
            answer = try await URLSession.shared.data(for: request)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            // Claude may have run the request (and billed it) without the answer arriving in
            // time: `send` doesn't repeat it on its own.
            if (error as? URLError)?.code == .timedOut { throw ClaudeFailure.timedOut }
            throw ClaudeFailure.network(error.localizedDescription)
        }
        let data = answer.0
        let http = answer.1 as? HTTPURLResponse
        let status = http?.statusCode ?? 0
        if let failure = ClaudeFailure.classify(status: status, body: data, retryAfter: http?.value(forHTTPHeaderField: "retry-after")) {
            throw failure
        }
        return data
    }

    /// How long to wait: what Claude asked for (up to a minute), else 2, 8, then 20 seconds.
    private static func wait(after failure: ClaudeFailure, attempt: Int) -> Double {
        let asked: Double?
        switch failure {
        case .rateLimited(let after), .overloaded(let after):
            asked = after
        default:
            asked = nil
        }
        let planned = retryWaits[min(attempt, retryWaits.count - 1)]
        guard let asked, asked > 0 else { return planned }
        return min(asked, 60)
    }
}
