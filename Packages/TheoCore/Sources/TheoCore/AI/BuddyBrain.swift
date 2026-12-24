import Foundation

/// One open task as the buddy sees it: a platform-free line the app fills from the store.
public struct TaskDigestLine: Sendable, Equatable {
    /// The task's number as Theo shows it ("T-57", "SL-12"); answers refer to tasks by it.
    public var ref: String
    public var title: String
    /// "Work › Admin", "" for none.
    public var groupPath: String
    /// 0 for a task, 1 for its step, and so on.
    public var depth: Int
    /// Days until the deadline (0 today, negative: overdue); nil for none.
    public var dueDays: Int?
    public var dueHasTime: Bool
    /// Days until the planned day (0 today); nil when not planned.
    public var plannedIn: Int?
    /// Days it has been carried over from earlier plans.
    public var carriedDays: Int
    /// Power Hours.
    public var estimate: Double
    public var witl: Bool
    /// The rank score (importance and urgency, 0 to 1).
    public var score: Double
    public var ongoing: Bool
    public var subtasksDone: Int
    public var subtasksTotal: Int
    /// Days since it was created.
    public var ageDays: Int?
    public var tags: [String]
    /// Days since it last changed.
    public var changedDays: Int?

    public init(ref: String, title: String, groupPath: String = "", depth: Int = 0, dueDays: Int? = nil, dueHasTime: Bool = false,
                plannedIn: Int? = nil, carriedDays: Int = 0, estimate: Double = 0, witl: Bool = false, score: Double = 0,
                ongoing: Bool = false, subtasksDone: Int = 0, subtasksTotal: Int = 0, ageDays: Int? = nil, tags: [String] = [],
                changedDays: Int? = nil) {
        self.ref = ref
        self.title = title
        self.groupPath = groupPath
        self.depth = depth
        self.dueDays = dueDays
        self.dueHasTime = dueHasTime
        self.plannedIn = plannedIn
        self.carriedDays = carriedDays
        self.estimate = estimate
        self.witl = witl
        self.score = score
        self.ongoing = ongoing
        self.subtasksDone = subtasksDone
        self.subtasksTotal = subtasksTotal
        self.ageDays = ageDays
        self.tags = tags
        self.changedDays = changedDays
    }

    /// "T-57 | Work › Admin | Expense report | due in 3d | planned today | 0.5 PH | score 0.72 |
    /// steps 1/4 | 12d old | #bills", indented two spaces per level; empty fields left out.
    public var digestText: String {
        var fields: [String] = [ref]
        let path = groupPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !path.isEmpty { fields.append(TaskDigestLine.field(path, limit: 120)) }
        fields.append(TaskDigestLine.field(title, limit: 160))
        if let dueDays {
            let time = dueHasTime ? " (with a time)" : ""
            switch dueDays {
            case ..<0: fields.append("overdue \(-dueDays)d" + time)
            case 0: fields.append("due today" + time)
            case 1: fields.append("due tomorrow" + time)
            default: fields.append("due in \(dueDays)d" + time)
            }
        }
        if let plannedIn {
            switch plannedIn {
            case ..<0: fields.append("planned \(-plannedIn)d ago")
            case 0: fields.append("planned today")
            case 1: fields.append("planned tomorrow")
            default: fields.append("planned in \(plannedIn)d")
            }
        }
        if carriedDays > 0 { fields.append("carried over \(carriedDays)d") }
        if estimate > 0 { fields.append(MailText.number(estimate) + (witl ? " WITL" : " PH")) }
        fields.append("score " + MailText.number(score))
        if ongoing { fields.append("ongoing") }
        if subtasksTotal > 0 { fields.append("steps \(subtasksDone)/\(subtasksTotal)") }
        if let ageDays { fields.append(ageDays <= 0 ? "new today" : "\(ageDays)d old") }
        if let changedDays, changedDays > 0 { fields.append("changed \(changedDays)d ago") }
        let tagText = tags.map { TaskDigestLine.field($0.hasPrefix("#") ? $0 : "#" + $0, limit: 60) }.joined(separator: " ")
        if !tagText.isEmpty { fields.append(tagText) }
        return String(repeating: "  ", count: max(0, min(depth, 6))) + fields.joined(separator: " | ")
    }

