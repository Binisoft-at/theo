import SwiftUI
import WidgetKit

/// Every widget size (and on iPhone the Lock Screen families) drawn from the current tasks,
/// with the widgets' own views: how they look without a device. Shown instead of the app when
/// Theo starts with `-TheoWidgetGallery` (screenshots use the demo data, `-TheoDemo`). Nothing
/// is written to the widgets from here.
///
/// Two more moments for screenshots: `-TheoWidgetEvening` (today's plan all done, so the
/// widgets list tomorrow's tasks; the open ones stand in for them) and `-TheoWidgetTimed` (half
/// an hour before the first task due at a set time today, which then comes up as "next").
/// `-TheoWidgetKinds` shows the other widgets instead of Today's sizes: Power Hours on the Lock
/// Screen, "This Week" and "List" (iPhone; the large one as right after its ongoing task was
/// logged there), Today's extra-large size and "List" small (Mac).
/// On the Mac, "List" and "This Week" are on the first page too.
struct WidgetGallery: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.standard.rawValue
    @AppStorage(Prefs.buddyPresence) private var presenceRaw = BuddyPresence.standard.rawValue

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoWidgetGallery")
    }

    private static var showsEvening: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoWidgetEvening")
    }

    private static var showsTimed: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoWidgetTimed")
    }

    private static var showsKinds: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoWidgetKinds")
    }

    /// iPhone, with `-TheoFocusActivity` as well: the focus timer's Live Activity instead.
    private static var showsFocusActivity: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoFocusActivity")
    }

    var body: some View {
        let store = app.store
        let built = WidgetSnapshot.build(tasks: store.liveTasks(), groups: store.liveGroups())
        let snapshot = WidgetGallery.showsEvening ? WidgetGallery.evening(built) : built
        let now = WidgetGallery.showsTimed ? WidgetGallery.beforeFirstTimedTask(snapshot.today) : Date()
        let list = WidgetGallery.sampleList(WidgetLists.build(tasks: store.liveTasks(), groups: store.liveGroups()))
        ScrollView {
            Group {
                if WidgetGallery.showsKinds {
                    kindTiles(snapshot, list: list, now: now)
                } else if WidgetGallery.showsFocusActivity {
                    focusTiles
                } else {
                    tiles(snapshot, list: list, now: now)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The ring, the Power Hours bar and the glow in the accent chosen in Settings, as the
        // widgets draw them from the snapshot.
        .environment(\.theoWidgetAccent, (AccentChoice(rawValue: accentRaw) ?? .standard).color)
        // Theo on the empty and all-done states, unless it's set to Quiet (as the widgets learn
        // it from the snapshot).
        .environment(\.theoWidgetShowsBuddy, (BuddyPresence(rawValue: presenceRaw) ?? .standard).showsFigure)
        .background {
            LinearGradient(colors: [Color.indigo.opacity(0.35), Color.orange.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    /// `-TheoFocusActivity`: the focus timer's Live Activity (iPhone; nothing on the Mac).
    @ViewBuilder
    private var focusTiles: some View {
        #if os(iOS)
        WidgetGalleryFocusActivity()
        #else
        EmptyView()
        #endif
    }

    /// iPhone: one screen, small and the Lock Screen side by side. Mac: everything in a row,
    /// with "List" and "This Week" under Today's medium one.
    @ViewBuilder
    private func tiles(_ snapshot: WidgetSnapshot, list: ListWidgetState, now: Date) -> some View {
        let page = snapshot.today
        let tomorrow = snapshot.tomorrow
        #if os(iOS)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                small(page, tomorrow: tomorrow, now: now)
                WidgetGalleryLockScreen(page: page, tomorrow: tomorrow, now: now)
            }
            medium(page, tomorrow: tomorrow, now: now)
            large(page, tomorrow: tomorrow, now: now)
        }
        #else
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                small(page, tomorrow: tomorrow, now: now)
                // Before Theo has written anything.
                small(nil, tomorrow: nil, now: now)
            }
            VStack(spacing: 14) {
                medium(page, tomorrow: tomorrow, now: now)
                listTile(list, size: .medium, now: now)
                weekTile(snapshot)
            }
            large(page, tomorrow: tomorrow, now: now)
        }
        #endif
    }

    /// `-TheoWidgetKinds`: the widgets besides Today's usual sizes. iPhone: Power Hours on the
    /// Lock Screen, "This Week", and "List" small and large. Mac: Today extra large and "List"
    /// small (with and without a group chosen).
    @ViewBuilder
    private func kindTiles(_ snapshot: WidgetSnapshot, list: ListWidgetState, now: Date) -> some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                WidgetGalleryPowerHours(page: snapshot.today)
                // The day Theo's day starts, as the widget reads its deadlines and logs.
                listTile(list, size: .small, now: snapshot.today.dayStart)
            }
            weekTile(snapshot)
            // As right after its ongoing task's ring was tapped: logged, a green check.
            listTile(WidgetGallery.loggedOngoing(list), size: .large, now: snapshot.today.dayStart)
        }
        #else
        HStack(alignment: .top, spacing: 14) {
            WidgetGalleryTile(width: 715, height: 376) {
                TodayWidgetView(page: snapshot.today, size: .extraLarge, now: now, tomorrow: snapshot.tomorrow)
            }
            VStack(spacing: 14) {
                listTile(list, size: .small, now: now)
                // No group chosen yet.
                listTile(.unchosen, size: .small, now: now)
            }
        }
        #endif
    }

    /// The "List" widget at a Home Screen size.
    private func listTile(_ state: ListWidgetState, size: TodayWidgetSize, now: Date) -> some View {
        let height: CGFloat = size == .large ? 376 : 170
        let width: CGFloat = size == .small ? 170 : 354
        return WidgetGalleryTile(width: width, height: height) {
            ListWidgetView(state: state, size: size, now: now)
        }
    }

    /// "This Week" from today on.
    private func weekTile(_ snapshot: WidgetSnapshot) -> some View {
        WidgetGalleryTile(width: 354, height: 170) {
            WeekWidgetView(days: snapshot.week.map { Array($0.prefix(WeekWidgetView.dayCount)) }, usual: snapshot.usualPowerHours ?? 0)
        }
    }

    /// The list as the widget shows it right after the ring of its first ongoing task was tapped
    /// (`WidgetLists.checkingOff`: it stays, logged now); as it is without one.
    private static func loggedOngoing(_ state: ListWidgetState) -> ListWidgetState {
        guard case .list(let item) = state, let line = item.lines.first(where: { $0.isOngoing }),
              let logged = WidgetLists(generatedAt: Date(), lists: [item]).checkingOff(line.id)?.lists.first else { return state }
        return .list(logged)
    }

    /// The group the gallery's "List" widget shows: the first with a few open tasks (Work in
    /// the demo data), else the first there is.
    private static func sampleList(_ lists: WidgetLists) -> ListWidgetState {
        guard let item = lists.lists.first(where: { $0.lines.count >= 3 }) ?? lists.lists.first else { return .noData }
        return .list(item)
    }

    private func small(_ page: WidgetSnapshot.Page?, tomorrow: WidgetSnapshot.Page?, now: Date) -> some View {
        WidgetGalleryTile(width: 170, height: 170) {
            TodayWidgetView(page: page, size: .small, now: now, tomorrow: tomorrow)
        }
    }

    private func medium(_ page: WidgetSnapshot.Page, tomorrow: WidgetSnapshot.Page, now: Date) -> some View {
        WidgetGalleryTile(width: 354, height: 170) {
            TodayWidgetView(page: page, size: .medium, now: now, tomorrow: tomorrow)
        }
    }

    private func large(_ page: WidgetSnapshot.Page, tomorrow: WidgetSnapshot.Page, now: Date) -> some View {
        WidgetGalleryTile(width: 354, height: 376) {
            TodayWidgetView(page: page, size: .large, now: now, tomorrow: tomorrow)
        }
    }

    /// `-TheoWidgetEvening`: everything planned for today done, and today's open planned tasks
    /// planned for tomorrow instead. Their deadlines stay as they are, so the lines under
    /// "Tomorrow" show how they read tonight (one due today says "Today", in orange).
    private static func evening(_ snapshot: WidgetSnapshot) -> WidgetSnapshot {
        var result = snapshot
        var today = snapshot.today
        var tomorrow = snapshot.tomorrow
        tomorrow.lines = today.lines.filter { $0.isPlanned }
        tomorrow.open = today.open
        tomorrow.powerHoursLeft = today.powerHoursLeft
        today.done += today.open
        today.plannedDone = (today.plannedDone ?? snapshot.today.done) + today.open
        today.powerHoursDone += today.powerHoursLeft
        today.open = 0
        today.powerHoursLeft = 0
        today.waiting = 0
        today.folded = 0
        today.overdue = 0
        today.lines = []
        result.today = today
        result.tomorrow = tomorrow
        return result
    }

    /// `-TheoWidgetTimed`: half an hour before the first task due at a set time during the
    /// page's day (now when there's none).
    private static func beforeFirstTimedTask(_ page: WidgetSnapshot.Page) -> Date {
        let times = page.lines.compactMap { line -> Date? in
            guard line.dueHasTime, let due = line.due, due >= page.dayStart, due < page.dayEnd else { return nil }
            return due
        }
        guard let first = times.min() else { return Date() }
        return first.addingTimeInterval(-1800)
    }
}

