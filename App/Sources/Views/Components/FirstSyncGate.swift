import SwiftUI

/// A page's "nothing here" on a new device (or after an account switch) before iCloud's first
/// delivery: while the tasks are still on their way it says so ("Bringing your tasks from
/// iCloud…") instead of "No Tasks Yet", which would read as if they were gone and invite starting
/// over. Like Today's plan prompt it waits a minute and a half at most
/// (`FirstSyncWait.pageLimit`); the sync line keeps saying what's going on after that. The tour's
/// practice page reads as synced, so it never waits.
struct FirstSyncGate<Content: View>: View {
    /// `.past` on a page without a bar to add a task in (History).
    let kind: PageDay
    let content: Content

    @Environment(AppModel.self) private var app
    /// The wait ran out (a delivery that never comes doesn't keep the page waiting).
    @State private var expired = false

    init(kind: PageDay = .today, @ViewBuilder content: () -> Content) {
        self.kind = kind
        self.content = content()
    }

    var body: some View {
        let waits = !expired && app.sync.waitsForFirstSync(hasTasks: false)
        Group {
            if waits {
                FirstSyncWaitPrompt(kind: kind)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                    .transition(.opacity)
            } else {
                content
                    .transition(.opacity)
            }
        }
        .animation(Motion.resolved(Motion.layout), value: waits)
        .task(id: app.sync.firstSyncDeadline) {
            expired = false
            let left = app.sync.firstSyncDeadline.timeIntervalSinceNow
            guard left > 0 else {
                expired = true
                return
            }
            try? await Task.sleep(for: .seconds(left))
            if !Task.isCancelled { expired = true }
        }
    }
}
