import SwiftUI
import WidgetKit

/// Every widget size (and on iPhone the Lock Screen families) drawn from the current tasks,
/// with the widgets' own views: how they look without a device. Shown instead of the app when
/// Theo starts with `-TheoWidgetGallery` (screenshots use the demo data, `-TheoDemo`). Nothing
/// is written to the widgets from here.
struct WidgetGallery: View {
    @Environment(AppModel.self) private var app

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoWidgetGallery")
    }

    /// iPhone, with `-TheoFocusActivity` as well: the focus timer's Live Activity instead.
    private static var showsFocusActivity: Bool {
        ProcessInfo.processInfo.arguments.contains("-TheoFocusActivity")
    }

    var body: some View {
        let store = app.store
        let snapshot = WidgetSnapshot.build(tasks: store.liveTasks(), groups: store.liveGroups())
        ScrollView {
            tiles(snapshot.today)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background {
            LinearGradient(colors: [Color.indigo.opacity(0.35), Color.orange.opacity(0.25)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
    }

    /// iPhone: one screen, small and the Lock Screen side by side (or the focus timer's Live
    /// Activity). Mac: everything in a row.
    @ViewBuilder
    private func tiles(_ page: WidgetSnapshot.Page) -> some View {
        #if os(iOS)
        if Self.showsFocusActivity {
            WidgetGalleryFocusActivity()
        } else {
            todayTiles(page)
        }
        #else
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                small(page)
                // Before Theo has written anything.
                small(nil)
            }
            medium(page)
            large(page)
        }
        #endif
    }

    #if os(iOS)
    private func todayTiles(_ page: WidgetSnapshot.Page) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                small(page)
                WidgetGalleryLockScreen(page: page)
            }
            medium(page)
            large(page)
        }
    }
    #endif

    private func small(_ page: WidgetSnapshot.Page?) -> some View {
        WidgetGalleryTile(width: 170, height: 170) {
            TodayWidgetView(page: page, size: .small)
        }
    }

    private func medium(_ page: WidgetSnapshot.Page) -> some View {
        WidgetGalleryTile(width: 354, height: 170) {
            TodayWidgetView(page: page, size: .medium)
        }
    }

    private func large(_ page: WidgetSnapshot.Page) -> some View {
        WidgetGalleryTile(width: 354, height: 376) {
            TodayWidgetView(page: page, size: .large)
        }
    }
}

/// A widget at a fixed size with the widget's margins and background.
private struct WidgetGalleryTile<Content: View>: View {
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
                    WidgetBackdrop()
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
    }
}

#if os(iOS)
/// The Lock Screen families, white on a dark wallpaper like the real thing.
private struct WidgetGalleryLockScreen: View {
    let page: WidgetSnapshot.Page

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TodayInlineView(page: page)
                .font(.caption)
                .lineLimit(1)
            HStack(spacing: 8) {
                TodayCircularView(page: page)
                    .frame(width: 58, height: 58)
                TodayCircularView(page: nil)
                    .frame(width: 58, height: 58)
            }
            TodayRectangularView(page: page)
                .frame(height: 58)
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
