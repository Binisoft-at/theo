import Foundation

/// Which line of the watch's Today answers Double Tap (finger and thumb, twice): the first open
/// step, not the task above it. Checking off a task closes every open step under it, steps
/// Today doesn't show included, so a blind pinch on the top task could finish more than the
/// step just done. A task without open steps on the page is its own first step, so the task
/// itself answers once its steps shown there are done.
public enum DoubleTapTarget {
    /// The index of the line that answers, from the open lines' depths in page order (a step is
    /// one deeper than the line it sits under); nil for an empty page.
    public static func index(depths: [Int]) -> Int? {
        for index in depths.indices {
            let next = index + 1 < depths.count ? depths[index + 1] : Int.min
            if next <= depths[index] { return index }
        }
        return nil
    }
}
