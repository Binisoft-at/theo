import Foundation
import Network
import TheoCore

/// What went wrong with one mailbox, in the owner's words. It shows in the Mail page's status
/// line and next to the account in Settings; the other accounts carry on.
struct IMAPFailure: Error, Sendable, Equatable {
    let message: String
    /// The server turned the login down (a wrong password, IMAP switched off at GMX/web.de,
    /// which looks the same, or any other NO that isn't a "not now"). The clock doesn't try that
    /// login again (see MailCenter), or only after a few hours (`triedAgainLater`).
    let isLogin: Bool
    /// A refusal that doesn't say the password is wrong (Gmail's ALERT about too many
    /// connections or a sign-in in the browser, an account blocked, a server's own code): it may
    /// pass, and trying it now and then can't get the account locked.
    let triedAgainLater: Bool

    init(_ message: String, isLogin: Bool = false, triedAgainLater: Bool = false) {
        self.message = message
        self.isLogin = isLogin
        self.triedAgainLater = triedAgainLater
    }
}

/// One mailbox's new mail.
struct IMAPFetchResult: Sendable {
    /// The inbox's UIDVALIDITY now: when it changed, the UIDs Theo knew mean nothing any more.
    var uidValidity: UInt32
    /// The fetched mails, oldest first.
    var mails: [FetchedMail]
    /// The highest UID seen, where the next fetch carries on.
    var highestUID: UInt32
    /// How many mails the inbox holds.
    var messageCount: Int?
}

/// What one account's fetch needs: everything is copied in, so it runs off the main actor.
struct MailFetchJob: Sendable {
    var account: MailAccount
    var password: String
    var since: Date
    var afterUID: UInt32
    var knownValidity: UInt32?
    var limit: Int
}

/// One account's fetch, done or failed.
struct MailFetchOutcome: Sendable {
    var accountID: String
    var result: Result<IMAPFetchResult, IMAPFailure>
}

/// Reading mail over IMAP (TLS, usually port 993) with TheoCore's commands and parser. Strictly
/// read-only: the inbox is opened with EXAMINE and bodies are fetched with BODY.PEEK, so nothing
/// is marked as read, moved or deleted. Runs off the main actor; one connection per call, closed
/// on every way out.
enum IMAPClient {
    static let connectTimeout: TimeInterval = 20
    static let commandTimeout: TimeInterval = 30
    /// UIDs per FETCH command, so one answer stays well inside the command timeout.
    static let fetchChunk = 20
    /// How much of a body is fetched, and how much of its text is kept.
    static let bodyBytes = 20_000
    static let bodyLimit = 6_000

    /// Every account at once, each on its own connection: a slow or failing server holds up only
    /// itself. In no particular order.
    static func fetchAll(_ jobs: [MailFetchJob]) async -> [MailFetchOutcome] {
        await withTaskGroup(of: MailFetchOutcome.self, returning: [MailFetchOutcome].self) { group in
            for job in jobs {
                group.addTask { await IMAPClient.run(job) }
            }
            var outcomes: [MailFetchOutcome] = []
            for await outcome in group { outcomes.append(outcome) }
            return outcomes
        }
    }

    static func run(_ job: MailFetchJob) async -> MailFetchOutcome {
        do {
            let result = try await fetch(account: job.account, password: job.password, since: job.since, afterUID: job.afterUID,
                                         knownValidity: job.knownValidity, limit: job.limit)
            return MailFetchOutcome(accountID: job.account.id, result: .success(result))
        } catch let failure as IMAPFailure {
            return MailFetchOutcome(accountID: job.account.id, result: .failure(failure))
        } catch {
            return MailFetchOutcome(accountID: job.account.id, result: .failure(IMAPFailure("Couldn't read the mail.")))
        }
    }

    /// The new mail since `since`: greeting, CAPABILITY, login, EXAMINE INBOX, UID SEARCH SINCE,
    /// then UID FETCH of the newest `limit` UIDs above `afterUID` (all found ones when the
    /// inbox's UIDVALIDITY isn't `knownValidity` any more), in chunks, and LOGOUT.
    static func fetch(account: MailAccount, password: String, since: Date, afterUID: UInt32, knownValidity: UInt32?,
                      limit: Int) async throws -> IMAPFetchResult {
        try await withSession(account: account, password: password) { (session: IMAPSession) async throws -> IMAPFetchResult in
            let inbox = try await session.examine()
            let sameMailbox = knownValidity == inbox.uidValidity
            let found = try await session.searchSince(since)
            let fresh = sameMailbox ? found.filter { $0 > afterUID } : found
            let wanted = Array(fresh.suffix(max(0, limit)))
            var mails: [FetchedMail] = []
            var start = 0
            while start < wanted.count {
                let part = Array(wanted[start..<min(start + IMAPClient.fetchChunk, wanted.count)])
                let got = try await session.fetch(part)
                mails.append(contentsOf: got)
                start += IMAPClient.fetchChunk
            }
            let highest = max(found.max() ?? 0, sameMailbox ? afterUID : 0)
            return IMAPFetchResult(uidValidity: inbox.uidValidity, mails: mails, highestUID: highest, messageCount: inbox.count)
        }
    }

