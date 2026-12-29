import Foundation

/// What the practice page has to show before a tour step counts as done.
public enum TutorialGoal: String, Sendable, CaseIterable {
    /// Nothing to do: read, then continue.
    case none
    case addTask
    /// A new task that got a deadline and a priority from what was typed.
    case addTaskWithDetails
    case complete
    case prioritize
    case addSubtask
    case toggleSubtasks
    case reorder
    case deferTask
    case deleteAndUndo
    case addGroup
    case openDetails
    case estimate
    case placeInMatrix
    case startFocus
    case addReminder
    case addSubproject
    case planTask
}

/// A summary of the practice page, taken after every change.
public struct TutorialSnapshot: Equatable, Sendable {
    public var taskCount = 0
    public var doneCount = 0
    public var prioritySum = 0
    public var prioritizedCount = 0
    public var datedCount = 0
    public var subtaskCount = 0
    public var deferredCount = 0
    public var deletedCount = 0
    public var groupCount = 0
    public var collapsedCount = 0
    /// Open task IDs in the order the page ranks them.
    public var order: [String] = []
    public var detailsOpen = false
    public var estimateSum = 0.0
    /// Sum of every task's urgency and importance; changes when one is placed on the matrix.
    public var matrixSum = 0.0
    public var focusRunning = false
    /// Tasks whose deadline has a time (and so a reminder).
    public var timedCount = 0
    public var subgroupCount = 0
    /// Tasks planned for today.
    public var plannedCount = 0

    public init() {}
}

public struct TutorialStep: Identifiable, Sendable {
    public let id: String
    /// Tour version that introduced the step. Steps newer than what someone has seen make up
    /// their "What's new" tour.
    public let since: Int
    public let symbol: String
    public let title: String
    /// Instructions for iPhone and iPad.
    public let body: String
    /// Instructions for the Mac (pointer and keyboard).
    public let macBody: String
    public let goal: TutorialGoal

    public init(id: String, since: Int, symbol: String, title: String, body: String, macBody: String? = nil, goal: TutorialGoal) {
        self.id = id
        self.since = since
        self.symbol = symbol
        self.title = title
        self.body = body
        self.macBody = macBody ?? body
        self.goal = goal
    }
}

/// Follows the current step by comparing the page with how it looked when the step started.
public struct TutorialTracker: Sendable {
    public private(set) var baseline: TutorialSnapshot
    private var sawDelete = false

    public init(baseline: TutorialSnapshot) {
        self.baseline = baseline
    }

    /// Starts the next step from the page as it is now.
    public mutating func restart(at snapshot: TutorialSnapshot) {
        baseline = snapshot
        sawDelete = false
    }

    /// Whether `goal` has been reached, given the page as it is now. Call it after every change.
    public mutating func isMet(_ goal: TutorialGoal, now: TutorialSnapshot) -> Bool {
        let base = baseline
        switch goal {
        case .none:
            return false
        case .addTask:
            return now.taskCount > base.taskCount
        case .addTaskWithDetails:
            return now.taskCount > base.taskCount && now.datedCount > base.datedCount && now.prioritizedCount > base.prioritizedCount
        case .complete:
            return now.doneCount > base.doneCount
        case .prioritize:
            return now.prioritySum != base.prioritySum
        case .addSubtask:
            return now.subtaskCount > base.subtaskCount
        case .toggleSubtasks:
            return now.collapsedCount != base.collapsedCount
        case .reorder:
            return now.order != base.order && now.order.sorted() == base.order.sorted()
        case .deferTask:
            return now.deferredCount > base.deferredCount
        case .deleteAndUndo:
            if now.deletedCount > base.deletedCount { sawDelete = true }
            return sawDelete && now.deletedCount <= base.deletedCount
        case .addGroup:
            return now.groupCount > base.groupCount
        case .openDetails:
            return now.detailsOpen
        case .estimate:
            return abs(now.estimateSum - base.estimateSum) > 0.001
        case .placeInMatrix:
            return abs(now.matrixSum - base.matrixSum) > 0.001
        case .startFocus:
            return now.focusRunning
        case .addReminder:
            return now.timedCount > base.timedCount
        case .addSubproject:
            return now.subgroupCount > base.subgroupCount
        case .planTask:
            return now.plannedCount > base.plannedCount
        }
    }
}

/// The interactive tour. Add new steps at the end of their topic with `since` set to a new
/// `version`; people who already took the tour then get just those steps as "What's new".
public enum TutorialCatalog {
    public static let version = 36

    public static let welcome = TutorialStep(
        id: "welcome", since: 1, symbol: "hand.wave",
        title: "Welcome to Theo",
        body: "Hands on: skip any step you know, or close the tour and pick single tips in Settings → Backups & Help → More Tips. This is a practice page, so nothing you do here touches your real tasks. Each step ticks itself off when you've tried it.",
        goal: .none
    )

    public static let whatsNew = TutorialStep(
        id: "whats-new", since: 1, symbol: "sparkles",
        title: "What's new in Theo",
        body: "A few new things to try, on a practice page. Nothing here touches your real tasks.",
        goal: .none
    )

    public static let finish = TutorialStep(
        id: "finish", since: 1, symbol: "checkmark.seal",
        title: "You're all set",
        body: "There's more when you want it: Settings → Backups & Help → More Tips shows every other gesture and feature, one at a time, and the ⋯ menu on Today replays the whole tour. New features show up here as a short \u{201C}What's new\u{201D} tour, and Settings → Backups & Help → What's New shows it again.",
        goal: .none
    )

