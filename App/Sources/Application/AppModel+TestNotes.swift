import Foundation
#if os(iOS)
import UIKit
#endif

extension AppModel {
    /// Where the owner is, in a few words, for a test note: "Today · Task Details". Groups,
    /// tags and saved views aren't named: the note says which kind of page it was.
    var testNoteScreen: String {
        var parts = [testNotePage]
        if detailTask != nil { parts.append("Task Details") }
        if standTask != nil { parts.append("Stand") }
        if standOverview != nil { parts.append("Stand Overview") }
        if reviewDay != nil { parts.append("Day Review") }
        if showFocus || focus != nil { parts.append(showFocus ? "Focus Timer" : "Focus running") }
        if mailDetailKey != nil { parts.append("Mail Details") }
        if groupEditor != nil { parts.append("Group Editor") }
        if showImport { parts.append("Import") }
        if showCalendar { parts.append("Calendar Appointments") }
        if planBatch != nil { parts.append("Plan…") }
        if tour != nil { parts.append("Tour") }
        if showSettings { parts.append("Settings") }
        return parts.joined(separator: " · ")
    }

    private var testNotePage: String {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            switch phoneTab {
            case .today: return "Today"
            case .plan: return "Plan"
            case .mail: return "Mail"
            case .search: return "Search"
            case .lists: break
            }
        }
        #endif
        switch selection {
        case .today: return "Today"
        case .plan: return "Plan"
        case .overview: return "Overview"
        case .mail: return "Mail"
        case .buddy: return "Buddy"
        case .allTasks: return "All Tasks"
        case .view: return "A Saved View"
        case .upcoming: return "Upcoming"
        case .priority: return "Priority"
        case .matrix: return "Matrix"
        case .quickEntry: return "Quick Entry"
        case .history: return "History"
        case .trash: return "Trash"
        case .group: return "A Group"
        case .tag: return "A Tag"
        case nil: return "Lists"
        }
    }
}
