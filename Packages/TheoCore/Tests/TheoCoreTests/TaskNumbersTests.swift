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

    @Test func prefixClashOlderGroupKeepsIt() {
        // "Steuer" and "Stammloop" both got "ST", on two devices while apart.
        let older = TaskNumbers.PrefixHolder(id: "a", createdAt: at(1), name: "Steuer", prefix: "ST")
        let newer = TaskNumbers.PrefixHolder(id: "b", createdAt: at(2), name: "Stammloop", prefix: "ST")
        #expect(TaskNumbers.settlePrefixes([older, newer]) == ["b": "STA"])
        // A deleted group's prefix isn't handed out again.
        #expect(TaskNumbers.settlePrefixes([older, newer], alsoTaken: ["STA"]) == ["b": "STAM"])
    }

    @Test func prefixTIsNeverAGroupPrefix() {
        // Typed by hand: "T" is the prefix of every task's own ID, even on the oldest group.
        let typed = TaskNumbers.PrefixHolder(id: "g", createdAt: at(1), name: "Tennis", prefix: "T")
        let other = TaskNumbers.PrefixHolder(id: "h", createdAt: at(2), name: "Haushalt", prefix: "HA")
        #expect(TaskNumbers.settlePrefixes([typed, other]) == ["g": "TE"])
    }

    @Test func prefixesWithoutClashStayUnchanged() {
        let groups = [
            TaskNumbers.PrefixHolder(id: "a", createdAt: at(1), name: "Steuer", prefix: "ST"),
            TaskNumbers.PrefixHolder(id: "b", createdAt: at(2), name: "Haushalt", prefix: "HA"),
            TaskNumbers.PrefixHolder(id: "c", createdAt: at(3), name: "Geld & Finanzen", prefix: "GF"),
            TaskNumbers.PrefixHolder(id: "d", createdAt: at(4), name: "Garten", prefix: nil),
        ]
        #expect(TaskNumbers.settlePrefixes(groups).isEmpty)
    }

    @Test func prefixSettlingIsTheSameInAnyInputOrder() {
        let groups = [
            TaskNumbers.PrefixHolder(id: "a", createdAt: at(1), name: "Steuer", prefix: "ST"),
            TaskNumbers.PrefixHolder(id: "b", createdAt: at(2), name: "Stammloop", prefix: "ST"),
            TaskNumbers.PrefixHolder(id: "c", createdAt: at(3), name: "Studium", prefix: "ST"),
        ]
        let forward = TaskNumbers.settlePrefixes(groups)
        let backward = TaskNumbers.settlePrefixes(Array(groups.reversed()))
        #expect(forward == backward)
        #expect(forward == ["b": "STA", "c": "STU"])
    }
}
