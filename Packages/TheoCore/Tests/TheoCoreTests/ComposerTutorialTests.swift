import Foundation
import Testing
@testable import TheoCore

@Suite("Composer")
struct ComposerTests {
    @Test(arguments: ["- book flights", "> book flights", "  - book flights", "– book flights"])
    func subtaskMarkers(text: String) {
        #expect(Composer.subtaskBody(text) == "book flights")
    }

    @Test func plainTextIsNotASubtask() {
        #expect(Composer.subtaskBody("book flights") == nil)
        #expect(Composer.subtaskBody("-5 degrees tonight") == nil)
    }

    @Test func returnAtTheEndOrInTheMiddleIsReturn() {
        #expect(Composer.returnTyped(old: "Water plants", new: "Water plants\n") == "Water plants")
        #expect(Composer.returnTyped(old: "Water plants", new: "Water\n plants") == "Water plants")
        #expect(Composer.returnTyped(old: "", new: "\n") == "")
    }

    @Test func pasteOrTypingIsNotReturn() {
        #expect(Composer.returnTyped(old: "Water", new: "Water plants\n") == nil)
        #expect(Composer.returnTyped(old: "Water", new: "Waters") == nil)
        #expect(Composer.returnTyped(old: "Water plants", new: "Water") == nil)
    }

    /// Two lines pasted into a line (a note's date and one task) are a paste, not Return: the
    /// line reads them as a list, without the date and the list mark, a ticked line as done.
    @Test func twoPastedLinesAreReadAsAList() {
        let pasted = "Wednesday, December 23\n- [ ] Call the bank"
        #expect(Composer.returnTyped(old: "", new: pasted) == nil)
        #expect(Composer.lines(pasted).map(\.title) == ["Call the bank"])
        #expect(Composer.lines("- [x] Water the plants\nCall the bank").map(\.done) == [true, false])
    }

    @Test func markerAloneIsAnEmptySubtask() {
        #expect(Composer.subtaskBody("- ") == "")
    }

    @Test func pastedListKeepsNesting() {
        let text = """
        Plan trip
          - Book flights
          - Find hotel
        \t\tCompare prices
        Pack
        """
        let lines = Composer.lines(text)
        #expect(lines.map(\.title) == ["Plan trip", "Book flights", "Find hotel", "Compare prices", "Pack"])
        #expect(lines.map(\.level) == [0, 1, 1, 2, 0])
    }

    @Test func nestingNeverSkipsALevel() {
        let lines = Composer.lines("\t\tDeep first\n\t\t\t\tDeeper")
        #expect(lines.map(\.level) == [0, 1])
    }

    @Test func blankLinesAndBareMarkersAreDropped() {
        let lines = Composer.lines("Milk\n\n- \n[ ] Eggs\n• Bread")
        #expect(lines.map(\.title) == ["Milk", "Eggs", "Bread"])
    }

    @Test func returnStartsTheNextStepAndAnEmptyStepAdds() {
        let started = Composer.startingSteps("Umzug planen ")
        #expect(started == "Umzug planen\n  - ")
        #expect(Composer.onReturn("Umzug planen\n  - Kartons") == .nextStep("Umzug planen\n  - Kartons\n  - "))
        #expect(Composer.onReturn("Umzug planen\n  - Kartons\n  - ") == .add("Umzug planen\n  - Kartons"))
        #expect(Composer.onReturn("Umzug planen\n  - Kartons\n  -") == .add("Umzug planen\n  - Kartons"))
        // Typed task with steps reads as one task with subtasks.
        let lines = Composer.lines("Umzug planen\n  - Kartons\n  - Transporter")
        #expect(lines.map(\.level) == [0, 1, 1])
        // A single line, or a pasted list without indented steps, is added as it is.
        #expect(Composer.onReturn("Kartons kaufen") == .add("Kartons kaufen"))
        #expect(Composer.onReturn("Eins\nZwei") == .add("Eins\nZwei"))
    }

    @Test func priorityCycles() {
        #expect(Priority.normal.next == .low)
        #expect(Priority.low.next == .medium)
        #expect(Priority.medium.next == .high)
        #expect(Priority.high.next == .normal)
    }
}

@Suite("Tutorial")
struct TutorialTests {
    @Test func stepIDsAreUnique() {
        let ids = TutorialCatalog.steps.map(\.id) + [TutorialCatalog.whatsNew.id]
        #expect(Set(ids).count == ids.count)
    }