    /// Settings' "Check": logs in and opens the inbox; the number of mails in it.
    static func check(account: MailAccount, password: String) async throws -> Int {
        try await withSession(account: account, password: password) { (session: IMAPSession) async throws -> Int in
            let inbox = try await session.examine()
            return inbox.count ?? 0
        }
    }

    /// Opens a logged-in session, runs `work`, logs out and closes. Every failure comes out as an
    /// `IMAPFailure` in words (cancelling the task still throws `CancellationError`).
    private static func withSession<T>(account: MailAccount, password: String,
                                       _ work: (IMAPSession) async throws -> T) async throws -> T {
        guard let session = IMAPSession(account: account) else {
            throw IMAPFailure("The server address isn't complete. Check it in Settings → Connections → Mail.")
        }
        defer { session.close() }
        do {
            try await session.open(password: password)
            let result = try await work(session)
            await session.logout()
            return result
        } catch let failure as IMAPFailure {
            throw failure
        } catch let link as IMAPLink {
            throw session.failure(link)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw IMAPFailure("Couldn't read mail from " + session.host + ": " + error.localizedDescription)
        }
    }
}

/// Why a connection stopped, before it is put in words.
fileprivate enum IMAPLink: Error, Sendable {
    case unreachable, tls, timeout, closed
    /// The server said BYE (with its words).
    case bye(String)
}

