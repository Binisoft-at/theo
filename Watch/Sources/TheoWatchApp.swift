import SwiftUI
import SwiftData
import WatchKit

/// Theo on Apple Watch. Reads and writes the same SwiftData store as the iPhone and Mac apps,
/// synced through Theo's own private iCloud container, so it works without the phone nearby.
@main
struct TheoWatchApp: App {
    /// Silent pushes from iCloud and background refreshes (`WatchBackground`).
    @WKApplicationDelegateAdaptor(TheoWatchDelegate.self) private var delegate
    @State private var model: WatchModel
    private let container: ModelContainer
    /// Keeps the complications' snapshot of today's page current (not for the demo data, nor
    /// for a store that couldn't be opened).
    private let widgets: WidgetSnapshotWriter?

    init() {
        // The iPhone's and Mac's day start, default Power Hours and accent, through iCloud.
        if !Persistence.isDemo { SyncedSettings.start() }
        let container = Persistence.makeContainer()
        self.container = container
        let model = WatchModel()
        WatchModel.current = model
        _model = State(initialValue: model)
        if Persistence.isDemo || Persistence.storeKind == .memory {
            widgets = nil
        } else {
            widgets = WidgetSnapshotWriter(container: container)
            // Siri and the focus timer write here; never to the demo data or a store in memory.
            WatchStore.container = container
        }
        WatchBackground.start(writer: widgets)
        // What's ticked off on the wrist reaches iCloud before watchOS suspends Theo, and
        // Today's sync line knows about the account, uploads and saves that fail. A change on
        // the iPhone reaches the complications straight from there (`WatchPhoneLink`).
        if Persistence.storeKind == .cloud && !Persistence.isDemo {
            WatchUploadHold.start(container: container)
            WatchSyncState.shared.start(container: container)
            WatchPhoneLink.start(container: container)
        }
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
                .modelContainer(container)
                .modifier(WatchSnapshotRefresh(writer: widgets))
        }
    }
}
