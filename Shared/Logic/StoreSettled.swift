import Foundation
import CoreData
import SwiftData
import TheoCore

/// One quiet moment after Theo's store changed, for everything that follows the store: task
/// numbers and repairs, the widgets, Spotlight, reminders and the calendar. Saves (here, from
/// Siri, a banner or a widget) and iCloud imports (other devices' changes) are gathered until
/// nothing has happened for a second and a half (`SettleTiming`; a stream of saves while typing
/// still settles every few seconds), and then each follower runs once, one after another in a
/// fixed order, instead of each waking on its own schedule and fetching the same tasks again.
/// Upkeep goes first: what it saves (a number, a repair) only starts one more quiet pass.
///
/// Followers keep their own entry points (writing now as Theo leaves the screen, a widget's
/// check-off, Settings): this only replaces their own waiting after saves and imports. Only
/// saves of the store a follower subscribed for count, never the tour's practice store.
@MainActor
final class StoreSettled {
    /// Who runs after a burst, in this order.
    enum Stage: Int, Comparable {
        /// Task numbers and repairs of what two devices did apart (`TaskNumbering`).
        case upkeep
        case widgets
        case spotlight
        case reminders
        case calendar

        static func < (a: Stage, b: Stage) -> Bool { a.rawValue < b.rawValue }
    }

    /// What a burst held.
    struct Burst {
        /// Something was saved to the store on this device.
        var saved = false
        /// iCloud brought other devices' changes.
        var imported = false
    }

    /// Calls `action` after every burst of saves and iCloud imports of `container` has settled,
    /// in `stage`'s turn. The follower lives as long as the app; the token is kept with the
    /// follower's other observers.
    static func observe(_ stage: Stage, in container: ModelContainer,
                        _ action: @escaping @MainActor (Burst) -> Void) -> NSObjectProtocol {
        let hub = hub(for: container)
        // After the followers of the same or an earlier stage, so equal stages keep their order.
        let index = hub.followers.firstIndex { $0.stage > stage } ?? hub.followers.count
        hub.followers.insert(Follower(stage: stage, action: action), at: index)
        return NSObject()
    }

    /// A save or an import of `container` is still waiting for its quiet moment: its
    /// followers haven't run yet (the watch writes its complications at once when it leaves the
    /// screen meanwhile).
    static func isSettling(_ container: ModelContainer) -> Bool {
        hubs[ObjectIdentifier(container)]?.burstStart != nil
    }

    private struct Follower {
        let stage: Stage
        let action: @MainActor (Burst) -> Void
    }

    /// One per store.
    private static var hubs: [ObjectIdentifier: StoreSettled] = [:]

    private static func hub(for container: ModelContainer) -> StoreSettled {
        let key = ObjectIdentifier(container)
        if let hub = hubs[key] { return hub }
        let hub = StoreSettled(container: container)
        hubs[key] = hub
        return hub
    }

    private let container: ModelContainer
    private var followers: [Follower] = []
    private var observers: [NSObjectProtocol] = []
    private var burst = Burst()
    /// When the burst waiting now began (nil: none waits).
    private var burstStart: Date?
    private var pending: Task<Void, Never>?

    private init(container: ModelContainer) {
        self.container = container
        observers.append(NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let saved = note.object as? ModelContext, saved.container === self.container,
                      StoreSettled.changedSomething(note) else { return }
                self.arrived(saved: true)
            }
        })
        // Only imports that brought something: most bring nothing (`CloudImports`).
        observers.append(CloudImports.observe(in: container) { [weak self] in self?.arrived(imported: true) })
    }

    /// A save or an import: the burst settles once it's been quiet for a moment.
    private func arrived(saved: Bool = false, imported: Bool = false) {
        if saved { burst.saved = true }
        if imported { burst.imported = true }
        let now = Date()
        let start = burstStart ?? now
        burstStart = start
        let wait = SettleTiming.wait(burstStart: start, now: now)
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            self?.settle()
        }
    }

    /// Everyone runs once, in order. What they save starts a new burst.
    private func settle() {
        pending = nil
        let settled = burst
        burst = Burst()
        burstStart = nil
        guard settled.saved || settled.imported else { return }
        for follower in followers {
            follower.action(settled)
        }
    }

    /// A save that inserted, changed or deleted something (not an empty one). One that doesn't
    /// say counts as a change. Also for others who follow saves on their own (the Thalia
    /// exchange, the watch's wait for an upload).
    nonisolated static func changedSomething(_ note: Notification) -> Bool {
        let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
        let lists = keys.compactMap { note.userInfo?[$0.rawValue] as? [PersistentIdentifier] }
        guard !lists.isEmpty else { return true }
        return lists.contains { !$0.isEmpty }
    }
}