/// One logged-in conversation with a server: commands with tags, the capabilities it named.
fileprivate final class IMAPSession {
    struct Inbox {
        var uidValidity: UInt32
        var count: Int?
    }

    let account: MailAccount
    let host: String
    private let connection: IMAPConnection
    private var tagNumber = 0
    private var capabilities: Set<String> = []

    init?(account: MailAccount) {
        let host = account.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let connection = IMAPConnection(host: host, port: account.port) else { return nil }
        self.account = account
        self.host = host
        self.connection = connection
    }

    private func nextTag() -> String {
        tagNumber += 1
        return "a" + String(tagNumber)
    }

    /// Connects, reads the greeting and the capabilities, and logs in.
    func open(password: String) async throws {
        try await connection.open(timeout: IMAPClient.connectTimeout)
        let greeting = try await connection.next(deadline: Date().addingTimeInterval(IMAPClient.commandTimeout))
        if greeting.status == .bye { throw IMAPLink.bye(greeting.textWithoutCode) }
        let tag = nextTag()
        let listed = try await connection.run(IMAPCommands.capability(tag: tag), tag: tag)
        capabilities = IMAPParse.capabilities([greeting] + listed)
        // Already logged in (the server knows the client another way): nothing to send.
        if greeting.status == .preauth { return }
        let loggedIn = try await login(password: password)
        // Some servers name more after the login (Gmail's extensions among them).
        capabilities.formUnion(IMAPParse.capabilities(loggedIn))
    }

    /// AUTHENTICATE PLAIN where the server offers it (on the same line with SASL-IR, else after
    /// its "+"), else LOGIN; a password LOGIN can't quote goes as PLAIN too.
    private func login(password: String) async throws -> [IMAPResponse] {
        let user = account.username.isEmpty ? account.address : account.username
        let tag = nextTag()
        let responses: [IMAPResponse]
        let plainOffered = capabilities.contains("AUTH=PLAIN")
        if let line = IMAPCommands.login(tag: tag, user: user, password: password), !plainOffered,
           !capabilities.contains("LOGINDISABLED") {
            responses = try await connection.run(line, tag: tag)
        } else if capabilities.contains("SASL-IR") {
            responses = try await connection.run(IMAPCommands.authenticatePlain(tag: tag, user: user, password: password), tag: tag)
        } else {
            responses = try await connection.run(IMAPCommands.authenticatePlainStart(tag: tag), tag: tag,
                                                 continuation: IMAPCommands.plainCredentials(user: user, password: password))
        }
        guard let result = responses.last, result.tag == tag else { throw IMAPLink.closed }
        guard result.status == .ok else { throw loginFailure(result) }
        return responses
    }

    /// What a refused login says. No account label in front: the page, the Settings row and the
    /// Add Account form already show which account it is. Each provider gets its own way out:
    /// Gmail takes only an app password, while GMX and web.de take the normal one but refuse
    /// every login until IMAP is switched on, the usual cause on a first setup.
    private func loginFailure(_ result: IMAPResponse) -> IMAPFailure {
        // RFC 5530: these say "not now", not "not this password". Every other NO is a refusal
        // the clock doesn't repeat (or only after a few hours).
        let temporary: Set<String> = ["UNAVAILABLE", "INUSE", "LIMIT", "SERVERBUG"]
        // Only these (and no code at all) are about the password itself.
        let credentials: Set<String> = ["", "AUTHENTICATIONFAILED", "AUTHORIZATIONFAILED", "EXPIRED"]
        let code = result.code ?? ""
        let wrongPassword = result.status == .no && !temporary.contains(code)
        let webmail = account.provider == .gmx || account.provider == .webDe
        // Where IMAP is switched on, in the webmail's own (German) words.
        let imapSteps = account.provider.title + " webmail, E-Mail → Einstellungen → POP3/IMAP Abruf → tick „POP3 und IMAP Zugriff erlauben“ → Speichern."
        let words = result.textWithoutCode
        let said: String = words.isEmpty ? "." : ": " + words
        let switchedOn: String = webmail ? " Is IMAP switched on? In " + imapSteps : ""
        if wrongPassword {
            // A code not about the password says why in the server's own words, meant for the
            // owner (Gmail's ALERT: too many connections, a sign-in in the browser; CONTACTADMIN:
            // an account blocked), and it may pass: the clock tries again after a few hours. Only
            // Gmail's ALERT "Application-specific password required" is the app-password case below.
            let appPasswordAsked = account.provider == .gmail
                && words.localizedCaseInsensitiveContains("application-specific password")
            if !credentials.contains(code) && !appPasswordAsked {
                return IMAPFailure("The server refused the login" + said + switchedOn, isLogin: true, triedAgainLater: true)
            }
            switch account.provider {
            case .gmail:
                return IMAPFailure("The app password wasn't accepted. Make a new one at myaccount.google.com/apppasswords and paste all 16 letters.", isLogin: true)
            case .gmx, .webDe:
                return IMAPFailure("Couldn't sign in. Most often IMAP is still off: in " + imapSteps
                                   + " Otherwise check the password (with two-factor sign-in, an app password).", isLogin: true)
            case .custom:
                return IMAPFailure("The server didn't accept the password.", isLogin: true)
            }
        }
        // Not about the password (busy, BAD…): the clock may try again later.
        return IMAPFailure("The server refused the login" + said + switchedOn, isLogin: false)
    }

    /// EXAMINE "INBOX": read-only, with its UIDVALIDITY and size.
    func examine() async throws -> Inbox {
        let tag = nextTag()
        let responses = try await connection.run(IMAPCommands.examineInbox(tag: tag), tag: tag)
        try check(responses, tag: tag, doing: "open the inbox")
        return Inbox(uidValidity: IMAPParse.uidValidity(responses) ?? 0, count: IMAPParse.messageCount(responses))
    }

    /// The UIDs of the mails from that day on, ascending.
    func searchSince(_ date: Date) async throws -> [UInt32] {
        let tag = nextTag()
        let responses = try await connection.run(IMAPCommands.uidSearchSince(tag: tag, date: date, calendar: .current), tag: tag)
        try check(responses, tag: tag, doing: "search the inbox")
        return IMAPParse.searchUIDs(responses)
    }

    /// Headers and the start of the body of these mails (BODY.PEEK: they stay unread).
    func fetch(_ uids: [UInt32]) async throws -> [FetchedMail] {
        guard !uids.isEmpty else { return [] }
        let tag = nextTag()
        let line = IMAPCommands.uidFetch(tag: tag, uids: uids, gmail: capabilities.contains("X-GM-EXT-1"),
                                         bodyBytes: IMAPClient.bodyBytes)
        let responses = try await connection.run(line, tag: tag)
        try check(responses, tag: tag, doing: "read the new mail")
        return IMAPParse.fetchedMails(responses, bodyLimit: IMAPClient.bodyLimit)
    }

    /// Says goodbye; nothing depends on the answer.
    func logout() async {
        let tag = nextTag()
        _ = try? await connection.run(IMAPCommands.logout(tag: tag), tag: tag, timeout: 5, byeExpected: true)
    }

    func close() {
        connection.cancel()
    }

    /// A tagged NO or BAD in the server's own words.
    private func check(_ responses: [IMAPResponse], tag: String, doing: String) throws {
        guard let result = responses.last, result.tag == tag else { throw IMAPLink.closed }
        guard result.status == .ok else {
            let words = result.textWithoutCode
            throw IMAPFailure("Couldn't " + doing + (words.isEmpty ? "." : ": " + words))
        }
    }

    func failure(_ link: IMAPLink) -> IMAPFailure {
        switch link {
        case .unreachable:
            return IMAPFailure("Couldn't reach " + host + ".")
        case .tls:
            return IMAPFailure("Couldn't open a secure connection to " + host + " (port " + String(account.port)
                               + "). Theo reads mail over IMAP with TLS, usually on port 993.")
        case .timeout:
            return IMAPFailure(host + " didn't answer in time.")
        case .closed:
            return IMAPFailure(host + " closed the connection.")
        case .bye(let words):
            return IMAPFailure("The server ended the connection" + (words.isEmpty ? "." : ": " + words))
        }
    }
}