    @Test func everyStepIsReleasedAndWritten() {
        for step in TutorialCatalog.steps {
            #expect(step.since >= 1 && step.since <= TutorialCatalog.version, "\(step.id)")
            #expect(!step.title.isEmpty && !step.body.isEmpty && !step.macBody.isEmpty, "\(step.id)")
        }
    }

    /// Theo's Settings has four groups: a path into it names one of them first. Paths in the
    /// system's settings are written "the Settings app → …" or "System Settings → …".
    @Test func tourNamesOnlySettingsGroupsThatExist() {
        let stale = #"(?<!System )Settings → (?!General|Reminders & Focus|Connections|Backups & Help)"#
        for step in TutorialCatalog.steps + [TutorialCatalog.whatsNew] {
            for text in [step.body, step.macBody] {
                #expect(text.range(of: stale, options: .regularExpression) == nil, "\(step.id)")
            }
        }
    }

    @Test func tourStartsWithWelcomeAndEndsWithFinish() {
        #expect(TutorialCatalog.steps.first?.id == "welcome")
        #expect(TutorialCatalog.steps.last?.id == "finish")
    }

    /// A new user starts with the basics, not every step there is.
    @Test func firstRunGetsTheEssentials() {
        let first = TutorialCatalog.steps(newerThan: 0)
        #expect(first.map(\.id) == TutorialCatalog.essentials.map(\.id))
        #expect(first.count < TutorialCatalog.steps.count)
        #expect(first.count >= 8 && first.count <= 12)
    }

    @Test func everyEssentialStepExists() {
        let ids = Set(TutorialCatalog.steps.map(\.id))
        for id in TutorialCatalog.essentialIDs {
            #expect(ids.contains(id), "\(id)")
        }
        #expect(Set(TutorialCatalog.essentialIDs).count == TutorialCatalog.essentialIDs.count)
        #expect(TutorialCatalog.essentials.count == TutorialCatalog.essentialIDs.count)
    }

    @Test func essentialsStartWithWelcomeAndEndWithFinish() {
        #expect(TutorialCatalog.essentials.first?.id == "welcome")
        #expect(TutorialCatalog.essentials.last?.id == "finish")
    }

    /// The essentials keep the tour's order (Plan's steps open Plan, the ones after close it).
    @Test func essentialsKeepTheToursOrder() {
        let order = TutorialCatalog.steps.map(\.id)
        let positions = TutorialCatalog.essentials.compactMap { order.firstIndex(of: $0.id) }
        #expect(positions == positions.sorted())
    }

    @Test func essentialsAndAdvancedSplitTheTour() {
        let essential = Set(TutorialCatalog.essentials.map(\.id))
        let advanced = Set(TutorialCatalog.advanced.map(\.id))
        #expect(TutorialCatalog.essentials.count + TutorialCatalog.advanced.count == TutorialCatalog.steps.count)
        #expect(essential.isDisjoint(with: advanced))
    }

    /// More Tips lists every step once (not the welcome and finish cards), the basics first.
    @Test func moreTipsListEveryStepOnce() {
        let chapters = TutorialCatalog.tipChapters
        let listed = chapters.flatMap { $0.steps.map(\.id) }
        let expected = TutorialCatalog.steps.map(\.id).filter { $0 != "welcome" && $0 != "finish" }
        #expect(listed.count == expected.count)
        #expect(Set(listed) == Set(expected))
        #expect(chapters.first?.chapter == .basics)
        #expect(chapters.allSatisfy { !$0.steps.isEmpty })
        #expect(Set(chapters.map(\.id)).count == chapters.count)
    }

    @Test func tipChaptersSortSteps() {
        #expect(TutorialCatalog.chapter(for: "add") == .basics)
        #expect(TutorialCatalog.chapter(for: "plan-tree") == .planning)
        #expect(TutorialCatalog.chapter(for: "thalia") == .connections)
        #expect(TutorialCatalog.chapter(for: "witl") == .powerHours)
        #expect(TutorialCatalog.chapter(for: "custom-reminder") == .reminders)
        // A step without a chapter of its own still shows somewhere.
        #expect(TutorialCatalog.chapter(for: "no-such-step") == .lists)
        for chapter in TutorialChapter.allCases {
            #expect(!chapter.title.isEmpty && !chapter.symbol.isEmpty, "\(chapter)")
        }
    }

