#if os(iOS)
import Foundation
import WatchConnectivity
import TheoCore

/// iPhone: hands each new snapshot of today's page straight to the watch, whose face then shows
/// a change made here within seconds, without waiting for iCloud to deliver it to the watch
/// (which can take minutes). watchOS wakes Theo on the watch for it while one of Theo's
/// complications is on the face; the watch writes it for its complications and keeps it until
/// its own copy of the tasks has caught up (`WatchPhoneLink`, `PhoneSnapshot`).
///
/// Only with a paired watch that has Theo, and only where the tasks sync through iCloud. With
/// one of its complications on the face it goes as complication data, which watchOS allows about
/// 50 times a day, so they are spaced out (`WatchFacePush`). Without one (Theo only in the Smart
/// Stack), or once the day's allowance is used up, it goes as the application context instead:
/// no daily cap, only the newest is kept, and watchOS hands it over when it chooses; spaced out
/// too (`WatchFacePush.contextWait`). Started by `WidgetBridge`; the writer hands over every
/// snapshot it writes (`WidgetSnapshotWriter.didWrite`).
@MainActor
enum PhoneWatchLink {
    /// How a snapshot reaches the watch: as complication data, or as the application context.
    private enum Route {
        case face
        case context
    }

    /// A snapshot waiting to go, and when iCloud had last delivered to the iPhone as it was made.
    private struct Waiting {
        var snapshot: WidgetSnapshot
        var phoneImport: Date?
    }

    private static var delegate: PhoneWatchSessionDelegate?
    private static var waiting: Waiting?
    /// A later transfer, booked while the last one went out a moment ago.
    private static var scheduled: Task<Void, Never>?
    /// When the booked transfer goes (nil while none is booked).
    private static var bookedFor: Date?
    private static var lastSent: Date?
    /// The last snapshot handed on: one that only a Focus change rewrote on the iPhone is the
    /// same for the watch and isn't sent again (the day's transfers are few).
    private static var lastHanded: WidgetSnapshot?

    /// The connection to the watch is set up (never on an iPad, which has none): only then is
    /// a snapshot built for it.
    static var isRunning: Bool { delegate != nil }

    /// Sets up the connection to the watch (iPhone only: an iPad has none).
    static func start() {
        guard delegate == nil, WCSession.isSupported() else { return }
        let sessionDelegate = PhoneWatchSessionDelegate()
        delegate = sessionDelegate
        let session = WCSession.default
        session.delegate = sessionDelegate
        session.activate()
    }

    /// A new snapshot was written: on to the watch, now or as soon as the day's allowance lets
    /// it go (only the newest is sent).
    static func send(_ snapshot: WidgetSnapshot) {
        guard delegate != nil else { return }
        var forWatch = snapshot
        // The watch has no "This Week" widget: a smaller transfer.
        forWatch.week = nil
        forWatch.usualPowerHours = nil
        // Nor does it show Theo's figure: changing that setting sends nothing.
        forWatch.buddy = nil
        if let lastHanded, lastHanded.hasSameContent(as: forWatch) { return }
        lastHanded = forWatch
        // Read now: by the time a booked transfer goes, iCloud may have delivered more than
        // this snapshot shows. When the last delivery began (its end only when that isn't
        // known): one that began before a change from the wrist reached iCloud hasn't brought it.
        let sync = AppModel.shared?.sync
        waiting = Waiting(snapshot: forWatch, phoneImport: sync?.lastImportStarted ?? sync?.lastImport)
        sendWhenAllowed()
    }

    /// Sends what's waiting if the watch can take it: at once, or later as `WatchFacePush`
    /// spaces them. Also asked once the session is ready and whenever the watch's state changes
    /// (paired, Theo installed, a complication put on the face).
    fileprivate static func sendWhenAllowed() {
        guard waiting != nil, scheduled == nil else { return }
        let session = WCSession.default
        guard let route = reach(session) else { return }
        let wait: TimeInterval
        switch route {
        case .face:
            guard let faceWait = WatchFacePush.wait(remaining: session.remainingComplicationUserInfoTransfers,
                                                    lastSent: lastSent, now: Date()) else { return }
            wait = faceWait
        case .context:
            wait = WatchFacePush.contextWait(complicationOnFace: session.isComplicationEnabled, lastSent: lastSent, now: Date())
        }
        guard wait > 0 else {
            transfer(on: session)
            return
        }
        bookedFor = Date().addingTimeInterval(wait)
        scheduled = Task { @MainActor in
            try? await Task.sleep(for: .seconds(wait))
            // Sent early instead (`sendBeforeSuspension`): a newer booking isn't touched.
            guard !Task.isCancelled else { return }
            PhoneWatchLink.scheduled = nil
            PhoneWatchLink.bookedFor = nil
            PhoneWatchLink.sendWhenAllowed()
        }
    }

