import SwiftUI

/// The complications' snapshot as the watch app comes and goes: rebuilt when it comes to the
/// front on a new day (not on every wrist raise), and written before it goes to the background
/// only when a rebuild is waiting or it's out of date (not on every wrist-down).
/// The writer itself follows saves, syncs and the day change.
///
/// Leaving the screen also gets what was just changed on to iCloud (`WatchUploadHold`) and
/// books the next background refresh, so the chain of refreshes survives one that never ran.
struct WatchSnapshotRefresh: ViewModifier {
    let writer: WidgetSnapshotWriter?
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .active:
                    writer?.refreshIfStale()
                    // Signed out or into another account meanwhile (looked at now and then).
                    WatchSyncState.shared.refreshAccount()
                case .inactive:
                    WatchUploadHold.holdIfNeeded()
                case .background:
                    writer?.flushIfPending()
                    WatchBackground.scheduleNext()
                    WatchUploadHold.holdIfNeeded()
                @unknown default:
                    break
                }
            }
    }
}
