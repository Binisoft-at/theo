# Theo

<img src="docs/icon/preview-ios.png" width="128" align="right" alt="Theo app icon">

**Your Apple Notes daily-task routine, with a lot more power.** Theo is a native SwiftUI app for iPhone, iPad, Mac and Apple Watch. It syncs through your private iCloud, like Notes does.

## The flow (same as your Notes routine)

| In Apple Notes | In Theo |
| --- | --- |
| A new note for each day | **Today**: one daily page, titled with the date |
| Throw things in a "quick entry" area | The **Quick Entry** section on top, plus a floating Liquid Glass entry bar |
| Higher = more important | Drag to reorder. Position *is* priority (⌥⌘↑/↓ on Mac) |
| Headings for projects and groups | **Groups** are headings on the page: collapsible, colored, optionally a **project** with a progress ring and deadline |
| Checked items move down | Checked tasks sink to the bottom after a short beat, like Notes |
| Duplicate the note, delete what's done | **One tap.** At the start of a new day (4:00 by default) finished tasks move to **History**, and whatever is still open waits at the top of Today with **Bring Over** |

## New in 1.28: Test notes

- **Write it down while you test**: on iPhone and iPad a small round button sits at the edge of
  the screen, above everything (sheets too). A tap starts a note with a picture of the screen;
  add more pictures from Photos or paste one. Drag the button anywhere along either side; hold it
  for New Note, All Notes or Hide Button. After a screenshot it glows for a few seconds, and a tap
  then adds the picture of that moment. On the Mac: **Help → Add Test Note…** (⇧⌘K) or the menu
  bar panel, with a picture of the window in front; screenshots can be dragged in or pasted.
- **Each note knows where it was**: the page or sheet, the device, the system and Theo's version
  go with it by themselves. Notes stay on the device that wrote them until they're handed over.