    /// The owner's own text on one line, with "|" (the field separator) written as "/" so a
    /// title like "Call | urgent" stays one field.
    static func field(_ text: String, limit: Int) -> String {
        MailText.oneLine(text.replacingOccurrences(of: "|", with: "/"), limit: limit)
    }
}

/// The day around the task list: today's plan and what is open overall.
public struct TaskDigestContext: Sendable, Equatable {
    public var today: Date
    public var plannedTodayPH: Double
    public var doneTodayPH: Double
    /// What a usual day holds, when Theo knows.
    public var usualDayPH: Double?
    public var openPH: Double
    public var overdue: Int
    /// Lines the app already left out.
    public var omitted: Int

    public init(today: Date, plannedTodayPH: Double = 0, doneTodayPH: Double = 0, usualDayPH: Double? = nil, openPH: Double = 0,
                overdue: Int = 0, omitted: Int = 0) {
        self.today = today
        self.plannedTodayPH = plannedTodayPH
        self.doneTodayPH = doneTodayPH
        self.usualDayPH = usualDayPH
        self.openPH = openPH
        self.overdue = overdue
        self.omitted = omitted
    }
}

/// One recommendation of the buddy, pointing at the tasks it is about.
public struct BuddyItem: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var refs: [String]

    public init(id: String, title: String, detail: String = "", refs: [String] = []) {
        self.id = id
        self.title = title
        self.detail = detail
        self.refs = refs
    }
}

/// A cluster of tasks that belong together.
public struct BuddyTheme: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public var count: Int
    public var summary: String
    public var refs: [String]

    public init(id: String, name: String, count: Int, summary: String = "", refs: [String] = []) {
        self.id = id
        self.name = name
        self.count = count
        self.summary = summary
        self.refs = refs
    }
}

/// "Theo's take" on the open tasks.
public struct BuddyReport: Codable, Sendable, Equatable {
    public var headline: String
    public var startHere: [BuddyItem]
    public var watchOut: [BuddyItem]
    public var themes: [BuddyTheme]
    public var tidyUp: [BuddyItem]
    public var createdAt: Date
    /// How many open tasks it looked at.
    public var taskCount: Int

    public init(headline: String, startHere: [BuddyItem] = [], watchOut: [BuddyItem] = [], themes: [BuddyTheme] = [],
                tidyUp: [BuddyItem] = [], createdAt: Date, taskCount: Int) {
        self.headline = headline
        self.startHere = startHere
        self.watchOut = watchOut
        self.themes = themes
        self.tidyUp = tidyUp
        self.createdAt = createdAt
        self.taskCount = taskCount
    }
}

/// The answer to one question about the tasks.
public struct BuddyAnswer: Codable, Sendable, Equatable {
    public var question: String
    public var answer: String
    public var refs: [String]
    public var createdAt: Date

    public init(question: String, answer: String, refs: [String] = [], createdAt: Date) {
        self.question = question
        self.answer = answer
        self.refs = refs
        self.createdAt = createdAt
    }
}

/// The buddy: Claude reads a compact list of the open tasks and recommends. Read-only by
/// design: nothing in the answer changes a task, it only points at them.
public enum BuddyBrain {
    public static let maxLines = 600
    /// How many items each part of the report may have.
    public static let maxStartHere = 3
    public static let maxWatchOut = 5
    public static let maxThemes = 6
    public static let maxTidyUp = 6

