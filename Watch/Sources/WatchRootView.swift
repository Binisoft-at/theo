import SwiftUI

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
        .tint((AccentChoice(rawValue: accentRaw) ?? .notes).color)
        // A tap on a complication: Today, not whatever page was open last.
        .onOpenURL { url in
            guard url.scheme == "theo", !model.path.isEmpty else { return }
            model.path = []
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            model.refreshDay()
            // A focus timer that ran out while Theo was away: booked now.
            model.finishFocusIfOver()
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
