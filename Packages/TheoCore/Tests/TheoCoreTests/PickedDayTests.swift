import Foundation
import Testing
@testable import TheoCore

@Suite("A day picked in Shortcuts")
struct PickedDayTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
    }

    @Test func aDateAloneIsThatCalendarDay() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        #expect(boundary.start(ofPicked: date(12, 0)) == date(12, 4))
    }

    @Test func aMomentBelongsToItsLogicalDay() {
        let boundary = DayBoundary(startHour: 4, calendar: calendar)
        #expect(boundary.start(ofPicked: date(12, 1, 30)) == date(11, 4))
        #expect(boundary.start(ofPicked: date(12, 15)) == date(12, 4))
        #expect(boundary.start(ofPicked: date(12, 4)) == date(12, 4))
    }

    @Test func aDayStartingAtMidnight() {
        let boundary = DayBoundary(startHour: 0, calendar: calendar)
        #expect(boundary.start(ofPicked: date(12, 0)) == date(12, 0))
        #expect(boundary.start(ofPicked: date(12, 23, 59)) == date(12, 0))
    }

    @Test func aDayStartingAtNoon() {
        let boundary = DayBoundary(startHour: 12, calendar: calendar)
        #expect(boundary.start(ofPicked: date(12, 0)) == date(12, 12))
        #expect(boundary.start(ofPicked: date(12, 11)) == date(11, 12))
    }
}
