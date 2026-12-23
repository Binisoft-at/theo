import Foundation
import Testing
@testable import TheoCore

/// Made-up groups for Move to…: Work, Garden, and an Admin at the top and inside Work.
enum MoveSheetGroupsFixture {
    static let work = UUID()
    static let garden = UUID()
    static let workAdmin = UUID()
    static let admin = UUID()

    static let groups: [QuickParser.GroupRef] = [
        QuickParser.GroupRef(id: work, name: "Work"),
        QuickParser.GroupRef(id: garden, name: "Garden"),
        QuickParser.GroupRef(id: workAdmin, name: "Admin", parentID: work),
        QuickParser.GroupRef(id: admin, name: "Admin"),
    ]
}

@Suite("Move to…: a typed name finds the group that has it")
struct GroupNamesTests {
    /// Case and spaces don't make a second group; a longer name or nothing typed is no match.
    @Test func groupNamesFindsExistingIgnoringCaseAndSpaces() {
        let groups = MoveSheetGroupsFixture.groups
        #expect(GroupNames.existing(named: " work ", in: groups)?.id == MoveSheetGroupsFixture.work)
        #expect(GroupNames.existing(named: "GARDEN", in: groups)?.id == MoveSheetGroupsFixture.garden)
        #expect(GroupNames.existing(named: "Workshop", in: groups)?.id == nil)
        #expect(GroupNames.existing(named: "Gard", in: groups)?.id == nil)
        #expect(GroupNames.existing(named: "", in: groups)?.id == nil)
        #expect(GroupNames.existing(named: "   ", in: groups)?.id == nil)
    }

    /// Two groups with the name: the top-level one, whatever the order.
    @Test func groupNamesPrefersTopLevel() {
        #expect(GroupNames.existing(named: "admin", in: MoveSheetGroupsFixture.groups)?.id == MoveSheetGroupsFixture.admin)
    }
}

/// Today is Wednesday 23 December 2026 in Vienna (the logical day starts at 4:00).
enum TypedDayFixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Vienna")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    static let today = date(2026, 12, 23, 4)

    static func day(_ text: String) -> Date? {
        TypedDay.day(in: text, today: today, calendar: calendar)
    }
}

@Suite("Plan for…: a typed day")
struct TypedDayTests {
    /// German and English, full and short weekdays, a day.month date into the new year.
    @Test func typedDayReadsBothLanguages() {
        let friday = TypedDayFixture.date(2026, 12, 25)
        #expect(TypedDayFixture.day("Freitag") == friday)
        #expect(TypedDayFixture.day("fri") == friday)
        #expect(TypedDayFixture.day("Fr") == friday)
        #expect(TypedDayFixture.day("Friday") == friday)
        #expect(TypedDayFixture.day("morgen") == TypedDayFixture.date(2026, 12, 24))
        #expect(TypedDayFixture.day("tomorrow") == TypedDayFixture.date(2026, 12, 24))
        #expect(TypedDayFixture.day("in 3 days") == TypedDayFixture.date(2026, 12, 26))
        #expect(TypedDayFixture.day("2.1.") == TypedDayFixture.date(2027, 1, 2))
    }

    /// A time alone, nothing, or a day that's over plans nothing.
    @Test func typedDayNeedsADayStillAhead() {
        #expect(TypedDayFixture.day("um 9") == nil)
        #expect(TypedDayFixture.day("") == nil)
        #expect(TypedDayFixture.day("Book train tickets") == nil)
        #expect(TypedDayFixture.day("1.12.2026") == nil)
        #expect(TypedDayFixture.day("heute") == TypedDayFixture.date(2026, 12, 23))
    }
}

@Suite("More / Fewer Power Hours")
struct PowerHoursStepTests {
    /// One preset up or down; the largest stays, the smallest goes to none.
    @Test func powerHoursStepWalksPresets() {
        #expect(PowerHours.step(0.25, by: 1) == 0.5)
        #expect(PowerHours.step(1.5, by: 1) == 2)
        #expect(PowerHours.step(1.5, by: -1) == 1)
        #expect(PowerHours.step(4, by: 1) == 4)
        #expect(PowerHours.step(0, by: 1) == 0.1)
        #expect(PowerHours.step(0.1, by: -1) == 0)
        #expect(PowerHours.step(6, by: 1) == 6)
        #expect(PowerHours.step(6, by: -1) == 4)
    }
}
