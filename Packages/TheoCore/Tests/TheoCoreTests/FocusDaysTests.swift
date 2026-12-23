import Foundation
import Testing
@testable import TheoCore

/// "Today: … focused" counts the focus of every device: each one shares its own day log.
@Suite("Focus totals across devices")
struct FocusDaysTests {
    @Test func focusDaysAddUpAcrossDevices() {
        let phone: [String: Double] = ["2026-12-22": 600, "2026-12-23": 3000]
        let mac: [String: Double] = ["2026-12-23": 1500]
        let watch: [String: Double] = ["2026-12-21": 900]
        #expect(FocusDays.total(on: "2026-12-23", logs: [phone, mac, watch]) == 4500)
        #expect(FocusDays.total(on: "2026-12-21", logs: [phone, mac, watch]) == 900)
        #expect(FocusDays.total(on: "2026-12-20", logs: [phone, mac, watch]) == 0)
        #expect(FocusDays.total(on: "2026-12-23", logs: []) == 0)
        // Days before the cut aren't shared; the cut day and later ones are.
        let log: [String: Double] = ["2026-11-30": 300, "2026-12-09": 600, "2026-12-10": 1200, "2026-12-23": 1800]
        #expect(FocusDays.trimmed(log, from: "2026-12-10") == ["2026-12-10": 1200, "2026-12-23": 1800])
        #expect(FocusDays.trimmed(log, from: "2027-01-01").isEmpty)
    }
}