    /// The task list as Claude reads it: a short header with the day, then one line per
    /// task. Past `maxLines` the deepest steps go first, and the header says how many.
    public static func digest(_ lines: [TaskDigestLine], context: TaskDigestContext, calendar: Calendar) -> String {
        var kept = Array(lines.indices)
        if kept.count > maxLines {
            let dropOrder = lines.indices.sorted { lines[$0].depth != lines[$1].depth ? lines[$0].depth > lines[$1].depth : $0 > $1 }
            let dropped = Set(dropOrder.prefix(lines.count - maxLines))
            kept = kept.filter { !dropped.contains($0) }
        }
        let omitted = context.omitted + (lines.count - kept.count)
        var header: [String] = []
        header.append("Today is " + MailText.weekday(context.today, calendar: calendar) + ", "
                      + MailText.day(context.today, calendar: calendar) + ".")
        var plan = "Today's plan: " + MailText.number(context.plannedTodayPH) + " PH planned, "
            + MailText.number(context.doneTodayPH) + " PH done"
        if let usual = context.usualDayPH, usual > 0 { plan += "; a usual day holds about " + MailText.number(usual) + " PH" }
        header.append(plan + ".")
        header.append("Open: \(lines.count) tasks and steps, " + MailText.number(context.openPH) + " PH in all, \(context.overdue) overdue.")
        if omitted > 0 { header.append("Left out to keep the list short: \(omitted) steps.") }
        header.append("")
        header.append("ref | group | title | due | plan | estimate | rank score | steps done/total | age | tags")
        return (header + kept.map { lines[$0].digestText }).joined(separator: "\n")
    }

    static func languageLine(_ language: MailLanguage) -> String {
        switch language {
        case .german: "Write all texts in German."
        case .english: "Write all texts in English."
        case .mailLanguage: "Write all texts in the language most task titles are written in."
        }
    }

    /// Who Theo is here and what it may do.
    public static func systemPrompt(language: MailLanguage) -> String {
        """
        You are Theo, a calm, practical buddy inside the owner's task app. You read a snapshot of \
        the owner's open tasks and help make sense of it: where to start, what to watch out for, \
        what belongs together and what could be tidied up.

        You only read. You recommend; you never claim to have changed, planned, moved, finished \
        or deleted anything, and you never offer to. The owner decides and acts in the app.

        Refer to tasks only by the refs in the list (like T-57 or SL-12), and put them in the refs \
        fields. In texts you may name a task by its title. Never invent tasks or refs.

        The list has one line per open task, fields separated by " | ": the ref, the group path, \
        the title, then what applies: the deadline (due today, due in 3d, overdue 2d), the plan \
        (planned today, carried over 2d: moved on from earlier days), the estimate in Power Hours \
        (PH; 1 PH is one focused hour of about 50 minutes; WITL means done during tutoring), the \
        rank score (0 to 1 from importance and urgency; higher comes first), steps done/total, \
        ongoing (a standing duty that is never finished), the age, the last change and tags. \
        Indented lines are steps of the task above them.

        Be concrete and brief: short sentences, no filler, no praise, no lecturing. Base \
        everything on the list; say so when you guess.
        """ + "\n\n" + languageLine(language)
    }

    /// The schema of the look, and of a question too (see `answerSchemaJSON`). Properties are
    /// in the order Claude writes them: a theme's tasks before their count.
    public static func reportSchemaJSON() -> String {
        typealias S = ClaudeSchema
        let item = S.object([
            ("title", S.string("A short recommendation")),
            ("detail", S.string("One or two sentences: why, and what to do")),
            ("refs", S.array(S.string(), "The refs of the tasks it is about"))
        ])
        let theme = S.object([
            ("name", S.string()),
            ("summary", S.string("One sentence")),
            ("refs", S.array(S.string())),
            ("count", S.integer("How many open tasks belong to it"))
        ])
        let root = S.object([
            ("headline", S.string("One or two sentences on the state of things")),
            ("startHere", S.array(item, "Up to 3 places to start today")),
            ("watchOut", S.array(item, "Up to 5 risks: deadlines, overdue tasks, a plan too full")),
            ("themes", S.array(theme, "Up to 6 clusters")),
            ("tidyUp", S.array(item, "Up to 6 suggestions: duplicates, vague titles, big tasks to split, old tasks to drop or park")),
            ("answer", S.string("Only for a question; empty for the look at all tasks")),
            ("refs", S.array(S.string(), "Only for a question: the refs of the tasks the answer is about"))
        ])
        return ClaudeJSON.schemaText(root)
    }

