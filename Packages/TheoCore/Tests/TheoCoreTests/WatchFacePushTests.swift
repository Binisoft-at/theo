import Foundation
import Testing
@testable import TheoCore

@Suite("Watch face push from the iPhone")
struct WatchFacePushSpacingTests {
    private let now = Date(timeIntervalSince1970: 50_000)

    @Test func theFirstOneGoesAtOnce() {
        #expect(WatchFacePush.wait(remaining: 50, lastSent: nil, now: now) == 0)
        #expect(WatchFacePush.wait(remaining: 3, lastSent: nil, now: now) == 0)
    }

    @Test func nothingGoesOnceTheDayIsUsedUp() {
        #expect(WatchFacePush.wait(remaining: 0, lastSent: nil, now: now) == nil)
        #expect(WatchFacePush.wait(remaining: -1, lastSent: now.addingTimeInterval(-3600), now: now) == nil)
    }

    /// Date arithmetic can be off by a hair (Linux): equal to within a millisecond.
    private func waits(_ wait: Double?, _ seconds: Double) -> Bool {
        guard let wait else { return false }
        return abs(wait - seconds) < 0.001
    }

    @Test func aBurstSendsOneAMinuteWhilePlentyIsLeft() {
        #expect(waits(WatchFacePush.wait(remaining: 40, lastSent: now.addingTimeInterval(-20), now: now), 40))
        #expect(WatchFacePush.wait(remaining: 20, lastSent: now.addingTimeInterval(-60), now: now) == 0)
        #expect(WatchFacePush.wait(remaining: 20, lastSent: now.addingTimeInterval(-600), now: now) == 0)
    }

    @Test func halfAnHourApartOnceFewAreLeft() {
        #expect(waits(WatchFacePush.wait(remaining: 19, lastSent: now.addingTimeInterval(-60), now: now), 29 * 60))
        #expect(WatchFacePush.wait(remaining: 1, lastSent: now.addingTimeInterval(-31 * 60), now: now) == 0)
    }

    @Test func aClockSetBackCountsAsJustSent() {
        #expect(waits(WatchFacePush.wait(remaining: 40, lastSent: now.addingTimeInterval(300), now: now), 60))
    }

    /// Theo only in the Smart Stack, or the day's transfers used up: the application context
    /// goes instead, a minute apart without a complication, half an hour apart with one.
    @Test func theContextIsSpacedToo() {
        #expect(WatchFacePush.contextWait(complicationOnFace: false, lastSent: nil, now: now) == 0)
        #expect(WatchFacePush.contextWait(complicationOnFace: true, lastSent: nil, now: now) == 0)
        #expect(abs(WatchFacePush.contextWait(complicationOnFace: false, lastSent: now.addingTimeInterval(-20), now: now) - 40) < 0.001)
        #expect(WatchFacePush.contextWait(complicationOnFace: false, lastSent: now.addingTimeInterval(-60), now: now) == 0)
        #expect(abs(WatchFacePush.contextWait(complicationOnFace: true, lastSent: now.addingTimeInterval(-60), now: now) - 29 * 60) < 0.001)
        #expect(WatchFacePush.contextWait(complicationOnFace: true, lastSent: now.addingTimeInterval(-31 * 60), now: now) == 0)
        // A clock set back counts as just sent.
        #expect(abs(WatchFacePush.contextWait(complicationOnFace: false, lastSent: now.addingTimeInterval(300), now: now) - 60) < 0.001)
    }
}

@Suite("The iPhone's snapshot on the watch face")
struct PhoneSnapshotRuleTests {
    private let made = Date(timeIntervalSince1970: 100_000)
    private var dayEnd: Date { made.addingTimeInterval(12 * 3600) }
    private var now: Date { made.addingTimeInterval(5) }