    /// Theo is leaving the screen and iOS suspends it in a moment: a transfer booked for later
    /// would only go at the next launch, and the last of a burst of changes (the one that
    /// matters) would never reach the face. While plenty of the day's allowance is left, it
    /// goes now (`WidgetBridge` calls this after its last write).
    static func sendBeforeSuspension() {
        guard waiting != nil, let booked = scheduled else { return }
        let session = WCSession.default
        guard mayGoEarly(session, keeping: WatchFacePush.plentyLeft) else { return }
        booked.cancel()
        scheduled = nil
        bookedFor = nil
        transfer(on: session)
    }

    /// iCloud woke Theo in the background with a change, and iOS suspends it once the widgets
    /// are written: a transfer booked for later would wait for the next wake, and the face
    /// would keep the older state. One due within 20 seconds is waited for; a later one goes
    /// now while the day's allowance is far from low (`WidgetBridge`, before it lets go).
    static func flushInBackground() async {
        guard waiting != nil, let due = bookedFor else { return }
        let left = due.timeIntervalSinceNow
        if left <= 20 {
            try? await Task.sleep(for: .seconds(max(0, left) + 0.5))
            return
        }
        let session = WCSession.default
        guard mayGoEarly(session, keeping: 2 * WatchFacePush.plentyLeft) else { return }
        scheduled?.cancel()
        scheduled = nil
        bookedFor = nil
        transfer(on: session)
    }

    /// How the snapshot can reach the watch now: the session is up, a watch is paired and Theo
    /// is on it. As complication data while one of its complications is on the face and the
    /// day's allowance lasts (watchOS wakes Theo for it at once), otherwise as the application
    /// context (Theo only in the Smart Stack). Nil: no watch to send to.
    private static func reach(_ session: WCSession) -> Route? {
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return nil }
        if session.isComplicationEnabled && session.remainingComplicationUserInfoTransfers > 0 { return .face }
        return .context
    }

    /// A booked transfer may go early (Theo is about to be suspended): as complication data
    /// while at least `minimum` of the day's are left, as the application context while no
    /// complication is on the face (a minute apart anyway). Once the day's allowance is used
    /// up with a complication on the face, the context keeps its half hour, like complication
    /// data that runs low.
    private static func mayGoEarly(_ session: WCSession, keeping minimum: Int) -> Bool {
        guard let route = reach(session) else { return false }
        if route == .context { return !session.isComplicationEnabled }
        return session.remainingComplicationUserInfoTransfers >= minimum
    }

    private static func transfer(on session: WCSession) {
        guard let route = reach(session), let item = waiting, let data = try? item.snapshot.encoded() else { return }
        waiting = nil
        var info: [String: Any] = [WatchFacePush.snapshotKey: data]
        if let phoneImport = item.phoneImport {
            info[WatchFacePush.phoneImportKey] = phoneImport
        }
        switch route {
        case .face:
            // Only the newest counts: one still on its way is replaced.
            for outstanding in session.outstandingUserInfoTransfers where outstanding.isCurrentComplicationInfo {
                outstanding.cancel()
            }
            session.transferCurrentComplicationUserInfo(info)
        case .context:
            // Only the newest is kept anyway.
            try? session.updateApplicationContext(info)
        }
        lastSent = Date()
    }
}

/// The session's messages arrive on a queue of its own; each one is handed to the main actor.
private final class PhoneWatchSessionDelegate: NSObject, WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        guard activationState == .activated else { return }
        Task { @MainActor in PhoneWatchLink.sendWhenAllowed() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Another watch was chosen in the Watch app: the session starts over for it.
    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in PhoneWatchLink.sendWhenAllowed() }
    }
}
#endif
