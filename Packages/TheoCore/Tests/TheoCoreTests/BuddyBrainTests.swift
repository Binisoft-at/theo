import Foundation
import Testing
@testable import TheoCore

@Suite("Buddy brain")
struct BuddyBrainTests {
    typealias F = MailCoreFixture

    let model = ClaudeModel(id: "model-a", maxTokens: 32000, structuredOutputs: true, effortLevels: ["low", "medium", "high"])
    let older = ClaudeModel(id: "model-b", effortLevels: ["low"])

    @Test func aTaskReadsAsOneCompactLine() {
        let line = TaskDigestLine(ref: "T-57", title: "Expense report", groupPath: "Work › Admin", dueDays: 3, plannedIn: 0, estimate: 0.5,
                                  score: 0.72, subtasksDone: 1, subtasksTotal: 4, ageDays: 12, tags: ["bills"])
        #expect(line.digestText == "T-57 | Work › Admin | Expense report | due in 3d | planned today | 0.5 PH | score 0.72 | steps 1/4 | 12d old | #bills")
    }

    @Test func emptyFieldsAreLeftOutAndTheRestSaysWhatApplies() {
        #expect(TaskDigestLine(ref: "T-1", title: "Call the plumber").digestText == "T-1 | Call the plumber | score 0")
        let overdue = TaskDigestLine(ref: "SL-12", title: "Tax return\nsecond line", groupPath: " ", depth: 1, dueDays: -2, dueHasTime: true,
                                     plannedIn: 2, carriedDays: 3, estimate: 2, witl: true, score: 0.9, ongoing: true, ageDays: 0,
                                     tags: ["#home", "steuer"], changedDays: 4)
        #expect(overdue.digestText == "  SL-12 | Tax return second line | overdue 2d (with a time) | planned in 2d | carried over 3d | 2 WITL | score 0.9 | ongoing | new today | changed 4d ago | #home #steuer")
        #expect(TaskDigestLine(ref: "T-2", title: "x", dueDays: 0, plannedIn: 1).digestText == "T-2 | x | due today | planned tomorrow | score 0")
        #expect(TaskDigestLine(ref: "T-3", title: "x", dueDays: 1, plannedIn: -1).digestText == "T-3 | x | due tomorrow | planned 1d ago | score 0")
        // A "|" of the owner's own stays inside its field.
        #expect(TaskDigestLine(ref: "T-4", title: "Call | urgent", groupPath: "Home|Garden", tags: ["a|b"]).digestText
                == "T-4 | Home/Garden | Call / urgent | score 0 | #a/b")
    }

    @Test func theDigestHasTheDayOnTop() {
        let lines = [TaskDigestLine(ref: "T-1", title: "One", score: 0.5), TaskDigestLine(ref: "T-2", title: "Two", depth: 1)]
        let context = TaskDigestContext(today: F.now, plannedTodayPH: 4.5, doneTodayPH: 1.25, usualDayPH: 5, openPH: 112.5, overdue: 4)
        #expect(BuddyBrain.digest(lines, context: context, calendar: F.utc) == """
        Today is Wednesday, 2026-12-23.
        Today's plan: 4.5 PH planned, 1.25 PH done; a usual day holds about 5 PH.
        Open: 2 tasks and steps, 112.5 PH in all, 4 overdue.

        ref | group | title | due | plan | estimate | rank score | steps done/total | age | tags
        T-1 | One | score 0.5
          T-2 | Two | score 0
        """)
        let quiet = BuddyBrain.digest([], context: TaskDigestContext(today: F.now, omitted: 3), calendar: F.utc)
        #expect(quiet.contains("Today's plan: 0 PH planned, 0 PH done.\n"))
        #expect(quiet.contains("Left out to keep the list short: 3 steps."))
    }

    @Test func aLongListDropsTheDeepestStepsFirst() {
        var lines = (0..<590).map { TaskDigestLine(ref: "T-\($0)", title: "Task \($0)") }
        lines += (0..<15).map { TaskDigestLine(ref: "S-\($0)", title: "Step \($0)", depth: 1) }
        lines += (0..<5).map { TaskDigestLine(ref: "D-\($0)", title: "Deep \($0)", depth: 2) }
        let digest = BuddyBrain.digest(lines, context: TaskDigestContext(today: F.now, omitted: 2), calendar: F.utc)
        let body = digest.components(separatedBy: "\n").filter { $0.contains(" | score ") }
        #expect(body.count == BuddyBrain.maxLines)
        #expect(!digest.contains("D-"))
        #expect(digest.contains("S-0 |") && digest.contains("S-9 |") && !digest.contains("S-10 |"))
        #expect(digest.contains("Left out to keep the list short: 12 steps."))
        #expect(digest.contains("Open: 610 tasks and steps"))
    }

    @Test func thePromptKeepsTheBuddyReadOnly() {
        let german = BuddyBrain.systemPrompt(language: .german)
        #expect(german.contains("You only read. You recommend; you never claim to have changed"))
        #expect(german.contains("Refer to tasks only by the refs in the list"))
        #expect(german.hasSuffix("Write all texts in German."))
        #expect(BuddyBrain.systemPrompt(language: .english).hasSuffix("Write all texts in English."))
        #expect(BuddyBrain.systemPrompt(language: .mailLanguage).hasSuffix("Write all texts in the language most task titles are written in."))
        #expect(!german.contains("\\\n"))
    }

    @Test func theSchemasAreValid() {
        #expect(F.schemaProblems(BuddyBrain.reportSchemaJSON()).isEmpty)
        #expect(F.schemaProblems(BuddyBrain.answerSchemaJSON()).isEmpty)
        let report = F.json(BuddyBrain.reportSchemaJSON())
        #expect(report["required"] as? [String] == ["headline", "startHere", "watchOut", "themes", "tidyUp", "answer", "refs"])
        let theme = (((report["properties"] as? [String: Any])?["themes"] as? [String: Any])?["items"] as? [String: Any])
        #expect(theme?["required"] as? [String] == ["name", "summary", "refs", "count"])
        // A theme's tasks come before their count, in the order Claude writes them.
        #expect(BuddyBrain.reportSchemaJSON().contains(#""properties":{"name":{"type":"string"},"summary":{"#))
        // One schema for both: another output format would start the prompt cache over.
        #expect(BuddyBrain.answerSchemaJSON() == BuddyBrain.reportSchemaJSON())
    }

    @Test func requestsPutTheListBehindTheCacheBreakpoint() {
        let report = BuddyBrain.reportRequest(model: model, language: .german, digest: "T-1 | One", fallbacks: true)
        #expect(report.model == "model-a" && report.maxTokens == 16000 && report.fallbacks)
        #expect(report.system.map(\.cache) == [false, true])
        #expect(report.system[0].text == BuddyBrain.systemPrompt(language: .german))
        #expect(report.system[1].text == "The owner's open tasks:\nT-1 | One")
        #expect(report.user.hasPrefix("Give me your take on my open tasks"))
        #expect(report.user.contains("Leave a part empty when there is nothing worth saying, and leave answer empty.\nEach item names"))
        #expect(report.user.contains("- startHere: ") && report.user.contains("- tidyUp: ") && report.user.contains("No general advice."))
        #expect(!report.user.contains("JSON"))
        #expect(report.jsonSchema == BuddyBrain.reportSchemaJSON())
        #expect(report.effort == "high")

        // A question right after the look reads the cached list: same system prompt, same schema.
        let structuredAsk = BuddyBrain.askRequest(model: model, language: .german, digest: "T-1 | One", question: "Was zuerst?", fallbacks: true)
        #expect(structuredAsk.jsonSchema == report.jsonSchema && structuredAsk.system == report.system)
        #expect(structuredAsk.user.hasSuffix("say so when the list can't answer it. Leave the parts of a look empty."))

        let ask = BuddyBrain.askRequest(model: older, language: .english, digest: "T-1 | One", question: "  What first? ", fallbacks: false)
        #expect(ask.user.hasPrefix("My question about these tasks:\nWhat first?\n\nAnswer in at most five short sentences"))
        #expect(!ask.user.contains("Leave the parts of a look empty"))
        #expect(ask.user.contains(#"{"answer":"…","refs":["T-1"]}"#))
        #expect(ask.jsonSchema == nil && ask.effort == nil && !ask.fallbacks)
        #expect(ask.system[1] == report.system[1])
        let plainLook = BuddyBrain.reportRequest(model: older, language: .german, digest: "", fallbacks: false).user
        #expect(plainLook.contains(#""headline":"…""#))
        #expect(plainLook.contains("nothing worth saying.\nEach item") && !plainLook.contains("leave answer empty"))
    }

    let known: Set<String> = ["T-1", "T-2", "SL-12", "T-57"]

    @Test func aReportKeepsOnlyKnownRefsAndItsSizes() throws {
        let json = #"""
        {"headline":" Ruhige Woche. ",
         "startHere":[{"title":"A","detail":"a","refs":["T-1","T-99","t57","T-1"]},{"title":"B","detail":"b","refs":[]},
                      {"title":"","detail":"skip","refs":["T-2"]},{"title":"C","detail":"c","refs":["sl 12"]},{"title":"D","detail":"d","refs":[]}],
         "watchOut":[{"title":"W","refs":["T-2"]}],
         "themes":[{"name":"Arbeit","count":8,"summary":"Viel.","refs":["T-57","nope"]},{"name":"Haus","summary":"","refs":["T-1","T-2"]},
                   {"name":"","count":1,"summary":"","refs":[]}],
         "tidyUp":"not a list"}
        """#
        let report = try BuddyBrain.parseReport(json, knownRefs: known, taskCount: 86, now: F.now)
        #expect(report.headline == "Ruhige Woche.")
        #expect(report.startHere.map(\.title) == ["A", "B", "C"])
        #expect(report.startHere.map(\.id) == ["start-1", "start-2", "start-3"])
        #expect(report.startHere[0].refs == ["T-1", "T-57"])
        #expect(report.startHere[2].refs == ["SL-12"])
        #expect(report.watchOut == [BuddyItem(id: "watch-1", title: "W", detail: "", refs: ["T-2"])])
        #expect(report.themes == [BuddyTheme(id: "theme-1", name: "Arbeit", count: 8, summary: "Viel.", refs: ["T-57"]),
                                  BuddyTheme(id: "theme-2", name: "Haus", count: 2, summary: "", refs: ["T-1", "T-2"])])
        #expect(report.tidyUp.isEmpty)
        #expect(report.createdAt == F.now && report.taskCount == 86)
        #expect(try BuddyBrain.parseReport(json, knownRefs: known, taskCount: 86, now: F.now) == report)
    }

    @Test func reportsAreCappedPerPart() throws {
        func items(_ n: Int) -> String { "[" + (0..<n).map { #"{"title":"I\#($0)","detail":"","refs":[]}"# }.joined(separator: ",") + "]" }
        let themes = "[" + (0..<9).map { #"{"name":"N\#($0)","count":1,"summary":"","refs":[]}"# }.joined(separator: ",") + "]"
        let json = #"{"headline":"h","startHere":"# + items(5) + #","watchOut":"# + items(8) + #","themes":"# + themes + #","tidyUp":"# + items(9) + "}"
        let report = try BuddyBrain.parseReport(json, knownRefs: [], taskCount: 1, now: F.now)
        #expect(report.startHere.count == 3 && report.watchOut.count == 5 && report.themes.count == 6 && report.tidyUp.count == 6)
    }

    @Test func answersAndBadJSON() throws {
        let answer = try BuddyBrain.parseAnswer(#"Sure: {"answer":"Erst T-1, dann T-2.","refs":["T-1","T-9","T-2"]}"#, knownRefs: known,
                                                question: " Was zuerst? ", now: F.now)
        #expect(answer == BuddyAnswer(question: "Was zuerst?", answer: "Erst T-1, dann T-2.", refs: ["T-1", "T-2"], createdAt: F.now))
        #expect(throws: ClaudeFailure.unparseable) { try BuddyBrain.parseAnswer(#"{"refs":[]}"#, knownRefs: known, question: "q", now: F.now) }
        #expect(throws: ClaudeFailure.unparseable) { try BuddyBrain.parseReport("nothing", knownRefs: known, taskCount: 0, now: F.now) }
        let bare = try BuddyBrain.parseReport(#"{"headline":"","startHere":[]}"#, knownRefs: known, taskCount: 0, now: F.now)
        #expect(bare == BuddyReport(headline: "", createdAt: F.now, taskCount: 0))
        // Not a report: an empty object, or one item of an answer that was cut off.
        #expect(throws: ClaudeFailure.unparseable) { try BuddyBrain.parseReport("{}", knownRefs: known, taskCount: 0, now: F.now) }
        let cut = #"{"headline":"Viel offen.","startHere":[{"title":"Mit T-1 anfangen","detail":"Kurz.","refs":["T-1"]},{"title":"Dann"#
        #expect(throws: ClaudeFailure.unparseable) { try BuddyBrain.parseReport(cut, knownRefs: known, taskCount: 0, now: F.now) }
    }

    @Test func theDemoPointsAtTheRefsItIsGiven() {
        let refs = ["T-1", "T-2", "T-3"]
        let report = BuddyDemo.report(now: F.now, refs: refs)
        let used = report.startHere + report.watchOut + report.tidyUp
        #expect(!report.headline.isEmpty && report.startHere.count == 3 && report.taskCount == 3)
        #expect(Set(used.flatMap(\.refs) + report.themes.flatMap(\.refs)).isSubset(of: Set(refs)))
        #expect(used.allSatisfy { !$0.refs.isEmpty })
        #expect(used.allSatisfy { Set($0.refs).count == $0.refs.count })
        #expect(Set(used.map(\.id)).count == used.count)
        let empty = BuddyDemo.report(now: F.now, refs: [])
        #expect(empty.startHere.allSatisfy { $0.refs.isEmpty } && empty.taskCount == 0)
        let answer = BuddyDemo.answer(now: F.now, refs: refs)
        #expect(answer.refs == ["T-1", "T-2"] && !answer.answer.isEmpty && answer.createdAt == F.now)
        #expect(BuddyDemo.answer(now: F.now, refs: ["T-9"]).refs == ["T-9"])
    }
}