/// A widget at a fixed size with the widget's margins and background.
private struct WidgetGalleryTile<Content: View>: View {
    @Environment(\.theoWidgetAccent) private var accent
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(16)
            .frame(width: width, height: height)
            .background {
                ZStack {
                    Rectangle()
                        .fill(.background)
                    WidgetBackdrop(accent: accent)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
    }
}

#if os(iOS)
/// The Lock Screen families, white on a dark wallpaper like the real thing.
private struct WidgetGalleryLockScreen: View {
    let page: WidgetSnapshot.Page
    /// Tomorrow's page: the rectangular one names it in the evening.
    var tomorrow: WidgetSnapshot.Page? = nil
    let now: Date

    // Fits the small widget's 170 points: the rectangular one needs its full height for the
    // headline and a task on two lines.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TodayInlineView(page: page)
                .font(.caption)
                .lineLimit(1)
            HStack(spacing: 8) {
                TodayCircularView(page: page)
                    .frame(width: 50, height: 50)
                // "Power Hours" beside "Today", as on a Lock Screen.
                PowerHoursCircularView(page: page)
                    .frame(width: 50, height: 50)
                TodayCircularView(page: nil)
                    .frame(width: 50, height: 50)
            }
            TodayRectangularView(page: page, tomorrow: tomorrow, now: now)
                .frame(height: 72)
        }
        .padding(10)
        .frame(width: 186, height: 170, alignment: .topLeading)
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

/// "Power Hours" on the Lock Screen: the line above the clock, the ring (and without Power
/// Hours) and the bar, white on a dark wallpaper.
private struct WidgetGalleryPowerHours: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PowerHoursInlineView(page: page)
                .font(.caption)
                .lineLimit(1)
            HStack(spacing: 8) {
                PowerHoursCircularView(page: page)
                    .frame(width: 50, height: 50)
                PowerHoursCircularView(page: nil)
                    .frame(width: 50, height: 50)
            }
            PowerHoursRectangularView(page: page)
                .frame(height: 72)
        }
        .padding(10)
        .frame(width: 186, height: 170, alignment: .topLeading)
        .foregroundStyle(.white)
        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}
