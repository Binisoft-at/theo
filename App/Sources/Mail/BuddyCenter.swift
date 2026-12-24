import Foundation
import Observation
import TheoCore

/// "Theo's take" (the Buddy page): a compact, read-only listing of every open task goes to
/// Claude, which answers with where to start, what to watch out for, the themes and what to tidy
/// up, or answers one question. It only suggests: nothing here changes a task. Uses Mail's
/// Claude key, model and language (one Claude setup for both).
///
/// The last look and answer are kept on this device (buddy.json), so opening the page doesn't
/// ask Claude again. Inert: nothing works. Demo: a made-up take that points at the demo tasks.
@MainActor
@Observable
final class BuddyCenter {
    private(set) var report: BuddyReport?
    private(set) var answer: BuddyAnswer?
    /// A look or a question is running.
    private(set) var working = false
    /// A question is running.
    private(set) var asking = false
    /// What stopped the last look (shown at the top of the page).
    private(set) var problem: String?
    /// What stopped the last question: shown next to the question, which stays to send again.
    private(set) var askProblem: String?
    private(set) var isDemo = false

    private let inert: Bool
    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var started = false
    /// The task each ref of the report and the answer named.
    @ObservationIgnored private var refs: [String: UUID] = [:]

    init(inert: Bool) {
        self.inert = inert
        self.isDemo = Persistence.isDemo && !inert
    }

    func start(app: AppModel) {
        guard !inert, !started else { return }
        started = true
        self.app = app
        // After launch: the cached take (or the demo's), not part of it.
        Task { @MainActor [weak self] in
            guard let self else { return }
            if self.isDemo {
                self.showDemo()
                return
            }
            let cached = await Task.detached(priority: .utility) {
                MailFiles.read(BuddyCacheFile.self, name: MailFiles.buddyName)
            }.value
            guard let cached else { return }
            // A look that finished meanwhile is newer.
            if self.report == nil { self.report = cached.report }
            if self.answer == nil { self.answer = cached.answer }
            self.refs.merge(cached.refs) { current, _ in current }
        }
    }

    /// The open tasks the look would send (before the first look).
    var openTaskCount: Int {
        guard !inert, let app else { return 0 }
        return Self.openTasks(in: app.store).count
    }

    // MARK: - Asking Claude

    func look() async {
        guard !inert, !working, let app else { return }
        working = true
        problem = nil
        defer { working = false }
        #if os(iOS)
        // A look can take minutes, and the owner may switch apps meanwhile: the answer, paid for,
        // still arrives (iOS would otherwise cut the connection a few seconds after he leaves).
        let work = BackgroundWork.begin("Theo buddy")
        defer { work.end() }
        #endif
        let digest = makeDigest(app: app)
        guard !digest.refs.isEmpty else {
            problem = "There are no open tasks to look at."
            return
        }
        if isDemo {
            try? await Task.sleep(for: .milliseconds(700))
            report = BuddyDemo.report(now: Date(), refs: digest.refs)
            refs = digest.map
            return
        }
        guard let client = app.mail.claudeClient() else {
            problem = "Connect Claude in Settings → Connections → Claude."
            return
        }
        guard let model = await app.mail.resolvedModel() else {
            problem = ClaudeFailure.noModel.message
            return
        }
        let language = app.mail.settings.language
        do {
            let found = try await askClaude(client: client, model: model) { fallbacks in
                BuddyBrain.reportRequest(model: model, language: language, digest: digest.text, fallbacks: fallbacks)
            } read: { text in
                try BuddyBrain.parseReport(text, knownRefs: Set(digest.refs), taskCount: digest.refs.count, now: Date())
            }
            report = found
            keep(digest.map)
        } catch let failure as ClaudeFailure {
            problem = await message(for: failure, app: app)
        } catch {
            problem = ClaudeFailure.network(error.localizedDescription).message
        }
    }

