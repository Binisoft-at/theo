import SwiftUI
import TheoCore

/// Theo's take on the open tasks: where to start, what to watch out for, the themes and what
/// could be tidied up, each pointing at the tasks it means (a tap opens their details). Read
/// only: nothing here changes a task. Below it, one question at a time for Theo.
struct BuddyPage: View {
    @Environment(AppModel.self) private var app
    @State private var question = ""
    /// "buddy on screen" for the screenshots, once.
    @State private var noted = false

    var body: some View {
        let buddy = app.buddy
        let need = setupNeed
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BuddyIntroCard(need: need)
                if let need {
                    MailSetupCard(need: need, place: .buddy)
                }
                if let problem = buddy.problem {
                    MailProblemLine(text: problem)
                }
                if let report = buddy.report {
                    BuddyReportSections(report: report)
                }
                BuddyAskCard(question: $question, enabled: need == nil)
                if let answer = buddy.answer {
                    BuddyAnswerCard(answer: answer)
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .theoPageBackground()
        .navigationTitle("Buddy")
        .task(id: buddy.report?.createdAt) {
            if buddy.report != nil { noteOnScreen() }
        }
        .task {
            // Before the first look there's no report to wait for.
            try? await Task.sleep(for: .seconds(4))
            noteOnScreen()
        }
    }

    /// The Claude setup Buddy still needs (a mail account isn't one of them).
    private var setupNeed: MailSetupNeed? {
        let mail = app.mail
        if !mail.hasClaudeKey { return .claudeKey }
        if mail.chosenModel == nil { return .model }
        return nil
    }

    private func noteOnScreen() {
        guard !noted else { return }
        noted = true
        ShotLog.note("buddy on screen")
    }
}

/// The top of the page: Theo, what he's about to do or his headline, when he last looked, and
/// the button that has him look (again).
struct BuddyIntroCard: View {
    let need: MailSetupNeed?

    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.buddyPresence, store: UserDefaults.standard) private var presenceRaw = BuddyPresence.standard.rawValue

