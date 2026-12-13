import Foundation

/// Where a line sits in its section, for a quick look from a page that lists it on its own
/// (a subtask planned without its task): the lines it sits in, from the top-level task down,
/// the lines beside it under the same parent, and its own subtasks. Open lines come first,
/// finished ones after, each in manual order. A long run of lines is cut to a few around the
/// line, with counts for the rest. All values are indices into the section in manual order.
public struct ChecklistPlace: Equatable, Sendable {
    /// The lines it sits in, outermost first. Empty at the top level.
    public var ancestors: [Int]
    /// The lines under the same parent that are shown, the line itself among them. Only the
    /// line itself at the top level (the rest of the group isn't its context).
    public var siblings: [Int]
    /// Lines under the same parent left out before and after the shown ones.
    public var siblingsBefore: Int
    public var siblingsAfter: Int
    /// Its own subtasks (one level down) that are shown, and how many more there are.
    public var children: [Int]
    public var moreChildren: Int

    public init(ancestors: [Int], siblings: [Int], siblingsBefore: Int = 0, siblingsAfter: Int = 0, children: [Int] = [], moreChildren: Int = 0) {
        self.ancestors = ancestors
        self.siblings = siblings
        self.siblingsBefore = siblingsBefore
        self.siblingsAfter = siblingsAfter
        self.children = children
        self.moreChildren = moreChildren
    }
}

extension Checklist {
    /// Where the line at `index` sits. `depths` as `depths(of:)` returns them, `isDone` for
    /// each line; at most `limit` siblings and `limit` subtasks are listed.
    public static func place(of index: Int, depths: [Int], isDone: [Bool], limit: Int = 7) -> ChecklistPlace {
        guard depths.indices.contains(index), isDone.count == depths.count else {
            return ChecklistPlace(ancestors: [], siblings: [index])
        }
        let parentOf = Self.parents(depths: depths)
        var ancestors: [Int] = []
        var cursor = parentOf[index]
        while let up = cursor {
            ancestors.insert(up, at: 0)
            cursor = parentOf[up]
        }
        func children(of line: Int) -> [Int] {
            let lines = (line + 1 ..< Self.blockEnd(after: line, depths: depths)).filter { parentOf[$0] == line }
            return lines.filter { !isDone[$0] } + lines.filter { isDone[$0] }
        }
        let cap = max(1, limit)
        var place = ChecklistPlace(ancestors: ancestors, siblings: [index])
        if let parent = parentOf[index] {
            let all = children(of: parent)
            let window = Self.window(count: all.count, around: all.firstIndex(of: index) ?? 0, limit: cap)
            place.siblings = Array(all[window])
            place.siblingsBefore = window.lowerBound
            place.siblingsAfter = all.count - window.upperBound
        }
        let own = children(of: index)
        place.children = Array(own.prefix(cap))
        place.moreChildren = own.count - place.children.count
        return place
    }

    /// At most `limit` positions out of `count`, with `position` in them, as centred as the
    /// ends allow.
    static func window(count: Int, around position: Int, limit: Int) -> Range<Int> {
        guard count > limit else { return 0 ..< count }
        let start = max(0, min(position - (limit - 1) / 2, count - limit))
        return start ..< start + limit
    }
}