    /// The same schema as the look's: a different output format would start the prompt cache
    /// over, and the question right after a look is meant to read the list from it.
    public static func answerSchemaJSON() -> String { reportSchemaJSON() }

    /// The look at all tasks. The list sits in the system prompt behind a cache breakpoint, so
    /// a question asked right after reads it from the cache.
    public static func reportRequest(model: ClaudeModel, language: MailLanguage, digest: String, fallbacks: Bool) -> ClaudeRequest {
        // With structured outputs the look and a question share one schema (see answerSchemaJSON),
        // so the look leaves the question's part empty.
        let ask = """
        Give me your take on my open tasks: a headline; up to 3 places to start today; up to 5 \
        things to watch out for; up to 6 themes with how many tasks each has; and up to 6 tidy-up \
        suggestions. Leave a part empty when there is nothing worth saying
        """ + (model.structuredOutputs ? ", and leave answer empty." : ".") + "\n" + """
        Each item names its tasks in refs and says what to do next and why, with the facts from their \
        lines (overdue 3d, carried over 9d, 3 PH, steps 0/5). No general advice.
        - startHere: what matters most today (overdue or due soon, a high rank score, planned today), \
        with a quick win if one fits; together no more than what is left of today.
        - watchOut: real risks only: a deadline the estimate can't meet in time, overdue tasks, a \
        day planned well beyond a usual day, tasks carried over again and again.
        - themes: what tasks have in common (a project, a person, errands), also across groups; not \
        just the group names.
        - tidyUp: only what the lines show: near-identical titles (name both refs), titles that don't \
        say what to do, tasks of 2 PH or more without steps, tasks unchanged for weeks.
        """ + (model.structuredOutputs ? "" : "\n\n" + reportShape)
        return request(model: model, language: language, digest: digest, user: ask,
                       schema: model.structuredOutputs ? reportSchemaJSON() : nil, fallbacks: fallbacks)
    }

    /// One question about the tasks; each stands alone.
    public static func askRequest(model: ClaudeModel, language: MailLanguage, digest: String, question: String,
                                  fallbacks: Bool) -> ClaudeRequest {
        let ask = "My question about these tasks:\n" + question.trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n\nAnswer in at most five short sentences or a short list; name the tasks by title and put their refs in refs; "
            + "say so when the list can't answer it."
            // The schema is the look's (one output format keeps the cached list): its parts stay empty.
            + (model.structuredOutputs ? " Leave the parts of a look empty." : "\n\n" + answerShape)
        return request(model: model, language: language, digest: digest, user: ask,
                       schema: model.structuredOutputs ? answerSchemaJSON() : nil, fallbacks: fallbacks)
    }

    static let reportShape = """
    Answer with one JSON object only: {"headline":"…","startHere":[{"title":"…","detail":"…","refs":["T-1"]}],\
    "watchOut":[…],"themes":[{"name":"…","summary":"…","refs":["T-2"],"count":3}],"tidyUp":[…]}
    """

    static let answerShape = """
    Answer with one JSON object only: {"answer":"…","refs":["T-1"]}
    """

    static func request(model: ClaudeModel, language: MailLanguage, digest: String, user: String, schema: String?,
                        fallbacks: Bool) -> ClaudeRequest {
        ClaudeRequest(model: model.id, maxTokens: model.outputLimit(16000),
                      system: [ClaudeSystemBlock(text: systemPrompt(language: language), cache: false),
                               ClaudeSystemBlock(text: "The owner's open tasks:\n" + digest, cache: true)],
                      user: user, jsonSchema: schema, effort: model.supportsEffort("high") ? "high" : nil, fallbacks: fallbacks)
    }

    // MARK: - Reading the answers