- **Hand them over**: **Send to Claude** puts the text and every screenshot into a private
  GitHub repository of yours (Theo checks that it's private and refuses a public one) and leaves
  a comment on its inbox pull request, which Claude's session follows, so the notes arrive in the
  chat by themselves. If it stops part way, Send again carries on where it stopped. **Copy as Text** is for
  pasting into the chat; **Share as File…** (Mac: **Save as File…**) makes a ZIP with the text
  and every screenshot to attach. A note still being written goes along. New notes go first;
  sent ones are marked and can be deleted. The notes stay out of iCloud and computer backups.
- **Setting up Send to Claude, once for every Binisoft app**: one private repository for all
  apps (each has its own folder and branch there; Theo's are `theo/` and `inbox-theo`) and one
  GitHub token for just that repository (Contents and Pull requests: Read and write). **Make a
  Token on GitHub** opens GitHub's page filled in. Both stay in one keychain item the Binisoft
  apps share, synced to the other devices through iCloud Keychain; removing it in one app removes
  it in all. Settings → Backups & Help → Test Notes hides the round button.

## New in 1.27: A real break

- **The break screen (Mac)**: when a focus stretch ends, a sound plays and Theo covers every
  screen with the break and its countdown, instead of sliding into the break without a word.
  The screens come back by themselves when the break is over.
- **Going on is a choice**: to keep working, hold **Keep Working** (or the Space key) for 10
  seconds. That gives 10 more minutes (5, 10, 15 or 25 in Settings → Reminders & Focus → Focus
  Timer), then the break comes again. Break Screen there turns it off.
- **Ultra-Rest in Maria (iPhone)**: when a break starts, on the iPhone or on your Mac, the iPhone
  rings and opens Maria's short Ultra-Rest. iOS lets Theo open Maria by itself only while Theo is
  on screen; otherwise the banner says "Tap for Ultra-Rest in Maria". During a break the timer
  has an **Ultra-Rest in Maria** button too. The iPhone learns of the Mac's timer through your
  iCloud, usually within seconds. **Breaks from Other Devices** and **Ultra-Rest in Maria** in
  Settings → Reminders & Focus → Focus Timer turn each part off on that iPhone.

## New in 1.26: Mail by topic

- **Important first**: Mail opens on **Important**, only what needs you: each mail with a short
  summary, **why** it matters and the task Theo suggests. Under it, **More Suggestions** collects
  the tasks Theo found in your other mail, so none of them hides on another page.
- **A page per topic**: swipe left, or tap the names on top, for **Direct** (people writing to
  you), **Planning**, **Finance**, **Orders**, **Info** and **Promotions**. Each name shows how
  many mails it holds. On the Mac, click the names or press ⌃⌘← and ⌃⌘→ (with a keyboard on the
  iPad too). Theo remembers the page you were on.
- **Bundled by sender**: on each page all mail from one shop or service sits together, named the
  way you'd say it ("PayPal 3", "Apple 2"), even when it writes from different addresses. Tap a
  bundle to open it in place. Senders with something important come first; newsletters and the
  like go last, a little quieter.
- **Move to Topic**: touch and hold a mail (right-click on the Mac) → **Move to Topic**, or pick
  the **Topic** in a mail's details. Theo keeps your choice and learns from it; **Undo** in the
  message that follows takes it back.
- **Groups are your own addresses**: make a group such as "Tutoring" from your tutoring Gmail and
  tutoring@ of your own domain (Mail → ⋯ → Mail Groups, or Settings → Connections → Mail). Tap the
  group above the pages and every page shows only the mail sent to those addresses. A mail's
  details offer **Add … to a Group…** for the address it came to.
- Mail that 1.25 sorted is read by Claude once more after the update, to find its topic and its
  sender's name (a one-time cost; until then it sits on the page that fits it at first glance).

## New in 1.25: Theo reads your mail, and gives its take on your tasks

- **Mail** (iPhone tab bar; ⇧⌘E in the iPad and Mac sidebar): connect Gmail, GMX, web.de or a
  mailbox on your own domain in Settings → Connections → Mail (Gmail needs an app password; Theo only
  reads, never sends, moves or deletes). Theo fetches the last week's mail and sorts it from
  every inbox into **Important**, **Normal** and **Other**. Each mail shows the address it came
  to. Important mails get a short summary and **why** they matter.
- **Groups**: put your own addresses together, like "Nachhilfe", and the chip on top of the Mail
  page shows only the mail sent to them. A whole domain works too ("@example.org"). (Until 1.26 a
  group held senders' addresses.)
- **What Matters to Me**: tell Theo in your own words what to watch out for. **Rules** say
  which mails to ignore, always treat as important or never turn into tasks.
- **Respond** opens the mail in the Gmail app or on the web, or your GMX, web.de or own
  webmail, or starts a reply.
- **Task suggestions**: when a mail needs doing, Theo suggests a task with a deadline and Power
  Hours. **Add** puts it in a "Mails" group of its own, **Edit…** changes it first, **✕** drops
  it. Nothing becomes a task without your tap. The task links back to its mail, and the mail
  shows **Task added to Mails**, which opens the task.
- **Theo learns**: touch and hold (right-click on the Mac) a mail to say it's more or less
  important or to ignore mails like it (**Undo** in the message that follows takes it back),
  and add a word on why. Theo keeps your corrections and
  what you add or drop, notices patterns ("You've moved 3 mails from this sender to Other.
  Always?") and now and then asks a short question, so it needs you less over time.
- **Buddy** (Lists → Buddy; ⇧⌘B): Theo reads your open tasks and says where to start, what to
  watch out for, which themes run through them and what could be tidied up. You can also ask it
  a question about your tasks. It only recommends; nothing changes until you do it.
- **Claude** does the reading: paste an API key from the Claude Console in Settings →
  Connections → Claude and pick the model. The mails' text and your open tasks' titles go to
  Anthropic for that; passwords and the key stay in your iCloud Keychain. Mail summaries are in
  German by default (Settings → Connections → Claude → Theo Writes In).
- **Tabs**: on iPhone the tab bar is now Today, Plan, Mail, Lists and Search; Overview moved
  under Lists, next to the new Buddy card.

## New in 1.24: the keyboard and pointer on iPad and Mac, numbers that agree, large text that fits

- **Keyboard** (iPad and Mac): ⌘Return checks a line off and moves on to the next open line
  (on iPad, from the line you're typing in). On the Mac, while you type in a line, ⌘Return,
  ⌥⌘L, ⌥⌘J, ⌥⌘1–3 and the Task menu's other keys act on that line, and after Return on an empty
  line or a paste the keys go back to the list. On iPad, ↑ in the empty bottom bar goes into the
  last line and ↓ on the last line back to the bar, Return in Search goes into the first result,
  and after ⌘I from a line you're typing in, you're back in that line once you close Details.
  The iPad's View menu has Group Today By and Finished Tasks. Menu keys like Plan for… (⌥⌘K),
  Move to… (⇧⌘M), Record Stand… (⌥⌘S) or Day Review (⌘9) pressed while Details are open close
  Details first and then open what you asked for; over any other sheet they're dimmed or do
  nothing, instead of popping up later. On iPad, Esc closes Move to…, Deadline…, Tags…, Plan
  for… and Appointments, Return sets the day in Deadline…, and Plan for… takes a typed day like
  "fri" or "2.1." and Return, as on the Mac.
- **Cut and paste** (Mac): ⌘X and then ⌘V into the bottom bar, an empty line or Plan's bottom
  bar brings the cut tasks themselves back, never copies. With nothing selected on Today, a tag
  or a search page, and on Today's ranked list, they go back to their own groups instead of
  Quick Entry. A two-line paste into a line is read as a list, like a longer one.
- **Copy from Select** (iPhone and iPad): the Select bar has a Copy button that puts the selected
  tasks, with their subtasks, on the clipboard as text lines.
- **Pointer** (iPad): hovering between lines shows the + to add a task there, the small line
  under a title lights up, and a line's circle shows a faint check.
- **Nothing written is thrown away**: Cancel or Esc in a stand you've written, in Import with a
  note pasted in, or in a group you changed asks "Discard …?" first.
- **Import from Notes**: a deadline without a year that has passed ("bis 20.12." imported on 24
  December) comes in overdue instead of a year ahead, in the preview too. Importing a note
  again no longer doubles tasks with a deadline that 1.22 imported. Quick Add says "No open task
  in these lines" when the lines are only a date, a heading or tags.
- **Numbers that agree**: the Day Review's ring counts like Today's (the planned tasks of the
  groups that are on; work done without a plan doesn't count towards it). The usual day reads
  the same "~1 PH" on Today, Plan, the This Week widget and the Day Review (when it compares the
  last 7 days, as it does unless you change it in Settings), and shows once there are two days
  with work. An ongoing task checked off after midnight says "yesterday", as the day's counts do.
  The large Today widget counts a task's subtasks instead of its own Power Hours and marks that
  total "Σ", as Today does, and keeps its Power Hours line whole. "Due within 7 days" and Due
  This Week mean today and the six days after, as the tiles and Upcoming do. The widget ring's
  VoiceOver says what the ring shows, and during a Focus, Siri's Get Today's Tasks and Get
  Planned Tasks follow the Focus like What's Left Today (unless you name a group).
- **Large text that fits**: on iPad, Details (and Plan for…, Move, Tags and a crowded Matrix
  cell) open at full height, so nothing is cut off. At the largest text sizes the Select bar's
  and the Focus Timer's buttons keep their labels readable (touch and hold one to see its name
  large), Today's summary card fits the screen, Settings' rows no longer break words in the
  middle, Done stays in reach in Select mode, numbers keep their unit beside them, and the
  watch's Lists keeps "Upcoming" whole.

## New in 1.23: text in and out, Thalia and the calendar you can trust, a quicker start

- **Paste and copy**: a list pasted into a line reads Power Hours like "(0,5PH)", "!!", #tags
  and deadlines like "bis Freitag", as the bottom bar does, and the note that says how many came
  in has Undo. Numbered lists, "•" bullets, "> " notes under a line and open lines under a
  ticked one come in as they do in Import; headings and lines that are only a date stay out,
  and in a list of several tasks a bare day like "Montag" stays part of the title. Copy takes
  each task's subtasks along. On the Mac, ⌘X and then ⌘V moves the tasks themselves into the
  list you paste into (⌘V right away puts them back): finished steps, Power Hours, deadlines,
  reminders and numbers stay, with Undo. A long list goes in at once instead of line by line.
- **Import from Notes**: the preview shows under each line what Theo makes of it (deadline,
  priority, Power Hours, tags). Deadlines written as "bis 23.12." or "deadline Freitag" are
  read, the note's date line stays out, and a new task keeps its subtasks even when a step of
  the same name is already somewhere in Theo. The note at the end says how many were already
  there.
- **Thalia**: switching off "An Thalia liefern" now takes the values out of Thalia. A change to
  a past day after "Alles neu an Thalia senden" (or after the repair 1.22 did by itself) reaches
  Thalia again, and so does a subtask that gets Power Hours later. The button says "Wird
  gesendet …" and then when it sent everything, and on a device that hasn't heard from iCloud
  for a while it asks first. Restoring a backup sends every day again, so removed work leaves
  Thalia too. Thalia's numbers are worked out away from the screen, so typing doesn't stall.
- **Calendar**: if the calendar Theo adds your tasks to is gone, Settings → Connections →
  Calendar says so and asks you to pick another, instead of quietly switching. When the device
  that adds the appointments hasn't done so for a few days (a new iPhone, Theo reinstalled),
  Settings says so and lets this one take over. Appointments longer than 12 hours (a holiday, a
  trip) aren't offered as Power Hours, and a remembered answer for a deleted group asks again
  instead of filing lessons in Quick Entry. Theo reads only the calendars it can write to when
  it looks for its own appointments.
- **Taps that wait** (iPhone and iPad): a reminder or focus banner tapped, Siri asked to open a
  task, or a task, + or timer tapped in a widget while you write a stand, edit a group or import
  now opens once you close that sheet (before, the tap was lost). A link to a task in Recently
  Deleted, or one that hasn't arrived from iCloud yet, says so, and Copy Link pastes the task's
  title as the link, as on the Mac.
- **Tags**: renaming a tag also renames the saved view made from its page, and Rename and Remove
  reach tasks in Recently Deleted, so restoring one doesn't bring the old tag back. The Mac's
  menu bar counts each task's Power Hours the way its total does.
- **Quicker**: Theo shows its first page before it reads the calendar or numbers new tasks, the
  daily backup is read and written away from the screen, Search stays quick with a long history
  (also for German words), Spotlight is kept up to date with less work, typing a #tag no longer
  reads every task, during a focus the watch's updates skip the week they don't show, and the
  Mac's timers can rest together to save battery.

## New in 1.22: safer work, tidy tags, honest numbers, the wrist and access for everyone

- **Nothing typed gets lost**: while you write a stand, edit a group or have notes pasted into
  Import, a widget's "+", the New Task control, Siri, the Action button or a reminder banner
  waits instead of closing that sheet. Details close by themselves when another device deletes
  the task. "Delete for Good" on a group in Recently Deleted asks first and says how many
  deleted tasks go with it. "Replace open tasks" makes a backup first and stops if it can't,
  and with "Skip ticked lines" off, old ticked lines are no longer booked as done today. A
  restored task lands where it was. Restore a Backup… lists the weekly and monthly backups
  under Older Backups, and signed out of iCloud, Theo says plainly where the tasks are.
- **Tags and groups**: on a tag's page, ⋯ → Rename Tag… changes it on every task (renaming to a
  tag you already use merges the two), and Remove Tag from All Tasks takes it off everywhere,
  both with Undo and also in the sidebar's menu for a tag. A subgroup dragged out of its parent
  in the sidebar stays where you drop it. In Move…, typing narrows the groups.
- **Finding things**: subtasks on Search, Upcoming, Priority, tag pages and Today's other
  groupings show "↳" and the task they belong to. Search also looks through the group path
  ("work expense" finds a task in Work › Admin), finished matches say when they were finished,
  and "Mueller" finds "Müller". A line you're typing in no longer jumps or vanishes from the
  results. All Tasks and saved views stay quick with a long history, equal titles keep one
  order on every device, and Siri finds tasks and groups the way the app's search does.
- **Power Hours that add up**: once a task's subtasks have Power Hours, only the subtasks count,
  on Today, Plan, the day strip, History, the Day Review, widgets, the watch, Siri and Thalia.
  Plan's day strip and Plan for… show a day's Power Hours in orange when it holds clearly more
  than a usual day, and "a usual day" is the same number everywhere. Move Open Tasks to
  Tomorrow leaves today's finished subtasks on today. Plan's "Most important" lists the
  important ones, in the same order as Today. After a move on the Matrix, the note says what
  changed ("deadline Friday · importance 7"), and Place in Matrix (⌥⌘M) works from the keys.
  The day start and the change to summer time no longer make two days overlap.
- **Apple Watch**: with two or more tasks left from earlier days, Bring Over puts them all on
  today's plan in one tap (Add Due by Today does the same for tasks due by today). Tomorrow or
  Today on a task, and checking off an ongoing task, show Undo; a task that closes subtasks
  says how many. A tap check-off is saved at once, and tasks checked off while the iPhone is
  away reach it without opening Theo. Say "Start focus in Theo" / "Stop focus in Theo" ("Fokus
  in Theo starten" / "beenden") on the wrist, or put Start Focus on the Ultra's Action button.
  The focus timer has its own symbol, complications mark a subtask as one, and a project's
  deadline stays on one line.
- **For VoiceOver, Voice Control and large text**: a double-tap on a task edits it, as a tap on
  its title does, instead of sometimes opening Details (a finished task shows its details), and
  More / Fewer Power Hours are in a task's actions. Undo notes are read aloud and stay while
  VoiceOver or Switch Control is on. The focus time is read as "48 minutes, 5 seconds left",
  and a two-finger double-tap pauses or resumes it. Voice Control answers to the words on the
  composer's chips and the Details pills. Plan's lines say whether they're on the day, widgets
  read a passed deadline as "Was due …" and mark it with the overdue symbol on tinted and
  one-colour widgets, the open check circle is easier to see, the focus dial's end time stays
  inside its ring at the largest sizes, and the Day Review ring grows with the text.

## New in 1.21: details in one tap, the day ends in two, the iPad and the words

- **Details in one tap**: tap the small line under a task's title, anywhere but its Power
  Hours, and its details open; tapping the title still edits it. The Power Hours on that line
  ("0,25 PH") open a menu of amounts, and a passed deadline one that moves it. Touch and hold a task with a deadline, then
  Reminders: at the time, 15 minutes, an hour or a day before, or "Add Time" for a deadline
  without one. On the Mac: click the Power Hours; Control-click a task (or right-click →
  More) for Reminders.
- **End the day**: today's Day Review (tap the ring on Today) has "Move N Open Tasks to
  Tomorrow" (with Undo) and "Plan Tomorrow" right under its summary. The bottom bar
  understands "end of the week" / "bis Ende der Woche" (Friday), "end of next week" / "Ende
  nächster Woche" and "übernächste Woche" (the Monday after next). Next Week on an overdue
  task and on a late reminder means next Monday, as everywhere else. Custom… on the send
  button's arc now adds the task too.
- **Reminders and focus**: banners say "Snooze 10 Min", "Snooze 1 Hour" and "Move to
  Tomorrow", and name the day as the lists do ("Tomorrow 16:00"). A snooze no longer rings
  after the task's deadline was moved. The morning summary counts what's left from earlier
  days. "Today: … focused" and Siri's Stop answer add up focus time from iPhone, Mac and Apple
  Watch. With Theo open when a stretch or break ends, its banner stays, and the Live Activity
  after a missed stretch and break offers the next round instead of a "Break 0:00".
- **iPad**: a new task from a widget's "+", the New Task control, the icon's Quick Entry or
  ⌘N closes an open sheet first, so the bar you type in is in view (on iPhone too). Undo for a
  change in Details shows inside the sheet, and the Undo toast keeps clear of the bottom bar
  and Select's bar. With a keyboard, the arrow keys move through the bar's @group / #tag
  suggestions and Tab or Return take one. Resizing the window keeps the page you were on, lines
  keep their reading width in landscape, a narrow window handles a deleted group and Open as
  Page, and Tags and Views fold in the sidebar. A task dragged from the Matrix into Notes or
  Mail drops its text.
- **Widgets**: a ring never closes steps the widget doesn't show (a task whose steps are cut
  off at the last row, or one folded on Today): such a task shows the steps mark and opens
  Theo. Today's card and the large widget say "1,25 PH done", so tasks and hours don't mix.
- **Words**: Siri says "1,5 Power Hours" instead of the letters "P H", and German Siri says
  deadlines naturally ("fällig am Freitag um 17:00"). On the Mac and the iPad's keyboard menu,
  "Do Today" is now "Plan for Today" and "Due Today/Tomorrow" is "Deadline Today/Tomorrow"
  (same keys). The page behind the ring is the Day Review everywhere. Quick Edit's "Add
  Subtask" and the swipe's "Subtask" (with an indent icon) no longer share a name. Counts say
  "1 subtask", delete questions say what's lost and whether Undo or Recently Deleted bring it
  back, and help texts name real gestures.

## New in 1.20: widgets that keep up, a Mac for the keyboard, calmer pages

- **Widgets**: when the next task on the small widget or the Lock Screen has steps, the widget
  names the first step and its ring checks off just that step, not steps you can't see. An
  ongoing task shows a green check once it's logged today, and a quick second tap doesn't log it
  twice. In the evening the iPhone Lock Screen shows tomorrow's plan like the other
  widgets, the small widget counts what's overdue, and in the hour before a task's time a tap on
  "At 16:00" opens that task. Rings and colours stay readable in tinted and one-colour modes.
- **Mac**: Plan for… (⌥⌘K) takes a typed day, like "fri", "2.1." or "in 3 days", and Return.
  ⌃⌘↑ and ⌃⌘↓ give a task more or fewer Power Hours, ⇧⌥⌘F pauses or resumes the focus timer,
  and ⌘C copies on Plan too. Move to… (⇧⌘M) finds a group you already have by its name instead
  of making a second one. Clicking a reminder, a menu bar line or the Dock's Today goes to the
  real today, also when Today was stepped to another day. After adding from the bottom bar, Esc
  selects the new task. The Quick Add panel lets ⌃⌘Space (Emoji & Symbols) through.
- **Calmer pages on iPhone**: the list softens under the bottom bar instead of reading through
  its glass. Warnings and good news use deeper orange and green that read on white cards. A
  finished day no longer warns "above usual", finished lines step back with their marks and
  icons, and Select marks picked lines in Theo's colours. Details sit on the warm page with
  white cards, show a task's priority in its own colour, and the focus timer has its own icon
  (a scope) apart from Power Hours. Chips on Today's lines are easier to tap, and Today So Far,
  Plan and Focus hold together at the largest text sizes.
- **Two devices at once**: a step moved right after iCloud brought changes stays where you put
  it, Theo's cleanup of empty lines and the trash waits for iCloud's first delivery after a
  break, and the watch face only counts a fresh delivery as caught up. Remembered calendar
  answers no longer undo each other between devices.
- **After 1.19**: calendar access allowed in System Settings is noticed when you come back to
  Theo. The Plan quick action, widgets and Siri close an open sheet first so the page shows.
  Restore All in Recently Deleted asks first. Search keeps "Show N Finished" open across tab
  switches. Siri on iPhone and Mac says "Schnelleingabe" in German like the watch.

## New in 1.19: more ways in, fewer surprises

- **From the icon and the Dock**: touch and hold Theo's icon for Focus Timer and Plan besides
  Quick Entry. On the Mac, right-click Theo in the Dock to start the focus timer, or stop it.
- **Shortcuts**: Add Task takes a due date and notes, and hands back the task it added, so a
  shortcut can go on to plan it, focus on it or open it. Get Planned Tasks reads any day's
  plan, for one group if you like. A task in Shortcuts shows its Power Hours, notes, tags and
  link, and turns into a line of text where a shortcut wants text.
- **Apple Watch**: Double Tap on Today checks off the first open step, not a whole task with
  steps you can't see. A reminder or the "At 16:00" complication tapped on the wrist opens that
  task. Today's bottom line says "Waiting to sync" until the watch's changes reached iCloud.
  On a German watch, Siri asks and answers in German. Complications keep their words inside
  the face, VoiceOver reads a row's dates as words, and the Power Hours card leaves the Smart
  Stack's top spot to Today when Today names the task coming up.
- **The focus timer keeps up**: a task renamed or checked off on another device shows on the
  Lock Screen timer, in the Dynamic Island and in the Mac's menu bar at once.
- **Safer**: Recently Deleted has Restore All, and a long swipe there no longer deletes for
  good. A restored task says where it went. Backups are listed by date and time, and before a
  restore Theo says how many tasks and groups the backup holds. Import from Notes drops ✔️, ☑️,
  list numbers (“1.” with a tab, “2)”) and other bullets from the titles.
- **Clearer**: on a new device, every page says "Bringing your tasks from iCloud…" instead of
  "No Tasks Yet" while the first sync runs. Signed out of iCloud, the banner says just that.
  After "Don't Allow" for notifications, the bells on timed tasks are crossed out and Theo says
  where to turn reminders back on; a refused calendar has an Allow Calendar Access row in
  Settings → Connections, on the Mac too. The tour and Settings name the Settings pages as they
  are, and the tour waits until you're not typing or in a sheet.
- **Lighter**: the iPhone's hidden Plan and Search tabs no longer redo their work after every
  save, the sidebar's counts don't redraw on every letter typed, the Mac's page menus no longer
  build a share picker on every redraw, and the iPhone's details sheet doesn't redraw for each
  Undo toast.

## New in 1.18: right at the edges

- **Your records stay right**: moving a task into a group no longer gives its finished steps
  the group's Power Hours, tags or deadline, so History, Today So Far and what goes to Thalia
  stay as they were. Import from Notes keeps the open lines that sit under a ticked one, and
  "Replace open tasks" keeps every group as promised.
- **Words that mean what you say**: "every weekday 9am" / "werktags um 9 Uhr" never starts on
  a weekend. "Call Bob fri 3pm" is due Friday. "tonight" or "heute Abend" typed after midnight
  means the coming evening. "next weekend" / "nächstes Wochenende" sets that Saturday, and This
  Weekend picked on a Sunday means that Sunday.
- **iPhone**: Select has a Plan… button, so several tasks go to Next Week or any day at once. A
  full swipe right on a subtask takes it back out. A slightly slow tap on the send arrow or the
  ! chip counts. The Undo toast sits above the bottom bar instead of on it, and the bottom bar
  steps aside while you type in a line. At the largest text sizes Today's first screen shows
  tasks. Answering appointments, "Not Work" comes first in the menu.
- **iPad**: the page's top bar is back (title, Focus, Select, ⋯ and the search field), and the
  Details column has its own bar with Done. With a keyboard, the Task menu works on the task
  whose details are open, and Esc closes them. Text dragged in from Notes, Mail or Safari drops
  between the lines.
- **Mac**: ⌘I puts the cursor in the task's description, and Esc hands the keys back to the
  list. On Plan, ⌘← and ⌘→ step Plan's own day. ⇧Tab takes a line out one level. The menu bar
  timer stays sharp on a Retina screen next to an external display.
- **Your region, your words**: widgets and watch complications write dates the way the app
  does on your device (on a German one "Mi., 23. Dez."). VoiceOver says "Power Hours" on every
  screen, the watch and every widget, reads priority marks, and the charts say what they
  count. Task lines have Move Up and Move Down for VoiceOver, Switch Control and Voice Control,
  the composer's importance can be set without sliding, and Reduce Motion calms every list move.
- **Apple Watch and widgets**: during a Focus the iPhone still sends changes to the watch face.
  Siri's Add Task during a Focus files the task in the Focus's first group, where you see it.
  Checking off an ongoing task in the List widget keeps it in the list. On the watch the focus
  complication tells VoiceOver the time left, a paused ring no longer redraws every second, and
  All done shows tomorrow's plan on two lines.
- **Sync and speed with lots of tasks**: only one device numbers a task made on the watch, so a
  quick edit on another device is never undone. Two groups with the same ID prefix get sorted
  out. Thalia's files are written off the main thread, Quick Entry, group pages, History and
  Siri read only what they show, and the extras of thousands of lines stay cached.

## New in 1.17: straight to the right day

- **The right day, every time**: Open Plan on an empty day plans that very day. Today from a
  widget, Control Center or Siri always opens today, also after you stepped to another day, and
  a tap on a day of the This Week widget opens that day.
- **Widgets and Siri**: the List widget has a + that adds a task to its group. Siri's Add Task
  card has Undo. The focus timer on the Lock Screen and in the Dynamic Island can stop without
  checking the task off. In the evening the widgets say how many more of tomorrow's tasks
  there are. On a German device, Theo's actions in Shortcuts, Spotlight and the Focus settings
  are in German, and so is the whole "What's left" card.
- **Copy Link**: touch and hold (on the Mac, right-click) a task → Copy Link. The link opens the
  task in Theo, from a note, a mail or a calendar entry.
- **iPhone**: while you record a stand, the field you type in stays above the keyboard, with
  Still Open and Save right over the keys. A later day's card says "1.25 PH planned", and an
  empty day says what to do. Settings, the group editor, Plan For, Import, More Tips, History,
  the Matrix, Stand and Today So Far lie on Theo's warm paper too. At the largest text sizes,
  "things waiting" keeps its numbers.
- **iPad**: Details open as a sheet over the page again (a column beside the list hid the page's
  bar), and the search field shows on the page. With a keyboard, the Task
  menu works on the line you're typing in, Esc leaves a line or closes a sheet, and ⌘, opens
  Settings. Theo keeps to one window, so a second one no longer mirrors the first.
- **Easier to read and to hear**: the coloured words in task lines (deadlines, ongoing tasks,
  priorities, the inbox counts) are deeper, so they read on the warm paper. VoiceOver says what
  the bottom bar's chips are set to and which lines are subtasks, reads "Power Hours" instead
  of "P H", and can place a task in the Matrix. Smart Invert leaves Theo alone, and Increase
  Contrast gives cards a clear edge.
- **Apple Watch**: a task's details open faster. A focus timer that ran out taps your wrist
  once, not again when you open Theo, and "Ends …" fits inside the ring. Subtasks are no longer
  under the buttons, long group names show in full, and All done leads to tomorrow's plan. The
  watch face gets the iPhone's last iCloud change even while the iPhone sleeps, and widgets and
  complications ask for new data less often.
- **Mac**: the menu bar shows the focus timer's symbol beside the time again. The details
  column's At a Glance follows your Focus filter and shows a long title when you point at it.
  The Focus sheet keeps its text clear of the scroll bar, and Help → Keyboard Shortcuts lists
  every key.
- **Lighter**: less work after each iCloud sync and each save, the calendar export reads only
  tasks with a time, a paused focus timer no longer redraws every second, and background
  refresh no longer waits for an iCloud import that isn't coming.

## New in 1.16: Theo, your task buddy

- **Meet Theo**: a small blue notebook with three rings, a folded corner and a big mint check.
  Theo shows up where a page is empty (a day with nothing planned, an empty list) and when a
  day's plan is done, and stays out of the way everywhere else: never on the focus timer, never
  over your numbers, one Theo per page at most. Everything Theo stands for is also written next
  to it. On the Apple Watch and in the widgets Theo stays small and still, on empty and
  all-done states only.
- **Settings → General → Appearance → Theo**: Full (a bigger Theo), Compact (the standard, a
  smaller one) or Quiet (no figure at all; every page and message stays). Like the accent colour,
  it follows you to your other devices, the Apple Watch included.
- **Theo Blue** is the new standard colour. A colour you picked earlier stays; Notes Yellow and
  the others are still under Accent Color, right above Theo.
- **A new app icon** with Theo on it, on iPhone, iPad, Mac and Apple Watch.
- **A calmer end of the day**: when the last planned task is done, Theo raises its check once
  instead of the confetti.
- **Warmer surfaces** on iPhone and iPad: warm paper in light mode, deep navy in dark mode, and
  rounder cards.
- **The tour** has a Meet Theo card, and its welcome and last cards show Theo too.

## New in 1.15: more on the wrist, quicker from anywhere, a keyboard-first Mac

- **Apple Watch**: the focus timer ends, books its time and taps your wrist whatever page is
  open, has +5 min and Done, and counts down on the watch face. Undo at the top of a page brings
  back a task you just checked off or deleted. Swipe a task to the left for Focus. Fix a
  dictated title or add a subtask in its details; Tomorrow's + plans for tomorrow. The evening
  complication shows tomorrow's first task, and the watch is quicker while iCloud syncs.
- **Widgets and Siri**: a + on the medium and large Today widget adds a task; Siri's "What's
  left in Theo" card checks tasks off; the Focus Timer control shows a running timer and stops
  it; widgets follow "Show All" during a Focus. Siri asks its follow-up questions in German on
  a German device, and the List widget follows Theo's day start.
- **Mac**: menu commands work with the main window closed (it opens again), ⌃⌘1–9 open your
  Favorites, Esc in the bottom bar hands the keys to the list, the menu bar panel works from
  the keyboard and takes your accent, Help → Keyboard Shortcuts scrolls and lists everything,
  Esc closes the Focus, Stand and Matrix sheets, and right-clicking the bottom bar no longer
  opens a task's actions. The Quick Add key ⌥⇧Space (which macOS no longer allows) became
  ⇧⌘Space.
- **Lighter work**: search waits for a pause in typing, reminders that haven't changed are
  left alone, widgets reload only the kinds that changed, and tag pages and the sidebar do less
  on every sync.

## New in 1.14: calmer screens on every device

- **Today's card**: when the Power Hours words don't fit beside the bar, they go on one line
  under it ("5 PH left · 1.25 done", "above usual ~1 PH"). A usual day is the same figure
  everywhere (Today, Plan, Plan for: "~1 PH"). The folded line says how many of each are
  waiting, and an empty ring shows no dot.
- **Focus filter**: after "Show All" the note reads "All groups · Back to Work", so the
  Focus's filter is one tap away again.
- **Upcoming** doesn't repeat its day headings on every line (only a time shows), on iPhone,
  Mac and the watch. Its count is what's due by today on the watch too, as on iPhone.
- **Largest text sizes**: a task's small line goes on in a second line instead of drawing
  icons over each other; All Tasks' chips and section titles wrap instead of ending in "…".
- **Focus timer** says "Round 2" or "Break" instead of "Focus" a second time; the watch shows
  when the phase ends. **Stand**: the "Did: …" chip sits above the first field, out of the
  keyboard bar's way, and every chosen Power Hours chip looks the same.
- **iPad and Mac**: the bottom bar sits on a frosted fade, so no task reads through it; the
  details column wraps its chips, shows priority once and has clear glass action circles;
  yellow text is the deeper amber in light mode; Mac Focus keeps Start Without a Task in view.
- **Widgets**: tomorrow's lines in the evening are worded from today, medium says "+2 more"
  and "1 overdue", a finished day shows a check instead of 0, and the small List widget lists
  tasks rather than their subtasks.

## New in 1.13: Theo follows your Focus, the watch face keeps up, sync tells the truth

- **Focus filter**: Settings → Focus → a Focus (Work, say) → Add Filter → Theo → pick groups
  (on the Mac: System Settings → Focus). While that Focus is on, Today, Plan, the widgets, the
  Mac menu bar panel, the counts beside Today and on the app icon, and "What's left today"
  show only those groups (with their subgroups). With "Only Their Reminders" (on by default)
  only their reminders come through. A small "Focus: Work · Show All" note on Today and Plan
  brings everything back (on the widgets too) until the Focus changes; it then reads "All
  groups · Back to Work" to filter again. Tasks typed on Today, Plan or the Mac's menu bar
  panel during such a Focus go into its first group, so they stay in view.
- **The watch face keeps up with the iPhone**: what you change on the iPhone shows on Theo's
  complications within moments instead of waiting for iCloud (needs a Theo complication on
  the current face). Something just checked off on the watch never comes back from an older
  picture.
- **From the wrist to the phone**: with a task's details open on the watch, the iPhone offers
  Theo in its App Switcher and opens that task.
- **A new device**: while iCloud is still bringing your tasks, Today says "Bringing your tasks
  from iCloud…" (the watch: "Loading from iCloud") instead of looking empty.
- **Switching Apple Accounts**: signing out of iCloud or into another account clears the old
  account's widgets, reminders and Spotlight results. Tasks are never deleted; they stay in
  iCloud.
- **Honest sync on the watch**: the line under Today says when a change couldn't be saved (in
  red, with a short buzz), when you're signed out, or when changes aren't syncing.
- **Less work in the background**: after a change or a delivery from iCloud, task numbers,
  widgets, Spotlight, reminders and calendar entries update together in one pass, a moment
  later. The watch's background refreshes are shorter.
- **Mac**: ⌘F with the sidebar hidden brings it back with the cursor in the search field, and
  the Mac remembers whether you hid the sidebar.
- Subgroups are in the same order on every device; on the watch, "@Name" picks the same group
  as on the iPhone. Details' pills (deadline, Power Hours, priority, group) wrap instead of
  running off the edge, and Today's Power Hours figures are never cut short. The watch's
  Tomorrow page no longer repeats tomorrow's date on every line.

## New in 1.12: Today at a glance, focus on the Lock Screen, a better watch, Mac and iPad

### iPhone and iPad

- **A calmer Today**: the date, what's left and the ring sit together on one smaller card,
  so the first task starts higher on the screen. Tap the ring for the Day Review; ‹ › or a
  swipe on the card shows other days, and both arrows and the Today button are easier to hit.
  A day with nothing planned says so by name ("Nothing planned for Thursday").
- **Things waiting fold into one line**: tasks left from earlier, tasks due and appointments
  to name become "8 things waiting". Tap it to open them; it stays open for the rest of the
  day. Their buttons and the "All" filter are quieter, so colour shows where it means
  something. Yellow text (date, arrows, links, the iPad sidebar's selected page, Done) is a
  deeper amber in light mode, easy to read outdoors.
- **Details at a glance**: deadline, Power Hours, priority and group are pills right under the
  title, each one tap to change. Ongoing, Ranking and the dates are folded under More. Beside
  the list (iPad, Mac) the priority is just its pill. The Plan and Deadline chips go on in a
  second line instead of being cut off at the edge (on iPhone too).
- **iPad**: lists and the bottom bar keep a comfortable reading width. Drag text from another app onto a group,
  Today or Plan in the sidebar and each line becomes a task there.
- **Settings in four groups** (General, Reminders & Focus, Connections, Backups & Help), each
  with a one-line summary. New users get a short first tour; every other tip is in
  Settings → Backups & Help → More Tips, by topic, with a practice page for each.
- **Lists**: lines sit closer together, section names have no line under them, check circles
  and the + beside a section are easier to hit and grow with larger text. VoiceOver reads a
  task as one item (title, deadline, Power Hours, plan) with Mark as Done, Details and Show
  Subtasks as actions.
- **Plan**: the row of days and the list share one background, with no seam.
- **Day Review**: "of the plan" instead of "of the page", calmer colours.

### Focus

- **Lock Screen and Dynamic Island**: the running timer shows the time left, with Pause,
  +5 min and Done. On Apple Watch it shows in the Smart Stack.
- **Focus Timer** in Control Center, on the Lock Screen and the Action button (Control Center →
  Edit → Add a Control → Theo): it starts the timer, shows when one is running and, pressed
  again, stops it.
- **Siri**: "Start focus in Theo" and "Stop focus in Theo" ("Fokus in Theo starten" /
  "Fokus in Theo beenden").
- The banners at the end of a stretch or a break have buttons (Skip Break or Start Focus, End
  Focus), also on the watch. The timer screen uses less battery.

### Siri, Shortcuts, Spotlight, Handoff

- "Add a task to Work in Theo" ("Aufgabe zu Arbeit in Theo hinzufügen") puts it straight into
  that group; "Open Plan in Theo" or "Show History in Theo" opens a page.
- Siri answers in German on a German iPhone or Mac (the app itself stays as it is), and What's
  Left Today and Add Task show a small card with the ring and the next tasks, or the new task.
  The next tasks on What's Left Today's card have check circles: tap one to check it off.
- **Handoff**: the task or page open on the Mac shows up in the iPhone's and iPad's App
  Switcher, and the other way round in the Mac's Dock.
- Spotlight finds groups too, and a task's deadline and #tags.
- New Shortcuts actions: Plan Task (any day from today on), Get Today's Tasks, Open Group; Add
  Task has a Group field.

### Widgets

- They wear your accent colour, say "to do" like Today, and medium and large show as many
  tasks as really fit, with "+2 more on today's plan" when some don't, and "1 overdue" in
  words. The large one has the day's Power Hours as one bar. Once the day's plan is done the
  ring shows a check instead of 0.
- The check circle is easier to hit, and a tap just beside it no longer opens the task. On the
  Lock Screen, check off the next task right from the rectangular widget.
- In the evening, once today's plan is done, they list tomorrow, with deadlines still counted
  from today (one due tomorrow says "Tomorrow"). An hour before a task with a
  time, the small widget, the Lock Screen and the watch show it as next, with its time; Smart
  Stacks bring Theo up in the morning and before such tasks.
- **New**: Power Hours on the Lock Screen and watch faces; Today in extra large on iPad and Mac
  (today and tomorrow side by side); **List**, any group's open tasks ranked as on its page,
  subgroups included (the small one lists only the tasks, not their subtasks), with check-off
  (choose the group under Edit Widget); **This Week**, Power Hours planned per day against a usual day.
  On the Mac, Add to Theo in Control Center and the menu bar.

### Apple Watch

- Tasks show as soon as you raise your wrist; Add Task is the + at the top right of Today,
  Tomorrow and every group.
- **Double Tap** checks off the top task on Today (with "Done · Undo" for a moment) and marks a
  task done in its details.
- A task's details have Done and Today/Tomorrow in a bar at the bottom, a Plan section and a
  Power Hours picker. **Focus** on a task starts a timer that keeps counting with the screen
  dimmed and on the watch face, has +5 min and Done (checks the task off), taps your wrist when
  it's over, whatever page is open, and books the time on the task.
- Lists → **Tomorrow** shows tomorrow's plan. "Left from Earlier" shows the three most pressing
  tasks and folds the rest away.
- **Siri on the watch itself**: "Add to Theo", "What's left in Theo".
- Changes from iPhone and Mac arrive sooner, check-offs reach iCloud before the watch sleeps,
  and Today says "Updating…" while iCloud brings changes. Calmer in Always On.

### Mac

- Search is always at the top of the sidebar (⌘F, Return goes to the results). The sidebar is
  calmer: hold ⌘ to see each page's shortcut; Help → Keyboard Shortcuts (⌘/) lists them all.
- Your Favorites have keys too: ⌃⌘1 to ⌃⌘9 open them in the sidebar's order (groups, then
  views), from the Go menu as well.
- ⌘← / ⌘→ step through days, ⌘T comes back to today. ⌘X cuts lines (with Undo), Esc in a line
  or in the bottom bar hands the keys back to the list, and text dragged in from another app
  becomes tasks where you drop it.
- **Services → Add to Theo**: select text in any app, right-click → Services → Add to Theo, and
  Quick Add opens with it. (If it's missing: open Theo once from the Applications folder, or
  turn it on in System Settings → Keyboard → Keyboard Shortcuts → Services → Text.)
- Menus: View → Show Sidebar, Group Today By, Completed Tasks; Task → Duplicate (⌘D),
  Deadline…, Tags…, Ongoing, Pause/Resume and Stop Focus.
- The details column has one slim row of action buttons, small clear glass circles; with
  nothing selected on Today it shows tomorrow's plan under "At a Glance" (Today's card already
  says the date). Its Stand section shows only once a stand is recorded: Record Stand… is in
  the row of buttons.
- The menu bar panel pauses, resumes, skips a break or stops the focus timer; Settings → Quick
  Add → Menu Bar shows today's count beside the icon or hides it. With nothing typed in its
  field, ↓ ↑ pick one of today's lines, Return ticks it off and ⇧Return shows it in Theo. It
  takes your accent and Light / Dark setting, as Settings does, and has Settings… beside Quit.
- Quick Add is Liquid Glass. Focus, the tour and the Day Review fit a 13-inch MacBook (Focus
  keeps Start Without a Task in view at its foot), and a selected line stays readable (white
  circle and details on the highlight, a deeper amber in light mode).

### Sync

- Quitting the Mac right after typing waits a moment out of sight until iCloud has the change;
  on iPhone and iPad, changes made just before leaving (from a banner, Siri or a widget) go out
  right away.
- The status is calm and honest: no flicker while you type, "Offline" instead of "Sync problem"
  without a connection, and orange only for problems that last. iPhone and iPad show it at the
  foot of the Lists page and the sidebar (on iPhone only when there's something to say).
- Settings → iCloud Sync shows when changes last came in and went out; **Copy Sync Report**
  gives a summary (times and error codes, never tasks) to send if sync ever misbehaves.
- On a new device, Import from Notes waits until iCloud has brought your tasks, so nothing is
  imported twice. Widgets update when changes arrive in the background and once a day after
  your day starts. Groups made on two devices at once keep the same order everywhere.

### Faster

- Saving, checking off, Undo, selecting many tasks and the background work (Spotlight,
  reminders, the morning summary) no longer go through every task ever finished. Switching back
  to Theo (every click into the Mac window) no longer restarts numbering, the calendar export
  and a widget rebuild. Today doesn't recount the week while you type; Overview, a group's page,
  Details and the Plan sheet load faster.

## New in 1.11.1: calmer lists, details that zoom out of their line

- **Lines never end in "…"**: when a task's small line is full, its group, tags or days
  carried over are left out whole instead of being cut to "Ho…" or "#…" (iPhone, iPad, Mac
  and in the watch's lists; the watch's task screen shows the whole line, wrapped). A tag's
  page doesn't repeat its tag on every line.
- **Quieter chips and figures**: filter chips that are off step back (grey words, the icon in
  its colour). On All Tasks, groups and Quick Entry the figures are one line of type that goes
  on below instead of capsules scrolling off the screen; "0 done today" isn't shown.
- **Details zoom out of the line** you tapped and shrink back into it (iPhone and iPad).
- **Bottom bar**: its chips are one glass; while typing (on iPad and the Mac always), the list
  behind them fades into a frosted edge, so they read on their own and no task shows through
  or below the bar. What was understood from the words comes first.
- **Half-height sheets are frosted** (Details, Plan for, the batch sheets): the page's
  coloured buttons no longer shine through behind the sheet's own.
- **Mac details read like notes**: title, description and subtasks start at the left, without
  "Title" or "Subtask" in front of them.
- **Smaller things**: Overview tiles put their figure on a quieter second line, the day review
  says "+0,33 PH vs. a usual day" with the explanation below it, and Plan's column of suns is
  calmer. The day card shortens a long date ("Wed, Dec 16") beside the Today pill, the
  deadline chart says "Today" in full, and appointments seen several times read
  "Tutoring · 3 appointments" with an "All 3" menu.

## New in 1.11: plan it as you type, a calmer Today

- **Plan words**: "plan Monday", "plan for Friday", "plan auf morgen", "Montag einplanen" or
  "für Freitag planen" typed with a task put it on that day's plan (also in a list line, on the
  Mac, with Siri and on the watch). "bis Freitag", "until Friday", "by Friday", "due Friday",
  "deadline Friday" or "fällig am Freitag" make Friday its deadline. Both work together ("plan
  Montag, bis Freitag"), and "plan Monday 9am" plans Monday with a 9:00 deadline.
- **A day alone asks**: "Call mom Monday" shows **Deadline | Plan** next to the date in the
  bottom bar; one tap decides. The deadline chip's menu also offers "Plan for That Day
  Instead", the plan chip's menu "Make It the Deadline".
- **Today's card says it once**: the ring holds the count of what's done, so the line under
  "12 to do" only adds what's new (things done beyond the plan). The Power Hours line keeps its
  words to one line: what's left and done on the left, a usual day on the right (under the bar
  when they don't fit beside it).
- **One card instead of three banners**: unfinished from earlier, due by today and
  appointments to name sit in one card as a short list, their buttons lined up on the right.

## New in 1.10: smoother and quicker, on iPhone and Apple Watch most of all

- **Faster everywhere**: lists, Plan, History, Overview and the sidebar no longer read the
  whole history again for their totals; sorting, row lookups and the work after each save
  (numbers, reminders, widgets, Spotlight, calendar export) do far less. The daily backup is
  written in the background, and the calendar export looks only in Theo's calendar after the
  first pass.
- **Plan swipes (iPhone, iPad)**: swipe a planned task right for the next day, left to take it
  off the plan; swipe a suggestion right to put it on the day, left for the day after. Plan's
  search waits for a pause in typing, and days a week or more away show their date.
- **Typing in lines**: Return keeps the keyboard up while it moves to the new line; "!!" or
  "#tag" typed into a line counts before the new line is placed; ⓘ, Choose Date… or Tags… on a
  new empty line no longer deletes it; ⌫ on an emptied task keeps its subtasks; ticking off the
  line being typed in ends typing. With a tag or priority filter on Today, a new line gets that
  tag or priority (so it doesn't vanish). A past day takes no new lines. On iPhone, tapping a
  finished task opens its details.
- **Move Open to Tomorrow**: Today's ⋯ menu moves whatever the day's plan still has open to
  the next day in one tap, with Undo.
- **Bottom bar**: Return in the middle of the text adds the task, and pasting text that ends in
  a line break no longer adds it straight away. Undo after adding puts the words back in the
  bar, to fix and add again.
- **Undo**: removing the deadline of a repeating task offers Undo (the repeat ended silently
  before); undoing "Do Today" or "Plan…" also takes the day out of the plan history (History
  and the Day Review counted it as planned); Theo's own upkeep (IDs, a widget's check-off, the
  new day's cleanup) is no longer undone by ⌘Z or a shake. The Undo toast shows in sheets on
  iPhone too.
- **Safer data**: the new day's cleanup keeps deleted tasks with a description, a deadline or
  subtasks in Recently Deleted for 30 days (blank ones went at once), and never touches the
  line being typed in. Marking a task and its repeating subtask done together no longer ticks
  off the subtask's next time. Lines sharing a place get room locally instead of renumbering
  the whole group. Two devices that filed the same appointment merge on the next sync.
- **Focus**: noting a stand keeps Focus open, and today's totals count the running session.
- **Matrix**: picking a dot and tapping the grid lets the dot go instead of moving it.
- **Today**: the tag chips keep their order when a task is ticked off.
- **Apple Watch**: Today reads only open tasks and the last two weeks and works out its rows
  once per redraw; a wrist raise no longer rebuilds the complications, and a background
  refresh updates them as soon as iCloud has brought the changes in. "Off Plan" and "Undo" after adding are separate buttons (one tap fired
  both). Swipe Done buzzes right away; a tap's delayed tick checks the task still exists. Tasks
  from earlier days swipe to Tomorrow, Details has Off Plan, and the accent colour follows a
  change from the iPhone without a restart. A tap on a complication opens Today.

## New in 1.9: where a subtask sits, Power Hours on every new task

- **Where a subtask sits**: a subtask planned without its task shows "↳ Task" under its title,
  on Today, in Plan and in the other lists. Tap (or click) that line and its place fades in:
  its group, the tasks above it, the lines beside it and its own subtasks, the subtask itself
  marked, a sun on what's planned for today, finished lines ticked. Tap anywhere and it fades
  out again.
- **0,25 PH on every new task**: new subtasks get the default Power Hours too, also under a
  task with Power Hours of its own (they used to start without). As before, a task's own
  Power Hours count until its subtasks have some; then the subtasks are the plan. Import from
  Notes does the same for every open line. A group set to "No estimate" still gives its new
  tasks none.

## New in 1.8: other days on Today, tasks with a time in your calendar

- **Yesterday and tomorrow on Today**: ‹ and › next to the date (or a sideways swipe on the
  day's card) step to the day before or after, in the same layout. A past day shows what got
  done and what its plan left open; a coming day shows what's planned for it, and the bottom bar
  plans new tasks for it. A tap on the date picks any day; "Today" leads back, and a new day
  always starts on today.
- **Appointments count in lessons**: an appointment assigned from the calendar counts 50 minutes
  as 1 PH, so a double lesson of 100 minutes is 2 PH instead of 1,67, a single one of 45 to 60
  minutes 1 PH, and other lengths in proportion to the half hour. Tasks assigned before are
  recounted once, unless their Power Hours were changed by hand.

- **Add Tasks with a Time** (Settings → Connections → Calendar): every task with a date and a
  time becomes an appointment in the calendar you pick, listed by account (iCloud, a Google
  address, Exchange, …). It lasts as long as the task's Power Hours (an hour each, 30 minutes
  without), carries the description and a link back to the task, and follows every change: a new
  time moves it, done adds a ✓, deleting the task or its time removes it. It has no alert of its
  own, so only Theo's reminder rings.
- **Google Calendar**: add the Google account to the device once (iPhone/iPad: Settings → Apps →
  Calendar → Calendar Accounts → Add Account → Google; Mac: System Settings → Internet
  Accounts → Google, with Calendars on). Its calendars then show up in the list, and Google
  shows Theo's appointments on the web and on every device.
- **One device adds them**, so nothing shows twice. Turning it on on another device hands it
  over, and that one takes over the appointments already there. An appointment moved or
  deleted in the calendar stays that way until the task changes.
- Theo's own appointments are left out of "Ask About Appointments".
- **1.8.1, Thalia 1.12**: Theo is Thalia's only source of Power Hours. The group editor says that
  without a Thalia category, Thalia matches the group by its name; a chosen category still wins.

## New in 1.7: tutoring hours, reminders at any distance, calmer lists

- **WITL (work-induced tutoring lessons)**: write "0,5 witl" instead of "0,5ph" for work done
  during tutoring. It counts like any Power Hours; the totals also list it on its own, the rest
  are focus hours: Today's header ("1,5 done (0,5 WITL)"), the Day Review (focus hours and WITL,
  a pink part on each bar), its groups and the CSV ("Of It WITL"). A task's menu → Estimate →
  WITL, the switch in its details, or the PH chip in the bottom bar change it.
- **Reminders at any distance**: in a task's details → Reminders → Custom, type or step an
  amount, pick Minutes, Hours, Days or Weeks and tap Add ("3 days before", "2 weeks before").
- **Opening Theo from a reminder no longer crashes.**
- **Calmer lists**: tapping from line to line opens and closes them in one smooth step; a task
  dropped between two equal ones stays there (and says so when its deadline won't let it);
  priority, deadline and plan changes, deletes, Undo and new tasks glide into place instead of
  jumping, and the list follows the line being typed in. On the Mac, ⌥⌘↑/↓ move a task one
  place in the list as shown.

## New in 1.6: calendar, quicker stands, planning with the whole task

- **Appointments become Power Hours**: Settings → Connections → Ask About Appointments. Theo reads
  the calendars on the device (Google, iCloud or Exchange, as added in the system's settings)
  and asks what each finished appointment was: work for a group, or not work. One answer can go
  to all alike ("All 4 Tutoring…"), and "Always" remembers it, so the next ones are assigned on
  their own. Work becomes a finished task on its day, with its length as Power Hours and its
  description as notes; every answer has Undo. Answers and rules are the same on every device.
- **A stand in seconds**: swipe right → Stand (⌥⌘S on the Mac, also in the quick actions). The
  cursor waits in the first field, "Did what was open" takes over last time's open point, Power
  Hours are one tap and start with the focus time since the last stand; Save sits above the
  keyboard and ⌘Return saves.
- **Planning with the whole task**: in Plan, a line's list button (≡ 3 ›) opens all its
  subtasks, each with its own circle; sections have clear headings, "Add to today" marks where
  picking starts. Today, Tomorrow and Plan… are at the top of every task's menu; Plan… (also in
  the quick actions, ⌥⌘K on the Mac) shows the next two weeks with what each day holds already.

## New in 1.5: a new look

- **Today at a glance**: the day sits on a card washed in your accent colour, with how much is
  left in big rounded figures, a larger ring (a check once everything's done) and the day's Power
  Hours as one bar against a usual day. Confetti when the last planned task gets done.
- **Checking off feels good**: the check draws itself in one stroke and a small burst of sparks
  goes off around it, on the iPhone, iPad, Mac and watch. Due today and overdue stand out as small
  pills on a task's line.
- **Focus like a stopwatch**: a dial with minute ticks and a glowing ring, the time in large
  figures with when the phase ends, one big Pause / Go On button between Stop and +5 min, and a
  soft wash of colour that rises as the phase runs.
- **Lists on the iPhone**: Theo's own pages are cards with their counts, two by two, like the
  smart lists in Reminders. Section headers on Today carry their group's icon on a tile.
- **Calmer sheets**: the task's details have headings with a coloured symbol each; Plan, the day
  review and the empty pages got larger titles; widgets glow faintly in Today's orange.

## New in 1.4

- **Copy and paste lines**: Copy (or ⌘C on the Mac) puts tasks out as text with their subtasks
  indented, for Notes, Mail or a message; ⌘V in a list, or a list pasted into a line, brings them
  back as tasks. Dragging tasks into another app carries their text.
- **Tag pages add with the tag**: the bottom bar on a #tag page files new tasks with that tag.
- **Mac Settings in tabs** (General, Reminders & Focus, Connections, Backups & Help); the accent
  colour changes live; ⌘] ⌘[ indent the line being edited.
- **Reminders hold**: a rebuild never leaves a gap, finishes in the background on the iPhone,
  keeps a deadline's moment when travelling and "1 day before" across clock changes.
- **Widgets and watch**: a widget check-off counts at the time it was made; open subtasks of a
  finished task move up a level; the watch keeps refreshing in the background and leaves a task's
  page when a restored backup replaced it.
- **Two devices, one list**: lines at the same place sort the same everywhere; a repeat checked
  off on two devices keeps its own steps; deleting a group with "Keep Tasks" brings finished
  subtasks along and Undo puts every line back where it was; reopening a task takes back the logs
  of its ongoing subtasks; "monatlich am 31." stays on the 31st after shorter months.
- **Smaller things**: saved views find tasks by ID; plans for later days don't count in a past
  day's review; Spotlight rebuilds its index when asked; Plan, Focus and Dynamic Type layouts fit
  larger text.

## New in 1.3

- **Nothing finished gets lost or rewritten**: deleting a group keeps what was finished in it
  (History, the review, the streak, Thalia); a finished task keeps the group and Thalia
  category it was checked off in, so moving or remapping a group later doesn't change past days;
  work across midnight isn't counted twice in Thalia.
- **Two devices agree**: a subtask added on one device while its task was moved on another goes
  back under it; a repeat checked off on two devices is kept once; restoring a backup waits for
  iCloud's first delivery. Day start, default Power Hours, new task place, focus lengths, accent
  and the tour seen are the same on every device, the watch included.
- **Honest status**: Settings and the Mac's sidebar say when changes here don't reach iCloud (and
  why: storage full, signed out), with a banner; the time keeps up. Settings → Thalia says why
  nothing is delivered on a device and when it last checked.
- **Numbers mean one thing**: "due in 7 days" is seven days, "overdue" is the same everywhere,
  the review's usual day is Today's; past days count tasks that were carried over later.
- **Repeats**: every quarter, every half year, "alle 2 Monate"; "monatlich am 15." starts on the
  15th; never in the past or on a weekend.
- **Lists like Notes**: ⌫ in an empty line removes it, ↑ ↓ move between lines, ⌘] ⌘[ indent
  while typing; Move Up/Down and Indent follow what's shown; a list pasted into a line nests;
  drafts in the bottom bar stay; new and revealed tasks scroll into view and unfold.
- **One search**: every word in any order, accents don't matter, tags, groups and IDs; subtasks
  everywhere say which task they belong to.
- **Reminders**: Settings → Reminders → "Remind on this device" (so not every device rings),
  a warning with a button when notifications are off, the task's ID, group and parent in the
  banner, and an optional morning summary (planned, due, overdue, Power Hours, all-day deadlines).
- **Mac and Plan**: Plan works with the keyboard and several selected tasks (Space plans, Return
  opens, ⌫ deletes, right-click for quick actions), ‹ › reach all fifteen days; the window stays
  where you put it, even partly off the screen; Quick Add suggests @groups and #tags; Open at
  Login; the shortcut list and Settings say when Quick Add's key is taken by another app; the
  main window comes back even when only Settings is open. The iPhone's Plan shows the usual-day bar.
- **Focus timer**: opened without a task it offers today's top tasks; a running one can get a task;
  the ring keeps its progress after a pause; "Break's over" also while the phone stays locked; on
  the Mac the time left shows in the menu bar and on every page.
- **Watch**: Today in the iPhone's order, with the Power Hours left and "Left from Earlier" (one
  tap plans it); subgroups indented in Lists and their tasks on the group's page.
- **Widgets, Siri, Spotlight**: check a task off from the widget; Shortcuts and Siri complete,
  plan or open a single task, also in German ("Aufgabe zu Theo hinzufügen"); Spotlight finds
  open tasks. The large widget's "+N more" leaves folded subtasks out.
- **Smaller things**: group editor asks before applying its values (with Undo, subgroups
  included); Import from Notes skips what's already there and has Undo; backups kept in steps
  (two years); development builds keep their own data; faster taps and pages.

## New in 1.2

- **Task IDs**: every task has one, T-1, T-2, …; in a group it shows the group's own instead
  (SL-3 for the third task of Stammloop; the letters are set in the group editor). Older tasks
  got theirs in the order they were made. Search finds a task by its ID; a subtask on Today
  shows the ID, name and group of its task; Thalia gets the group and ID with every task.
- **A task with its subtasks in one go**: in the bottom bar, type the task and tap **Subtasks**
  (on the Mac's Quick Add panel: Tab). Return starts the next subtask, Return on an empty one
  adds everything.
- **Stand**: stopping before a task is done? Touch and hold (right-click) → **Record Stand…**,
  or **Stand** in the focus timer: what you worked on, what's still open, Power Hours done and
  still open. Power Hours done split the finished part off as a task of its own, checked off now
  (it counts today, in the day review and in Thalia); the task stays open with what's left. A
  **STAND** button on the task shows where you left off; **Stand Overview** (Today's or a
  group's ⋯) lists every task with a stand; the day review lists the day's stands.
- **Reminders by typing**: "erinnere mich 30 min vorher", "remind me", "mit Erinnerung" with a
  date sets the reminder (a bell chip shows it; with only a day it comes at 9:00). Dates read
  better: "15. Dezember um 10", "Dec 15 at 3pm", "um 3" is 15:00, "halb 8", "heute Abend"
  (19:00), "heute Nacht", "morgen bis 17 Uhr", "Freitag Mittag". "Log in tomorrow" keeps
  "Log in". `@gar` files where the first suggestion says; lists indented with 4 spaces nest
  right when pasted or imported.
- **Day review = the day's close**: what got done by group, each with its Power Hours; finished
  subtasks under their task (shown unchecked when it's still open), IDs on every line.
- **Thalia**: a device that iCloud hasn't brought up to date can no longer replace a complete
  day (day files carry the time of the newest change behind them, not the time of writing);
  once after this update every device sends all its days again; Settings → Thalia → **Alles neu
  an Thalia senden** does it by hand. Subtasks no longer take the Power Hours of the line above.
- **Numbers that agree**: Power Hours, subtask badges and project rings count the whole group
  everywhere (Plan, Overview, History, review, menu bar, Siri, watch); new subtasks under a task
  with its own Power Hours start at 0; the day starts at 4:00 also when the clocks change;
  Today's "All done" counts the plan only.
- **Smaller fixes**: Return on a subtask adds the next one right below it; Move to Top/Bottom
  keeps a subtask in its task; quick deadline buttons keep the time; Siri and the watch plan new
  tasks like the bottom bar; the watch refreshes in the background and says when it last
  synced; Mac: Do Today is ⌥⌘J, right-click in a line being typed shows the text menu, CSV
  export saves.

## New in 1.1: Theo tells Thalia what got done

- Every finished task and its Power Hours go to Thalia (Binisoft's planner for weekly plans and
  yearly goals) on the same device, through the shared App Group: iPhone, iPad and Mac, never the
  watch, never the demo data. Tasks finished on another device count too (the files are built
  from the synced store).
- Each group picks its **Thalia-Kategorie** in the group editor (subgroups without their own take
  their group's); everything from that group counts there in Thalia.
- Settings → **Thalia**: "An Thalia liefern" (on by default, the same on every device) and when
  this device last wrote. Format and rules: `docs/thalia-exchange.md`.

## New in v9

### Smoother

- **Adding between tasks**: a new line makes room for itself in one smooth movement. The tasks above stay where they are and the ones below glide down; on iPhone the keyboard comes up once the gap has opened. A new line you leave empty closes up the same way. While you drag the + the insert line glides from gap to gap, with a light tick at each one.
- **Subtask progress is a ring**: a line with subtasks shows a small ring next to "2/5" that fills as they get done (it was a thin bar that looked like a divider). Projects show the same ring in their heading, and around their icon on the project's page.
- **One way of moving**: lines, sections, panels, toasts and pickers all move with the same soft springs; things fade and slide in instead of popping up; numbers roll to their new value; symbols morph into each other. Ticking a task off fills its circle with a little spring, on iPhone, Mac and Watch. With Reduce Motion on (Settings → Accessibility → Motion) Theo cross-fades instead.
- **Light taps** on iPhone and Watch where they mean something: finishing a task, picking a value, letting go of a drag.

### Calmer and clearer

- **Colour means one thing, everywhere**: Today orange, Tomorrow and anything planned indigo, deadlines blue, Power Hours teal, done green, delete red. A deadline that has passed is a calm orange on every page and device (it was red in places). On a task line the group's colour sits on its icon and tags are grey, so the titles stand out.
- **Your accent everywhere**: the accent chosen in Settings is now used in every place (some still showed Notes Yellow).
- **Today**: the header reads as one piece (a ring with a rolling count, the Power Hours line aligned with its icon), and the filter chips scroll edge to edge.
- **Sidebar and Settings**: icons on coloured tiles like Apple's Settings app, counts that roll.
- **Overview, History, Day Review**: tiles with big rounded numbers, like Reminders.
- **Plan**: the selected day glides along the day strip, the usual-day bar grows smoothly, and on the Mac a dragged task lifts off as a small card.
- **Matrix**: dots glide to their cell; the bubbles that count several tasks are readable in light and dark mode.
- **Details and quick actions**: the icons sit in one aligned column, coloured by meaning; the round quick actions press in like buttons; menus use the same words and symbols everywhere ("Reopen", "Off Plan").
- **Bottom bar and Mac Quick Add**: chips resize smoothly, @ and # suggestions rise out of the field, the hold-and-slide arc fans out with a tick per step.
- **Tour**: steps blur into place and "Step 6 of 31" rolls.
- **Watch**: today's progress as a ring, round coloured list icons like the watch's own Settings.
- **Widgets**: the same colours, and rounded numbers that roll when the widget updates.

## New in v8

### Today at a glance

- **Widgets**: Today on the Home Screen. Small shows the count still to do in a ring that fills as the day gets done, the Power Hours left and the next task; medium and large as many tasks as fit, large with the day's numbers. On the Lock Screen there's a ring, the next task, and a line above the clock ("3 to do · 2,5 PH left"). Also on the Mac desktop and as Apple Watch complications, corners included. Tasks are ranked like Today, with priority marks, the group's colour and the deadline (orange when overdue or due today). What earlier days left open or is due without a plan follows under "Not on today's plan". Tap a task to open it, anywhere else for Today. At your day start they switch to the new day by themselves. Tap the circle in front of a task to check it off. Open Theo once after updating so the widgets have something to show.
  - To add one on iPhone or iPad: touch and hold the Home Screen → Edit → Add Widget → Theo. On the Mac: right-click the desktop → Edit Widgets → Theo.
- **Control Center → Add to Theo** (iPhone and iPad; also on the Lock Screen and the Action button; since 1.12 on the Mac in Control Center or the menu bar): opens Theo with the cursor in the bottom bar. Control Center → Edit → Add a Control → Theo.
- **Links**: `theo://today`, `theo://task/<id>` and `theo://quick-entry` open Theo, e.g. from a Shortcuts "Open URL" action. Since 1.12 also `theo://plan`, `upcoming`, `priority`, `matrix`, `overview`, `alltasks`, `history`, `quick`, `trash`, `focus`, `group/<id>`, `view/<id>`, `tag/<name>` and, on the Mac, `theo://quick-add` (the Quick Add panel).

### Typing and planning

- **@ and # suggestions**: typing `@` or `#` in the bottom bar offers matching groups (with their path, switched-off ones dimmed) or tags (with how many open tasks use them); tap one to put it in. `@Work/Admin` files into the subgroup Admin inside Work, a unique name alone (`@Admin`) still works, and case and accents don't matter (`@buro` finds Büro). On the Mac, ↓ ↑ choose, Tab or Return take one, Esc hides them.
- **Plan side by side** (Mac, and a wide iPad): when the window is wide enough, Plan shows two panes. Suggestions and Browse All Tasks stay on the left; the right has the day strip and "Planned for <day>", with a bar comparing the day's Power Hours with a usual day (orange when it's clearly more). Drag a task from the left onto the plan to put it on that day, or onto a day in the strip to plan it for that day. Drag a planned task back to the left to take it off. Every drop has Undo. The circle, double-click, right-click menu and Quick Edit work as before, and a narrow window shows the one list as before.
- **Drag to the sidebar** (Mac and iPad): drag a task, or several selected ones, onto a group or subgroup in the sidebar to move it there (with its subtasks, taking on the group's traits), onto Quick Entry to file it there, onto Today to plan it for today, or onto Plan for tomorrow. The row lights up while you hover, and the toast offers Undo. Dragging within the list still reorders.

### On the Mac

- **Quick Add from any app**: ⌃⌥⌘N opens a small floating panel in front of whatever you're working in; Theo stays in the background (it works with Theo's window closed too). Type the task as in the bottom bar (“Report bis Freitag !! #work”); the line underneath shows what Theo understood. Return adds it and closes the panel, ⇧Return adds it and keeps the panel open for the next one, Esc closes it, and a click elsewhere puts it away with your text kept. Paste several lines for one task per line. Settings → Quick Add changes the key (⌃⌥⌘T or ⇧⌘Space), turns it off, or makes it open Theo's window with the cursor in the bottom bar instead. No extra permission needed. Right-click Theo's Dock icon for New Task (in Theo's window) and Today.
- **Text size everywhere**: Settings → Appearance → Text Size and ⌘+ / ⌘− / ⌘0 now size all of Theo's text, not just the lists: page headers, Plan and its day strip, Overview, Day Review, History, All Tasks and its filters, the details column and sheets, the group editor, the quick actions, toasts, the Matrix, the focus timer, Settings, the menu bar panel and the Quick Add panel. On iPhone and iPad, sheets and toasts now follow Settings → Text Size too (System keeps following Dynamic Type).

## New in v7

### Every morning

- **Nothing slips overnight.** When something you planned stays open, Today shows "↪ 3 unfinished from earlier" at the top with **Bring Over**, and "2 due by today, not planned" with **Add** (both with Undo). Tap the hint itself to open Plan; × hides it until tomorrow (on that device). The header no longer says "All done" while earlier tasks wait: it reads "All planned done · 3 left from earlier".
- **An honest header**: "3,5 PH left · 1 done · usually ~3 PH". "Usually" is your average over the last 7 days that had something done (it appears once there are two such days). When today holds about a third more than that, the line turns orange ("more than a usual day") and a tap opens Plan.
- **Swipe left → Today** on any list (orange). On a task that's already on today the same button says **Tomorrow** (indigo). On the Mac: two fingers, or ⌥⌘J.
- **Plan with all the tools**: touch and hold (iPhone) or right-click (Mac) any task in Plan for the full menu, including Quick Edit and Details. On iPhone a tap still plans or unplans; on the Mac a click shows the task in the details column, and its circle (or a double-click) plans it. Every plan and unplan has Undo. A planned task with subtasks shows once ("2 of 3 subtasks open · Σ 1,5 PH"); a subtask planned alone says "in: <parent>". Planning tomorrow offers "Still open today" with Add All; later days fold what's already planned into "Already planned earlier". An indigo sun marks today's plan, an indigo calendar check other days; the day strip shows "5 PH" and a red dot on days with something due.

### Capture

- **Dates the way you say them, in German and English**: `morgen 9 Uhr`, `übermorgen`, `bis Freitag`, `bis Fr`, `nächsten Freitag`, `nächste Woche`, `am Wochenende`, `Monatsende`, `in 3 Tagen`, `in zwei Wochen`, `am 15.12.`, `bis zum 15.01.`, `14 Uhr`, `um 9`, `14:30`, `Mi 15 Uhr`, `heute Abend um 8`, `tomorrow 5pm`, `next monday`. Words like `bis`, `am` and `um` leave the title with the date.
  - Dates count from Theo's day, not midnight: `morgen` typed at 01:30 is the day after the one you're still in.
  - **A time alone that has already passed means tomorrow**: `um 9` typed at 10:00 is due tomorrow at 9:00 (`heute um 9` keeps today).
  - Not a date, on purpose: `Morgen` as a noun (`am Morgen`, `guten Morgen`, `Morgenroutine`), `ab Montag`, `Fr. Müller`, `1.5 Liter`, and a bare `09.09` that is in the past or more than 6 months away (write `am 09.09` to mean it).
  - The date chip shows the words it took (`bis Freitag → Fri 20 Nov`). The small × next to it, or Date → No Deadline, puts them back into the title; Repeat → Don't Repeat does the same for a typed repeat.
  - New repeats: `jeden Montag` / `every Monday` (weekly, starting the next Monday), `alle 2 Wochen`, `every other week`, `zweiwöchentlich`, `every 3 weeks`, and `jeden Morgen` / `every evening` (daily). Every Repeat menu offers Every 2 Weeks.
- **Siri, Shortcuts, Spotlight and the Action button** (iPhone and Mac, English phrases, working once the new version has been opened once):
  - "Add a task to Theo" (also "New Theo task", "Add to Theo"): Siri asks for the task and answers e.g. "Added “Call Anna” to Quick Entry · due tomorrow 17:00". It understands the same marks as the bottom bar (`!!`, dates, `#tag`, `@Group`, `0,5PH`, repeats, `∞`). The task lands in Quick Entry or the group named with `@`, and goes on today's plan only when the Shortcuts action's **Plan for Today** switch is on.
  - "What's left in Theo" (also "Theo today"): "5 open today · 2,5 PH left · next: Send the offer".
  - "Quick entry in Theo" opens Theo with the cursor in the bottom bar.
  - Action button: Settings → Action Button → Shortcut → Theo → Quick Entry (or Add Task).
  - Mac Spotlight: ⌘Space, type "Add Task", type the task, Return. Theo doesn't need to be in front.
  - Share sheet: make a one-step shortcut with Theo's Add Task and switch on "Show in Share Sheet". With several lines of text, the first becomes the task and the rest its description.
- **Quick Add from any app (Mac)**: ⌃⌥⌘N from any app; since v8 it opens a small floating panel and Theo stays in the background (see New in v8). Settings → Quick Add changes the key (⌃⌥⌘T or ⇧⌘Space), turns it off, or makes it bring Theo's window forward with the cursor in the bottom bar instead; no extra permission needed. Right-click Theo's Dock icon for New Task (in Theo's window) and Today.
- **The add confirmation tells you what Theo understood**: "Added to Work · due Friday · !! · 0,5 PH · ↻ Every Week", with **Show** to jump to the task. On Today, a task due on a later day adds "· on today" and offers **Off Plan**.

### Finding and changing

- **⌘F searches every task** from any page on the Mac and iPad (the "Search all tasks" field in the toolbar; the Search tab on iPhone). Open matches come first, ranked; finished ones fold away behind "Show N finished"; logs of ongoing tasks stay out.
- **Details: a Plan row** right under the title: Today (orange), Tomorrow, Next Week, Pick… (any day) and Off Plan, each with Undo. Below it, "Planned since Mon (3 days)". The old Planned switch and its date are gone. Priority (! !! !!!) stays near the top; importance 1–10 and the matrix fold into **Ranking**; Repeat & Reminders sit right under Deadline. Switching on a deadline's **Time** picks the next full hour today, or 9:00 on another day, so the reminder can still come. Subtasks typed in details understand PH, `∞`, repeats and dates. The text field is called **Description**.
- **Quick Edit panel**: fits the iPhone (two rows of four round buttons). On a task already on today, the sun says **Off Plan**. Deadline chips are blue (the deadline colour), selected chips use dark text on bright fills like Notes Yellow. On the Mac, a selected task's details column starts with round Done, Subtask, Ongoing, Focus and Delete buttons.
- **Select many on iPhone**: **Select** on Today's toolbar (⋯ → Select Tasks on other pages), then Select All / None or the Select menu (Overdue, Due Today, Unfinished from Earlier, Not Planned). The bar has labelled buttons in the panel's colours: Done, Today, Tomorrow, Deadline, PH, Move, Priority, Delete.
- **Keyboard on the Mac**: Esc finishes editing a line and keeps it selected. After Done, Delete, Tomorrow or Move the selection moves on to the next line instead of staying on a task you can't see. → unfolds and ← folds a task's subtasks (← on a subtask jumps to its parent). ⌘I opens the details column. ⌘N stays in the bottom bar of Plan, Upcoming and Priority. While you type, ⌘⌫ deletes text (since 1.24 the Task menu's other keys act on the line you're typing in). The legend under the sidebar now lists Return, Esc, ⌫, ← / →, ⌘F and the Quick Add key too.
- **Tag pages** list every open task with the tag (plus those done today), by group, with ⋯ → Plan All for Today and Save as View. Upcoming and Priority are ranked. A past day in History shows what got done first, by group with Σ PH, then a folded "N still open at day's end"; the History list reads "N done · X PH".
- **Overview and Matrix**: tiles read "PH left" and "done in 7 days" (which opens History), and every card opens its list; on iPhone it opens inside the Overview tab, and Back returns there. The Ongoing card lists the routines left alone longest first ("last yesterday", orange after a week). On the Mac, pointing at a Matrix dot shows its name, and a click shows it in the details column; on iPhone a second tap on a dot opens it.

### Reminders and repeats

- **Banner buttons**: Done, Snooze 10 Min, Snooze 1 Hour, Move to Tomorrow; "Still open" nudges after the time offer Done, Move to Tomorrow and Move to Next Week (on the Mac under the banner's Options). Move to Tomorrow and Move to Next Week (next Monday) move the deadline (same time) and plan the task for that day.
- **Finished means quiet**: finishing or deleting a task on any device removes its waiting reminders, snoozes and banners (on the other device once it has synced). Tasks in switched-off groups don't remind. Snoozing again replaces the earlier snooze. Clicking a banner on the Mac opens the main window on that task.
- **App icon badge** (Settings → App icon badge → Open today, off by default): the number of open tasks on Today, on the iPhone icon and the Mac Dock icon. On iPhone it asks for notification permission.
- **Repeats keep their rhythm**: see "Works differently now" below.

### Safety

- If Theo can't open your tasks, a red banner says so (instead of an empty app that forgets everything) and backups pause. If it can't reach iCloud, an orange "Not syncing with your other devices" banner shows. A failed save shows "Couldn't save: …".
- Backups also run when you switch back to Theo on the Mac and when a new day starts; an empty copy never pushes good backups out; "Last backup" turns orange after two days. The Mac saves on quit.
- More Undo: Delete Group → Keep Tasks, Move to… (it also takes back what the new group's traits added), Complete All, every plan change. Restoring from Recently Deleted brings back the subtasks deleted with a task.

### Works differently now

- **Repeats**: checking off an overdue repeating task brings it back **tomorrow** at the earliest (a daily task due 3 days ago is next due tomorrow; a weekly one keeps its weekday). Monthly and yearly repeats keep their day (31 Jan → 28 Feb → 31 Mar; 29 Feb comes back in leap years). A repeat added without a date starts today (repeating tasks that have no date get today's date once, when v7 first starts). The next copy gets fresh, unchecked subtasks. Unchecking a task you just checked off takes the next copy back (if nobody changed it) and reopens the subtasks the check closed.
- **Ongoing tasks** with a repeat and a deadline move to the next date when checked off and land on that day's plan. Their logs go to the end of the group.
- **"Not Today" is now "Tomorrow"** everywhere (swipes, menus, the panel, the Watch); ⌥⌘L is "Plan for Tomorrow". **Subprojects are Subgroups** ("New Subgroup…").
- **Dragging on Today (Ranked)** only changes a task's rank ("Moved up · importance 7", with Undo); it never moves a task into another group.
- **Complete All** on a heading finishes only what it shows ("Complete 3 Shown"); a group page's "Complete All Open" leaves ongoing routines alone. Both have Undo, and so does checking off a single task when it does more than tick that line (closes subtasks, files the next repeat, logs an ongoing task).
- **Today's toolbar**: Focus and Select on iPhone, Focus on the Mac. New Group moved into ⋯ (with Settings… on iPhone). Today's own search field is gone (⌘F on Mac and iPad, the Search tab on iPhone).
- **The carried-over badge** counts the days since a task was first planned (not since it was created), so it starts fresh with this version.
- ⌘↩ no longer adds from the composer (Return does); it marks the selected task done. The Mac menu bar puts a typed task on today's plan only when it has no date, today's or an earlier one.
- Lines typed straight into a list understand `0,5PH`, `∞`, `laufend` and ` // description`, and `!!` raises the importance too. Duplicate copies subtasks, the repeat, reminders and Power Hours.

## What's extra

- **Natural-language entry**: `Call mom tomorrow 5pm !! #family @home` sets a deadline, priority, tag and group, in English or German (`Mama anrufen morgen 17 Uhr`). Live chips show what Theo understood; tap a chip to undo that part. Typing `@` or `#` offers your groups and tags; `@Work/Admin` files into a subgroup.
- **One-tap composer**: buttons above the entry bar set priority (tap to raise, hold to pick), deadline and group. Start a line with `- ` to add it as a subtask of the task you just added. Pasting an indented list keeps the nesting (ticked lines like `- [x]` are skipped and the open lines under them come in a level higher, headings and lines that are only a date stay out, and the chips show only what applies to every line). Every add can be undone from the confirmation line.
- **Subtasks**: Add Subtask from the menu, the keyboard bar or the details sheet. Return creates the next line, and Return on an empty subtask steps back out (like Notes). Tab / Shift-Tab indent and outdent. Parents show a `2/5` badge that folds their subtasks away.
- **Priority in one tap**: a `! !! !!!` row in the context menu and the Quick Edit panel, the keyboard-bar button, `!!` typed at the end of a line, or ⌥⌘1–3 / ⌥⌘P on the Mac.
- **Power Hours**: estimate tasks in PH (1 PH = 50 focused minutes): type `0,5ph`, tap the PH chip (0,25 · 0,5 · 0,75 · 1 · 2 · custom), or use the menu. Today shows what's left and what's done, headings show what's open, History shows what got done. A parent's estimate only counts when its subtasks have none.
- **Focus timer**: start focus on a task: one Power Hour of focus (50 min, adjustable), then a break. The time is booked on the task (on that day's log for an ongoing task you check off meanwhile), the timer survives app restarts, notifies when a phase ends and moves on to the break by itself.
- **Reminders & repeats**: tasks with a time notify you (at the time by default). Add earlier reminders, custom offsets and follow-ups after the time, and repeats (daily, weekdays, weekly, every 2 weeks, monthly, yearly, every N days; typed as `daily`, `weekly`, `täglich`, `jeden Montag`, `alle 2 Wochen` …). Checking off a repeating task schedules the next one. Banners offer Done, Snooze 10 Min, Snooze 1 Hour and Move to Tomorrow.
- **Plan your days**: Today only shows what you planned for it. The Plan tab picks tasks for any of the next 14 days, suggesting unfinished tasks from earlier days, tasks due by then and the most important ones first, with Power Hours per day. Leftovers and unplanned deadlines also wait at the top of Today (Bring Over / Add).
- **Ranked everywhere**: every list is ordered by importance (10 levels) and urgency (days until the deadline, today → 14 days, or none). Drag the grid handle in the entry bar onto the full-screen grid and it snaps to a day and an importance level; Place in Matrix… does the same for existing tasks. `!` / `!!` / `!!!` are a coarse view of importance. Dragging a task to a new spot raises or lowers its importance so it stays there. Overdue tasks rise to the top with a calm "was due yesterday" and a quick menu to move the date.
- **Hold and point**: hold the send button and the Power Hours (0,1 … 4, or custom) fan out on an arc above it, always above the keyboard; slide toward one and let go. The ! chip does the same for importance 1–10.
- **Drop a task in between**: drag the + up between two tasks (no hold needed; a ghost follows the finger). The new line lands right there and ranks between its neighbours without inventing a deadline; right under a task with subtasks it becomes the first subtask.
- **Default Power Hours**: every new task starts with 0,25 PH (Settings → Tasks; remove it per task any time).
- **Groups pass things on**: a group can give its tasks an importance, Power Hours, tags and a deadline N days out; subgroups inherit them unless they set their own. New tasks take them where nothing was typed. A task moved in keeps its own values and shows a **Suggested** chip (Apply All, one part, or Keep Mine). A group page's header says what new tasks get ("New tasks get 1 PH · #work"); tap it to edit.
- **Switch groups off**: a group or subgroup that's off keeps its tasks out of Today, Plan, Upcoming, Priority, the Matrix, the menu bar, reminders and the watch. Tap a subgroup on its parent's page, swipe a group in the sidebar, or use the group editor. A saved view that names a group still shows it; its switched-off subgroups stay hidden unless ticked.
- **Day review**: tap the ring on Today (⌘9 on the Mac), or open a day in History: Power Hours worked and what they went into, a comparison with the 7/14/30 days before (weekday names, or a date every 7 days), a quiet share of the plan done, and every finished task. Export finished tasks as CSV (this day, 7 days, 30 days, everything). Settings → Day Review → What it shows picks what's shown.
- **Ongoing tasks** (∞, "laufend"): work that never ends. Checking one off logs a finished copy for the day (it counts in History and the day review, with its Power Hours) and the task stays. Plan offers them under Ongoing; unchecking the logged copy takes it back. Give one a deadline and a repeat too, and it comes back on its own.
- **Import that starts over**: Import from Notes can replace everything (the old tasks go to Recently Deleted for 30 days, with Undo). `> lines` become notes of the task above, and `∞` marks ongoing tasks.
- **All Tasks**: every task, filtered by status, group, tag, importance, deadline, planned day, size or ongoing, grouped by group, top group, priority, deadline, tag, size or planned day, and sorted by priority and deadline, rank, deadline, Power Hours, newest or title. Ready-made views (Due This Week, Important, Quick Wins, Ongoing, Not Planned, Done) and saved ones switch in one tap. **Save as View** keeps a combination in the sidebar (synced, with its open count), and views and groups can be **favourites** at the top of the sidebar.
- **Overview** (under Lists on iPhone): totals, today, the deadlines of the next two weeks, a card per group (open, Power Hours, overdue, next deadline, subgroups, switched-off ones dimmed), priorities, ongoing work and the biggest open blocks. Every card opens the list behind it.
- **Plan browser**: Browse All Tasks by group, priority, deadline or size, sections that open on tap, search, top-level tasks with their subtasks counted and their Power Hours added up.
- **Tasks with subtasks**: the parent shows the open Power Hours of everything under it (Σ) and a progress ring; subtasks are simply indented, with no guide lines, and don't repeat their parent's group. A subtask planned without its parent shows on its own instead of under another task. On the Mac, two fingers swipe right to indent and left to outdent, and hovering between lines shows a + to add a task there (on iPad with a pointer too, since 1.24). Crowded Matrix cells become one bubble with a count.
- **Stats on every list**: groups and All Tasks show what's open, the Power Hours left, overdue, due within a week and done today. Headings of computed lists (Upcoming, Priority, tags, search) show their Σ PH too.
- **Backups**: besides iCloud, a full JSON copy every day (one for each of the last 30 days, then one a week for half a year and one a month for two years), Back Up Now, export, and restore (Settings → Backups; on iPhone also in Files → On My iPhone → Theo).
- **Descriptions in passing**: `Call bank // ask about the fee` puts everything after ` // ` into the description (the Description chip adds the separator); while editing a line its description field sits right under the title (⇧Return or the ≡ keyboard button jumps there). Settings → Show description under the title.
- **Text size**: Settings → Appearance → Text Size (Small to Huge; System follows Dynamic Type on iPhone). On the Mac, where text styles don't follow Dynamic Type, all of Theo's text scales with it (pages, details, sheets, toasts, Settings, the menu bar panel and Quick Add); ⌘+ / ⌘− / ⌘0. The Mac starts at Large.
- **Precise insert line**: rows sit flush, so the divider is the row edge; the insert line (drag on iPhone, hover on the Mac and, with a pointer, the iPad) lights up exactly that divider, from where the text starts, with a small + tab.
- **Quick actions in colour**: right-click a task on the Mac (Quick Edit from the long-press menu on iPhone) and a panel opens right above it: done, Today (Off Plan when it's already on today) and Tomorrow, subtask, ongoing, focus, details, delete, plus one-tap priority, deadline, Power Hours and group. With several selected it acts on all of them.
- **Mac layout**: lists and the entry bar keep a readable width; the space to the right holds an inspector with the selected task's quick actions and full details, editable in place (⌥⌘I), or the day at a glance when nothing is selected.
- **Group Today your way**: ranked, by group, by group and subgroup, priority, deadline, tag or size (Power Hours). Expand All and Collapse All work in every layout.
- **Swipe right = subtask** of the line above (again to take it back out); swipe left for Delete, Today (or Tomorrow when it's already on today) and +1 Day / Deadline.
- **Navigation**: Liquid Glass tab bar on iPhone (Today, Plan, Mail, Lists, Search; Overview and Buddy are under Lists); sidebar on iPad and Mac with the shortcuts in grey, and ⌘F search on every page. The sidebar's Plan count is what's planned for tomorrow.
- **Subgroups**: groups can sit inside groups (New Subgroup…, or "Inside" in the group editor). They appear nested on Today, in the sidebar and on the parent's page, and fold away with the parent. Import understands `#` groups and `##` subgroups, `(0,25PH)` estimates, `📅 2026-11-04` deadlines and deadlines written as `bis 23.12.` or `deadline Freitag`, and its preview shows what each line becomes.
- **Forgiving**: shake to undo (⌘Z on Mac) for any change, Undo on deletes, moves, plan changes, completions and adds, and empty lines vanish on their own.
- **Interactive tour**: shown on first launch (later versions show a short "What's new"), replayable from Settings (Take the Tour, or What's New for just the latest steps), Today's ⋯ menu or Help → Theo Tour. You practise on a sample page, and each step ticks itself off once you've done it.
- **Gestures**:
  - swipe right → Subtask (Outdent on a subtask)
  - swipe left → Delete, Today or Tomorrow, +1 Day (overdue) or Deadline; a full swipe deletes on iPhone, never on the Mac
  - tap the circle → done (with Undo when it does more than tick the line)
  - long-press → full menu (Quick Edit, priority, deadline, move, tags, arrange, duplicate, details)
  - drag → re-rank (on Today's Ranked layout), move across groups (on group headings), or onto the sidebar to move or plan it (Mac and iPad)
  - Select (iPhone) or ⌘-click (Mac) → bulk actions
- **Views**: Today (ranked or grouped, filter chips), Upcoming (day by day), Priority, Quick Entry, every group as its own page, Tags, History (per-day pages with a streak), Recently Deleted (30 days), and full-text search across everything.
- **Tomorrow** moves a task onto tomorrow's plan. A small badge shows for how many days a task has been on the plan without getting done.
- **Import from Notes**: paste a daily note and Theo turns its checklists into tasks and its headings into groups.
- **Mac**: keyboard-first (⌘N, ⌘1–9, ⇧⌘O Overview, ⇧⌘E Mail, ⇧⌘B Buddy, ⇧⌘A All Tasks, ⌘F, Space to complete, Return to edit, Esc to finish, ← / → to fold, ⌘[ / ⌘], ⌥⌘1–3 priority, ⌥⌘J Today, ⌥⌘L Tomorrow), ⌃⌥⌘N Quick Add panel from any app, a menu-bar list in Today's order with quick entry, a Dock menu and a Settings window.
- **Apple Watch**: Today on your wrist. Tap a task to check it off, swipe for Tomorrow (Today on tasks that aren't on today) / Focus / details / delete, with "Undo" at the top of the page for a few seconds after a check-off or a delete, add tasks by voice (understands the same `morgen 17 Uhr !! @group` shortcuts, counted from Theo's day), plus Tomorrow, Upcoming, Priority and every group. Ongoing tasks show "✓ logged today". Correct the title, add or check off subtasks, change priority, deadline, group or position from the task's details. It syncs straight through iCloud, so it works without the phone nearby.
- Light / Dark / System appearance, accent colors (Theo Blue by default), Liquid Glass on iOS 26 and macOS 26.

## Tech

- SwiftUI + SwiftData, iOS 26 / macOS 26 / watchOS 26, Swift 5 language mode. `Theo` (iPhone/iPad) and `TheoMac` build one source tree; `TheoWatch` is embedded in the iOS app and shares the model and store code in `Shared/`.
- Sync: SwiftData's CloudKit mirroring into the user's private database (`.private("iCloud.at.binisoft.theo")`). It's free and needs no server. The schema is in `cloudkit/schema.ckdb`.
- Siri, Shortcuts and Spotlight use App Intents in the app itself (`App/Sources/Application/TheoIntents.swift`), on the same store as the app: no extension, entitlement or schema change.
- Widgets: the `TheoWidgets` (iOS, with the Control Center button), `TheoMacWidgets` and `TheoWatchWidgets` extensions read `Theo/widget-snapshot.json` in the shared App Group. The app and the watch write it after every save, sync and at the day start. The task store stays in Theo's own container. `-TheoWidgetGallery` draws every widget size inside the app for screenshots.
- Binisoft conventions: every identifier lives in [`Config/Base.xcconfig`](Config/Base.xcconfig). Setup steps for the portal, App Store Connect and GitHub are in [`docs/setup.md`](docs/setup.md).

### Repo layout

| Path | What's in it |
| --- | --- |
| `project.yml` | XcodeGen spec. `Theo.xcodeproj` is generated, not committed |
| `Config/` | `Base.xcconfig` (identifiers, team, versions), plus Info.plist and entitlements per platform |
| `Packages/TheoCore` | Platform-independent logic (quick-entry parser, day boundaries, checklist ordering, Notes import) with unit tests |
| `App/Sources`, `App/Resources` | The app (iOS + macOS) |
| `Watch/Sources`, `Watch/Resources` | The Apple Watch app |
| `Widgets/` | Home Screen, Lock Screen, Mac desktop widgets and the Control Center button (`Sources/Views` is shared with the app and the watch complications) |
| `WatchWidgets/` | The Apple Watch complications |
| `Shared/` | Models, store, sync setup and section logic shared by every target |
| `docs/` | Setup guide, app icon sources |
| `scripts/ci/` | CI helpers |
| `.github/workflows/` | `ci.yml`, `testflight.yml`, and the optional `cloudkit-schema.yml` |

### Run locally

```bash
make test
```

```bash
make open
```

To run on a device or with iCloud from Xcode, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and set your `DEVELOPMENT_TEAM`.

### CI / TestFlight

- The repository is public, so GitHub's Mac runners are free, and Theo's workflows always use them (`runs-on: macos-26`): a public repository must never run on a self-hosted Mac. Private Binisoft apps can use one, see [docs/self-hosted-runner.md](docs/self-hosted-runner.md).
- `CI` runs on pushes to `main` and on PRs, and cancels superseded runs. It runs the TheoCore unit tests and builds iOS (with the watch app) and macOS. It publishes its status to the `ci-output` branch. Running it manually, or `[screenshots]` in the commit message, also captures iPhone and Watch screenshots, plus a Mac screenshot on GitHub's Macs.
- `TestFlight` (manual or a `v*` tag) archives and uploads iOS and macOS builds with automatic signing through the App Store Connect API key. No certificates or profiles are in the repo, and the build number is the run number. It needs the repository secrets `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (team key "Binisoft CI").
- `CloudKit schema` (manual, one click) imports the schema into Development, then you deploy it to Production in the CloudKit Console. It needs `CLOUDKIT_MANAGEMENT_TOKEN`.

### Tour

The steps live in [`Packages/TheoCore/Sources/TheoCore/Tutorial.swift`](Packages/TheoCore/Sources/TheoCore/Tutorial.swift). Each step has text for touch and for the Mac, plus a goal the practice page has to reach. To teach a new feature, add a step with `since: N + 1` and bump `TutorialCatalog.version` to `N + 1`. People who already took the tour then see just the new steps as "What's new"; first-time users get everything. `make test` checks the catalog and the goals. The practice page (`App/Sources/Views/Tutorial/TutorialView.swift`) shows group headings during the group steps, and opens Plan in place for the Plan steps.

### Icon

`docs/icon/make_icon.py` holds the vector source: an abstract butler with a HUD ring, a bow tie, and a shirt front shaped like a check mark. `make icons` regenerates every PNG.