/// The focus timer's Live Activity with made-up timers, on a dark Lock Screen: running on a task
/// (with Done), paused without one (with Stop), and the small version the Apple Watch's Smart
/// Stack shows, during focus and during a break. Only drawn: the buttons do nothing here.
private struct WidgetGalleryFocusActivity: View {
    var body: some View {
        let now = Date()
        VStack(alignment: .leading, spacing: 14) {
            Text("Lock Screen")
                .font(.headline)
            lockScreen(Self.running(now))
            lockScreen(Self.paused(now))
            Text("Apple Watch")
                .font(.headline)
            HStack(spacing: 14) {
                watch(Self.running(now))
                watch(Self.resting(now))
            }
        }
        .allowsHitTesting(false)
    }

    private func lockScreen(_ state: FocusActivityAttributes.ContentState) -> some View {
        FocusActivityView(state: state)
            .frame(maxWidth: 370)
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .environment(\.colorScheme, .dark)
    }

    private func watch(_ state: FocusActivityAttributes.ContentState) -> some View {
        FocusActivitySmallView(state: state)
            .padding(6)
            .frame(width: 178, height: 92, alignment: .leading)
            .foregroundStyle(.white)
            .background(Color.black, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, .dark)
    }

    /// Round 2 on a task, 32 minutes to go.
    private static func running(_ now: Date) -> FocusActivityAttributes.ContentState {
        let end = now.addingTimeInterval(32 * 60)
        return FocusActivityAttributes.ContentState(
            title: "Write the project report",
            isBreak: false,
            phaseStart: end.addingTimeInterval(-50 * 60),
            phaseEnd: end,
            pausedRemaining: nil,
            breakEnd: end.addingTimeInterval(10 * 60),
            rounds: 1,
            hasTask: true
        )
    }

    /// Paused on nothing in particular, 19:30 left.
    private static func paused(_ now: Date) -> FocusActivityAttributes.ContentState {
        let left: Double = 19 * 60 + 30
        let end = now.addingTimeInterval(left)
        return FocusActivityAttributes.ContentState(
            title: "",
            isBreak: false,
            phaseStart: end.addingTimeInterval(-50 * 60),
            phaseEnd: end,
            pausedRemaining: left,
            breakEnd: nil,
            rounds: 0,
            hasTask: false
        )
    }

    /// A break, 7 minutes to go.
    private static func resting(_ now: Date) -> FocusActivityAttributes.ContentState {
        let end = now.addingTimeInterval(7 * 60)
        return FocusActivityAttributes.ContentState(
            title: "Write the project report",
            isBreak: true,
            phaseStart: end.addingTimeInterval(-10 * 60),
            phaseEnd: end,
            pausedRemaining: nil,
            breakEnd: nil,
            rounds: 2,
            hasTask: true
        )
    }
}
#endif