    public static let steps: [TutorialStep] = [
        welcome,
        TutorialStep(
            id: "meet-theo", since: 24, symbol: "face.smiling",
            title: "Meet Theo",
            body: "Theo, your task buddy, shows up where a page is empty and when a day's plan is done. Full, Compact or Quiet (no figure): Settings → General → Appearance → Theo. Theo Blue is the new standard colour, and there's a new app icon.",
            goal: .none
        ),
        TutorialStep(
            id: "add", since: 1, symbol: "plus.circle",
            title: "Add a task",
            body: "Type anything into the bar at the bottom and press Return. The keyboard stays up, so keep going: one line, one task.",
            macBody: "Click the bar at the bottom (or press ⌘N), type, and press Return. Keep typing to add more.",
            goal: .addTask
        ),
        TutorialStep(
            id: "shortcuts", since: 1, symbol: "text.badge.star",
            title: "Say it naturally",
            body: "Type \u{201C}Call mom tomorrow 5pm !!\u{201D}. Theo picks up the deadline and the priority and shows them as chips. Tap a chip to undo a guess. The buttons above the bar set them too.",
            goal: .addTaskWithDetails
        ),
        TutorialStep(
            id: "dates-de", since: 9, symbol: "calendar",
            title: "Dates, the way you say them",
            body: "Type “Zahnarzt morgen 9 Uhr” and Theo sets the deadline. It also understands “bis Freitag”, “am 15.12.”, “in 3 Tagen”, “jeden Montag” and “alle 2 Wochen”, in English too. The date chip shows which words it took; tap the × next to it to keep them in the title.",
            macBody: "Type “Zahnarzt morgen 9 Uhr” and Theo sets the deadline. It also understands “bis Freitag”, “am 15.12.”, “in 3 Tagen”, “jeden Montag” and “alle 2 Wochen”, in English too. The date chip shows which words it took; click the × next to it to keep them in the title.",
            goal: .addTask
        ),
        TutorialStep(
            id: "complete", since: 1, symbol: "checkmark.circle",
            title: "Check it off",
            body: "Tap the circle next to a task. It sinks to the bottom, like in Notes. Tap it again to bring it back.",
            macBody: "Click the circle next to a task, or select it and press Space.",
            goal: .complete
        ),
        TutorialStep(
            id: "priority", since: 1, symbol: "exclamationmark.3",
            title: "Priority in one tap",
            body: "Touch and hold a task and tap ! , !! or !!!. In the bottom bar, hold the ! chip and slide to an importance from 1 to 10. While typing a line, \u{201C}!!\u{201D} at the end works too.",
            macBody: "Right-click a task and click ! , !! or !!!, or select it and press ⌥⌘1, 2 or 3. Typing \u{201C}!!\u{201D} at the end of a line works too.",
            goal: .prioritize
        ),
        TutorialStep(
            id: "subtask", since: 1, symbol: "arrow.turn.down.right",
            title: "Break it down",
            body: "Touch and hold \u{201C}Call grandma\u{201D} → Add Subtask. While editing a line, ⇥ above the keyboard indents it, and in the bottom bar \u{201C}- \u{201D} files a line under the task you just added.",
            macBody: "Right-click \u{201C}Call grandma\u{201D} and click Add Subtask (or select it and press ⌥⌘N). While editing a line, Tab indents and Shift-Tab outdents. In the bottom bar, start with \u{201C}- \u{201D} to add a subtask to the task you just added.",
            goal: .addSubtask
        ),
        TutorialStep(
            id: "subtasks-at-once", since: 12, symbol: "list.bullet.indent",
            title: "A task with its subtasks in one go",
            body: "Type a task in the bottom bar and tap Subtasks: a line for the first subtask opens right below it. Return starts the next one, Return on an empty line adds the task with all its subtasks.",
            macBody: "Type a task in the bottom bar (or the Quick Add panel) and click Subtasks: a line for the first subtask opens right below it. Return starts the next one, Return on an empty line adds the task with all its subtasks.",
            goal: .none
        ),
        TutorialStep(
            id: "notes-keys", since: 13, symbol: "keyboard",
            title: "Write like in Notes",
            body: "While typing in a line: Return starts the next one, Return on an empty subtask steps out. Paste a list into a line and its indents become subtasks. With a keyboard, ⌫ in an empty line removes it, ↑ ↓ go to the lines around it and ⌘] ⌘[ indent.",
            macBody: "While typing in a line: Return starts the next one, ⌫ in an empty line removes it, ↑ ↓ go to the lines around it, ⌘] ⌘[ (or Tab, ⇧Tab) indent and outdent, Esc stops. Paste a list into a line and its indents become subtasks.",
            goal: .none
        ),
        TutorialStep(
            id: "copy-lines", since: 14, symbol: "doc.on.doc",
            title: "Copy lines, paste them anywhere",
            body: "Touch and hold a task → Copy: it goes out as text with its subtasks indented, ready to paste into Notes, Mail or a message. Paste such a list into a line and it comes back as tasks. Dragging tasks into another app brings their text along.",
            macBody: "Select tasks and press ⌘C: they go out as text with their subtasks indented, ready to paste into Notes, Mail or a message. ⌘V in a list adds copied lines as tasks below the selection. Dragging a task into another app brings its text along.",
            goal: .none
        ),
        TutorialStep(
            id: "fold", since: 1, symbol: "chevron.down.circle",
            title: "Fold subtasks away",
            body: "Tap the 0/2 badge on \u{201C}Plan a hike\u{201D} to hide its subtasks. Tap it again to show them.",
            macBody: "Click the 0/2 badge on \u{201C}Plan a hike\u{201D} to hide its subtasks. Click again to show them.",
            goal: .toggleSubtasks
        ),
        TutorialStep(
            id: "reorder", since: 1, symbol: "arrow.up.arrow.down",
            title: "Higher means more important",
            body: "Lists are ranked by importance and urgency. Touch and hold a task and drag it up: Theo raises its importance so it stays where you put it.",
            macBody: "Lists are ranked by importance and urgency. Drag a task higher: Theo raises its importance so it stays where you put it.",
            goal: .reorder
        ),
        TutorialStep(
            id: "not-today", since: 1, symbol: "moon.zzz.fill",
            title: "Leave it for tomorrow",
            body: "Swipe left on a task and tap Tomorrow. It moves to tomorrow's plan.",
            macBody: "Right-click a task and click Tomorrow, or select it and press ⌥⌘L (Plan for Tomorrow). It moves to tomorrow's plan.",
            goal: .deferTask
        ),
        TutorialStep(
            id: "swipe-today", since: 9, symbol: "sun.max.fill",
            title: "Today in one swipe",
            body: "On any list, swipe left on a task and tap Today to put it on today's plan. On a task that's already on today, the same spot says Tomorrow.",
            macBody: "Swipe left with two fingers on a task and click Today, or select it and press ⌥⌘J. On a task that's already on today, the same spot says Tomorrow.",
            goal: .none
        ),
        TutorialStep(
            id: "undo", since: 1, symbol: "arrow.uturn.backward",
            title: "Mistakes are fine",
            body: "Swipe left on a task and tap Delete, then tap Undo in the message that pops up. Shaking your iPhone undoes the last change, too.",
            macBody: "Select a task and press ⌘⌫, then click Undo in the message, or press ⌘Z.",
            goal: .deleteAndUndo
        ),
        TutorialStep(
            id: "group", since: 1, symbol: "folder.badge.plus",
            title: "Groups are headings",
            body: "Tap ⋯ → New Group to add a heading like Work or Home. Tap a heading to fold it, and drag tasks between headings.",
            macBody: "Press ⇧⌘N (or Today's ⋯ → New Group…) to add a heading like Work or Home. Click a heading to fold it, and drag tasks between headings.",
            goal: .addGroup
        ),
        TutorialStep(
            id: "task-ids", since: 12, symbol: "number",
            title: "Every task has an ID",
            body: "Each task gets a number of its own, like T-12. In a group it shows the group's number instead, like SL-3 for the third task in Stammloop: edit the group to choose its letters. Search finds a task by its ID, and a subtask on Today shows the ID and name of the task it belongs to.",
            goal: .none
        ),
        TutorialStep(
            id: "details", since: 1, symbol: "info.circle",
            title: "Everything else",
            body: "Tap the small line under a task's title, beside its Power Hours (or tap the task, then ⓘ), for the description, deadline, plan and subtasks. The Plan row on top puts it on Today, Tomorrow, Next Week or any day you pick. Touch and hold opens the full menu.",
            macBody: "Select a task and press ⌘I (or right-click → Details) for the description, deadline, plan and subtasks. The Plan row on top puts it on Today, Tomorrow, Next Week or any day you pick. In the main window they sit in the column on the right.",
            goal: .openDetails
        ),
        TutorialStep(
            id: "details-glance", since: 21, symbol: "capsule",
            title: "Details at a glance",
            body: "Under a task's title, pills show its deadline, Power Hours, priority and group: tap one to change it right there. Ongoing, Ranking and the dates wait under More.",
            macBody: "Under a task's title, pills show its deadline, Power Hours, priority and group: click one to change it right there. Ongoing, Ranking and the dates wait under More. Above the details, one slim row of buttons holds the task's actions; hover over one to see its shortcut.",
            goal: .none
        ),
        TutorialStep(
            id: "estimate", since: 2, symbol: "timer",
            title: "Time it in Power Hours",
            body: "One PH is 50 focused minutes. Type \u{201C}0,5ph\u{201D} in the bottom bar, tap the PH chip, or touch and hold a task → Estimate. Today adds up what's planned and what's done.",
            macBody: "One PH is 50 focused minutes. Type \u{201C}0,5ph\u{201D} in the bottom bar, click the PH chip, or right-click a task and pick its Power Hours. Today adds up what's planned and what's done.",
            goal: .estimate
        ),
        TutorialStep(
            id: "witl", since: 16, symbol: "graduationcap.fill",
            title: "Hours done while tutoring",
            body: "Type \u{201C}0,5 witl\u{201D} instead of \u{201C}0,5ph\u{201D} for work done during tutoring (WITL). It counts like any Power Hours, and the totals list it on its own: Today's header, the Day Review (focus hours and WITL, a pink part on each bar) and the CSV. To change a task: touch and hold → Estimate → WITL, or the switch in its details.",
            macBody: "Type \u{201C}0,5 witl\u{201D} instead of \u{201C}0,5ph\u{201D} for work done during tutoring (WITL). It counts like any Power Hours, and the totals list it on its own: Today's header, the Day Review (focus hours and WITL, a pink part on each bar) and the CSV. To change a task: right-click → Estimate → WITL, or the switch in its details.",
            goal: .none
        ),
        TutorialStep(
            id: "matrix", since: 3, symbol: "square.grid.3x3",
            title: "Urgent and important",
            body: "Drag the ⊞ handle at the right of the bottom bar onto the grid: left is due today, right is 14 days out (or no date), up is more important (1–10). It snaps into place, and the task shows up ranked everywhere. For an existing task: touch and hold → Place in Matrix. On the Matrix page, tap a dot to see its name and tap it again to open it.",
            macBody: "Drag the ⊞ handle at the right of the bottom bar onto the grid: left is due today, right is 14 days out (or no date), up is more important (1–10). It snaps into place, and the task shows up ranked everywhere. For an existing task: select it and press ⌥⌘M (Place in Matrix). On the Matrix page, point at a dot to see its name and click it to show it in the details column.",
            goal: .placeInMatrix
        ),
        TutorialStep(
            id: "focus", since: 2, symbol: "scope",
            title: "Focus for a Power Hour",
            body: "Touch and hold a task → Start Focus. A focus stretch (50 minutes unless you change it in Settings), then a break, and the time is booked on the task. Close the timer and it keeps running.",
            macBody: "Select a task and press ⌥⌘F (or right-click → Focus). A focus stretch (50 minutes unless you change it in Settings), then a break, and the time is booked on the task.",
            goal: .startFocus
        ),
        TutorialStep(
            id: "focus-pick", since: 13, symbol: "scope",
            title: "Focus on the right task",
            body: "Opened without a task, the focus timer offers today's top tasks, so the time is booked on one; a running timer can still be given a task (Choose Task). The ring keeps its progress after a pause or +5 min, and \u{201C}Break's over\u{201D} comes also while the phone stays locked.",
            macBody: "Opened without a task, the focus timer offers today's top tasks, so the time is booked on one. While it runs, the menu bar and every page show the time left. Theo also keeps its window where you put it, even partly off the screen.",
            goal: .none
        ),
        TutorialStep(
            id: "focus-everywhere", since: 21, symbol: "lock.iphone",
            title: "Focus from anywhere",
            body: "While the focus timer runs, the Lock Screen and the Dynamic Island show the time left, with Pause, +5 min and Done. Add Focus Timer to Control Center or the Action button (it shows a running timer, and a second press stops it), or say \u{201C}Start focus in Theo\u{201D}. The banner at the end of a stretch has buttons too.",
            macBody: "Say \u{201C}Start focus in Theo\u{201D} or use Shortcuts to start and stop the timer. The menu bar panel pauses, resumes, skips a break or stops it, and the banner at the end of a stretch has buttons too.",
            goal: .none
        ),
        TutorialStep(
            id: "break-screen", since: 35, symbol: "cup.and.saucer.fill",
            title: "A real break",
            body: "When a focus stretch ends, here or on your Mac, your iPhone rings and opens Maria\u{2019}s short Ultra-Rest: by itself while Theo is open, with a tap on the banner otherwise. During a break the timer has Ultra-Rest in Maria too. Settings \u{2192} Reminders & Focus \u{2192} Focus Timer turns it off.",
            macBody: "When a focus stretch ends, a sound plays and Theo covers every screen for the break, and your iPhone opens Maria\u{2019}s Ultra-Rest. To go on, hold Keep Working (or the Space key) for 10 seconds: 10 more minutes, then the break comes again. Otherwise the screens come back when the break is over. Settings \u{2192} Reminders & Focus \u{2192} Focus Timer sets the minutes or turns the break screen off.",
            goal: .none
        ),
        TutorialStep(
            id: "test-notes", since: 36, symbol: "text.bubble.fill",
            title: "Notes while you test",
            body: "Notice something while testing? Tap the small round button at the edge of the screen: a note starts with a picture of the screen, and you can add more pictures. Drag the button anywhere; after a screenshot it glows, and a tap adds that picture. Test Notes then sends everything to Claude, copies the text for the chat or shares it as a file. Settings \u{2192} Backups & Help \u{2192} Test Notes hides the button.",
            macBody: "Notice something while testing? Help \u{2192} Add Test Note\u{2026} (\u{21E7}\u{2318}K) or the menu bar panel starts a note with a picture of the window in front; drag in screenshots or paste them. Test Notes then sends everything to Claude, copies the text for the chat or saves it as a file to drag into the chat.",
            goal: .none
        ),
        TutorialStep(
            id: "focus-filter", since: 22, symbol: "moon.fill",
            title: "Theo follows your Focus",
            body: "In the Settings app → Focus, pick a Focus (Work, say), tap Add Filter → Theo and choose groups. While that Focus is on, Today, Plan and the widgets show only those groups, and only their reminders come through. \u{201C}Show All\u{201D} under Today's card brings the rest back for now, \u{201C}Back to\u{201D} the Focus's groups again.",
            macBody: "In System Settings → Focus, pick a Focus (Work, say), add Theo's filter and choose groups. While that Focus is on, Today, Plan, the menu bar panel and the widgets show only those groups. \u{201C}Show All\u{201D} under Today's card brings the rest back for now, \u{201C}Back to\u{201D} the Focus's groups again.",
            goal: .none
        ),
        TutorialStep(
            id: "stand", since: 12, symbol: "flag.checkered",
            title: "Leave a stand",
            body: "Stopping before a task is done? Touch and hold it → Record Stand…: what you worked on, what's still open, and the Power Hours it took. Those are split off as a finished part (they count today and in Thalia), the task stays open with what's left. Its STAND button shows where you left off; Today's ⋯ → Stand Overview lists them all, a group's ⋯ its own.",
            macBody: "Stopping before a task is done? Right-click it → Record Stand…: what you worked on, what's still open, and the Power Hours it took. Those are split off as a finished part (they count today and in Thalia), the task stays open with what's left. Its STAND button shows where you left off; Today's ⋯ → Stand Overview lists them all, a group's ⋯ its own.",
            goal: .none
        ),
        TutorialStep(
            id: "stand-quick", since: 15, symbol: "flag.checkered",
            title: "A stand in seconds",
            body: "Swipe a task to the right → Stand, or tap Stand in its quick actions. The cursor is already in the first field, \u{201C}Did what was open\u{201D} takes over last time's open point, and the Power Hours are one tap; time from the focus timer since the last stand is picked already. Save sits right above the keyboard.",
            macBody: "Select a task and press ⌥⌘S (or right-click → Stand). The cursor is already in the first field, \u{201C}Did what was open\u{201D} takes over last time's open point, and the Power Hours are one click; time from the focus timer since the last stand is picked already. ⌘Return saves.",
            goal: .none
        ),
        TutorialStep(
            id: "calendar", since: 15, symbol: "calendar.badge.clock",
            title: "Your appointments, as Power Hours",
            body: "Settings → Connections → Calendar → Ask About Appointments. Theo reads the calendars on this iPhone (a Google account added in the Calendar settings shows up there too) and asks what your finished appointments were. Pick a group, for one or for all alike (\u{201C}All 4 Nachhilfe…\u{201D}): each becomes a finished task on its day, counted in lessons (50 minutes: 1 PH, 100 minutes: 2 PH), with its description as notes. \u{201C}Always\u{201D} remembers the answer for the next ones.",
            macBody: "Settings → Connections → Calendar → Ask About Appointments. Theo reads the calendars on this Mac (a Google account added in System Settings → Internet Accounts shows up there too) and asks what your finished appointments were. Pick a group, for one or for all alike: each becomes a finished task on its day, counted in lessons (50 minutes: 1 PH, 100 minutes: 2 PH), with its description as notes. \u{201C}Always\u{201D} remembers the answer for the next ones.",
            goal: .none
        ),
        TutorialStep(
            id: "calendar-export", since: 17, symbol: "calendar.badge.plus",
            title: "Tasks with a time in your calendar",
            body: "Settings → Connections → Calendar → Add Tasks with a Time, then pick the calendar, by account: iCloud, or your Google calendar once the Google account is added (the Settings app → Apps → Calendar → Calendar Accounts → Add Account → Google). Every task with a date and a time shows there, as long as its Power Hours, and follows its changes; done tasks get a ✓. One device adds them, the calendar brings them to the others and to Google on the web.",
            macBody: "Settings → Connections → Calendar → Add Tasks with a Time, then pick the calendar, by account: iCloud, or your Google calendar once the Google account is added (System Settings → Internet Accounts → Google, with Calendars on). Every task with a date and a time shows there, as long as its Power Hours, and follows its changes; done tasks get a ✓. One device adds them, the calendar brings them to the others and to Google on the web.",
            goal: .none
        ),
        TutorialStep(
            id: "reminder", since: 2, symbol: "bell.badge",
            title: "Never miss a time",
            body: "Add \u{201C}call the bank tomorrow 9am\u{201D}. Tasks with a time remind you, and the reminder's buttons check it off, snooze it or move it to tomorrow. In a task's details you can add earlier reminders, follow-ups and repeats like \u{201C}every week\u{201D}.",
            goal: .addReminder
        ),
        TutorialStep(
            id: "typed-reminders", since: 12, symbol: "bell.and.waves.left.and.right",
            title: "Say when to remind you",
            body: "Type the reminder with the task: \u{201C}Zahnarzt morgen 10 Uhr erinnere mich 1 Stunde vorher\u{201D} or \u{201C}Call the bank Friday 3pm remind me\u{201D}. The bell chip shows it; with only a day, the reminder comes at 9:00. Dates read better too: \u{201C}15. Dezember um 10\u{201D}, \u{201C}um 3\u{201D} (15:00), \u{201C}heute Abend\u{201D}, \u{201C}morgen bis 17 Uhr\u{201D}.",
            goal: .none
        ),
        TutorialStep(
            id: "custom-reminder", since: 16, symbol: "alarm",
            title: "Reminders at any distance",
            body: "In a task's details → Reminders → Custom: type or step the amount, pick Minutes, Hours, Days or Weeks, and tap Add. \u{201C}3 days before\u{201D} or \u{201C}2 weeks before\u{201D} come at the deadline's time of day. Opening Theo from a reminder now always lands on the task.",
            macBody: "In a task's details → Reminders → Custom: type or step the amount, pick Minutes, Hours, Days or Weeks, and click Add. \u{201C}3 days before\u{201D} or \u{201C}2 weeks before\u{201D} come at the deadline's time of day. Opening Theo from a reminder now always lands on the task.",
            goal: .none
        ),
        TutorialStep(
            id: "quarterly", since: 13, symbol: "calendar.badge.clock",
            title: "Every quarter, on the 15th",
            body: "Repeats now go further: type \u{201C}vierteljährlich\u{201D}, \u{201C}every 6 months\u{201D} or \u{201C}alle 2 Monate\u{201D}, or pick Every Quarter in Repeat. \u{201C}Miete monatlich am 15.\u{201D} starts on the 15th. A repeat never starts in the past or on a weekend.",
            goal: .none
        ),
        TutorialStep(
            id: "reminder-devices", since: 13, symbol: "bell.badge",
            title: "Reminders where you want them",
            body: "Settings → Reminders & Focus: \u{201C}Remind on this device\u{201D} lets each device decide whether it rings, so they needn't come on the Mac and the iPhone both. Reminders show the task's ID, group and the task it belongs to. A morning summary (off at first) tells you at a time you pick what's planned, due and overdue, with the Power Hours.",
            goal: .none
        ),
        TutorialStep(
            id: "subproject", since: 2, symbol: "folder.badge.plus",
            title: "Groups inside groups",
            body: "Touch and hold the Work heading → New Subgroup. Subgroups sit under their parent and fold away with it.",
            macBody: "Right-click the Work heading and choose New Subgroup. Subgroups sit under their parent and fold away with it.",
            goal: .addSubproject
        ),
        TutorialStep(
            id: "today-days", since: 17, symbol: "arrow.left.and.right",
            title: "Yesterday and tomorrow on Today",
            body: "Tap ‹ or › next to the date on Today, or swipe the day's card sideways: Today shows the day before or after, in the same layout. A past day shows what got done and what its plan left open, a coming day what's planned for it. Tap the date to pick any day, and \u{201C}Today\u{201D} leads back.",
            macBody: "Click ‹ or › next to the date on Today: it shows the day before or after, in the same layout. A past day shows what got done and what its plan left open, a coming day what's planned for it. Click the date to pick any day, and \u{201C}Today\u{201D} leads back.",
            goal: .none
        ),
        TutorialStep(
            id: "today-glance", since: 21, symbol: "sun.horizon",
            title: "A calmer Today",
            body: "Today's card holds the date, what's left and the ring: tap the ring for the Day Review, use ‹ › or swipe the card for other days. When several things wait (left from earlier, due, appointments to name), they fold into one line: tap it and it stays open for the rest of the day.",
            macBody: "Today's card holds the date, what's left and the ring: click the ring for the Day Review. ⌘← and ⌘→ step through the days, ⌘T comes back to today. When several things wait (left from earlier, due, appointments to name), they fold into one line: click it and it stays open for the rest of the day.",
            goal: .none
        ),
        TutorialStep(
            id: "subtask-place", since: 18, symbol: "arrow.turn.down.right",
            title: "Where a subtask sits",
            body: "A subtask planned without its task says which one it belongs to: \u{201C}↳ Task\u{201D} under its title, on Today and in Plan. Tap that line and its place fades in: the group, the tasks above it, the lines beside it and its own subtasks, the subtask itself marked. Tap anywhere and it fades out again.",
            macBody: "A subtask planned without its task says which one it belongs to: \u{201C}↳ Task\u{201D} under its title, on Today and in Plan. Click that line and its place fades in: the group, the tasks above it, the lines beside it and its own subtasks, the subtask itself marked. Click anywhere and it fades out again.",
            goal: .none
        ),
        TutorialStep(
            id: "quick-moves", since: 19, symbol: "hand.draw",
            title: "Quicker moves",
            body: "In Plan, swipe a planned task right to move it to the next day, or left to take it off the plan; swipe a suggestion right to put it on the day. At the end of the day, Today's ⋯ menu → Move Open Tasks to Tomorrow moves what's left in one go. Tap a finished task to see its details, and Undo after adding puts your words back in the bar.",
            macBody: "At the end of the day, Today's ⋯ menu → Move Open Tasks to Tomorrow moves what's left in one go. Undo after adding puts your words back in the bar, and removing the deadline of a repeating task offers Undo.",
            goal: .none
        ),
        TutorialStep(
            id: "plan-words", since: 20, symbol: "sun.max",
            title: "Plan it as you type",
            body: "Type “plan Monday” or “Montag einplanen” with a task and it goes on Monday's plan. “bis Freitag”, “until Friday” or “deadline Friday” make Friday its deadline. A day typed alone (“Call mom Monday”) asks: tap Deadline or Plan next to it.",
            macBody: "Type “plan Monday” or “Montag einplanen” with a task and it goes on Monday's plan. “bis Freitag”, “until Friday” or “deadline Friday” make Friday its deadline. A day typed alone (“Call mom Monday”) asks: click Deadline or Plan next to it.",
            goal: .none
        ),
        TutorialStep(
            id: "plan", since: 3, symbol: "calendar.badge.plus",
            title: "Plan your day",
            body: "Today only shows what you picked for it. Open Plan, choose a day and tap tasks to add them: unfinished ones from earlier days and anything due are suggested first.",
            macBody: "Today only shows what you picked for it. Open Plan (⌘2), choose a day and click a task's circle to add it: unfinished ones from earlier days and anything due are suggested first.",
            goal: .planTask
        ),
        TutorialStep(
            id: "plan-actions", since: 9, symbol: "calendar.badge.plus",
            title: "Plan with all the tools",
            body: "In Plan, tap a task to put it on the day, and tap again to take it off. Touch and hold it for the menu: Quick Edit opens the colourful panel, Details the whole task. An indigo sun marks what's on today. Planning tomorrow offers “Still open today” with Add All; later days fold earlier plans away under “Already planned earlier”.",
            macBody: "In Plan, click a task's circle (or double-click the task) to plan it, click the task to see it in the details column, and right-click it for the menu with Quick Edit. Planning tomorrow offers “Still open today” with Add All; later days fold earlier plans away under “Already planned earlier”.",
            goal: .none
        ),
        TutorialStep(
            id: "plan-panes", since: 10, symbol: "rectangle.split.2x1",
            title: "Plan side by side",
            body: "On a wide iPad, Plan shows what to plan on the left and the day's plan on the right. Drag a task across to plan it, onto a day in the strip for that day, or back to the left to take it off. Every drop has Undo.",
            macBody: "In a wide window, Plan shows what to plan on the left and the day's plan on the right. Drag a task across to plan it, onto a day in the strip for that day, or back to the left to take it off. Every drop has Undo.",
            goal: .none
        ),
        TutorialStep(
            id: "plan-keys", since: 13, symbol: "keyboard",
            title: "Plan with the keyboard",
            body: "Plan shows how full the day is next to a usual day, on the iPhone too. On a Mac or an iPad with a keyboard, Plan's lists work like the others.",
            macBody: "Plan works like every list now: click a task (⇧ or ⌘ for several, ↑ ↓ to move), Space plans or unplans them, Return opens the details, ⌫ deletes. Right-click opens the quick actions, ‹ › in the day strip reach all fifteen days.",
            goal: .none
        ),
        TutorialStep(
            id: "plan-tree", since: 15, symbol: "list.bullet.indent",
            title: "Plan with the whole task",
            body: "In Plan, the list button on a line (≡ 3 ›) opens its subtasks at every level, each with its own circle, so you can put just one part on the day. Touch and hold any task: Today, Tomorrow and Plan… are at the top of the menu. Plan… shows the next two weeks with what each day holds already.",
            macBody: "In Plan, the list button on a line (≡ 3 ›) opens its subtasks at every level, each with its own circle, so you can put just one part on the day. Right-click any task: Today, Tomorrow and Plan… are at the top of the menu; ⌥⌘K opens Plan…, with the next two weeks and what each day holds already.",
            goal: .none
        ),
        TutorialStep(
            id: "carry-over", since: 9, symbol: "arrow.uturn.forward",
            title: "Nothing slips overnight",
            body: "If something you planned stays open, Today shows “↪ N unfinished from earlier” at the top: Bring Over puts it back on today. Tasks due by today that aren't planned get an Add. Tap the hint to open Plan; × hides it for the day.",
            macBody: "If something you planned stays open, Today shows “↪ N unfinished from earlier” at the top: Bring Over puts it back on today. Tasks due by today that aren't planned get an Add. Click the hint to open Plan; × hides it for the day.",
            goal: .none
        ),
        TutorialStep(
            id: "insert", since: 4, symbol: "plus.square.dashed",
            title: "Drop a task in between",
            body: "Drag the + at the left of the bottom bar up between two tasks, no holding needed. A new line opens right where you let go, ranked between its neighbours (right under a task with subtasks, it becomes the first one).",
            goal: .addTask
        ),
        TutorialStep(
            id: "swipe-subtask", since: 3, symbol: "arrow.turn.down.right",
            title: "Swipe right for a subtask",
            body: "Swipe right on a task to tuck it under the task above it. Swipe right again on a subtask to take it back out.",
            macBody: "Swipe right on a task (two fingers on the trackpad) to tuck it under the task above it, or select it and press ⌘].",
            goal: .addSubtask
        ),
        TutorialStep(
            id: "hold-estimate", since: 4, symbol: "hand.point.up.left",
            title: "Hold and point",
            body: "Hold the send button ↑ and the Power Hours fan out in an arc above it: slide toward one and let go to add the task with it. The ! chip does the same for importance 1–10. Every task starts with 0,25 PH, which you can change in Settings.",
            goal: .estimate
        ),
        TutorialStep(
            id: "group-traits", since: 4, symbol: "wand.and.stars",
            title: "Groups pass things on",
            body: "Edit a group to give its tasks an importance, Power Hours, tags or a deadline. New tasks there take them. A task you move in keeps its own values and shows \u{201C}Suggested\u{201D} instead. On a group's page, tap a subgroup to switch it off: its tasks stay out of Today until you switch it back on.",
            macBody: "Edit a group to give its tasks an importance, Power Hours, tags or a deadline. New tasks there take them. A task you move in keeps its own values and shows \u{201C}Suggested\u{201D} instead. Right-click a group in the sidebar → Switch Off to keep its tasks out of Today.",
            goal: .none
        ),
        TutorialStep(
            id: "thalia", since: 11, symbol: "arrow.up.forward.app",
            title: "Finished work counts in Thalia",
            body: "Edit a group and pick its \u{201C}Thalia-Kategorie\u{201D}: every task you finish there, with its Power Hours, then counts for that category in Thalia on this iPhone or iPad (Settings → Connections → Thalia says when something keeps it from getting there). Subgroups without their own choice take their group's. Settings → Connections → Thalia → \u{201C}An Thalia liefern\u{201D} switches it off on every device.",
            macBody: "Edit a group and pick its \u{201C}Thalia-Kategorie\u{201D}: every task you finish there, with its Power Hours, then counts for that category in Thalia on this Mac (Settings → Connections → Thalia says when something keeps it from getting there). Subgroups without their own choice take their group's. Settings → Connections → Thalia → \u{201C}An Thalia liefern\u{201D} switches it off on every device.",
            goal: .none
        ),
        TutorialStep(
            id: "review", since: 4, symbol: "chart.bar.xaxis",
            title: "How the day went",
            body: "Tap the ring at the top of Today: Power Hours done and what they went into, how the day compares with the ones before, and every finished task, ready to export as CSV. Pick what it shows in Settings. Today's ⋯ → Group By sorts the page by group, subgroup, priority, deadline, tag or size.",
            macBody: "Press ⌘9 (or click the ring at the top of Today): Power Hours done and what they went into, how the day compares with the ones before, and every finished task, ready to export as CSV. Pick what it shows in Settings. Today's ⋯ → Group By sorts the page by group, subgroup, priority, deadline, tag or size.",
            goal: .none
        ),
        TutorialStep(
            id: "day-close", since: 12, symbol: "checklist.checked",
            title: "Close the day",
            body: "The Day Review (tap the ring on Today) lists what you finished by group, each with its Power Hours, so you see at once how much got done and where. A finished subtask sits under its task, also when the task itself is still open.",
            macBody: "The Day Review (⌘9, or click the ring on Today) lists what you finished by group, each with its Power Hours, so you see at once how much got done and where. A finished subtask sits under its task, also when the task itself is still open.",
            goal: .none
        ),
        TutorialStep(
            id: "ongoing", since: 5, symbol: "infinity",
            title: "Work that never ends",
            body: "Some tasks are never finished, like checking the account or answering mail. Type \u{201C}laufend\u{201D} or \u{221E} with one (or touch and hold → Ongoing). Checking it off logs it for the day, Power Hours and all, and the task stays for next time. Plan offers it under Ongoing. Give it a deadline and a repeat too, and it comes back on its own.",
            macBody: "Some tasks are never finished, like checking the account or answering mail. Type \u{201C}laufend\u{201D} or \u{221E} with one (or right-click → Ongoing). Checking it off logs it for the day, Power Hours and all, and the task stays for next time. Plan offers it under Ongoing. Give it a deadline and a repeat too, and it comes back on its own.",
            goal: .none
        ),
        TutorialStep(
            id: "all-tasks", since: 6, symbol: "tray.full",
            title: "Every task, any way",
            body: "Lists → All Tasks shows everything, by group and by priority and deadline to start with. Filters narrow it down (group, tag, importance, deadline, planned, size, ongoing). Group By and Sort change the layout, and the chips on top switch in one tap. ⋯ → Save as View keeps a combination in the sidebar. Touch and hold a group or view → Add to Favorites puts it on top.",
            macBody: "All Tasks (⇧⌘A) shows everything, by group and by priority and deadline to start with. Filters narrow it down (group, tag, importance, deadline, planned, size, ongoing). Group By and Sort change the layout, and the chips on top switch in one tap. ⋯ → Save as View keeps a combination in the sidebar. Right-click a group or view → Add to Favorites puts it on top.",
            goal: .none
        ),
        TutorialStep(
            id: "overview", since: 6, symbol: "chart.pie",
            title: "The big picture",
            body: "Lists → Overview sums it all up: what's open and how big, what's due in the next two weeks, every group with its size and what's pressing, the priorities, ongoing work and the biggest open blocks. Tap any card to open the list behind it. A task with subtasks shows their Power Hours added up (Σ).",
            macBody: "Overview (⇧⌘O) sums it all up: what's open and how big, what's due in the next two weeks, every group with its size and what's pressing, the priorities, ongoing work and the biggest open blocks. Click any card to open the list behind it. Hover between two lines and click the + to add a task right there; swipe right or left with two fingers to indent or outdent.",
            goal: .none
        ),
        TutorialStep(
            id: "description", since: 7, symbol: "text.alignleft",
            title: "A description in passing",
            body: "Type “ // ” in the bottom bar (or tap Description) and whatever follows becomes the task's description: “Call bank // ask about the fee”. While editing a task, the description sits right under its title; the ≡ button above the keyboard jumps there. Text too small or too big? Settings → General → Appearance → Text Size.",
            macBody: "Type “ // ” in the bottom bar and whatever follows becomes the task's description: “Call bank // ask about the fee”. While editing a task, the description sits right under its title; ⇧Return jumps there. ⌘+ and ⌘− make all text bigger or smaller, ⌘0 resets it.",
            goal: .none
        ),
        TutorialStep(
            id: "quick-edit", since: 8, symbol: "slider.horizontal.3",
            title: "Change a task in one tap",
            body: "Touch and hold a task → Quick Edit: done, today or tomorrow, subtask, ongoing, focus, priority, deadline, Power Hours and group, each one tap, in colour. On a task that's already on today, the sun says Off Plan. Everything else is under Details.",
            macBody: "Right-click a task: its quick actions open right above it in colour (done, today or tomorrow, subtask, ongoing, focus, priority, deadline, Power Hours, group); on a task that's already on today, the sun says Off Plan. Select a task and its full details sit in the column on the right, with round quick actions on top, editable in place (⌥⌘I shows or hides it). Control-click still opens the full menu.",
            goal: .none
        ),
        TutorialStep(
            id: "overdue", since: 3, symbol: "calendar.badge.clock",
            title: "Late is fine",
            body: "Overdue tasks rise to the top with a calm \u{201C}was due …\u{201D}. Tap it to move the date, or swipe left → +1 Day.",
            macBody: "Overdue tasks rise to the top with a calm \u{201C}was due …\u{201D}. Click it to move the date.",
            goal: .none
        ),
        TutorialStep(
            id: "capture-anywhere", since: 9, symbol: "mic",
            title: "Add from anywhere",
            body: "Say “Add a task to Theo” to Siri, or put Theo's Quick Entry on the Action button (the Settings app → Action Button → Shortcut → Theo). The Shortcuts app has Add Task, What's Left Today and Quick Entry, and Add Task understands the same shortcuts as the bottom bar. Ask Siri “What's left in Theo” for the rest of your day.",
            macBody: "Press ⌃⌥⌘N in any app: a small panel opens right there and Theo stays in the background. Type the task as in the bottom bar (“Report bis Freitag !! #work”); the line underneath shows what Theo understood. Return adds it, ⇧Return adds it and keeps the panel open for the next one, Esc closes it. Paste a list for one task per line. Settings → General → Quick Add changes the key, or opens Theo's window instead. Spotlight adds one too: ⌘Space, type “Add Task”, then the task, then Return. ⌘F searches every task from any page.",
            goal: .none
        ),
        TutorialStep(
            id: "widgets", since: 10, symbol: "square.grid.2x2",
            title: "Today at a glance",
            body: "Put Theo's Today widget on your Home Screen: touch and hold the Home Screen → Edit → Add Widget → Theo. Small shows how many tasks are open and the Power Hours left, medium and large list what's next. Tap a task to open it. It also fits the Lock Screen and the watch face, and Control Center has Add to Theo (Edit → Add a Control → Theo).",
            macBody: "Put Theo's Today widget on your desktop: right-click the desktop → Edit Widgets → Theo. It shows what's open, the Power Hours left and what's next; click a task to open it in Theo.",
            goal: .none
        ),
        TutorialStep(
            id: "widget-check", since: 13, symbol: "checkmark.circle",
            title: "Check off from the widget",
            body: "The round button in front of a task in Theo's Home Screen widget checks it off without opening Theo. Shortcuts and Siri can complete, plan or open a single task (also in German: \u{201C}Aufgabe in Theo abhaken\u{201D}), and Spotlight finds your open tasks by title or ID.",
            macBody: "The round button in front of a task in Theo's desktop widget checks it off without opening Theo. Shortcuts can complete, plan or open a single task, and Spotlight finds your open tasks by title or ID.",
            goal: .none
        ),
        TutorialStep(
            id: "siri-pages", since: 21, symbol: "waveform",
            title: "Siri, Spotlight and Handoff",
            body: "Say \u{201C}Add a task to Work in Theo\u{201D} and Siri only asks what the task is, or \u{201C}Open Plan in Theo\u{201D} to jump to a page; on a German iPhone Siri answers in German. Spotlight finds your groups too. The task or page open on your Mac shows up in the iPhone's App Switcher: tap it to carry on there.",
            macBody: "Say \u{201C}Open Plan in Theo\u{201D} to jump to a page, or select text in any app and choose Services → Add to Theo. Spotlight finds your groups too. The task or page open on your iPhone shows up in the Mac's Dock: click it to carry on there.",
            goal: .none
        ),
        TutorialStep(
            id: "widgets-smarter", since: 21, symbol: "square.grid.2x2.fill",
            title: "Smarter widgets",
            body: "Theo's widgets wear your accent colour and show as many tasks as fit; check off the next task right from the Lock Screen. In the evening they show tomorrow. New: Power Hours for the Lock Screen and watch faces, List (any group: touch and hold, Edit Widget), This Week, and Today in extra large on iPad.",
            macBody: "Theo's widgets wear your accent colour and show as many tasks as fit, and in the evening they show tomorrow. New: List (any group: right-click, Edit), This Week, Today in extra large with tomorrow beside it, and Add to Theo for Control Center or the menu bar.",
            goal: .none
        ),
        TutorialStep(
            id: "anywhere-quicker", since: 23, symbol: "plus.circle",
            title: "Quicker from anywhere",
            body: "The + on the medium and large Today widget opens the new-task field. Ask Siri \u{201C}What's left in Theo\u{201D} and check off the next tasks right on the card. The Focus Timer control (Control Center, Lock Screen, Action button) shows a running timer; press it again to stop it.",
            macBody: "The + on the medium and large Today widget opens the Quick Add panel, and Siri's \u{201C}What's left in Theo\u{201D} card checks tasks off. ⌃⌘1 to ⌃⌘9 open your Favorites. In the menu bar panel, ↓ ↑ pick one of today's tasks, Return ticks it off and ⇧Return shows it in Theo. Esc in the bottom bar hands the keys back to the list.",
            goal: .none
        ),
        TutorialStep(
            id: "right-day", since: 25, symbol: "calendar.badge.checkmark",
            title: "Straight to the right day",
            body: "Open Plan on an empty day plans that very day, and a tap on a day of the This Week widget opens it. The List widget's + adds a task to its group. After Siri adds a task, Undo on the card takes it back, and the focus timer on the Lock Screen can stop without checking the task off. Touch and hold a task → Copy Link to open it from a note or a calendar entry. On the watch, All done leads to tomorrow's plan.",
            macBody: "Open Plan on an empty day plans that very day, and a click on a day of the This Week widget opens it. The List widget's + adds a task to its group. Right-click a task → Copy Link to open it from Notes, Calendar or Mail. The menu bar shows the focus timer's symbol again, the details column follows your Focus filter, and Help → Keyboard Shortcuts lists every key.",
            goal: .none
        ),
        TutorialStep(
            id: "paste-lists", since: 31, symbol: "list.clipboard",
            title: "Paste lists the way you wrote them",
            body: "Copy takes a task\u{2019}s subtasks along. A list pasted into a line reads Power Hours like \u{201C}(0,5PH)\u{201D}, \u{201C}!!\u{201D}, #tags and deadlines like \u{201C}bis Freitag\u{201D}, as the bottom bar does, and the note that says how many came in has Undo. Headings and lines that are only a date stay out, and in a list of several tasks a bare day like \u{201C}Montag\u{201D} stays part of the title.",
            macBody: "\u{2318}X and then \u{2318}V moves the tasks themselves into the list you paste into (\u{2318}V right away puts them back): finished steps, Power Hours, deadlines, reminders and numbers stay, with Undo. \u{2318}C takes each task\u{2019}s subtasks along. A pasted list reads \u{201C}(0,5PH)\u{201D}, \u{201C}!!\u{201D}, #tags and deadlines like \u{201C}bis Freitag\u{201D}, as the bottom bar does.",
            goal: .none
        ),
        TutorialStep(
            id: "notes-import", since: 31, symbol: "square.and.arrow.down",
            title: "See what an import makes",
            body: "Today \u{2192} \u{22EF} \u{2192} Import from Notes shows under each line what Theo makes of it: deadline, priority, Power Hours and tags. It reads deadlines written as \u{201C}bis 23.12.\u{201D} or \u{201C}deadline Freitag\u{201D} and leaves out the note\u{2019}s date line. A new task keeps its subtasks even when a step of that name is already in Theo, and the note at the end says how many were already there.",
            macBody: "File \u{2192} Import from Notes\u{2026} (\u{21E7}\u{2318}I, or Settings \u{2192} Backups & Help) shows under each line what Theo makes of it: deadline, priority, Power Hours and tags. It reads deadlines written as \u{201C}bis 23.12.\u{201D} or \u{201C}deadline Freitag\u{201D} and leaves out the note\u{2019}s date line. A new task keeps its subtasks even when a step of that name is already in Theo, and the note at the end says how many were already there.",
            goal: .none
        ),
        TutorialStep(
            id: "waits-for-you", since: 31, symbol: "bell.badge",
            title: "Taps and links that don't get lost",
            body: "Tap a reminder or the focus banner, ask Siri to open a task, or tap a task, the + or the timer in a widget while you\u{2019}re writing a stand, editing a group or importing: Theo keeps what you typed and opens it as soon as you close that sheet. A link to a task in Recently Deleted says so, and Copy Link pastes the task\u{2019}s title as a link in Notes and Mail.",
            macBody: "A link to a task in Recently Deleted, or one that hasn\u{2019}t arrived from iCloud yet, says so instead of opening Today without a word. The menu bar counts each task\u{2019}s Power Hours the way its total does, and renaming a tag also renames the saved view made from its page.",
            goal: .none
        ),
        TutorialStep(
            id: "keys-in-lists", since: 32, symbol: "keyboard",
            title: "The list from the keyboard",
            body: "With a keyboard on iPad, \u{2318}Return in the line you\u{2019}re typing in checks it off, and the cursor moves on to the next open line. \u{2191} in the empty bottom bar goes into the last line and \u{2193} on the last line back to the bar, and Return in Search goes into the first result. Menu keys pressed while Details are open close them first, then open what you asked for. With a pointer, hover between lines for the + that adds a task there.",
            macBody: "\u{2318}Return checks a line off and moves on to the next one. While you type in a line, \u{2318}Return and the Task menu\u{2019}s keys act on that line, and after Return on an empty line or a paste the keys go back to the list. \u{2318}X and then \u{2318}V into the bottom bar or an empty line brings the tasks themselves back, not copies.",
            goal: .none
        ),
        TutorialStep(
            id: "asks-first", since: 32, symbol: "exclamationmark.bubble",
            title: "Nothing written is thrown away",
            body: "Cancel in a stand you\u{2019}ve written, in Import with a note pasted in, or in a group you changed now asks before it throws that away. An imported deadline that has passed, like \u{201C}bis 20.12.\u{201D} on 24 December, comes in overdue instead of a year ahead. The Day Review\u{2019}s ring counts like Today\u{2019}s.",
            macBody: "Cancel or Esc in a stand you\u{2019}ve written, in Import with a note pasted in, or in a group you changed now asks before it throws that away. An imported deadline that has passed, like \u{201C}bis 20.12.\u{201D} on 24 December, comes in overdue instead of a year ahead. The Day Review\u{2019}s ring counts like Today\u{2019}s.",
            goal: .none
        ),
        TutorialStep(
            id: "mail-sorted", since: 33, symbol: "envelope.badge",
            title: "Theo reads your mail",
            body: "Mail in the tab bar sorts the inboxes you connect in Settings \u{2192} Connections \u{2192} Mail into Important, Normal and Other, each with the address it came to. Important mails get a short summary and why they matter, and Respond opens the mail in Gmail or your webmail. When a mail needs doing, Theo suggests a task: Add puts it in your Mails group, Edit\u{2026} changes it first, \u{2715} drops it. Touch and hold a mail to tell Theo it got one wrong or to ignore mails like it; Theo learns from that and now and then asks. Claude does the reading: add your key in Settings \u{2192} Connections \u{2192} Claude.",
            macBody: "Mail (\u{21E7}\u{2318}E) sorts the inboxes you connect in Settings \u{2192} Connections \u{2192} Mail into Important, Normal and Other, each with the address it came to. Important mails get a short summary and why they matter, and Respond opens the mail in Gmail or your webmail. When a mail needs doing, Theo suggests a task: Add puts it in your Mails group, Edit\u{2026} changes it first, \u{2715} drops it. Right-click a mail to tell Theo it got one wrong or to ignore mails like it; Theo learns from that and now and then asks. Claude does the reading: add your key in Settings \u{2192} Connections \u{2192} Claude.",
            goal: .none
        ),
        TutorialStep(
            id: "mail-pages", since: 34, symbol: "rectangle.stack",
            title: "Mail by topic",
            body: "Mail opens on Important: what needs you, with a summary and why. Swipe left, or tap the names on top, for Direct, Planning, Finance, Orders, Info and Promotions, each bundled by sender, so all of one shop or service sits together. Groups are your own addresses: make one for, say, your tutoring addresses, and tapping it shows only mail sent to them. Touch and hold a mail to move it to another topic; Theo learns from that.",
            macBody: "Mail opens on Important: what needs you, with a summary and why. Click the names on top (\u{2303}\u{2318}\u{2190} and \u{2303}\u{2318}\u{2192}) for Direct, Planning, Finance, Orders, Info and Promotions, each bundled by sender, so all of one shop or service sits together. Groups are your own addresses: make one for, say, your tutoring addresses, and clicking it shows only mail sent to them. Right-click a mail to move it to another topic; Theo learns from that.",
            goal: .none
        ),
        TutorialStep(
            id: "buddy-take", since: 33, symbol: "sparkles",
            title: "Theo's take on your tasks",
            body: "Lists \u{2192} Buddy: tap Look at My Tasks and Theo reads your open tasks and says where to start, what to watch out for, which themes run through them and what could be tidied up. It only recommends: nothing changes until you do it. Tap a task it names to open it, or ask Theo a question about your tasks. Mail groups like \u{201C}Nachhilfe\u{201D} on the Mail page show only the mail sent to their addresses, and What Matters to Me in the Mail page\u{2019}s \u{22EF} menu tells Theo what to look out for in your mail.",
            macBody: "Buddy (\u{21E7}\u{2318}B): click Look at My Tasks and Theo reads your open tasks and says where to start, what to watch out for, which themes run through them and what could be tidied up. It only recommends: nothing changes until you do it. Click a task it names to open it, or ask Theo a question about your tasks. Mail groups like \u{201C}Nachhilfe\u{201D} on the Mail page show only the mail sent to their addresses, and What Matters to Me in the Mail page\u{2019}s \u{22EF} menu tells Theo what to look out for in your mail.",
            goal: .none
        ),
        TutorialStep(
            id: "tidy-tags", since: 30, symbol: "tag",
            title: "Tidy tags and groups",
            body: "On a tag's page, \u{22EF} \u{2192} Rename Tag\u{2026} changes it on every task, and renaming it to a tag you already use merges the two. Remove Tag from All Tasks takes it off everywhere, with Undo. Subtasks on Search, Upcoming and tag pages show \u{21B3} and the task they belong to. In Move\u{2026}, type to narrow the groups. Search finds \u{201C}M\u{00FC}ller\u{201D} when you type \u{201C}Mueller\u{201D}.",
            macBody: "On a tag's page, \u{22EF} \u{2192} Rename Tag\u{2026} changes it on every task (renaming it to a tag you already use merges the two), and Remove Tag from All Tasks takes it off everywhere, with Undo. Both are also in a tag's right-click menu in the sidebar. Drag a subgroup out of its parent in the sidebar to make it a group of its own. In Move to\u{2026} (\u{21E7}\u{2318}M), type to narrow the groups.",
            goal: .none
        ),
        TutorialStep(
            id: "heavy-days", since: 30, symbol: "chart.bar",
            title: "See the heavy days",
            body: "Plan's day strip and Plan for\u{2026} show a day's Power Hours in orange when it holds clearly more than a usual day, so a task can go to a lighter one. A task whose subtasks have Power Hours counts only the subtasks, on every page. Move Open Tasks to Tomorrow leaves today's finished subtasks on today.",
            macBody: "Plan's day strip and Plan for\u{2026} (\u{2325}\u{2318}K) show a day's Power Hours in orange when it holds clearly more than a usual day. Place in Matrix (\u{2325}\u{2318}M) works from the keys: \u{2191} \u{2193} for importance, \u{2190} \u{2192} for sooner or later, Return to place it, Esc to cancel. After a move on the Matrix, the note says what changed.",
            goal: .none
        ),
        TutorialStep(
            id: "watch-day", since: 30, symbol: "applewatch",
            title: "Faster on the wrist",
            body: "On the watch, with two or more tasks left from earlier days, Bring Over puts them all on today's plan in one tap, and Add Due by Today does the same for tasks due by today. Tomorrow or Today on a task, and checking off an ongoing task, show Undo for a few seconds. Say \u{201C}Start focus in Theo\u{201D} or \u{201C}Stop focus in Theo\u{201D} on the wrist, or put Start Focus on the Ultra's Action button. Tasks checked off while the iPhone is away reach it without opening Theo.",
            goal: .none
        ),
        TutorialStep(
            id: "details-line", since: 29, symbol: "info.circle",
            title: "Details in one tap",
            body: "Tap the small line under a task's title, anywhere but its Power Hours, to open its details; tapping the title still edits it. The Power Hours on that line (\u{201C}0,25 PH\u{201D}) open a menu of amounts, and a deadline that has passed opens one that moves it. Touch and hold a task with a deadline, then Reminders: at the time, 15 minutes, an hour or a day before, or give the deadline a time.",
            macBody: "Click a task's Power Hours on its line (\u{201C}0,25 PH\u{201D}) to pick another amount. Control-click a task with a deadline (or right-click it → More), then Reminders: at the time, 15 minutes, an hour or a day before, or give the deadline a time. In the sidebar, Tags and Views fold under their headings.",
            goal: .none
        ),
        TutorialStep(
            id: "end-the-day", since: 29, symbol: "moon.zzz",
            title: "End the day in two taps",
            body: "Today's Day Review (tap the ring on Today) has Move Open Tasks to Tomorrow (with Undo) and Plan Tomorrow right under its summary. The bottom bar also understands \u{201C}end of the week\u{201D}, \u{201C}bis Ende der Woche\u{201D}, \u{201C}Ende nächster Woche\u{201D} and \u{201C}übernächste Woche\u{201D}.",
            macBody: "Today's Day Review (⌘9, or click the ring on Today) has Move Open Tasks to Tomorrow (with Undo) and Plan Tomorrow right under its summary. The bottom bar also understands \u{201C}end of the week\u{201D}, \u{201C}bis Ende der Woche\u{201D}, \u{201C}Ende nächster Woche\u{201D} and \u{201C}übernächste Woche\u{201D}.",
            goal: .none
        ),
        TutorialStep(
            id: "widgets-keys", since: 28, symbol: "widget.small",
            title: "Widgets that keep up",
            body: "When the next task on the small widget or the Lock Screen has steps, the widget names the first step and its ring checks off just that step. An ongoing task shows a green check once it's logged today. In the evening the Lock Screen shows tomorrow's plan, the small widget counts what's overdue, and in the hour before a task's time a tap opens that task. Restore All in Recently Deleted asks first.",
            macBody: "In Plan for… (⌥⌘K) type the day, like “fri”, “2.1.” or “in 3 days”, and press Return. ⌃⌘↑ and ⌃⌘↓ give a task more or fewer Power Hours, and ⇧⌥⌘F pauses or resumes the focus timer. Move to… (⇧⌘M) finds a group you already have by its name. After adding from the bottom bar, Esc selects the new task, so the next key acts on it.",
            goal: .none
        ),
        TutorialStep(
            id: "ways-in", since: 27, symbol: "square.grid.2x2",
            title: "From the icon, Shortcuts and the watch",
            body: "Touch and hold Theo's icon for Focus Timer and Plan. In Shortcuts, Add Task takes a due date and notes and hands back the task it added, and Get Planned Tasks reads any day's plan. On the watch, Double Tap checks off the first open step, a tapped reminder opens its task, and Siri answers in German on a German watch. Recently Deleted has Restore All, and a long swipe there no longer deletes for good.",
            macBody: "Right-click Theo in the Dock for the focus timer. In Shortcuts, Add Task takes a due date and notes and hands back the task it added, and Get Planned Tasks reads any day's plan. Recently Deleted has Restore All, and a long swipe there no longer deletes for good. Before a backup is restored, Theo says how many tasks and groups it holds.",
            goal: .none
        ),
        TutorialStep(
            id: "plan-many", since: 26, symbol: "checklist",
            title: "Plan several at once",
            body: "Tap Select at the top, tick a few tasks and tap Plan… to put them all on Next Week or any other day. While you type in a line, the bottom bar steps aside so the keyboard's line tools have room. “next weekend” or “nächstes Wochenende” in the bottom bar sets that Saturday. On an iPad with a keyboard, the Task menu acts on the task whose details are open, Esc closes them, and text dragged in from Notes or Safari drops between the lines.",
            macBody: "Select several tasks (⇧- or ⌘-click) and press ⌥⌘K to plan them all for Next Week or any other day. ⌘I puts the cursor in the task's description, and Esc hands the keys back to the list. On Plan, ⌘← and ⌘→ step Plan's own day. “next weekend” or “nächstes Wochenende” in the bottom bar sets that Saturday.",
            goal: .none
        ),
        TutorialStep(
            id: "sync-glance", since: 21, symbol: "icloud",
            title: "Sync you can see",
            body: "The foot of the Lists page says when Theo last synced with iCloud, or what's in the way, and stays quiet while all is well. Settings → Connections → iCloud Sync shows when changes came in and went out, and Copy Sync Report gives a summary without any of your tasks.",
            macBody: "The foot of the sidebar says when Theo last synced with iCloud, or what's in the way. Settings → Connections → iCloud Sync shows when changes came in and went out, and Copy Sync Report gives a summary without any of your tasks. Quitting right after typing waits a moment out of sight until iCloud has the change.",
            goal: .none
        ),
        TutorialStep(
            id: "bar-and-mac", since: 10, symbol: "at",
            title: "New on the Mac and in the bottom bar",
            body: "Type @ or # in the bottom bar and Theo offers your groups and tags; tap one to put it in. “@Work/Admin” files into a subgroup. On an iPad with the sidebar showing, drag tasks onto it: onto a group or Quick Entry to move them there, onto Today or Plan to plan them for today or tomorrow.",
            macBody: "Type @ or # in the bottom bar and Theo offers your groups and tags: ↓ ↑ to choose, Tab or Return to take one, Esc to hide them. “@Work/Admin” files into a subgroup. Drag tasks onto the sidebar: onto a group or Quick Entry to move them there, onto Today or Plan to plan them for today or tomorrow. ⌃⌥⌘N opens a small Quick Add panel in any app while Theo stays in the background. ⌘+ and ⌘− change the size of all of Theo's text, the details, sheets and menu bar included.",
            goal: .none
        ),
        TutorialStep(
            id: "mac-calm", since: 21, symbol: "macbook",
            title: "New on the Mac and iPad",
            body: "Drag text from another app onto a group, Today or Plan in the sidebar: each line becomes a task there. On an iPad, lists keep a comfortable reading width instead of stretching across the screen.",
            macBody: "Search sits at the top of the sidebar (⌘F). Hold ⌘ to see each page's shortcut; Help → Keyboard Shortcuts (⌘/) lists the rest. ⌘X cuts lines, Esc in a line hands the keys back to the list, and text dropped from another app becomes tasks where you drop it. Settings → General → Quick Add → Menu Bar can show today's count or hide the icon.",
            goal: .none
        ),
        TutorialStep(
            id: "watch-new", since: 21, symbol: "applewatch.watchface",
            title: "New on Apple Watch",
            body: "On the watch, the + at the top of Today adds a task. Double Tap checks off the first open step on Today, with Undo. Focus on a task starts a timer that books its time, Lists → Tomorrow shows tomorrow's plan, and \u{201C}Add to Theo\u{201D} works with Siri on the watch itself.",
            goal: .none
        ),
        TutorialStep(
            id: "watch-handoff", since: 22, symbol: "applewatch.and.arrow.forward",
            title: "From the wrist to the phone",
            body: "Open a task's details on your watch and your iPhone offers Theo in its App Switcher: tap it to go on with that task there. And what you change on the iPhone shows on Theo's watch face within moments.",
            goal: .none
        ),
        TutorialStep(
            id: "watch-more", since: 23, symbol: "applewatch",
            title: "More on the wrist",
            body: "On the watch, swipe a task to the left for Focus, and Undo at the top of a page brings back what you just checked off or deleted. The timer has +5 min and Done, and counts down on the watch face. In a task's details, tap the title to fix what dictation got wrong or add a subtask; on Tomorrow, the + plans a task for tomorrow.",
            goal: .none
        ),
        TutorialStep(
            id: "everywhere", since: 1, symbol: "applewatch",
            title: "Everywhere you are",
            body: "Today, Plan, Mail, Lists and Search are in the tab bar; Overview, Buddy, Upcoming, the Matrix, History and each group are under Lists. Search finds everything. Theo syncs with your Mac through iCloud, and on Apple Watch you can check things off and add tasks by voice.",
            macBody: "Every page is in the sidebar: hold ⌘ to see its shortcut (⌘1–9, ⇧⌘O Overview, ⇧⌘E Mail, ⇧⌘B Buddy, ⇧⌘A All Tasks), and Help → Keyboard Shortcuts (⌘/) lists the rest. ⌘F searches everything from the top of the sidebar, ⇧⌘F opens the focus timer, and the menu bar icon adds tasks from anywhere. Theo syncs with your iPhone through iCloud, and on Apple Watch you can check things off and add tasks by voice.",
            goal: .none
        ),
        TutorialStep(
            id: "more-tips", since: 21, symbol: "lightbulb",
            title: "Settings and More Tips",
            body: "Settings opens on four groups: General, Reminders & Focus, Connections, and Backups & Help. Every gesture and feature the first tour skips is in Backups & Help → More Tips, by topic, with a practice page for each.",
            macBody: "Settings has four groups: General, Reminders & Focus, Connections, and Backups & Help. Every gesture and feature the first tour skips is in Backups & Help → More Tips, by topic, with a practice page for each.",
            goal: .none
        ),
        finish,
    ]