    @Test func aQuietWatchTakesIt() {
        let watch = PhoneSnapshot.WatchState(lastImport: made.addingTimeInterval(-600))
        #expect(PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: watch, lastTaken: nil, now: now))
        #expect(PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: PhoneSnapshot.WatchState(),
                                      lastTaken: nil, now: now))
    }

    @Test func aWatchICloudAlreadyCaughtUpKeepsItsOwn() {
        let watch = PhoneSnapshot.WatchState(lastImport: made.addingTimeInterval(60))
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: watch, lastTaken: nil, now: now))
    }

    @Test func aDeliveryRightAfterItDoesNotCount() {
        // It may have started before the iPhone's change reached iCloud.
        let watch = PhoneSnapshot.WatchState(lastImport: made.addingTimeInterval(3))
        #expect(PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: watch, lastTaken: nil, now: now))
        #expect(PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: watch, now: now))
    }

    @Test func anImportThatBeganBeforeTheChangeWasInICloudDoesNotCount() {
        // Began two seconds after the snapshot (before the iPhone's upload landed), ended late.
        let early = PhoneSnapshot.WatchState(lastImport: made.addingTimeInterval(15),
                                             lastImportStarted: made.addingTimeInterval(2))
        #expect(PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: early, lastTaken: nil, now: now))
        #expect(PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: early, now: now))
        // Began well after it: the watch's own copy has the change.
        let late = PhoneSnapshot.WatchState(lastImport: made.addingTimeInterval(30),
                                            lastImportStarted: made.addingTimeInterval(20))
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: late, lastTaken: nil, now: now))
        #expect(!PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: late, now: now))
    }

    @Test func aChangeOnTheWristThatTheIPhoneHasNotSeenWins() {
        let saved = made.addingTimeInterval(-120)
        // Not uploaded yet.
        let pending = PhoneSnapshot.WatchState(lastSave: saved)
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: made.addingTimeInterval(-10),
                                       watch: pending, lastTaken: nil, now: now))
        // Uploaded, but the iPhone last heard from iCloud before that.
        let uploaded = PhoneSnapshot.WatchState(lastSave: saved, lastSaveUploaded: saved.addingTimeInterval(8))
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: saved.addingTimeInterval(5),
                                       watch: uploaded, lastTaken: nil, now: now))
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil,
                                       watch: uploaded, lastTaken: nil, now: now))
        // The iPhone has it.
        #expect(PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: saved.addingTimeInterval(30),
                                      watch: uploaded, lastTaken: nil, now: now))
    }

    @Test func anOlderOneArrivingLateIsLeftAlone() {
        let watch = PhoneSnapshot.WatchState()
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: watch,
                                       lastTaken: made.addingTimeInterval(30), now: now))
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: watch, lastTaken: made, now: now))
        #expect(PhoneSnapshot.accepts(made: made, dayEnd: dayEnd, phoneImport: nil, watch: watch,
                                      lastTaken: made.addingTimeInterval(-30), now: now))
    }

    @Test func yesterdaysPageIsNotTaken() {
        #expect(!PhoneSnapshot.accepts(made: made, dayEnd: now, phoneImport: nil, watch: PhoneSnapshot.WatchState(),
                                       lastTaken: nil, now: now))
    }

    @Test func itStaysUntilICloudCatchesUp() {
        let quiet = PhoneSnapshot.WatchState(lastImport: made.addingTimeInterval(-600), lastSave: made.addingTimeInterval(-900))
        #expect(PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: quiet, now: made.addingTimeInterval(300)))
        var delivered = quiet
        delivered.lastImport = made.addingTimeInterval(45)
        #expect(!PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: delivered, now: made.addingTimeInterval(300)))
    }

    @Test func aChangeOnTheWristReplacesIt() {
        let changed = PhoneSnapshot.WatchState(lastSave: made.addingTimeInterval(20))
        #expect(!PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: changed, now: made.addingTimeInterval(30)))
    }

    @Test func itGoesWithItsDayOrAfterTwoHours() {
        let quiet = PhoneSnapshot.WatchState()
        #expect(!PhoneSnapshot.keeps(made: made, dayEnd: made.addingTimeInterval(60), watch: quiet,
                                     now: made.addingTimeInterval(60)))
        #expect(PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: quiet,
                                    now: made.addingTimeInterval(PhoneSnapshot.keepLimit - 1)))
        #expect(!PhoneSnapshot.keeps(made: made, dayEnd: dayEnd, watch: quiet,
                                     now: made.addingTimeInterval(PhoneSnapshot.keepLimit)))
    }

    /// Today's sync line on the watch: "Waiting to sync" from a save until its upload is through.
    @Test func watchStateUnsentUntilUploaded() {
        let saved = made.addingTimeInterval(-60)
        #expect(PhoneSnapshot.WatchState(lastSave: saved).hasUnsentChanges)
        #expect(!PhoneSnapshot.WatchState(lastSave: saved, lastSaveUploaded: saved.addingTimeInterval(8)).hasUnsentChanges)
        #expect(!PhoneSnapshot.WatchState().hasUnsentChanges)
        #expect(!PhoneSnapshot.WatchState(lastImport: made).hasUnsentChanges)
    }
}
