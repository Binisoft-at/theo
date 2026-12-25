import Foundation
import Testing
@testable import TheoCore

@Suite("Focus break")
struct FocusBreakTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func beacon(_ device: String = "mac-1", at offset: TimeInterval? = 600, minutes: Int = 10,
                title: String = "Write the report", written: TimeInterval = 0) -> FocusBeacon {
        FocusBeacon(device: device, place: "Mac", breakAt: offset.map { now.addingTimeInterval($0) },
                    breakMinutes: minutes, title: title, updatedAt: now.addingTimeInterval(written))
    }

    @Test func aBeaconSurvivesItsTrip() {
        let sent = beacon()
        let raw = sent.raw
        #expect(!raw.isEmpty)
        #expect(FocusBeacon(raw: raw) == sent)
        let stopped = beacon(at: nil)
        #expect(FocusBeacon(raw: stopped.raw)?.breakAt == nil)
        #expect(FocusBeacon(raw: "") == nil)
        #expect(FocusBeacon(raw: "{\"device\":1}") == nil)
        #expect(FocusBeacon(raw: "not json") == nil)
    }

    @Test func theSamePlanIsNotWrittenAgain() {
        let first = beacon(written: 0)
        #expect(first.samePlan(as: beacon(written: 30)))
        #expect(first.samePlan(as: beacon(at: 600.4)))
        #expect(!first.samePlan(as: beacon(at: 900)))
        #expect(!first.samePlan(as: beacon(at: nil)))
        #expect(!first.samePlan(as: beacon(minutes: 15)))
        #expect(!first.samePlan(as: beacon(title: "Plan the week")))
        #expect(!first.samePlan(as: beacon("iphone-1")))
        #expect(!first.samePlan(as: nil))
        #expect(beacon(at: nil).samePlan(as: beacon(at: nil, written: 99)))
    }

    @Test func theNewestWordWins() {
        let old = beacon(at: 600, written: 0)
        let newer = beacon(at: nil, written: 20)
        #expect(FocusBeacon.newest([old, newer]) == newer)
        #expect(FocusBeacon.newest([newer, old]) == newer)
        #expect(FocusBeacon.newest([]) == nil)
        // Equal times: the same pick in any order.
        let a = beacon(at: 600, written: 5)
        let b = beacon(at: 900, written: 5)
        #expect(FocusBeacon.newest([a, b]) == FocusBeacon.newest([b, a]))
    }

    @Test func anotherDevicesComingBreakIsBookedForItsStart() {
        let start = now.addingTimeInterval(600)
        #expect(FocusBreakPlan.alert(for: beacon(), ownDevice: "iphone-1", now: now, alerted: []) == .at(start))
        // Booked already: booked again for the same moment (it replaces itself).
        #expect(FocusBreakPlan.alert(for: beacon(), ownDevice: "iphone-1", now: now, alerted: [start]) == .at(start))
    }

    @Test func ownPausedOrStoppedTimersAskForNothing() {
        #expect(FocusBreakPlan.alert(for: beacon(), ownDevice: "mac-1", now: now, alerted: []) == .none)
        #expect(FocusBreakPlan.alert(for: beacon(at: nil), ownDevice: "iphone-1", now: now, alerted: []) == .none)
        #expect(FocusBreakPlan.alert(for: nil, ownDevice: "iphone-1", now: now, alerted: []) == .none)
        // A clock that's far off.
        #expect(FocusBreakPlan.alert(for: beacon(at: 7 * 3600), ownDevice: "iphone-1", now: now, alerted: []) == .none)
    }

    @Test func aBreakLearnedLateIsSaidOnceAndOnlyEarlyOn() {
        // Began a minute ago, nobody said so here: now.
        #expect(FocusBreakPlan.alert(for: beacon(at: -60), ownDevice: "iphone-1", now: now, alerted: []) == .now)
        // Said already.
        #expect(FocusBreakPlan.alert(for: beacon(at: -60), ownDevice: "iphone-1", now: now,
                                     alerted: [now.addingTimeInterval(-60)]) == .none)
        // An earlier break was said; this is a new one.
        #expect(FocusBreakPlan.alert(for: beacon(at: -60), ownDevice: "iphone-1", now: now,
                                     alerted: [now.addingTimeInterval(-3600)]) == .now)
        // Too far into the break, or over.
        #expect(FocusBreakPlan.alert(for: beacon(at: -240), ownDevice: "iphone-1", now: now, alerted: []) == .none)
        #expect(FocusBreakPlan.alert(for: beacon(at: -120, minutes: 1), ownDevice: "iphone-1", now: now, alerted: []) == .none)
    }

    @Test func anotherDevicesNothingNeverTakesBackTheMacsBreak() {
        let mac = beacon("mac-1", at: 600, written: 0)
        // The iPad's old paused timer, written later.
        let pad = FocusBeacon(device: "ipad-1", place: "iPad", breakAt: nil, breakMinutes: 10, title: "Focus",
                              updatedAt: now.addingTimeInterval(30))
        let decision = FocusBreakPlan.decide([mac, pad], ownDevice: "iphone-1", now: now, alerted: [])
        #expect(decision.alert == .at(now.addingTimeInterval(600)))
        #expect(decision.beacon == mac)
        // The Mac's own newer word does take it back.
        let stopped = beacon("mac-1", at: nil, written: 40)
        #expect(FocusBreakPlan.decide([mac, pad, stopped], ownDevice: "iphone-1", now: now, alerted: []).alert == .none)
        // This iPhone's own word is never followed.
        #expect(FocusBreakPlan.decide([beacon("iphone-1")], ownDevice: "iphone-1", now: now, alerted: []).alert == .none)
        #expect(FocusBreakPlan.decide([], ownDevice: "iphone-1", now: now, alerted: []) == BreakDecision(alert: .none, beacon: nil))
    }

    @Test func aBreakToSayNowComesBeforeOneAhead() {
        let soon = beacon("mac-1", at: 300)
        let later = FocusBeacon(device: "ipad-1", place: "iPad", breakAt: now.addingTimeInterval(900), breakMinutes: 10,
                                title: "Focus", updatedAt: now)
        #expect(FocusBreakPlan.decide([later, soon], ownDevice: "iphone-1", now: now, alerted: []).alert == .at(now.addingTimeInterval(300)))
        let begun = FocusBeacon(device: "ipad-1", place: "iPad", breakAt: now.addingTimeInterval(-30), breakMinutes: 10,
                                title: "Focus", updatedAt: now)
        let decision = FocusBreakPlan.decide([soon, begun], ownDevice: "iphone-1", now: now, alerted: [])
        #expect(decision.alert == .now)
        #expect(decision.beacon == begun)
    }

    @Test func saidBreaksAreRememberedAFew() {
        var alerted: [Date] = []
        for minute in 0..<10 { alerted = FocusBreakPlan.remembering(now.addingTimeInterval(Double(minute) * 60), in: alerted) }
        #expect(alerted.count == FocusBreakPlan.rememberedAlerts)
        #expect(alerted.last == now.addingTimeInterval(540))
        // The same start again isn't kept twice.
        let again = FocusBreakPlan.remembering(now.addingTimeInterval(540.3), in: alerted)
        #expect(again.count == FocusBreakPlan.rememberedAlerts)
        #expect(again.filter { abs($0.timeIntervalSince(now.addingTimeInterval(540))) < 1 }.count == 1)
    }

    @Test func holdingCountsUpToTenSeconds() {
        #expect(HoldToKeepWorking.seconds == 10)
        #expect(HoldToKeepWorking.progress(pressedAt: nil, now: now) == 0)
        #expect(HoldToKeepWorking.progress(pressedAt: now, now: now.addingTimeInterval(2.5)) == 0.25)
        #expect(HoldToKeepWorking.progress(pressedAt: now, now: now.addingTimeInterval(12)) == 1)
        #expect(HoldToKeepWorking.progress(pressedAt: now, now: now.addingTimeInterval(-1)) == 0)
        #expect(HoldToKeepWorking.secondsLeft(pressedAt: nil, now: now) == 10)
        #expect(HoldToKeepWorking.secondsLeft(pressedAt: now, now: now.addingTimeInterval(2.5)) == 8)
        #expect(HoldToKeepWorking.secondsLeft(pressedAt: now, now: now.addingTimeInterval(11)) == 0)
    }

    @Test func keepWorkingLengthsComeFromTheChoices() {
        #expect(HoldToKeepWorking.minutes(stored: 0) == 10)
        #expect(HoldToKeepWorking.minutes(stored: 15) == 15)
        #expect(HoldToKeepWorking.minutes(stored: 7) == 10)
        #expect(HoldToKeepWorking.choices.contains(HoldToKeepWorking.standardMinutes))
    }

    @Test func theBreakClockReadsLikeAClock() {
        #expect(BreakCountdown.text(600) == "10:00")
        #expect(BreakCountdown.text(582.2) == "9:43")
        #expect(BreakCountdown.text(5) == "0:05")
        #expect(BreakCountdown.text(0) == "0:00")
        #expect(BreakCountdown.text(-3) == "0:00")
    }

    @Test func mariasUltraRestLink() {
        let url = URL(string: SiblingApps.mariaUltraRest)
        #expect(url?.scheme == SiblingApps.mariaScheme)
        #expect(url?.host == "play")
        #expect(url?.lastPathComponent == "ultra-rest-short")
    }
}