    /// The tour for someone who last saw `seenVersion`: the essentials on first run, otherwise
    /// only the steps added since (empty when there's nothing new).
    public static func steps(newerThan seenVersion: Int) -> [TutorialStep] {
        guard seenVersion > 0 else { return essentials }
        let new = steps.filter { $0.since > seenVersion && $0.id != welcome.id && $0.id != finish.id }
        guard !new.isEmpty else { return [] }
        return [whatsNew] + new + [finish]
    }

    // MARK: - Essentials and More Tips

    /// The first tour: the basics, in the tour's order, so a new user starts with ten cards
    /// instead of every gesture there is. The rest waits in Settings → More Tips, and the full
    /// tour (`steps`) is still a tap away.
    public static let essentialIDs: [String] = [
        "welcome", "add", "complete", "priority", "subtask", "not-today", "details", "focus", "plan", "finish",
    ]

    /// The steps of the first tour, from the welcome to the finish.
    public static var essentials: [TutorialStep] {
        essentialIDs.compactMap { id in steps.first { $0.id == id } }
    }

    /// Every step the first tour leaves out, in the tour's order.
    public static var advanced: [TutorialStep] {
        steps.filter { !essentialIDs.contains($0.id) }
    }

    /// Which More Tips chapter a step is listed in. The first tour's steps are the basics; a
    /// step missing below goes under Lists & Gestures (give new steps their chapter here).
    public static func chapter(for id: String) -> TutorialChapter {
        if essentialIDs.contains(id) { return .basics }
        return chapterOfStep[id] ?? .lists
    }

