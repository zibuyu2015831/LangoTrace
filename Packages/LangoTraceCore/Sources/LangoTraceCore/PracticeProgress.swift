import Foundation

/// User-visible practice progress for one entry. Counts are distinct sentences,
/// so repeating an exercise does not inflate the card's progress.
public struct PracticeProgress: Equatable, Sendable {
    public let completedCount: Int
    public let problemCount: Int

    public init(completedCount: Int = 0, problemCount: Int = 0) {
        self.completedCount = completedCount
        self.problemCount = problemCount
    }

    public static let zero = PracticeProgress()
}
