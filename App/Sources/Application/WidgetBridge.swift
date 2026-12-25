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
        // During a Focus the widgets show the groups Today shows, also after "Show All". Set
        // before the writer exists, so its first write already follows it.
        WidgetSnapshotWriter.focusGroups = { [weak app] in app?.focusFilterShown }
        #if os(iOS)
        // The watch's face gets each new snapshot straight from here (`PhoneWatchLink`), only
        // where the tasks sync through iCloud: the watch's own copy has to catch up from there.
        if Persistence.storeKind == .cloud {
            PhoneWatchLink.start()
            // An iPad has no watch: no second snapshot for one during a Focus.
            if PhoneWatchLink.isRunning {
                WidgetSnapshotWriter.didWrite = { snapshot in PhoneWatchLink.send(snapshot) }
            }
        }
        #endif
        writer = WidgetSnapshotWriter(container: app.container)
        #if os(iOS)
        // The iPhone rings for a break of the Mac's timer (`FocusBreakShare`).
        FocusBreakShare.start(app: app)
        #endif
        // The focus timer's task checked off, renamed or deleted (in a list, a widget, a banner
        // or on another device): the Lock Screen and the Mac's menu bar follow.
        observers.append(StoreSettled.observe(.widgets, in: app.container) { [weak app] _ in
            app?.focusTaskMayHaveChanged()
        })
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
                PhoneWatchLink.sendBeforeSuspension()
                BackgroundRefresh.schedule()
            }
        })
        // A change from another device that iCloud brought while Theo is in the background
        // (woken by its push): the widgets are written right after the store has taken the
        // change in, with the time that takes, and the time is kept a moment longer for the
        // settled pass that follows (`StoreSettled`: task numbers, Spotlight, reminders).
        observers.append(CloudImports.observe(in: app.container) {
            guard UIApplication.shared.applicationState == .background else { return }
            let work = BackgroundWork.begin("Theo widgets")
            Task { @MainActor in
                // Merged into the main context a moment after the import ends.
                try? await Task.sleep(for: .milliseconds(800))
                WidgetBridge.writeNow()
                try? await Task.sleep(for: .seconds(SettleTiming.quiet + 0.5))
                // The face's snapshot, if it was only booked for later (a change a moment ago).
                await PhoneWatchLink.flushInBackground()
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
    /// `theo://group/<id>`; Today when it's gone), a task (`theo://task/<id>`; Recently Deleted
    /// or Today, with a word, when it's gone), the new-task field (`theo://quick-entry`), the
    /// Mac's Quick Add panel (`theo://quick-add`) and the focus timer (`theo://focus`). Anything
    /// else opens Today.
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
        #if os(iOS)
        // A sheet holding typed work (a stand, a group being edited, Import) stays, and so does the
        // page behind it, so nothing moves first. A task, a new task or the focus timer waits
        // until that sheet has closed (`runPendingFromOutside()`); a page is dropped.
        if hasOpenSheet && sheetHoldsWork {
            switch link {
            case .task, .quickEntry, .quickAdd, .focus:
                holdFromOutside(.link(url))
            case .page, .group, .savedView, .tag:
                break
            }
            return
        }
        #endif
        // From outside Theo (widgets, Control Center, Siri, Handoff), Today and a new task mean
        // today, as Go → Today does on the Mac, not a day stepped to earlier. A This Week
        // widget column names a day ahead (`?day=`): that day's page.
        if link == .page(.today) || link == .quickEntry || link == .quickAdd {
            stepToday(by: 0)
            if link == .page(.today), let day = TheoLink.day(in: url), DateText.dayDelta(day, today: dayStart) > 0 {
                showOnToday(day)
            }
        }
        switch link {
        case .task(let id):
            if let task = store.task(id: id), task.deletedAt == nil {
                // Also while a sheet is open on the iPhone (it's closed first).
                presentFromOutside(task)
            } else {
                showMissingTask(store.task(id: id))
            }
        case .quickEntry, .quickAdd:
            // The List widget's "+": that group's page first, so the new task goes into it
            // (`WidgetLinks.addTask(toGroup:)`). Gone since: the field where it would be anyway.
            if let id = WidgetLinks.groupToAdd(url), store.group(id: id) != nil {
                go(.group(id))
            }
            #if os(iOS)
            // Still on its way to the front: RootView asks again once the scene is active.
            if UIApplication.shared.applicationState != .active {
                QuickActions.pendingQuickEntry = true
            }
            #endif
            // A sheet left open (Details, Settings, the timer) closes first, as for a page.
            requestQuickEntryFromOutside()
        case .focus:
            // Closes other sheets first on iPhone and iPad; reopens the window on the Mac.
            presentFocusFromOutside()
        case .page, .group, .savedView, .tag:
            #if os(iOS)
            // From the icon, a widget or Siri: a sheet left open would stay in front of the page.
            // One holding typed work (a stand, a group being edited, Import) stays, and so does
            // the page behind it, as for a new task from outside.
            if hasOpenSheet {
                guard !sheetHoldsWork else { return }
                closeSheets()
            }
            #endif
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

    /// A link to a task that's no longer among the lists says why, instead of opening Today
    /// without a word: one in Recently Deleted opens that page, one gone for good (or not on
    /// this device yet) opens Today.
    private func showMissingTask(_ task: TaskItem?) {
        #if os(iOS)
        // The page and its word in front, as for a link to a page.
        if hasOpenSheet { closeSheets() }
        #endif
        if let task {
            go(.trash)
            let title = task.trimmedTitle
            show(title.isEmpty ? "That task is in Recently Deleted" : "“\(title)” is in Recently Deleted", symbol: "trash")
        } else {
            go(.today)
            // Only while iCloud can still bring it: signed out, nothing is on its way.
            let arriving = Persistence.storeKind == .cloud && sync.account != .noAccount && !sync.firstImportDone
            show(arriving ? "That task hasn't arrived from iCloud yet" : "That task isn't in Theo anymore", symbol: "link")
        }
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
}
