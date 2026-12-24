import SwiftUI
import SwiftData
import TheoCore

/// Today is the first screen; every other page is one tap away under the Lists button.
struct WatchRootView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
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
        // Always On is read where it shows (the pages' glow, the sync line, the focus timer),
        // never here: the root would redraw every page on each raise. The screenshots force it
        // there (`WatchModel.forcesAlwaysOn`): set here, it didn't reach the stack's pages.
        .tint((AccentChoice(rawValue: accentRaw) ?? .standard).color)
        // A tap on a complication: Today, not whatever page was open last. The face's focus
        // countdown goes straight to the timer while it still runs, and a task the face names
        // ("At 16:00") to its details.
        .onOpenURL { url in
            guard url.scheme == "theo" else { return }
            let link = TheoLink(url: url)
            if link == .focus, model.focus != nil {
                if model.path != [.focus] { model.path = [.focus] }
                return
            }
            if case .task(let id)? = link {
                openTask(id)
                return
            }
            guard !model.path.isEmpty else { return }
            model.path = []
        }
        // A tapped reminder: its task (`WatchOpenRequest`), also after a launch by the tap.
        .onAppear { takeOpenRequest() }
        .onChange(of: WatchOpenRequest.shared.taskID) { _, id in
            if id != nil { takeOpenRequest() }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else {
                // A tap's check-off still in its short beat is saved now, at its own time.
                model.commitPendingChecks(in: context)
                return
            }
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

    /// A task's details on top of Today; Today alone when the watch doesn't have the task (yet)
    /// or it was deleted.
    private func openTask(_ id: UUID) {
        if let task = TaskStore(context: context).task(id: id), task.deletedAt == nil {
            if model.path != [.task(task)] { model.path = [.task(task)] }
        } else if !model.path.isEmpty {
            model.path = []
        }
    }

    private func takeOpenRequest() {
        guard let id = WatchOpenRequest.shared.take() else { return }
        openTask(id)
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
