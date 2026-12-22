import Foundation
import Testing
@testable import TheoCore

@Suite("theo:// links")
struct TheoLinkTests {
    let sampleID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    private func link(_ text: String) -> TheoLink? {
        URL(string: text).flatMap { TheoLink(url: $0) }
    }

    @Test func pagesByName() {
        #expect(link("theo://today") == .page(.today))
        #expect(link("theo://plan") == .page(.plan))
        #expect(link("theo://upcoming") == .page(.upcoming))
        #expect(link("theo://priority") == .page(.priority))
        #expect(link("theo://matrix") == .page(.matrix))
        #expect(link("theo://overview") == .page(.overview))
        #expect(link("theo://alltasks") == .page(.allTasks))
        #expect(link("theo://all-tasks") == .page(.allTasks))
        #expect(link("theo://history") == .page(.history))
        #expect(link("theo://quick") == .page(.quickEntryList))
        #expect(link("theo://trash") == .page(.trash))
    }

    @Test func anyCaseIsRead() {
        #expect(link("THEO://Plan") == .page(.plan))
        #expect(link("theo://Group/11111111-2222-3333-4444-555555555555") == .group(sampleID))
        #expect(link("theo://task/11111111-2222-3333-4444-555555555555") == .task(sampleID))
    }

    @Test func actions() {
        #expect(link("theo://quick-entry") == .quickEntry)
        #expect(link("theo://quick-add") == .quickAdd)
        #expect(link("theo://focus") == .focus)
    }

    @Test func idsMustBeThere() {
        #expect(link("theo://group/") == nil)
        #expect(link("theo://group/not-an-id") == nil)
        #expect(link("theo://task") == nil)
        #expect(link("theo://view/12") == nil)
        #expect(link("theo://tag/") == nil)
    }

    @Test func otherLinksAreNotTheos() {
        #expect(link("https://plan") == nil)
        #expect(link("theo://somewhere") == nil)
        #expect(link("theo:plan") == nil)
    }

    @Test func tagsAreEscapedAndRead() {
        let tag = TheoLink.tag("bills due")
        #expect(tag.path == "tag/bills%20due")
        #expect(link("theo://tag/bills%20due") == .tag("bills due"))
        #expect(TheoLink(path: tag.path) == tag)
        let umlaut = TheoLink.tag("büro")
        #expect(TheoLink(path: umlaut.path) == umlaut)
    }

    @Test func everyLinkReadsBackItsOwnPath() {
        var links: [TheoLink] = TheoLink.Page.allCases.map { TheoLink.page($0) }
        links += [.group(sampleID), .savedView(sampleID), .tag("calls"), .task(sampleID), .quickEntry, .quickAdd, .focus]
        for item in links {
            #expect(TheoLink(path: item.path) == item)
            #expect(item.url.flatMap { TheoLink(url: $0) } == item)
        }
    }

    @Test func pathsAreLowerCaseNames() {
        #expect(TheoLink.page(.allTasks).path == "alltasks")
        #expect(TheoLink.page(.quickEntryList).path == "quick")
        #expect(TheoLink.group(sampleID).path == "group/11111111-2222-3333-4444-555555555555")
        #expect(TheoLink.task(sampleID).url?.absoluteString == "theo://task/11111111-2222-3333-4444-555555555555")
    }
}