    /// Existing users still get only what's new, not the essentials again.
    @Test func essentialsDontChangeWhatsNew() {
        let steps = TutorialCatalog.steps(newerThan: 1)
        #expect(steps.first?.id == "whats-new")
        #expect(!steps.contains { $0.id == "welcome" })
    }

    @Test func earlierTourGetsWhatsNew() {
        let steps = TutorialCatalog.steps(newerThan: 2)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().allSatisfy { $0.since > 2 })
        #expect(steps.count > 2)
        #expect(TutorialCatalog.steps(newerThan: 1).count > steps.count)
        let latest = TutorialCatalog.steps(newerThan: TutorialCatalog.version - 1)
        #expect(latest.dropFirst().dropLast().allSatisfy { $0.since == TutorialCatalog.version })
        #expect(latest.count > 2)
    }

    @Test func upToDateGetsNothing() {
        #expect(TutorialCatalog.steps(newerThan: TutorialCatalog.version).isEmpty)
    }

    @Test func theLatestVersionHasSteps() {
        #expect(TutorialCatalog.steps.contains { $0.since == TutorialCatalog.version })
    }

    @Test func whatsNewInVersion9() {
        let steps = TutorialCatalog.steps(newerThan: 8)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 9 }.map(\.id) == ["dates-de", "swipe-today", "plan-actions", "carry-over", "capture-anywhere"])
    }

    /// Plan side by side, the widgets, and one step for the @/# suggestions, dragging onto the
    /// sidebar, the Mac's Quick Add panel and its text size.
    @Test func whatsNewInVersion10() {
        let steps = TutorialCatalog.steps(newerThan: 9)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 10 }.map(\.id) == ["plan-panes", "widgets", "bar-and-mac"])
        // Right after the other Plan steps, so the tour keeps Plan open for it.
        let ids = TutorialCatalog.steps.map(\.id)
        let plan = ids.firstIndex(of: "plan-panes")
        let tools = ids.firstIndex(of: "plan-actions")
        #expect(plan != nil)
        #expect(tools != nil)
        if let plan, let tools {
            #expect(plan == tools + 1)
        }
    }

    /// Theo tells Thalia: one step about the group's Thalia category.
    @Test func whatsNewInVersion11() {
        let steps = TutorialCatalog.steps(newerThan: 10)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 11 }.map(\.id) == ["thalia"])
    }

    /// Task IDs, a task typed with its subtasks, and the day close.
    @Test func whatsNewInVersion12() {
        let steps = TutorialCatalog.steps(newerThan: 11)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 12 }.map(\.id) == ["subtasks-at-once", "task-ids", "stand", "typed-reminders", "day-close"])
    }

    /// Writing like in Notes, and repeats every few months.
    @Test func whatsNewInVersion13() {
        let steps = TutorialCatalog.steps(newerThan: 12)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 13 }.map(\.id) == ["notes-keys", "focus-pick", "quarterly", "reminder-devices", "plan-keys", "widget-check"])
    }

    /// Copying lines out as text and pasting them back.
    @Test func whatsNewInVersion14() {
        let steps = TutorialCatalog.steps(newerThan: 13)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 14 }.map(\.id) == ["copy-lines"])
    }

    /// The calendar's appointments, quicker stands, and planning with the whole task tree.
    @Test func whatsNewInVersion15() {
        let steps = TutorialCatalog.steps(newerThan: 14)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 15 }.map(\.id) == ["stand-quick", "calendar", "plan-tree"])
    }

    /// Tutoring hours (WITL) and reminders at any distance.
    @Test func whatsNewInVersion16() {
        let steps = TutorialCatalog.steps(newerThan: 15)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 16 }.map(\.id) == ["witl", "custom-reminder"])
    }

    @Test func whatsNewInVersion17() {
        let steps = TutorialCatalog.steps(newerThan: 16)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 17 }.map(\.id) == ["calendar-export", "today-days"])
    }

    /// Where a planned subtask sits, at a tap.
    @Test func whatsNewInVersion18() {
        let steps = TutorialCatalog.steps(newerThan: 17)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.filter { $0.since == 18 }.map(\.id) == ["subtask-place"])
    }

    /// Plan's swipes, a finished task's details at a tap, Undo for an ended repeat.
    @Test func whatsNewInVersion19() {
        let steps = TutorialCatalog.steps(newerThan: 18).filter { $0.since == 19 }
        #expect(steps.map(\.id) == ["quick-moves"])
    }

    @Test func whatsNewInVersion20() {
        let steps = TutorialCatalog.steps(newerThan: 19).filter { $0.since == 20 }
        #expect(steps.map(\.id) == ["plan-words"])
    }

    /// The calmer Today, details at a glance, focus on the Lock Screen, Siri and Handoff,
    /// smarter widgets, visible sync, the Mac and iPad, the watch, and More Tips.
    @Test func whatsNewInVersion21() {
        let steps = TutorialCatalog.steps(newerThan: 20).filter { $0.since == 21 }
        #expect(steps.map(\.id) == [
            "details-glance", "focus-everywhere", "today-glance", "siri-pages", "widgets-smarter",
            "sync-glance", "mac-calm", "watch-new", "more-tips",
        ])
    }

    /// Theo follows a system Focus, and the watch hands a task to the iPhone.
    @Test func whatsNewInVersion22() {
        let steps = TutorialCatalog.steps(newerThan: 21).filter { $0.since == 22 }
        #expect(steps.map(\.id) == ["focus-filter", "watch-handoff"])
    }

    /// The widget's +, Siri's card and the Focus Timer control; more on the watch.
    @Test func whatsNewInVersion23() {
        let steps = TutorialCatalog.steps(newerThan: 22).filter { $0.since == 23 }
        #expect(steps.map(\.id) == ["anywhere-quicker", "watch-more"])
        let control = TutorialCatalog.steps.first { $0.id == "focus-everywhere" }
        #expect(control?.body.contains("Add Focus Timer") == true)
    }

    /// Theo, the task buddy: where it shows up, Theo Blue, the new icon and the setting.
    @Test func whatsNewInVersion24() {
        let steps = TutorialCatalog.steps(newerThan: 23)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("meet-theo"))
        #expect(TutorialCatalog.chapter(for: "meet-theo") == .basics)
        let meet = TutorialCatalog.steps.first { $0.id == "meet-theo" }
        #expect(meet?.body.contains("Quiet") == true)
    }

    /// 1.17: one step on the ways that now land on the right day, and the new links and undo.
    @Test func whatsNewInVersion25() {
        let steps = TutorialCatalog.steps(newerThan: 24)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("right-day"))
        #expect(TutorialCatalog.chapter(for: "right-day") == .connections)
        let step = TutorialCatalog.steps.first { $0.id == "right-day" }
        #expect(step?.body.contains("Copy Link") == true)
        #expect(step?.macBody.contains("Right-click") == true)
    }

    /// 1.18: one step on planning several tasks at once, typing beside the keyboard's bar and
    /// the new keys on the Mac and iPad.
    @Test func whatsNewInVersion26() {
        let steps = TutorialCatalog.steps(newerThan: 25)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("plan-many"))
        #expect(TutorialCatalog.chapter(for: "plan-many") == .planning)
        let step = TutorialCatalog.steps.first { $0.id == "plan-many" }
        #expect(step?.body.contains("Plan…") == true)
        #expect(step?.macBody.contains("⌥⌘K") == true)
    }

    /// 1.19: one step on the icon menus, Shortcuts, the watch and Recently Deleted.
    @Test func whatsNewInVersion32() {
        let steps = TutorialCatalog.steps(newerThan: 31)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("keys-in-lists"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("asks-first"))
        #expect(TutorialCatalog.chapter(for: "keys-in-lists") == .devices)
        #expect(TutorialCatalog.chapter(for: "asks-first") == .basics)
        let keys = TutorialCatalog.steps.first { $0.id == "keys-in-lists" }
        #expect(keys?.body.contains("\u{2318}Return") == true)
        #expect(keys?.macBody.contains("\u{2318}X") == true)
        let asks = TutorialCatalog.steps.first { $0.id == "asks-first" }
        #expect(asks?.body.contains("bis 20.12.") == true)
    }

    /// 1.28: one step on test notes (the round button, ⇧⌘K, Send to Claude).
    @Test func whatsNewInVersion36() {
        let steps = TutorialCatalog.steps(newerThan: 35)
        #expect(TutorialCatalog.version == 36)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id) == ["test-notes"])
        #expect(TutorialCatalog.chapter(for: "test-notes") == .devices)
        let step = TutorialCatalog.steps.first { $0.id == "test-notes" }
        #expect(step?.body.contains("round button") == true && step?.body.contains("Backups & Help \u{2192} Test Notes") == true)
        #expect(step?.macBody.contains("\u{21E7}\u{2318}K") == true && step?.macBody.contains("Claude") == true)
    }

    /// 1.27: one step on the break screen and Maria's Ultra-Rest.
    @Test func whatsNewInVersion35() {
        let steps = TutorialCatalog.steps(newerThan: 34)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("break-screen"))
        #expect(TutorialCatalog.chapter(for: "break-screen") == .powerHours)
        let step = TutorialCatalog.steps.first { $0.id == "break-screen" }
        #expect(step?.body.contains("Ultra-Rest") == true && step?.body.contains("Reminders & Focus \u{2192} Focus Timer") == true)
        #expect(step?.macBody.contains("10 seconds") == true && step?.macBody.contains("Space key") == true)
    }

    /// 1.26: one step on the Mail page's topic pages and groups of your own addresses.
    @Test func whatsNewInVersion34() {
        let steps = TutorialCatalog.steps(newerThan: 33)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("mail-pages"))
        #expect(TutorialCatalog.chapter(for: "mail-pages") == .connections)
        let pages = TutorialCatalog.steps.first { $0.id == "mail-pages" }
        #expect(pages?.body.contains("Important") == true && pages?.body.contains("Finance") == true)
        #expect(pages?.macBody.contains("Important") == true && pages?.macBody.contains("Finance") == true)
        #expect(pages?.macBody.contains("\u{2303}\u{2318}") == true)
        #expect(pages?.body.contains("Touch and hold") == true && pages?.macBody.contains("Right-click") == true)
        // The 1.25 step on groups says what they are now: your own addresses.
        let buddy = TutorialCatalog.steps.first { $0.id == "buddy-take" }
        #expect(buddy?.body.contains("sent to their addresses") == true)
    }

    /// 1.25: one step on the Mail page and one on the Buddy page.
    @Test func whatsNewInVersion33() {
        let steps = TutorialCatalog.steps(newerThan: 32)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("mail-sorted"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("buddy-take"))
        #expect(TutorialCatalog.chapter(for: "mail-sorted") == .connections)
        #expect(TutorialCatalog.chapter(for: "buddy-take") == .planning)
        let mail = TutorialCatalog.steps.first { $0.id == "mail-sorted" }
        #expect(mail?.body.contains("Settings \u{2192} Connections \u{2192} Claude") == true)
        #expect(mail?.macBody.contains("\u{21E7}\u{2318}E") == true)
        let everywhere = TutorialCatalog.steps.first { $0.id == "everywhere" }
        #expect(everywhere?.body.contains("Today, Plan, Mail, Lists and Search") == true)
    }

    @Test func whatsNewInVersion31() {
        let steps = TutorialCatalog.steps(newerThan: 30)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("paste-lists"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("notes-import"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("waits-for-you"))
        #expect(TutorialCatalog.chapter(for: "paste-lists") == .typing)
        #expect(TutorialCatalog.chapter(for: "notes-import") == .typing)
        #expect(TutorialCatalog.chapter(for: "waits-for-you") == .connections)
        let paste = TutorialCatalog.steps.first { $0.id == "paste-lists" }
        #expect(paste?.body.contains("bis Freitag") == true)
        #expect(paste?.macBody.contains("\u{2318}X") == true)
    }

    @Test func whatsNewInVersion30() {
        let steps = TutorialCatalog.steps(newerThan: 29)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("tidy-tags"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("heavy-days"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("watch-day"))
        #expect(TutorialCatalog.chapter(for: "tidy-tags") == .lists)
        #expect(TutorialCatalog.chapter(for: "heavy-days") == .planning)
        #expect(TutorialCatalog.chapter(for: "watch-day") == .devices)
        let tags = TutorialCatalog.steps.first { $0.id == "tidy-tags" }
        #expect(tags?.body.contains("Rename Tag") == true)
        #expect(tags?.macBody.contains("right-click") == true)
    }

    @Test func whatsNewInVersion29() {
        let steps = TutorialCatalog.steps(newerThan: 28)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("details-line"))
        #expect(steps.dropFirst().dropLast().map(\.id).contains("end-the-day"))
        #expect(TutorialCatalog.chapter(for: "details-line") == .basics)
        #expect(TutorialCatalog.chapter(for: "end-the-day") == .planning)
    }

    @Test func whatsNewInVersion28() {
        let steps = TutorialCatalog.steps(newerThan: 27)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("widgets-keys"))
        #expect(TutorialCatalog.chapter(for: "widgets-keys") == .connections)
        let step = TutorialCatalog.steps.first { $0.id == "widgets-keys" }
        #expect(step?.body.contains("Lock Screen") == true)
        #expect(step?.macBody.contains("⌥⌘K") == true)
    }

    @Test func whatsNewInVersion27() {
        let steps = TutorialCatalog.steps(newerThan: 26)
        #expect(steps.first?.id == "whats-new")
        #expect(steps.last?.id == "finish")
        #expect(steps.dropFirst().dropLast().map(\.id).contains("ways-in"))
        #expect(TutorialCatalog.chapter(for: "ways-in") == .connections)
        let step = TutorialCatalog.steps.first { $0.id == "ways-in" }
        #expect(step?.body.contains("Restore All") == true)
        #expect(step?.macBody.contains("Dock") == true)
    }

    /// The Mac's shortcut opens the floating panel now, not the main window's bottom bar.
    @Test func macQuickAddDescribesThePanel() {
        let capture = TutorialCatalog.steps.first { $0.id == "capture-anywhere" }
        #expect(capture?.macBody.contains("small panel") == true)
        #expect(capture?.macBody.contains("jump into Theo's bottom bar") == false)
    }

    /// The labels the app shows: "Tomorrow" and "Off Plan" (never "Not Today"), "Subgroup"
    /// (never "Subproject"), "Description" for a task's text.
    @Test func tourUsesTheAppsWords() {
        for step in TutorialCatalog.steps + [TutorialCatalog.whatsNew] {
            for text in [step.title, step.body, step.macBody] {
                let lower = text.lowercased()
                #expect(!lower.contains("not today"), "\(step.id)")
                #expect(!lower.contains("subproject"), "\(step.id)")
                #expect(!lower.contains("for notes"), "\(step.id)")
            }
        }
    }

    @Test func addingATask() {
        var tracker = TutorialTracker(baseline: snapshot(tasks: 3))
        let met1 = tracker.isMet(.addTask, now: snapshot(tasks: 3))
        #expect(!met1)
        let met2 = tracker.isMet(.addTask, now: snapshot(tasks: 4))
        #expect(met2)
    }

    @Test func shortcutsNeedDeadlineAndPriority() {
        var base = snapshot(tasks: 3)
        base.datedCount = 1
        var tracker = TutorialTracker(baseline: base)
        var onlyDate = base
        onlyDate.taskCount = 4
        onlyDate.datedCount = 2
        let met3 = tracker.isMet(.addTaskWithDetails, now: onlyDate)
        #expect(!met3)
        var both = onlyDate
        both.prioritizedCount = 1
        let met4 = tracker.isMet(.addTaskWithDetails, now: both)
        #expect(met4)
    }

    @Test func reorderIgnoresAddingAndRemoving() {
        var base = TutorialSnapshot()
        base.order = ["a", "b", "c"]
        var tracker = TutorialTracker(baseline: base)
        var added = base
        added.order = ["a", "b", "c", "d"]
        let met5 = tracker.isMet(.reorder, now: added)
        #expect(!met5)
        var moved = base
        moved.order = ["c", "a", "b"]
        let met6 = tracker.isMet(.reorder, now: moved)
        #expect(met6)
    }

    @Test func deleteThenUndo() {
        var tracker = TutorialTracker(baseline: snapshot(tasks: 3))
        var deleted = snapshot(tasks: 2)
        deleted.deletedCount = 1
        let met7 = tracker.isMet(.deleteAndUndo, now: deleted)
        #expect(!met7)
        let met8 = tracker.isMet(.deleteAndUndo, now: snapshot(tasks: 3))
        #expect(met8)
    }

    @Test func undoWithoutDeleteDoesNotCount() {
        var tracker = TutorialTracker(baseline: snapshot(tasks: 3))
        let met9 = tracker.isMet(.deleteAndUndo, now: snapshot(tasks: 3))
        #expect(!met9)
    }

    @Test func restartForgetsThePreviousStep() {
        var tracker = TutorialTracker(baseline: snapshot(tasks: 3))
        var deleted = snapshot(tasks: 2)
        deleted.deletedCount = 1
        _ = tracker.isMet(.deleteAndUndo, now: deleted)
        tracker.restart(at: snapshot(tasks: 3))
        let met10 = tracker.isMet(.deleteAndUndo, now: snapshot(tasks: 3))
        #expect(!met10)
    }

    private func snapshot(tasks: Int) -> TutorialSnapshot {
        var snapshot = TutorialSnapshot()
        snapshot.taskCount = tasks
        return snapshot
    }
}