/// A TLS connection (Network.framework) cut into IMAP responses by TheoCore's `IMAPReader`. Used
/// by one task at a time, one command after the other; the callbacks only hand bytes over.
fileprivate final class IMAPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue = DispatchQueue(label: "theo.mail.imap")
    private let reader = IMAPReader()

    init?(host: String, port: Int) {
        guard !host.isEmpty, (1...65535).contains(port), let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            return nil
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = Int(IMAPClient.connectTimeout)
        // Implicit TLS (port 993): the system's TLS with the host's name, checked as Safari does.
        let parameters = NWParameters(tls: NWProtocolTLS.Options(), tcp: tcp)
        connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: parameters)
    }

    /// Connects; fails at once when the server can't be reached (no network, a wrong name, a
    /// refused port) rather than waiting for a better network.
    func open(timeout: TimeInterval) async throws {
        let connection = self.connection
        let queue = self.queue
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = IMAPOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.resume(.success(()))
                case .waiting(let error), .failed(let error):
                    once.resume(.failure(IMAPConnection.link(error, connected: false)))
                case .cancelled:
                    once.resume(.failure(IMAPLink.closed))
                default:
                    break
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.resume(.failure(IMAPLink.timeout)) }
            connection.start(queue: queue)
        }
    }

    func cancel() {
        connection.stateUpdateHandler = nil
        connection.cancel()
    }

    /// Sends one command and collects the responses up to its tagged result (the last one).
    /// `continuation` answers the server's "+" (AUTHENTICATE's credentials); a "+" nobody
    /// expected is answered with "*", which ends the exchange. An untagged BYE ends the
    /// conversation, except during LOGOUT (`byeExpected`). The whole command has `timeout`.
    func run(_ line: String, tag: String, timeout: TimeInterval = IMAPClient.commandTimeout, continuation: String? = nil,
             byeExpected: Bool = false) async throws -> [IMAPResponse] {
        let deadline = Date().addingTimeInterval(timeout)
        try await send(line, timeout: timeout)
        var reply = continuation
        var responses: [IMAPResponse] = []
        while true {
            let response = try await next(deadline: deadline)
            if response.isContinuation {
                let answer = reply ?? "*\r\n"
                reply = nil
                try await send(answer, timeout: max(1, deadline.timeIntervalSinceNow))
                continue
            }
            responses.append(response)
            if response.tag == tag { return responses }
            if response.isUntagged, response.status == .bye, !byeExpected { throw IMAPLink.bye(response.textWithoutCode) }
        }
    }

    /// The next complete response, reading more from the server until there is one.
    func next(deadline: Date) async throws -> IMAPResponse {
        while true {
            if let response = reader.next() { return response }
            let left = deadline.timeIntervalSinceNow
            guard left > 0 else { throw IMAPLink.timeout }
            let bytes = try await receive(timeout: left)
            reader.feed(bytes)
        }
    }

    private func send(_ text: String, timeout: TimeInterval) async throws {
        let connection = self.connection
        let queue = self.queue
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let once = IMAPOnce(continuation)
            connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
                if let error {
                    once.resume(.failure(IMAPConnection.link(error, connected: true)))
                } else {
                    once.resume(.success(()))
                }
            })
            queue.asyncAfter(deadline: .now() + timeout) { once.resume(.failure(IMAPLink.timeout)) }
        }
    }

    private func receive(timeout: TimeInterval) async throws -> Data {
        let connection = self.connection
        let queue = self.queue
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let once = IMAPOnce(continuation)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, _, error in
                if let data, !data.isEmpty {
                    once.resume(.success(data))
                } else if let error {
                    once.resume(.failure(IMAPConnection.link(error, connected: true)))
                } else {
                    // The server closed its side.
                    once.resume(.failure(IMAPLink.closed))
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) { once.resume(.failure(IMAPLink.timeout)) }
        }
    }

    static func link(_ error: NWError, connected: Bool) -> IMAPLink {
        if case .tls = error { return .tls }
        return connected ? .closed : .unreachable
    }
}

/// A continuation resumed once: by the callback or by the timeout, whichever comes first (the
/// other one then finds it gone). The connection is cancelled after a timeout, which ends the
/// callback that is still waiting.
fileprivate final class IMAPOnce<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<T, Error>) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(with: result)
    }
}