    /// One question about the tasks; each stands alone (no chat history).
    func ask(_ question: String) async {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !inert, !working, !text.isEmpty, let app else { return }
        working = true
        asking = true
        askProblem = nil
        defer {
            working = false
            asking = false
        }
        #if os(iOS)
        let work = BackgroundWork.begin("Theo buddy question")
        defer { work.end() }
        #endif
        let digest = makeDigest(app: app)
        if isDemo {
            try? await Task.sleep(for: .milliseconds(700))
            var demo = BuddyDemo.answer(now: Date(), refs: digest.refs)
            demo.question = text
            answer = demo
            refs.merge(digest.map) { _, new in new }
            return
        }
        guard let client = app.mail.claudeClient() else {
            askProblem = "Connect Claude in Settings → Connections → Claude."
            return
        }
        guard let model = await app.mail.resolvedModel() else {
            askProblem = ClaudeFailure.noModel.message
            return
        }
        let language = app.mail.settings.language
        do {
            let found = try await askClaude(client: client, model: model) { fallbacks in
                BuddyBrain.askRequest(model: model, language: language, digest: digest.text, question: text, fallbacks: fallbacks)
            } read: { reply in
                try BuddyBrain.parseAnswer(reply, knownRefs: Set(digest.refs), question: text, now: Date())
            }
            answer = found
            keep(digest.map)
        } catch let failure as ClaudeFailure {
            askProblem = await message(for: failure, app: app)
        } catch {
            askProblem = ClaudeFailure.network(error.localizedDescription).message
        }
    }

    /// What the owner reads about a failed look or question. Buddy never tries again later by
    /// itself (it asks once more only for an answer it couldn't read, and that has happened by
    /// now), so Mail's "Theo tries again…" doesn't fit: the owner does. A retired model reloads
    /// the list (free), so Settings offers what works now.
    private func message(for failure: ClaudeFailure, app: AppModel) async -> String {
        if failure == .modelGone { _ = await app.mail.loadModels() }
        switch failure {
        case .truncated: return "Claude's answer ran too long and was cut off. Try again in a moment."
        case .timedOut: return "Claude took too long to answer. Try again in a moment."
        case .overloaded: return "Claude is busy right now. Try again in a moment."
        // A 429 is the owner's own account over its limit, not Claude being busy; Mail sorting
        // with the same key at the same time is the usual reason.
        case .rateLimited: return "Your Claude account got more requests than its limit allows (Mail may be sorting with the same key). Try again in a minute."
        case .server(let status): return "Claude had a problem (error \(status)). Try again in a moment."
        case .schemaFailed, .unparseable: return "Claude's answer couldn't be read. Try again."
        default: break
        }
        return failure.message
    }

    /// One request, read with `read`. An answer that came out in the wrong form is asked for
    /// once more; a cut-off one isn't: the same request would buy the same cut-off answer.
    private func askClaude<T>(client: ClaudeClient, model: ClaudeModel, request: (Bool) -> ClaudeRequest,
                              read: (String) throws -> T) async throws -> T {
        var tries = 0
        while true {
            tries += 1
            do {
                let reply = try await client.send(request(ClaudeClient.fallbacksAllowed(for: model.id)))
                app?.mail.countUsage(reply)
                if let failure = reply.failure { throw failure }
                return try read(reply.text)
            } catch let failure as ClaudeFailure {
                let readAgain = failure == .schemaFailed || failure == .unparseable
                if readAgain && tries < 2 { continue }
                throw failure
            }
        }
    }

    // MARK: - Refs

    /// The task a ref of the report or the answer names (a tap opens its Details), while it
    /// still exists.
    func task(forRef ref: String) -> TaskItem? {
        guard !inert, let app else { return nil }
        let store = app.store
        if let id = refs[ref], let task = store.task(id: id), task.deletedAt == nil { return task }
        // A number names the same task on every device, also when the take came from another one.
        return Self.openTasks(in: store).first { $0.idLabel == ref }
    }

    /// The title for a ref's chip.
    func title(forRef ref: String) -> String? {
        guard let task = task(forRef: ref) else { return nil }
        let title = task.trimmedTitle
        return title.isEmpty ? nil : title
    }

    /// The refs of what's shown now, and the file.
    private func keep(_ map: [String: UUID]) {
        refs.merge(map) { _, new in new }
        var used = Set(answer?.refs ?? [])
        if let report {
            for item in report.startHere + report.watchOut + report.tidyUp { used.formUnion(item.refs) }
            for theme in report.themes { used.formUnion(theme.refs) }
        }
        refs = refs.filter { used.contains($0.key) }
        guard !isDemo else { return }
        MailFiles.write(BuddyCacheFile(report: report, answer: answer, refs: refs), name: MailFiles.buddyName)
    }

