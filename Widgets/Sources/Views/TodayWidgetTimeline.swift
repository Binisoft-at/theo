import SwiftUI
import WidgetKit

/// One moment of the "Today" widget.
struct TodayWidgetEntry: TimelineEntry {
    let date: Date
    /// nil: Theo hasn't written a snapshot yet, or the newest one is for a day that's over.
    let page: WidgetSnapshot.Page?
    /// Tomorrow's page while `page` is today's: listed once nothing on today's plan is left.
    var tomorrow: WidgetSnapshot.Page? = nil
    /// The accent chosen in Theo (`WidgetSnapshot.accent`; nil is Theo Blue).
    var accent: String? = nil
    /// The buddy setting in Theo (`WidgetSnapshot.buddy`): "quiet" leaves the figure out.
    var buddy: String? = nil
    /// How much Theo matters at this moment, for the Smart Stacks on iPhone, iPad and the watch.
    var relevance: TimelineEntryRelevance? = nil
    /// A focus timer running on the watch (`FocusOnFace`): the watch's Today complication counts
    /// it down instead of the day. Always nil on iPhone, iPad and Mac.
    var focus: FocusOnFace? = nil
}

/// Reads the snapshot Theo wrote (`WidgetSnapshot.load()`): an entry for now, one for when the
/// next logical day starts (tomorrow's page, in case Theo doesn't run then) and one for the day
/// after ("open Theo"). In between, entries where what the widget shows or how much it matters
/// changes: the morning, and an hour before and a quarter of an hour after a task due at a set
/// time (it comes up as "next" then). Theo reloads the widgets whenever it writes; besides that,
/// they ask again after three hours (six on the watch), or when a later timed task needs its
/// entries (`reloadDate`).
struct TodayWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TodayWidgetEntry {
        TodayWidgetEntry(date: Date(), page: WidgetSamples.page(at: Date()))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayWidgetEntry) -> Void) {
        let now = Date()
        var entry = TodayWidgetProvider.entries(for: WidgetSnapshot.load(), now: now).first
            ?? TodayWidgetEntry(date: now, page: nil)
        // The system's widget gallery shows sample tasks until Theo has written its own.
        if entry.page == nil && context.isPreview {
            entry = TodayWidgetEntry(date: now, page: WidgetSamples.page(at: now))
        }
        completion(entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TodayWidgetEntry>) -> Void) {
        let now = Date()
        let snapshot = WidgetSnapshot.load()
        let entries = TodayWidgetProvider.entries(for: snapshot, now: now)
        completion(Timeline(entries: entries, policy: .after(TodayWidgetProvider.reloadDate(for: snapshot, now: now))))
    }

    /// At most this many tasks with a time get their own entries (two each), so the timeline
    /// stays short: the watch pays for every reload, not for entries.
    static let timedTasksLimit = 4

    /// How long the widgets go without Theo's own reload before they ask again. The entries
    /// already run to tomorrow's end, and Theo reloads whenever it writes (on the watch also for
    /// each snapshot the iPhone hands over), so this is only a safety net: every reload the
    /// system's daily allowance doesn't spend on it is left for those.
    #if os(watchOS)
    static let recheck: TimeInterval = 6 * 3600
    #else
    static let recheck: TimeInterval = 3 * 3600
    #endif

    /// When to ask again without Theo's own reload: after `recheck`, or sooner when a task with a
    /// time beyond `timedTasksLimit` comes up and needs its own entries (at least a quarter of
    /// an hour from now). Before Theo has written anything: after an hour.
    static func reloadDate(for snapshot: WidgetSnapshot?, now: Date) -> Date {
        guard let snapshot else { return now.addingTimeInterval(3600) }
        let safety = now.addingTimeInterval(recheck)
        let coming = comingTimes(in: snapshot, now: now)
        guard coming.count > timedTasksLimit else { return safety }
        // Once the next one comes up, and the soonest is over so the next one gets its entries
        // (asked earlier, a cluster of timed tasks would ask again every quarter of an hour).
        let next = max(coming[timedTasksLimit].addingTimeInterval(-WidgetStyle.timedLead),
                       coming[0].addingTimeInterval(WidgetStyle.timedGrace))
        return max(now.addingTimeInterval(15 * 60), min(safety, next))
    }

    /// The set times of today's and tomorrow's tasks that still matter at `now` (until a quarter
    /// of an hour after each), soonest first.
    private static func comingTimes(in snapshot: WidgetSnapshot, now: Date) -> [Date] {
        let times = Set((snapshot.today.lines + snapshot.tomorrow.lines).compactMap { line in
            line.dueHasTime ? line.due : nil
        })
        return times.filter { $0.addingTimeInterval(WidgetStyle.timedGrace) > now }.sorted()
    }

    static func entries(for snapshot: WidgetSnapshot?, now: Date) -> [TodayWidgetEntry] {
        guard let snapshot else { return [TodayWidgetEntry(date: now, page: nil)] }
        var moments: [Date] = [snapshot.today.dayEnd, snapshot.tomorrow.dayEnd]
        for page in [snapshot.today, snapshot.tomorrow] {
            let span = morning(of: page)
            moments += [span.start, span.end]
        }
        // An hour before and a quarter of an hour after each task due at a set time.
        for due in comingTimes(in: snapshot, now: now).prefix(timedTasksLimit) {
            moments.append(due.addingTimeInterval(-WidgetStyle.timedLead))
            moments.append(due.addingTimeInterval(WidgetStyle.timedGrace))
        }
        let dates = [now] + Set(moments.filter { $0 > now && $0 <= snapshot.tomorrow.dayEnd }).sorted()
        var entries = dates.map { date in
            TodayWidgetEntry(
                date: date,
                page: snapshot.page(at: date),
                tomorrow: date < snapshot.today.dayEnd ? snapshot.tomorrow : nil,
                accent: snapshot.accent,
                buddy: snapshot.buddy
            )
        }
        // Each score holds until the next entry.
        for index in entries.indices {
            let until = index + 1 < entries.count ? entries[index + 1].date : nil
            entries[index].relevance = relevance(entries[index].page, tomorrow: entries[index].tomorrow,
                                                 at: entries[index].date, until: until)
        }
        return entries
    }

    /// The day's morning: three hours from 6:00, or from the start of the day when "New day
    /// starts at" is later.
    static func morning(of page: WidgetSnapshot.Page) -> (start: Date, end: Date) {
        let six = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: page.dayStart) ?? page.dayStart
        let start = max(page.dayStart, six)
        return (start, start.addingTimeInterval(3 * 3600))
    }

    /// How much Theo matters at `date`, relative to its other moments: most in the hour before
    /// a task due at a set time, then in the morning, then with overdue tasks, a little on any
    /// other day with work left or, once the day's plan is done, with tomorrow's planned (the
    /// evening check, when the widgets show it), and not at all once nothing is open, waiting or
    /// planned for tomorrow.
    static func relevance(_ page: WidgetSnapshot.Page?, tomorrow: WidgetSnapshot.Page? = nil, at date: Date,
                          until next: Date?) -> TimelineEntryRelevance? {
        guard let page else { return nil }
        let span = morning(of: page)
        let score: Float
        if page.open == 0 && (page.waiting ?? 0) == 0 {
            score = WidgetStyle.tomorrowToShow(page, tomorrow: tomorrow) != nil ? 15 : 0
        } else if WidgetStyle.timedNext(page, at: date) != nil {
            score = 80
        } else if date >= span.start && date < span.end {
            score = 50
        } else if page.overdue > 0 {
            score = 40
        } else {
            score = 20
        }
        // 0: until the next entry, also for the last one.
        let duration = next.map { max(0, $0.timeIntervalSince(date)) } ?? 0
        return TimelineEntryRelevance(score: score, duration: duration)
    }
}