    /// More Tips: every step but the welcome and the finish cards, by chapter, each chapter in
    /// the tour's order. Chapters without a step are left out.
    public static var tipChapters: [TutorialTipChapter] {
        let tips = steps.filter { $0.id != welcome.id && $0.id != finish.id }
        return TutorialChapter.allCases.compactMap { part -> TutorialTipChapter? in
            let members = tips.filter { chapter(for: $0.id) == part }
            return members.isEmpty ? nil : TutorialTipChapter(chapter: part, steps: members)
        }
    }

    private static let chapterOfStep: [String: TutorialChapter] = [
        "shortcuts": .typing, "dates-de": .typing, "plan-words": .typing, "subtasks-at-once": .typing,
        "notes-keys": .typing, "copy-lines": .typing, "description": .typing,
        "fold": .lists, "reorder": .lists, "swipe-today": .lists, "swipe-subtask": .lists, "insert": .lists,
        "undo": .lists, "quick-edit": .lists, "task-ids": .lists, "subtask-place": .lists, "group": .lists,
        "subproject": .lists, "group-traits": .lists, "all-tasks": .lists, "overview": .lists, "matrix": .lists,
        "today-days": .planning, "plan-actions": .planning, "plan-panes": .planning, "plan-keys": .planning,
        "plan-tree": .planning, "carry-over": .planning, "quick-moves": .planning, "overdue": .planning,
        "reminder": .reminders, "typed-reminders": .reminders, "custom-reminder": .reminders,
        "quarterly": .reminders, "reminder-devices": .reminders,
        "estimate": .powerHours, "hold-estimate": .powerHours, "witl": .powerHours, "focus-pick": .powerHours,
        "stand": .powerHours, "stand-quick": .powerHours, "ongoing": .powerHours, "review": .powerHours,
        "day-close": .powerHours,
        "calendar": .connections, "calendar-export": .connections, "thalia": .connections,
        "capture-anywhere": .connections, "widgets": .connections, "widget-check": .connections,
        "bar-and-mac": .devices, "everywhere": .devices,
        // Version 21.
        "details-glance": .lists, "focus-everywhere": .powerHours, "today-glance": .planning,
        "siri-pages": .connections, "widgets-smarter": .connections, "sync-glance": .connections,
        "mac-calm": .devices, "watch-new": .devices, "more-tips": .basics,
        "focus-filter": .powerHours, "watch-handoff": .devices,
        // Version 23.
        "anywhere-quicker": .connections, "watch-more": .devices,
        // Version 24.
        "meet-theo": .basics,
        // Version 25.
        "right-day": .connections,
        // Version 26.
        "plan-many": .planning,
        // Version 27.
        "ways-in": .connections,
        // Version 28.
        "widgets-keys": .connections,
        // Version 29.
        "details-line": .basics, "end-the-day": .planning,
        // Version 30.
        "tidy-tags": .lists, "heavy-days": .planning, "watch-day": .devices,
        // Version 31.
        "paste-lists": .typing, "notes-import": .typing, "waits-for-you": .connections,
        // Version 32.
        "keys-in-lists": .devices, "asks-first": .basics,
        // Version 33.
        "mail-sorted": .connections, "buddy-take": .planning,
        // Version 34.
        "mail-pages": .connections,
        // Version 35.
        "break-screen": .powerHours,
        // Version 36.
        "test-notes": .devices,
    ]
}

/// A chapter of More Tips (Settings → Help): the tour's steps by topic.
public enum TutorialChapter: String, CaseIterable, Identifiable, Sendable {
    case basics, typing, lists, planning, reminders, powerHours, connections, devices

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .basics: "The Basics"
        case .typing: "Typing Tasks"
        case .lists: "Lists & Gestures"
        case .planning: "Planning"
        case .reminders: "Deadlines & Reminders"
        case .powerHours: "Power Hours & Focus"
        case .connections: "Connections"
        case .devices: "Mac, iPad & Watch"
        }
    }

    public var symbol: String {
        switch self {
        case .basics: "star"
        case .typing: "keyboard"
        case .lists: "hand.tap"
        case .planning: "calendar.badge.plus"
        case .reminders: "bell"
        case .powerHours: "bolt"
        case .connections: "link"
        case .devices: "macbook.and.iphone"
        }
    }
}

/// One chapter of More Tips with its steps.
public struct TutorialTipChapter: Identifiable, Sendable {
    public let chapter: TutorialChapter
    public let steps: [TutorialStep]

    public var id: String { chapter.rawValue }

    public init(chapter: TutorialChapter, steps: [TutorialStep]) {
        self.chapter = chapter
        self.steps = steps
    }
}