    /// The report in an answer. Refs that aren't in `knownRefs` are dropped (written the same
    /// way, a ref is matched without case or dashes: "t57" finds "T-57"), each part is cut to
    /// its size, and items get ids from their place, so the same answer gives the same ids.
    public static func parseReport(_ json: String, knownRefs: Set<String>, taskCount: Int, now: Date) throws -> BuddyReport {
        // An object without any part of a report is something else: in a reply that was cut
        // off, the first whole object is often one of its items.
        guard let root = object(json), reportKeys.contains(where: { root[$0] != nil }) else { throw ClaudeFailure.unparseable }
        let refs = RefMatcher(knownRefs)
        let themes = (ClaudeJSON.array(root["themes"]) ?? []).compactMap(ClaudeJSON.dictionary).compactMap { entry -> (String, Int, String, [String])? in
            guard let name = ClaudeJSON.trimmed(entry["name"]), !name.isEmpty else { return nil }
            let found = refs.match(entry["refs"])
            let count = max(0, ClaudeJSON.int(entry["count"]) ?? found.count)
            return (name, count, ClaudeJSON.trimmed(entry["summary"]) ?? "", found)
        }
        .prefix(maxThemes)
        .enumerated()
        .map { BuddyTheme(id: "theme-\($0.offset + 1)", name: $0.element.0, count: $0.element.1, summary: $0.element.2, refs: $0.element.3) }
        return BuddyReport(headline: ClaudeJSON.trimmed(root["headline"]) ?? "",
                           startHere: items(root["startHere"], prefix: "start", max: maxStartHere, refs: refs),
                           watchOut: items(root["watchOut"], prefix: "watch", max: maxWatchOut, refs: refs),
                           themes: Array(themes),
                           tidyUp: items(root["tidyUp"], prefix: "tidy", max: maxTidyUp, refs: refs),
                           createdAt: now, taskCount: taskCount)
    }

    static let reportKeys = ["headline", "startHere", "watchOut", "themes", "tidyUp"]

    public static func parseAnswer(_ json: String, knownRefs: Set<String>, question: String, now: Date) throws -> BuddyAnswer {
        guard let root = object(json), let answer = ClaudeJSON.trimmed(root["answer"]) else { throw ClaudeFailure.unparseable }
        return BuddyAnswer(question: question.trimmingCharacters(in: .whitespacesAndNewlines), answer: answer,
                           refs: RefMatcher(knownRefs).match(root["refs"]), createdAt: now)
    }

    static func object(_ json: String) -> [String: Any]? {
        ClaudeJSON.object(json) ?? ClaudeJSON.outermostObject(in: json).flatMap(ClaudeJSON.object)
    }

    static func items(_ value: Any?, prefix: String, max: Int, refs: RefMatcher) -> [BuddyItem] {
        let entries = (ClaudeJSON.array(value) ?? []).compactMap(ClaudeJSON.dictionary).compactMap { entry -> (String, String, [String])? in
            guard let title = ClaudeJSON.trimmed(entry["title"]), !title.isEmpty else { return nil }
            return (title, ClaudeJSON.trimmed(entry["detail"]) ?? "", refs.match(entry["refs"]))
        }
        return entries.prefix(max).enumerated().map {
            BuddyItem(id: prefix + "-\($0.offset + 1)", title: $0.element.0, detail: $0.element.1, refs: $0.element.2)
        }
    }

    /// Finds the known ref a model wrote, without case, spaces or dashes.
    struct RefMatcher {
        let known: [String: String]

        init(_ refs: Set<String>) {
            var map: [String: String] = [:]
            for ref in refs.sorted() where map[RefMatcher.folded(ref)] == nil { map[RefMatcher.folded(ref)] = ref }
            known = map
        }

        static func folded(_ ref: String) -> String {
            String(ref.uppercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
        }

        /// The known refs in a list, in order, each once.
        func match(_ value: Any?) -> [String] {
            var result: [String] = []
            for item in ClaudeJSON.array(value) ?? [] {
                guard let text = ClaudeJSON.trimmed(item), let ref = known[RefMatcher.folded(text)], !result.contains(ref) else { continue }
                result.append(ref)
            }
            return result
        }
    }
}