/// Made-up tasks for the placeholder and the system's widget gallery.
enum WidgetSamples {
    static func page(at now: Date) -> WidgetSnapshot.Page {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(86_400)
        let lines: [WidgetSnapshot.Line] = [
            sample("Finish the quarterly plan", priority: 3, group: "Work", color: "blue", hours: 1, due: start),
            sample("Reply about the team offsite", priority: 0, group: "Work", color: "blue", hours: 0.25, due: nil),
            sample("Book a physio session", priority: 1, group: "Health", color: "green", hours: 0.25, due: nil),
            sample("Water the plants", priority: 0, group: "Home", color: "orange", hours: 0.1, due: nil),
        ]
        return WidgetSnapshot.Page(
            dayStart: start,
            dayEnd: end,
            open: 4,
            done: 2,
            powerHoursLeft: 1.6,
            powerHoursDone: 0.75,
            overdue: 0,
            lines: lines
        )
    }

    private static func sample(_ title: String, priority: Int, group: String, color: String, hours: Double, due: Date?) -> WidgetSnapshot.Line {
        WidgetSnapshot.Line(
            id: UUID(),
            title: title,
            due: due,
            dueHasTime: false,
            priority: priority,
            groupName: group,
            groupColor: color,
            groupSymbol: nil,
            powerHours: hours,
            isOngoing: false,
            isPlanned: true,
            depth: 0
        )
    }
}
