import Foundation
import Testing
@testable import TheoCore

@Suite("Task IDs")
struct TaskNumbersTests {
    func at(_ minutes: Double) -> Date { Date(timeIntervalSince1970: 1_800_000_000 + minutes * 60) }

    @Test func existingTasksAreNumberedInTheOrderTheyWereCreated() {
        let records = [
            TaskNumbers.Record(id: "c", createdAt: at(3), groupID: "SL"),
            TaskNumbers.Record(id: "a", createdAt: at(1), groupID: nil),
            TaskNumbers.Record(id: "b", createdAt: at(2), groupID: "SL"),
        ]
        let changes = Dictionary(uniqueKeysWithValues: TaskNumbers.assign(records).map { ($0.id, $0) })
        #expect(changes["a"]?.number == 1)
        #expect(changes["b"]?.number == 2)
        #expect(changes["c"]?.number == 3)
        #expect(changes["a"]?.groupNumber == nil)
        #expect(changes["b"]?.groupNumber == TaskNumbers.GroupNumber(groupID: "SL", number: 1))
        #expect(changes["c"]?.groupNumber == TaskNumbers.GroupNumber(groupID: "SL", number: 2))
    }

    @Test func numbersNeverChangeOnceGiven() {
        let records = [
            TaskNumbers.Record(id: "a", createdAt: at(1), groupID: "SL", number: 7,
                               groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 4)),
            TaskNumbers.Record(id: "new", createdAt: at(9), groupID: "SL"),
        ]
        let changes = TaskNumbers.assign(records)
        #expect(changes == [TaskNumbers.Change(id: "new", number: 8, groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 5))])
        // Run again with the result: nothing more to do.
        let settled = [records[0], TaskNumbers.Record(id: "new", createdAt: at(9), groupID: "SL", number: 8,
                                                      groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 5))]
        #expect(TaskNumbers.assign(settled).isEmpty)
    }

    @Test func aClashBetweenTwoDevicesGoesToTheNewerTaskTheSameWayEverywhere() {
        // Both devices handed out T-5 and SL-3 while apart.
        let older = TaskNumbers.Record(id: "x", createdAt: at(1), groupID: "SL", number: 5,
                                       groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 3))
        let newer = TaskNumbers.Record(id: "y", createdAt: at(2), groupID: "SL", number: 5,
                                       groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 3))
        let one = TaskNumbers.assign([older, newer])
        let other = TaskNumbers.assign([newer, older])
        #expect(one == other)
        #expect(one == [TaskNumbers.Change(id: "y", number: 6, groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 4))])
    }

    @Test func aTaskMovedToAnotherGroupGetsANumberThereAndKeepsItsMainNumber() {
        let records = [
            TaskNumbers.Record(id: "a", createdAt: at(1), groupID: "HB", number: 3,
                               groupNumber: TaskNumbers.GroupNumber(groupID: "SL", number: 2)),
            TaskNumbers.Record(id: "b", createdAt: at(2), groupID: "HB", number: 4,
                               groupNumber: TaskNumbers.GroupNumber(groupID: "HB", number: 1)),
        ]
        #expect(TaskNumbers.assign(records) == [TaskNumbers.Change(id: "a", number: nil, groupNumber: TaskNumbers.GroupNumber(groupID: "HB", number: 2))])
    }

    @Test func groupNumbersRoundTrip() {
        let number = TaskNumbers.GroupNumber(groupID: "6F1A2C3D-0000-4000-8000-000000000001", number: 12)
        #expect(TaskNumbers.GroupNumber(raw: number.raw) == number)
        #expect(TaskNumbers.GroupNumber(raw: "nonsense") == nil)
        #expect(TaskNumbers.GroupNumber(raw: ":3") == nil)
    }

    @Test func prefixesComeFromTheNameAndNeverClash() {
        #expect(TaskNumbers.defaultPrefix(for: "Geld & Finanzen") == "GF")
        #expect(TaskNumbers.defaultPrefix(for: "Business Software") == "BS")
        #expect(TaskNumbers.defaultPrefix(for: "Haushalt") == "HA")
        #expect(TaskNumbers.defaultPrefix(for: "Haushalt", taken: ["HA"]) == "HAU")
        #expect(TaskNumbers.defaultPrefix(for: "Ab", taken: ["AB"]) == "AB2")
        // Never the Theo-wide "T".
        #expect(TaskNumbers.defaultPrefix(for: "T") != "T")
        #expect(TaskNumbers.cleanPrefix(" sl-1! ") == "SL1")
    }

    @Test func idsAreRecognisedInSearch() {
        #expect(TaskNumbers.parseLabel("sl-12")?.prefix == "SL")
        #expect(TaskNumbers.parseLabel("T-57")?.number == 57)
        #expect(TaskNumbers.parseLabel("Rechnung") == nil)
        #expect(TaskNumbers.parseLabel("SL-0") == nil)
    }
}
