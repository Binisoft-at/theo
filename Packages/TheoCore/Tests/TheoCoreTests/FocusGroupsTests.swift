import Foundation
import Testing
@testable import TheoCore

/// A made-up tree: Work with Clients inside it (and Archive inside Clients), Home on its own.
private struct FocusGroupsSampleTree {
    let work = UUID()
    let clients = UUID()
    let archive = UUID()
    let home = UUID()

    var nodes: [FocusGroups.Node] {
        [
            FocusGroups.Node(id: work, parent: nil),
            FocusGroups.Node(id: clients, parent: work),
            FocusGroups.Node(id: archive, parent: clients),
            FocusGroups.Node(id: home, parent: nil),
        ]
    }
}

@Suite("Focus filter groups")
struct FocusGroupsTests {
    private let tree = FocusGroupsSampleTree()

    @Test func noFilterShowsEverything() {
        #expect(FocusGroups.shown(chosen: nil, in: tree.nodes) == nil)
        #expect(FocusGroups.shown(chosen: [], in: tree.nodes) == nil)
    }

    @Test func aGroupBringsEveryGroupInsideIt() {
        let shown = FocusGroups.shown(chosen: [tree.work], in: tree.nodes)
        let expected: Set<UUID> = [tree.work, tree.clients, tree.archive]
        #expect(shown == expected)
    }

    @Test func aSubgroupLeavesItsParentOut() {
        let shown = FocusGroups.shown(chosen: [tree.clients], in: tree.nodes)
        let expected: Set<UUID> = [tree.clients, tree.archive]
        #expect(shown == expected)
    }

    @Test func groupsThatAreGoneAreIgnored() {
        let gone = UUID()
        let expected: Set<UUID> = [tree.home]
        #expect(FocusGroups.shown(chosen: [tree.home, gone], in: tree.nodes) == expected)
        // Only groups that are gone: everything shows rather than an empty page.
        #expect(FocusGroups.shown(chosen: [gone], in: tree.nodes) == nil)
    }

    @Test func aLoopInTheTreeEnds() {
        let a = UUID()
        let b = UUID()
        let loop = [FocusGroups.Node(id: a, parent: b), FocusGroups.Node(id: b, parent: a)]
        let expected: Set<UUID> = [a, b]
        #expect(FocusGroups.shown(chosen: [a], in: loop) == expected)
        let parents = FocusGroups.parents(loop)
        #expect(FocusGroups.criteria(forGroup: a, parents: parents) == a.uuidString + " " + b.uuidString)
    }

    @Test func criteriaNameTheGroupAndEveryGroupAroundIt() {
        let parents = FocusGroups.parents(tree.nodes)
        let criteria = FocusGroups.criteria(forGroup: tree.archive, parents: parents)
        let expected = [tree.archive, tree.clients, tree.work].map { $0.uuidString }.joined(separator: " ")
        #expect(criteria == expected)
        #expect(FocusGroups.criteria(forGroup: tree.home, parents: parents) == tree.home.uuidString)
        #expect(FocusGroups.criteria(forGroup: nil, parents: parents) == FocusGroups.noGroup)
    }

    @Test func remindersOfTheChosenGroupsComeThrough() {
        let parents = FocusGroups.parents(tree.nodes)
        let inArchive = FocusGroups.criteria(forGroup: tree.archive, parents: parents)
        let atHome = FocusGroups.criteria(forGroup: tree.home, parents: parents)
        let quickEntry = FocusGroups.criteria(forGroup: nil, parents: parents)
        #expect(FocusGroups.letsThrough(inArchive, chosen: [tree.work]))
        #expect(FocusGroups.letsThrough(inArchive, chosen: [tree.clients]))
        #expect(!FocusGroups.letsThrough(atHome, chosen: [tree.work]))
        #expect(!FocusGroups.letsThrough(quickEntry, chosen: [tree.work]))
        // A Focus on a subgroup keeps its parent's own reminders quiet.
        let atWork = FocusGroups.criteria(forGroup: tree.work, parents: parents)
        #expect(!FocusGroups.letsThrough(atWork, chosen: [tree.clients]))
    }

    @Test func notificationsWithoutCriteriaAlwaysComeThrough() {
        #expect(FocusGroups.letsThrough(nil, chosen: [tree.work]))
        #expect(FocusGroups.letsThrough("", chosen: [tree.work]))
    }

    @Test func labelNamesOneOrTwoGroupsAndCountsTheRest() {
        #expect(FocusGroups.label([]) == "")
        #expect(FocusGroups.label(["Work"]) == "Work")
        #expect(FocusGroups.label(["Work", "Errands"]) == "Work, Errands")
        #expect(FocusGroups.label(["Work", "Errands", "Garden"]) == "Work +2")
    }
}
