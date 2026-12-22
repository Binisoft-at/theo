import Foundation

/// A `theo://` link: what the widgets, Control Center, Shortcuts ("Open URL"), Handoff and the
/// notes of Theo's calendar appointments open. Written in lower case; any case is read.
///
/// - Pages: `theo://today`, `plan`, `upcoming`, `priority`, `matrix`, `overview`, `alltasks`,
///   `history`, `quick` (the Quick Entry list), `trash`.
/// - `theo://group/<id>`, `theo://view/<id>` (a saved view), `theo://tag/<name>`.
/// - `theo://task/<id>`: that task's details.
/// - `theo://quick-entry`: the cursor in the new-task field; `theo://quick-add`: the Mac's
///   floating Quick Add panel (elsewhere the same as quick-entry).
/// - `theo://focus`: the focus timer.
public enum TheoLink: Equatable, Sendable {
    case page(Page)
    case group(UUID)
    case savedView(UUID)
    case tag(String)
    case task(UUID)
    case quickEntry
    case quickAdd
    case focus

    /// The pages a link can name on its own (no ID).
    public enum Page: String, CaseIterable, Sendable {
        case today
        case plan
        case upcoming
        case priority
        case matrix
        case overview
        case allTasks = "alltasks"
        case history
        /// The list of tasks without a group.
        case quickEntryList = "quick"
        case trash
    }

    public static let scheme = "theo"

    /// Reads a link; nil for another scheme, an unknown host or a missing or broken ID.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        // "/<id>" → "<id>" (decoded: "tag/bills%20due" is the tag "bills due").
        let argument = String(components.path.drop(while: { $0 == "/" }))
        switch host {
        case "task":
            guard let id = UUID(uuidString: argument) else { return nil }
            self = .task(id)
        case "group":
            guard let id = UUID(uuidString: argument) else { return nil }
            self = .group(id)
        case "view":
            guard let id = UUID(uuidString: argument) else { return nil }
            self = .savedView(id)
        case "tag":
            let tag = argument.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty else { return nil }
            self = .tag(tag)
        case "quick-entry":
            self = .quickEntry
        case "quick-add":
            self = .quickAdd
        case "focus":
            self = .focus
        case "all-tasks":
            self = .page(.allTasks)
        default:
            guard let page = Page(rawValue: host) else { return nil }
            self = .page(page)
        }
    }

    /// Reads what follows `theo://` ("plan", "group/<id>"), as Handoff passes it on.
    public init?(path: String) {
        guard let url = URL(string: Self.scheme + "://" + path) else { return nil }
        self.init(url: url)
    }

    /// What follows `theo://`: "plan", "group/<id>", "tag/bills%20due".
    public var path: String {
        switch self {
        case .page(let page): page.rawValue
        case .group(let id): "group/" + id.uuidString
        case .savedView(let id): "view/" + id.uuidString
        case .tag(let tag): "tag/" + Self.escaped(tag)
        case .task(let id): "task/" + id.uuidString
        case .quickEntry: "quick-entry"
        case .quickAdd: "quick-add"
        case .focus: "focus"
        }
    }

    /// The whole link, e.g. `theo://plan`.
    public var url: URL? {
        URL(string: Self.scheme + "://" + path)
    }

    /// A tag as one path part: everything but ASCII letters, digits and "-._~" percent-encoded.
    private static func escaped(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }
}
