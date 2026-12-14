import SwiftUI

/// The complications' snapshot as the watch app comes and goes: rebuilt when it comes to the
/// front on a new day (not on every wrist raise) and written right away before it goes to the
/// background.
/// The writer itself follows saves, syncs and the day change.
struct WatchSnapshotRefresh: ViewModifier {
    let writer: WidgetSnapshotWriter?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active: writer?.refreshIfStale()
                case .background: writer?.writeNow()
                default: break
                }
            }
    }
}
