import SwiftUI
import TheoCore

/// Today is the first screen; every other page is one tap away under the Lists button.
struct WatchRootView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// The accent picked on iPhone or Mac, followed as it arrives (not only at launch).
    @AppStorage(Prefs.accent) private var accentRaw = ""

    var body: some View {
        NavigationStack(path: pathBinding) {
            WatchTodayView()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            model.show(.lists)
                        } label: {
                            // The toolbar fills this button with the tint; keep the glyph readable on it.
                            Image(systemName: "list.bullet")
                                .fontWeight(.semibold)
                                .foregroundStyle(.black)
                        }
                        .accessibilityLabel("Lists")
                    }
                }
                .navigationDestination(for: WatchRoute.self) { route in
                    destination(for: route)
                }
        }
        // The screenshots can force Always On (`WatchModel.forcesAlwaysOn`); otherwise the
        // system's value passes through untouched, without this view reading it on every raise.
        .transformEnvironment(\.isLuminanceReduced) { [forced = WatchModel.forcesAlwaysOn] dimmed in
            if forced { dimmed = true }
        }
        .tint((AccentChoice(rawValue: accentRaw) ?? .standard).color)
        // A tap on a complication: Today, not whatever page was open last. The face's focus
        // countdown goes straight to the timer while it still runs.
        .onOpenURL { url in
            guard url.scheme == "theo" else { return }
            if TheoLink(url: url) == .focus, model.focus != nil {
                if model.path != [.focus] { model.path = [.focus] }
                return
            }
            guard !model.path.isEmpty else { return }
            model.path = []
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model.refreshDay()
            // A focus timer that ran out while Theo was away: booked now.
            model.finishFocusIfOver()
        }
        // The focus timer runs out while Theo is open, on whatever page (Today, a list, the
        // timer itself): booked at once, with a tap on the wrist. Starts over whenever the
        // timer changes (paused, resumed, five more minutes).
        .task(id: model.focus) {
            guard let session = model.focus, !session.isPaused else { return }
            let left = session.remaining(at: Date())
            if left > 0 { try? await Task.sleep(for: .seconds(left)) }
            guard !Task.isCancelled else { return }
            Motion.animate { _ = model.finishFocusIfOver() }
        }
    }

    private var pathBinding: Binding<[WatchRoute]> {
        Binding(get: { model.path }, set: { model.path = $0 })
    }

    @ViewBuilder
    private func destination(for route: WatchRoute) -> some View {
        switch route {
        case .lists: WatchListsView()
        case .upcoming: WatchUpcomingView()
        case .priority: WatchPriorityView()
        case .tomorrow: WatchTomorrowView()
        case .focus: WatchFocusView()
        case .group(let id): WatchGroupView(groupID: id)
        case .task(let task): WatchTaskDetailView(task: task)
        }
    }
}
