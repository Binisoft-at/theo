import Foundation
import Testing
@testable import TheoCore

@Suite("Focus timer on the Lock Screen")
struct FocusActivityTimesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func minutes(_ value: Double) -> TimeInterval { value * 60 }

    @Test func aRunningFocusEndsWhenItsStretchDoes() {
        let started = now.addingTimeInterval(-minutes(10))
        let times = FocusActivityTimes.make(
            startedAt: started, duration: minutes(50), pausedRemaining: nil,
            fullLength: minutes(50), isFocus: true, breakLength: minutes(10), now: now
        )
        #expect(times.phaseEnd == started.addingTimeInterval(minutes(50)))
        #expect(times.phaseStart == started)
        #expect(times.staleDate == times.phaseEnd)
        // The break starts by itself, so its end is known.
        #expect(times.breakEnd == times.phaseEnd.addingTimeInterval(minutes(10)))
    }

    @Test func afterResumeTheBarKeepsThePhasesWholeLength() {
        // 50 minutes, paused after 20, resumed now: the stretch is the 30 minutes left.
        let times = FocusActivityTimes.make(
            startedAt: now, duration: minutes(30), pausedRemaining: nil,
            fullLength: minutes(50), isFocus: true, breakLength: minutes(10), now: now
        )
        #expect(times.phaseEnd == now.addingTimeInterval(minutes(30)))
        #expect(times.phaseStart == now.addingTimeInterval(-minutes(20)))
    }

    @Test func fiveMinutesMoreMoveTheEndAndLengthenTheBar() {
        let started = now.addingTimeInterval(-minutes(40))
        let times = FocusActivityTimes.make(
            startedAt: started, duration: minutes(55), pausedRemaining: nil,
            fullLength: minutes(55), isFocus: true, breakLength: minutes(10), now: now
        )
        #expect(times.phaseEnd == started.addingTimeInterval(minutes(55)))
        #expect(times.phaseStart == started)
    }

    @Test func pausedNothingRunsOut() {
        let times = FocusActivityTimes.make(
            startedAt: now.addingTimeInterval(-minutes(30)), duration: minutes(50), pausedRemaining: minutes(20),
            fullLength: minutes(50), isFocus: true, breakLength: minutes(10), now: now
        )
        #expect(times.phaseEnd == now.addingTimeInterval(minutes(20)))
        #expect(times.phaseStart == now.addingTimeInterval(-minutes(30)))
        #expect(times.staleDate == nil)
        #expect(times.breakEnd == nil)
    }

    @Test func aBreakHasNoBreakAfterIt() {
        let times = FocusActivityTimes.make(
            startedAt: now.addingTimeInterval(-minutes(2)), duration: minutes(10), pausedRemaining: nil,
            fullLength: minutes(10), isFocus: false, breakLength: minutes(10), now: now
        )
        #expect(times.breakEnd == nil)
        #expect(times.staleDate == now.addingTimeInterval(minutes(8)))
    }

    @Test func theRangeIsNeverEmptyOrBackwards() {
        let times = FocusActivityTimes.make(
            startedAt: now, duration: 0, pausedRemaining: nil,
            fullLength: 0, isFocus: true, breakLength: 0, now: now
        )
        #expect(times.phaseStart < times.phaseEnd)
        // Without a record of the full length, what's left is the length.
        let fresh = FocusActivityTimes.make(
            startedAt: now, duration: minutes(25), pausedRemaining: minutes(25),
            fullLength: minutes(5), isFocus: true, breakLength: minutes(5), now: now
        )
        #expect(fresh.phaseStart == now)
        #expect(fresh.phaseEnd == now.addingTimeInterval(minutes(25)))
    }
}
