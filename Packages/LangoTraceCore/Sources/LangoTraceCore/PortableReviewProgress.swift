import Foundation

/// Current scheduling state only. It belongs to the card, never to a device or a profile.
public struct PortableReviewProgress: Codable, Equatable, Sendable {
    public var state: MemoryReviewState
    public var rung: Int
    public var dueAt: Date?
    public var lastReviewedAt: Date?
    public var count: Int
    public var masteredAt: Date?

    public init(
        state: MemoryReviewState, rung: Int, dueAt: Date?, lastReviewedAt: Date?, count: Int, masteredAt: Date?
    ) {
        self.state = state
        self.rung = rung
        self.dueAt = dueAt
        self.lastReviewedAt = lastReviewedAt
        self.count = count
        self.masteredAt = masteredAt
    }

    public static let fresh = Self(state: .new, rung: 0, dueAt: nil, lastReviewedAt: nil, count: 0, masteredAt: nil)

    /// Accept manual mastery and resumption without a scored answer. The time
    /// on a new device may differ, so validity never depends on the current clock.
    public var isValid: Bool {
        let ladder = MemoryReviewScheduler.rungIntervalDays.indices
        guard ladder.contains(rung), (0 ... Int(Int32.max)).contains(count),
              rung == 0 || count > rung,
              Self.supported(dueAt), Self.supported(lastReviewedAt), Self.supported(masteredAt)
        else { return false }
        switch state {
        case .new:
            return self == .fresh
        case .scheduled:
            return dueAt != nil && lastReviewedAt != nil && masteredAt == nil
        case .mastered:
            return dueAt == nil && masteredAt != nil && lastReviewedAt == masteredAt &&
                (rung == 0 || rung == ladder.last)
        }
    }

    /// Civil dates in years 1 through 9999, UTC. Reject non-finite and unrenderable values.
    private static func supported(_ date: Date?) -> Bool {
        guard let date else { return true }
        return (-62_135_596_800 ..< 253_402_300_800).contains(date.timeIntervalSince1970)
    }
}
