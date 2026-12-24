import Foundation
import TheoCore

extension TaskItem {
    /// Where the task goes in a ranked list as of `today` (`Matrix.ranksBefore`): open before
    /// finished, its score, and for equal scores its group's place, its own place and last the
    /// ids, the order Today's ranked list keeps (`PageBuilder.rankedRows`). Plan, Today's
    /// carry-over strip and the Matrix page sort by it, so ties come out the same everywhere.
    func rankKey(today: Date) -> Matrix.RankKey {
        let groupOrder: Double = group.map { $0.deletedAt == nil ? $0.sortOrder : -.infinity } ?? -.infinity
        return Matrix.RankKey(score: matrixScore(today: today), done: isDone, groupOrder: groupOrder,
                              order: sortOrder, tieBreak: (groupID?.uuidString ?? "") + uuid.uuidString)
    }
}
