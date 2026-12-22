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
/// Screen, "This Week" and "List" (iPhone), Today's extra-large size and "List" small (Mac).
/// On the Mac, "List" and "This Week" are on the first page too.
struct WidgetGallery: View {
    @Environment(AppModel.self) private var app
    @AppStorage(Prefs.accent, store: UserDefaults.standard) private var accentRaw = AccentChoice.notes.rawValue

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
                } else {
                    tiles(snapshot, list: list, now: now)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The ring, the Power Hours bar and the glow in the accent chosen in Settings, as the
        // widgets draw them from the snapshot.
        .environment(\.theoWidgetAccent, (AccentChoice(rawValue: accentRaw) ?? .notes).color)
        .background {
            LinearGradient(colors: [Color.indigo.opacity(0.35), Color.orange.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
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
                WidgetGalleryLockScreen(page: page, now: now)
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
                listTile(list, size: .small, now: now)
            }
            weekTile(snapshot)
            listTile(list, size: .large, now: now)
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
    /// planned for tomorrow instead (their deadlines a day later, so they read as before).
    private static func evening(_ snapshot: WidgetSnapshot) -> WidgetSnapshot {
        var result = snapshot
        var today = snapshot.today
        var tomorrow = snapshot.tomorrow
        let calendar = Calendar.current
        tomorrow.lines = today.lines.filter { $0.isPlanned }.map { line in
            var moved = line
            moved.due = line.due.map { calendar.date(byAdding: .day, value: 1, to: $0) ?? $0 }
            return moved
        }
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
            TodayRectangularView(page: page, now: now)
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
#endif
