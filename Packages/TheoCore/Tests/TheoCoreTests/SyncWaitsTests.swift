import Foundation
import Testing
@testable import TheoCore

@Suite("Account switch")
struct AccountSwitchTests {
    @Test func theFirstAccountIsOnlyRemembered() {
        let outcome = AccountSwitch.outcome(of: .signedIn(id: "account-a"), remembered: nil)
        #expect(outcome == AccountSwitch.Outcome(isSwitch: false, remembered: "account-a"))
    }

    @Test func theSameAccountIsNoSwitch() {
        let outcome = AccountSwitch.outcome(of: .signedIn(id: "account-a"), remembered: "account-a")
        #expect(!outcome.isSwitch)
        #expect(outcome.remembered == "account-a")
    }

    @Test func anotherAccountIsASwitch() {
        let outcome = AccountSwitch.outcome(of: .signedIn(id: "account-b"), remembered: "account-a")
        #expect(outcome.isSwitch)
        #expect(outcome.remembered == "account-b")
    }

    @Test func anUnreadableIDTellsNothing() {
        #expect(AccountSwitch.outcome(of: .signedIn(id: nil), remembered: "account-a")
                == AccountSwitch.Outcome(isSwitch: false, remembered: "account-a"))
        #expect(AccountSwitch.outcome(of: .signedIn(id: ""), remembered: nil)
                == AccountSwitch.Outcome(isSwitch: false, remembered: nil))
    }

    @Test func signingOutCountsOnce() {
        let out = AccountSwitch.outcome(of: .signedOut, remembered: "account-a")
        #expect(out == AccountSwitch.Outcome(isSwitch: true, remembered: nil))
        // Still signed out at the next look, then signed in again: no second switch.
        #expect(!AccountSwitch.outcome(of: .signedOut, remembered: out.remembered).isSwitch)
        #expect(!AccountSwitch.outcome(of: .signedIn(id: "account-b"), remembered: out.remembered).isSwitch)
    }

    @Test func anUnclearAnswerChangesNothing() {
        #expect(AccountSwitch.outcome(of: .unclear, remembered: "account-a")
                == AccountSwitch.Outcome(isSwitch: false, remembered: "account-a"))
        #expect(AccountSwitch.outcome(of: .unclear, remembered: nil)
                == AccountSwitch.Outcome(isSwitch: false, remembered: nil))
    }
}

@Suite("First delivery and settling")
struct FirstSyncWaitTests {
    private let launch = Date(timeIntervalSince1970: 10_000)

    @Test func anEmptyPageWaitsWhileTheFirstDeliveryIsOnItsWay() {
        #expect(FirstSyncWait.showsPlaceholder(state: .waitingForFirstSync, hasTasks: false, since: launch,
                                               now: launch.addingTimeInterval(30), limit: FirstSyncWait.pageLimit))
    }

    @Test func tasksOrAnotherStateShowThePageAsUsual() {
        let now = launch.addingTimeInterval(5)
        #expect(!FirstSyncWait.showsPlaceholder(state: .waitingForFirstSync, hasTasks: true, since: launch,
                                                now: now, limit: FirstSyncWait.pageLimit))
        #expect(!FirstSyncWait.showsPlaceholder(state: .signedOut, hasTasks: false, since: launch,
                                                now: now, limit: FirstSyncWait.pageLimit))
        #expect(!FirstSyncWait.showsPlaceholder(state: .offline(lastSynced: nil, pending: false), hasTasks: false,
                                                since: launch, now: now, limit: FirstSyncWait.pageLimit))
        #expect(!FirstSyncWait.showsPlaceholder(state: .synced(launch), hasTasks: false, since: launch,
                                                now: now, limit: FirstSyncWait.pageLimit))
    }

    @Test func theWaitEndsAfterItsLimit() {
        #expect(!FirstSyncWait.showsPlaceholder(state: .waitingForFirstSync, hasTasks: false, since: launch,
                                                now: launch.addingTimeInterval(FirstSyncWait.pageLimit), limit: FirstSyncWait.pageLimit))
        #expect(FirstSyncWait.showsPlaceholder(state: .waitingForFirstSync, hasTasks: false, since: launch,
                                               now: launch.addingTimeInterval(44), limit: FirstSyncWait.watchLimit))
        #expect(!FirstSyncWait.showsPlaceholder(state: .waitingForFirstSync, hasTasks: false, since: launch,
                                                now: launch.addingTimeInterval(46), limit: FirstSyncWait.watchLimit))
        // A clock set back doesn't keep it waiting.
        #expect(!FirstSyncWait.showsPlaceholder(state: .waitingForFirstSync, hasTasks: false, since: launch,
                                                now: launch.addingTimeInterval(-600), limit: FirstSyncWait.pageLimit))
    }

    @Test func aBurstSettlesAfterAQuietMomentButNotTooLate() {
        #expect(SettleTiming.wait(burstStart: launch, now: launch) == SettleTiming.quiet)
        #expect(SettleTiming.wait(burstStart: launch, now: launch.addingTimeInterval(2)) == SettleTiming.quiet)
        #expect(SettleTiming.wait(burstStart: launch, now: launch.addingTimeInterval(5)) == 1)
        #expect(SettleTiming.wait(burstStart: launch, now: launch.addingTimeInterval(9)) == 0)
    }

    @Test func upkeepWaitsForTheFirstDeliverySinceComingBack() {
        let later = launch.addingTimeInterval(600)
        // A store that syncs: not before an import, at once after one.
        #expect(!UpkeepGate.mayRun(storeSyncs: true, imported: false, since: launch, now: later, patience: nil))
        #expect(UpkeepGate.mayRun(storeSyncs: true, imported: true, since: launch, now: launch, patience: nil))
        // A store on this device only: at once.
        #expect(UpkeepGate.mayRun(storeSyncs: false, imported: false, since: launch, now: launch, patience: nil))
        // With patience: once that long has passed, not before.
        #expect(!UpkeepGate.mayRun(storeSyncs: true, imported: false, since: launch,
                                   now: launch.addingTimeInterval(89), patience: 90))
        #expect(UpkeepGate.mayRun(storeSyncs: true, imported: false, since: launch,
                                  now: launch.addingTimeInterval(90), patience: 90))
        // A clock set back doesn't count as time that passed.
        #expect(!UpkeepGate.mayRun(storeSyncs: true, imported: false, since: launch,
                                   now: launch.addingTimeInterval(-600), patience: 90))
    }

    @Test func onlyRealProblemsGetAShortLine() {
        #expect(SyncState.signedOut.shortProblem == "Not signed in to iCloud")
        #expect(SyncState.uploadsFailing("iCloud storage is full").shortProblem == "Changes not syncing")
        #expect(SyncState.failing("Zone deleted").shortProblem == "Sync problem")
        #expect(SyncState.accountNeedsAttention.shortProblem != nil)
        #expect(SyncState.synced(launch).shortProblem == nil)
        #expect(SyncState.syncing.shortProblem == nil)
        #expect(SyncState.offline(lastSynced: nil, pending: true).shortProblem == nil)
        #expect(SyncState.waitingForFirstSync.shortProblem == nil)
    }
}