    var body: some View {
        let buddy = app.buddy
        let presence = BuddyPresence(rawValue: presenceRaw) ?? .standard
        HStack(alignment: .top, spacing: 14) {
            if presence.showsFigure {
                TheoBuddy(mood: buddy.working ? .uncertain : .happy, detail: .avatar)
                    .frame(width: 48, height: 48)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let report = buddy.report {
                    MailLook.written(report.headline, language: app.mail.settings.language)
                        .theoFont(.title3, weight: .semibold, design: .rounded)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: Self.looked(report))
                        .theoFont(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Theo's take")
                        .theoFont(.title3, weight: .semibold, design: .rounded)
                    Text(verbatim: Self.intro(openTasks: buddy.openTaskCount))
                        .theoFont(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if buddy.working && !buddy.asking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Theo is looking at your tasks…")
                            .theoFont(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Button {
                        Task { await app.buddy.look() }
                    } label: {
                        Label(buddy.report == nil ? "Look at My Tasks" : "Look Again", systemImage: "sparkles")
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(need != nil || buddy.working)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .mailCard(padding: 16, tint: Tint.buddy)
    }

    /// "Looked at 9:12 · 86 open tasks".
    static func looked(_ report: BuddyReport) -> String {
        let count = report.taskCount == 1 ? "1 open task" : String(report.taskCount) + " open tasks"
        return "Looked at " + MailLook.when(report.createdAt) + " · " + count
    }

    static func intro(openTasks: Int) -> String {
        let tasks = openTasks == 1 ? "your open task" : "your " + String(openTasks) + " open tasks"
        return "Theo reads " + tasks + " and says where to start, what to watch out for and what could be tidied up. He changes nothing; you decide."
    }
}

/// Start Here, Watch Out, Themes and Tidy Up, each a card (only those with something in them).
struct BuddyReportSections: View {
    let report: BuddyReport

    var body: some View {
        if !report.startHere.isEmpty {
            BuddyItemsCard(title: "Start here", symbol: "flag.fill", color: Tint.buddy, items: report.startHere)
        }
        if !report.watchOut.isEmpty {
            BuddyItemsCard(title: "Watch out", symbol: "exclamationmark.triangle.fill", color: Tint.overdue, items: report.watchOut)
        }
        if !report.themes.isEmpty {
            BuddyThemesCard(themes: report.themes)
        }
        if !report.tidyUp.isEmpty {
            BuddyItemsCard(title: "Tidy up", symbol: "wand.and.stars", color: Tint.priority, items: report.tidyUp)
        }
    }
}

/// A card of recommendations: each a title, a sentence why, and the tasks it means.
struct BuddyItemsCard: View {
    let title: String
    let symbol: String
    let color: Color
    let items: [BuddyItem]

    @Environment(AppModel.self) private var app

    var body: some View {
        let language = app.mail.settings.language
        VStack(alignment: .leading, spacing: 12) {
            BuddyCardHeading(title: title, symbol: symbol, color: color)
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 4) {
                    MailLook.written(item.title, language: language)
                        .theoFont(.body, weight: .semibold)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.detail.isEmpty {
                        MailLook.written(item.detail, language: language)
                            .theoFont(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    BuddyTaskChips(refs: item.refs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .mailCard(padding: 16)
    }
}

/// Themes: what the tasks are about, each with its count and a sentence.
struct BuddyThemesCard: View {
    let themes: [BuddyTheme]

    @Environment(AppModel.self) private var app

    var body: some View {
        let language = app.mail.settings.language
        VStack(alignment: .leading, spacing: 12) {
            BuddyCardHeading(title: "Themes", symbol: "square.stack.3d.up.fill", color: Tint.planned)
            ForEach(themes) { theme in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        MailLook.written(theme.name, language: language)
                            .theoFont(.body, weight: .semibold)
                        Text(verbatim: String(theme.count))
                            .theoFont(.subheadline, weight: .medium)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    if !theme.summary.isEmpty {
                        MailLook.written(theme.summary, language: language)
                            .theoFont(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    BuddyTaskChips(refs: theme.refs)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .mailCard(padding: 16)
    }
}

struct BuddyCardHeading: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(color)
        }
        .theoFont(.headline)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The tasks a recommendation points at, as chips: a tap opens the task's details. A task
/// that's gone since Theo looked has no chip.
struct BuddyTaskChips: View {
    let refs: [String]

    @Environment(AppModel.self) private var app

    var body: some View {
        let chips = Self.chips(refs, buddy: app.buddy)
        if !chips.isEmpty {
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(chips) { item in
                    Button {
                        if let task = app.buddy.task(forRef: item.id) { app.reveal(task) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle")
                                .imageScale(.small)
                                .foregroundStyle(.tint)
                            Text(verbatim: item.title)
                                .lineLimit(1)
                        }
                        .theoFont(.footnote, weight: .medium)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule(style: .continuous).fill(Color.secondary.opacity(0.1)))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the task")
                }
            }
        }
    }

    /// One chip per ref that still names a task, each ref once.
    @MainActor static func chips(_ refs: [String], buddy: BuddyCenter) -> [BuddyChip] {
        var seen = Set<String>()
        var chips: [BuddyChip] = []
        for ref in refs where !seen.contains(ref) {
            seen.insert(ref)
            if let title = buddy.title(forRef: ref) {
                chips.append(BuddyChip(id: ref, title: title))
            }
        }
        return chips
    }
}

/// A task a recommendation points at: its ref and its title.
struct BuddyChip: Identifiable {
    let id: String
    let title: String
}

/// "Ask Theo": one question about the tasks; the answer shows below it.
struct BuddyAskCard: View {
    @Binding var question: String
    let enabled: Bool

    @Environment(AppModel.self) private var app

    var body: some View {
        let buddy = app.buddy
        VStack(alignment: .leading, spacing: 10) {
            BuddyCardHeading(title: "Ask Theo", symbol: "text.bubble.fill", color: Tint.buddy)
            HStack(spacing: 8) {
                TextField("What should I do first today?", text: $question)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(MailLook.rowShape.fill(MailLook.rowFill))
                    .onSubmit(ask)
                    .disabled(!enabled || buddy.working)
                Button(action: ask) {
                    Image(systemName: "arrow.up.circle.fill")
                        .theoFont(.title2)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .disabled(!canAsk)
                .accessibilityLabel("Ask")
            }
            if buddy.asking {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Theo is thinking…")
                        .theoFont(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            // Here, not at the top of the page: with a take on screen the top is out of sight.
            if let problem = buddy.askProblem, !buddy.asking {
                MailProblemLine(text: problem)
            }
        }
        .mailCard(padding: 16)
    }

    private var canAsk: Bool {
        enabled && !app.buddy.working && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func ask() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canAsk else { return }
        Task {
            await app.buddy.ask(text)
            // Kept when it failed (no credit, offline), to send again.
            if app.buddy.askProblem == nil { question = "" }
        }
    }
}

/// Theo's answer to the last question, with the tasks it means.
struct BuddyAnswerCard: View {
    let answer: BuddyAnswer

    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: answer.question)
                .theoFont(.subheadline, weight: .semibold)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            MailLook.written(answer.answer, language: app.mail.settings.language)
                .theoFont(.body)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            BuddyTaskChips(refs: answer.refs)
        }
        .mailCard(padding: 16, tint: Tint.buddy)
    }
}
