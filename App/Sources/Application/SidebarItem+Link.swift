import Foundation
import TheoCore

// Pages as `theo://` links (`TheoLink`): what Shortcuts, widgets and Handoff open, and what this
// device hands off to the next one.

extension SidebarItem {
    /// The page's link, e.g. `.page(.plan)` or `.group(<id>)`.
    var link: TheoLink {
        switch self {
        case .today: .page(.today)
        case .plan: .page(.plan)
        case .overview: .page(.overview)
        case .mail: .page(.mail)
        case .buddy: .page(.buddy)
        case .allTasks: .page(.allTasks)
        case .view(let id): .savedView(id)
        case .upcoming: .page(.upcoming)
        case .priority: .page(.priority)
        case .matrix: .page(.matrix)
        case .quickEntry: .page(.quickEntryList)
        case .history: .page(.history)
        case .trash: .page(.trash)
        case .group(let id): .group(id)
        case .tag(let tag): .tag(tag)
        }
    }

    /// What follows `theo://` for this page: "plan", "group/<id>".
    var linkPath: String { link.path }

    /// The page a link names; nil for a task, the new-task field, Quick Add and the focus timer.
    init?(link: TheoLink) {
        switch link {
        case .page(let page):
            switch page {
            case .today: self = .today
            case .plan: self = .plan
            case .upcoming: self = .upcoming
            case .priority: self = .priority
            case .matrix: self = .matrix
            case .overview: self = .overview
            case .mail: self = .mail
            case .buddy: self = .buddy
            case .allTasks: self = .allTasks
            case .history: self = .history
            case .quickEntryList: self = .quickEntry
            case .trash: self = .trash
            }
        case .group(let id): self = .group(id)
        case .savedView(let id): self = .view(id)
        case .tag(let tag): self = .tag(tag)
        case .task, .quickEntry, .quickAdd, .focus: return nil
        }
    }
}
