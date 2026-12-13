import Foundation
import Testing
@testable import TheoCore

@Suite("Today's title for other days")
struct PageNameTests {
    let today = DayBoundary().start(of: Date(timeIntervalSince1970: 1_800_000_000))

    func shifted(_ days: Int) -> Date { DayBoundary().dayStart(byAdding: days, to: today) }

    @Test func nearDaysHaveNames() {
        #expect(DateText.pageName(today, today: today) == "Today")
        #expect(DateText.pageName(shifted(-1), today: today) == "Yesterday")
        #expect(DateText.pageName(shifted(1), today: today) == "Tomorrow")
    }

    @Test func otherDaysShowTheirDate() {
        #expect(DateText.pageName(shifted(3), today: today) == DateText.shortDay(shifted(3)))
        #expect(DateText.pageName(shifted(-5), today: today) == DateText.shortDay(shifted(-5)))
    }
}
