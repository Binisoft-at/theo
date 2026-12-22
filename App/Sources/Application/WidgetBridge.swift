import Foundation
import SwiftData
import TheoCore
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Connects the app with its widgets. Keeps their snapshot of today's page current through a
/// `WidgetSnapshotWriter` (rebuilt after every save, here or from another device through iCloud,
/// when the day-start setting changes and when a new day starts), plus when Theo comes to the
/// front with a new day or a widget's check-off waiting, and right before it goes to the
/// background or quits. Started once by `TheoApp`.
@MainActor
enum WidgetBridge {
    private static var writer: WidgetSnapshotWriter?
    private static var observers: [NSObjectProtocol] = []

    static func start(app: AppModel) {
        // The Control Center button runs its action inside the app and hands its link here.
        WidgetLinks.handler = { [weak app] url in
            app?.openLink(url)
        }
        // The screenshot demo data and a store that couldn't be opened (nothing would be kept)
        // never replace what the widgets show.
        guard writer == nil, !app.isSandbox, !Persistence.isDemo, Persistence.storeKind != .memory else { return }
        writer = WidgetSnapshotWriter(container: app.container)
        let center = NotificationCenter.default
        #if os(iOS)
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WidgetBridge.becameActive() }
        })
        // iOS may suspend Theo right after this: the last change shouldn't wait for the next
        // launch. The next background refresh is asked for here too (just after the next day
        // starts), so the widgets move into the new day without Theo being opened.
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                WidgetBridge.writer?.writeNow()
                BackgroundRefresh.schedule()
            }
        })
        // A change from another device that iCloud brought while Theo is in the background
        // (woken by its push): the writer's usual pause would outlast the time iOS gives, so the
        // widgets are written right after the store has taken the change in, with the time that
        // takes.
        observers.append(CloudImports.observe {
            guard UIApplication.shared.applicationState == .background else { return }
            let work = BackgroundWork.begin("Theo widgets")
            Task { @MainActor in
                // Merged into the main context a moment after the import ends.
                try? await Task.sleep(for: .milliseconds(800))
                WidgetBridge.writeNow()
                work.end()
            }
        })
        #elseif os(macOS)
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WidgetBridge.becameActive() }
        })
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { WidgetBridge.writer?.writeNow() }
        })
        #endif
    }

    /// The widgets' snapshot written now (nothing for the demo data or a store that couldn't
    /// be opened: there's no writer then).
    static func writeNow() {
        writer?.writeNow()
    }

    /// Gives iCloud a moment to bring in what changed on other devices, then rewrites the
    /// widgets: for a push or a background refresh, whose time is short.
    static func catchUp() async {
        await waitForImport()
        writeNow()
    }

    /// Waits until iCloud's next import has landed in the store: as soon as one has finished
    /// (and been merged), at most about ten seconds. Returns at once where nothing syncs.
    static func waitForImport() async {
        guard Persistence.storeKind == .cloud, !Persistence.isDemo, let sync = AppModel.shared?.sync else { return }
        let before = sync.lastImport
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(500))
            if sync.lastImport != before {
                // Merged into the main context a moment after the import ends.
                try? await Task.sleep(for: .milliseconds(500))
                return
            }
        }
    }

    /// Theo came to the front (on a Mac, every click into its window). Saves and imports
    /// already rebuild the snapshot, so only check-offs a widget left waiting, a new day or a
    /// missing snapshot need a rebuild here.
    private static func becameActive() {
        guard let writer else { return }
        #if os(iOS) || os(macOS)
        if WidgetCheckOffs.hasPending {
            writer.scheduleSoon(after: 0)
            return
        }
        #endif
        writer.refreshIfStale()
    }
}

extension AppModel {
    /// The `theo://` links (`TheoLink`) the widgets, Control Center, Shortcuts, Handoff and the
    /// calendar's appointments open (RootView's `onOpenURL`): a page (`theo://plan`,
    /// `theo://group/<id>`; Today when it's gone), a task (`theo://task/<id>`; Today when it's
    /// gone), the new-task field (`theo://quick-entry`), the Mac's Quick Add panel
    /// (`theo://quick-add`) and the focus timer (`theo://focus`). Anything else opens Today.
    func openLink(_ url: URL) {
        guard url.scheme?.lowercased() == TheoLink.scheme else { return }
        // Theo may have slept overnight: the links mean the current day.
        refreshDay()
        // A link Theo doesn't know (an older or mistyped one) opens Today.
        let link = TheoLink(url: url) ?? .page(.today)
        #if os(macOS)
        if link == .quickAdd {
            // The floating panel in front of whatever is open; Theo's window stays where it is.
            // A moment later, so the link's own activation of Theo can't close it again.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                QuickAddPanel.shared.show()
            }
            return
        }
        NSApp.activate()
        #endif
        switch link {
        case .task(let id):
            if let task = store.task(id: id), task.deletedAt == nil {
                // Also while a sheet is open on the iPhone (it's closed first).
                presentFromOutside(task)
            } else {
                go(.today)
            }
        case .quickEntry, .quickAdd:
            #if os(iOS)
            // Still on its way to the front: RootView asks again once the scene is active.
            if UIApplication.shared.applicationState != .active {
                QuickActions.pendingQuickEntry = true
            }
            #endif
            requestQuickEntry()
        case .focus:
            openFocusFromLink()
        case .page, .group, .savedView, .tag:
            if let item = SidebarItem(link: link), let live = liveLinkTarget(item) {
                go(live)
            } else {
                go(.today)
            }
        }
        #if os(macOS)
        // A minimised window: bring it back (MainWindow.reopen() does nothing while a window
        // shows). Delayed, so a window SwiftUI is just opening for this link is on screen first.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            MainWindow.reopen()
        }
        #endif
    }

    /// The page, if what it shows is still there: a group or saved view deleted since the link
    /// was made (or on another device) gives nil.
    private func liveLinkTarget(_ item: SidebarItem) -> SidebarItem? {
        switch item {
        case .group(let id):
            return store.group(id: id) == nil ? nil : item
        case .view(let id):
            return store.liveViews().contains { $0.uuid == id } ? item : nil
        default:
            return item
        }
    }

    /// The focus timer from a link (`theo://focus`: Shortcuts, the focus Live Activity), over
    /// whatever page is open. On iPhone and iPad another sheet closes first, as for a task
    /// (`presentFromOutside(_:)`): SwiftUI can't put a sheet over another one. (Private and
    /// named apart from the focus timer's own `presentFocusFromOutside()`, so both build.)
    private func openFocusFromLink() {
        #if os(iOS)
        guard !showFocus else { return }
        let otherSheet = detailTask != nil || standTask != nil || standOverview != nil || moveBatch != nil
            || dateBatch != nil || tagBatch != nil || planBatch != nil || groupEditor != nil || reviewDay != nil
            || showImport || showSettings || showCalendar
        guard otherSheet else {
            showFocus = true
            return
        }
        detailTask = nil
        standTask = nil
        standOverview = nil
        moveBatch = nil
        dateBatch = nil
        tagBatch = nil
        planBatch = nil
        groupEditor = nil
        reviewDay = nil
        showImport = false
        showSettings = false
        showCalendar = false
        Task { @MainActor [weak self] in
            // Long enough for the sheet's closing animation.
            try? await Task.sleep(for: .milliseconds(700))
            self?.showFocus = true
        }
        #else
        showFocus = true
        #endif
    }
}
