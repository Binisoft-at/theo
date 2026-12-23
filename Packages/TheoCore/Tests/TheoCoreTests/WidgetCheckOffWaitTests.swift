import Foundation
import Testing
@testable import TheoCore

@Suite("Ticks from the Mac's widgets wait for iCloud")
struct WidgetCheckOffWaitTests {
    private let launch = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func checkOffsWaitForTheFirstDeliveryAtMost45Seconds() {
        // Ticks noted, iCloud, nothing delivered yet: they wait...
        #expect(WidgetCheckOffWait.waits(hasPending: true, syncs: true, imported: false, since: launch,
                                         now: launch.addingTimeInterval(10)))
        #expect(WidgetCheckOffWait.waits(hasPending: true, syncs: true, imported: false, since: launch,
                                         now: launch.addingTimeInterval(44)))
        // ...but never 45 seconds or more after the start.
        #expect(!WidgetCheckOffWait.waits(hasPending: true, syncs: true, imported: false, since: launch,
                                          now: launch.addingTimeInterval(45)))
        // The first delivery ends the wait at once.
        #expect(!WidgetCheckOffWait.waits(hasPending: true, syncs: true, imported: true, since: launch,
                                          now: launch.addingTimeInterval(10)))
    }

    @Test func nothingWaitsWithoutTicksOrICloud() {
        // Nothing noted.
        #expect(!WidgetCheckOffWait.waits(hasPending: false, syncs: true, imported: false, since: launch,
                                          now: launch.addingTimeInterval(10)))
        // A store on this Mac only: no delivery will come.
        #expect(!WidgetCheckOffWait.waits(hasPending: true, syncs: false, imported: false, since: launch,
                                          now: launch.addingTimeInterval(10)))
        // A clock set back since the start doesn't keep them waiting.
        #expect(!WidgetCheckOffWait.waits(hasPending: true, syncs: true, imported: false, since: launch,
                                          now: launch.addingTimeInterval(-60)))
    }
}