    // MARK: - The listing

    private struct Digest {
        var text: String
        /// Every line's ref, in the listing's order.
        var refs: [String]
        var map: [String: UUID]
    }

    /// The open tasks as Today counts them: no logged copies of ongoing tasks, no blank lines,
    /// none of a switched-off group.
    private static func openTasks(in store: TaskStore) -> [TaskItem] {
        let groups = store.liveGroups()
        return store.openTasks().filter { $0.loggedFor == nil && !$0.trimmedTitle.isEmpty }.activeOnly(groups)
    }

    /// One line per open task, ranked and nested as on Today, with the day's plan on top. A task
    /// is named by its number ("T-57"), or, before it has one, by the start of its id.
    private func makeDigest(app: AppModel) -> Digest {
        app.refreshDay()
        let today = app.dayStart
        let store = app.store
        let groups = store.liveGroups()
        let open = Self.openTasks(in: store)
        let sections = PageBuilder.sections(containing: open)
        var options = PageBuilder.Options()
        options.rankDay = today
        options.fullSections = sections
        let rows = PageBuilder.rankedRows(open, options: options)
        var lines: [TaskDigestLine] = []
        var refList: [String] = []
        var map: [String: UUID] = [:]
        for row in rows {
            guard case .task(let task, let depth, let style) = row, !task.isDone else { continue }
            var ref = task.idLabel ?? "#" + String(task.uuid.uuidString.prefix(6))
            if map[ref] != nil { ref = "#" + String(task.uuid.uuidString.prefix(8)) }
            guard map[ref] == nil else { continue }
            map[ref] = task.uuid
            refList.append(ref)
            lines.append(Self.line(task, ref: ref, depth: depth, style: style, groups: groups, today: today))
        }
        let overdue = open.filter { (Matrix.daysUntil($0.dueLocal, today: today) ?? 0) < 0 }.count
        let plannedToday = open.filter { $0.isPlanned(for: today) }
        let doneToday = store.recentTasks(days: 0).filter(\.isDone)
        // "A plan that is too full" needs something to compare with: the usual day Today, Plan
        // and Plan For show.
        let context = TaskDigestContext(today: today,
                                        plannedTodayPH: PageBuilder.estimateTotals(plannedToday, fullSections: sections).open,
                                        doneTodayPH: PageBuilder.estimateTotals(doneToday).done,
                                        usualDayPH: PlanView.usualDay(store.recentTasks(days: 7), today: today),
                                        openPH: PageBuilder.estimateTotals(open, fullSections: sections).open,
                                        overdue: overdue)
        // "Today is …" in the Gregorian calendar, as Claude counts days, also on a device set to another one.
        let text = BuddyBrain.digest(lines, context: context, calendar: MailLook.dayCalendar)
        return Digest(text: text, refs: refList, map: map)
    }

    private static func line(_ task: TaskItem, ref: String, depth: Int, style: RowStyle, groups: [TaskGroup],
                             today: Date) -> TaskDigestLine {
        let carried: Int
        if task.plannedDay != nil, let since = task.plannedSince {
            carried = max(0, PlanAge.days(since: since, today: today))
        } else {
            carried = 0
        }
        return TaskDigestLine(ref: ref, title: task.trimmedTitle,
                              groupPath: task.group.map { GroupTree.path(of: $0, in: groups) } ?? "Quick Entry",
                              depth: depth, dueDays: Matrix.daysUntil(task.dueLocal, today: today), dueHasTime: task.dueHasTime,
                              plannedIn: task.plannedDayLocal.map { DateText.dayDelta($0, today: today) }, carriedDays: carried,
                              estimate: task.estimate, witl: task.isWITL, score: task.matrixScore(today: today),
                              ongoing: task.isOngoing, subtasksDone: style.subtasksDone, subtasksTotal: style.subtaskCount,
                              ageDays: max(0, PlanAge.days(since: task.createdAt, today: today)), tags: task.tags,
                              changedDays: max(0, PlanAge.days(since: task.modifiedAt, today: today)))
    }

    // MARK: - Demo

    private func showDemo() {
        guard let app else { return }
        let digest = makeDigest(app: app)
        let now = Date()
        report = BuddyDemo.report(now: now.addingTimeInterval(-12 * 60), refs: digest.refs)
        refs = digest.map
    }
}
