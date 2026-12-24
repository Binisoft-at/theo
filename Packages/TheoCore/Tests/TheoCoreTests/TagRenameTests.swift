import Foundation
import Testing
@testable import TheoCore

@Suite("Tag rename")
struct TagRenameTests {
    @Test func renameCleansTheNewName() {
        #expect(Tags.renamed(["arbeit", "buero"], from: "buero", to: "Büro") == ["arbeit", "büro"])
        #expect(Tags.renamed(["arbeit", "buero"], from: "#buero", to: "#Deep Work") == ["arbeit", "deep-work"])
    }

    @Test func aNameAlreadyThereMerges() {
        #expect(Tags.renamed(["büro", "buero"], from: "buero", to: "büro") == ["büro"])
        #expect(Tags.renamed(["buero", "home", "büro"], from: "buero", to: "büro") == ["büro", "home"])
    }

    @Test func emptyNamesChangeNothing() {
        #expect(Tags.renamed(["a"], from: "a", to: "  ") == ["a"])
        #expect(Tags.renamed(["a"], from: "", to: "b") == ["a"])
        #expect(Tags.renamed(["a", "b"], from: "c", to: "d") == ["a", "b"])
    }

    @Test func removeTakesOnlyThatTag() {
        #expect(Tags.removed(["arbeit", "buero", "home"], "buero") == ["arbeit", "home"])
        #expect(Tags.removed(["arbeit"], "#Arbeit") == [])
        #expect(Tags.removed(["arbeit"], " ") == ["arbeit"])
    }
}
