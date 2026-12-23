#if os(iOS)
import Foundation
import BackgroundTasks
import TheoCore

/// iPhone and iPad: a background refresh now and then, the first one just after the next day
/// starts, so the Home and Lock Screen widgets move into the new day, the daily backup is taken
/// and iCloud's changes come in without Theo being opened (a weekend of edits on the Mac only,
/// say). iOS decides when, or whether, it runs, so it's a bonus on top of the pushes and the
/// next launch. The watch has its own (`WatchBackground`).
///
/// The identifier is the app's bundle identifier plus ".refresh", the same as
/// `BGTaskSchedulerPermittedIdentifiers` in Config/iOS/Info.plist (`$(PRODUCT_BUNDLE_IDENTIFIER).refresh`).
/// They must match exactly: iOS refuses a refresh it wasn't told about.
enum BackgroundRefresh {
    static let identifier = (Bundle.main.bundleIdentifier ?? "at.binisoft.theo") + ".refresh"

    /// Asks for the next refresh: just after the next day starts, at most six hours from now
    /// (so a long day still gets one), never sooner than an hour.
    @MainActor
    static func schedule() {
        let now = Date()
        let boundary = DayBoundary.current
        let nextDay = boundary.end(ofDayStarting: boundary.start(of: now)).addingTimeInterval(10 * 60)
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = max(now.addingTimeInterval(3600), min(nextDay, now.addingTimeInterval(6 * 3600)))
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            // The simulator and a switched-off Background App Refresh refuse it: nothing to do.
            print("Theo: background refresh not scheduled (\(error.localizedDescription))")
        }
    }

    /// The refresh itself (TheoApp's `.backgroundTask`): the next one asked for first, then
    /// iCloud's changes, the new day (expired trash, the daily backup), the widgets, and the
    /// upload of anything that changed here. Well inside the half minute iOS gives.
    @MainActor
    static func run() async {
        schedule()
        guard let app = AppModel.shared, !app.isSandbox, !Persistence.isDemo, Persistence.storeKind != .memory else { return }
        // Theo may have slept in the background for days: expired trash is emptied only after
        // an import of this refresh (or a later one), not from what an earlier one brought.
        app.awaitFreshDelivery()
        // iCloud's changes, when they're on their way: a refresh usually brings none (the pushes
        // did), so it doesn't wait ten seconds for an import that never comes. One that starts
        // later still updates the widgets (`CloudImports`).
        try? await Task.sleep(for: .seconds(1))
        if app.sync.isImporting { await WidgetBridge.waitForImport() }
        app.refreshDay()
        app.backups.backUpIfDue()
        WidgetBridge.writeNow()
        // The backup is written off the main thread, and what changed here goes up to iCloud.
        try? await Task.sleep(for: .seconds(2))
        _ = await app.sync.waitForUpload(timeout: 8)
    }
}
#endif
