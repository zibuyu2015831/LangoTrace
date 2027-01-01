import Foundation
@testable import LangoTraceCore
import Testing

struct PortableReviewProgressTests {
    @Test("Manual mastery and resuming it can both have zero scored answers")
    func manualTransitions() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let manual = PortableReviewProgress(
            state: .mastered, rung: 0, dueAt: nil, lastReviewedAt: now, count: 0, masteredAt: now
        )
        let resumed = PortableReviewProgress(
            state: .scheduled, rung: 0, dueAt: now.addingTimeInterval(86400), lastReviewedAt: now,
            count: 0, masteredAt: nil
        )
        #expect(manual.isValid)
        #expect(resumed.isValid)
        #expect(PortableReviewProgress.fresh.isValid)
    }

    @Test("Invalid review states cannot enter a review queue")
    func invalidCombinations() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let valid = PortableReviewProgress(
            state: .scheduled, rung: 2, dueAt: now.addingTimeInterval(604_800), lastReviewedAt: now,
            count: 3, masteredAt: nil
        )
        #expect(valid.isValid)
        let changes: [(inout PortableReviewProgress) -> Void] = [
            { $0.state = .new }, { $0.state = .mastered }, { $0.rung = -1 }, { $0.rung = 5 },
            { $0.count = -1 }, { $0.count = .max }, { $0.count = 1 }, { $0.lastReviewedAt = nil },
            { $0.dueAt = nil }, { $0.masteredAt = now }, { $0.dueAt = Date(timeIntervalSince1970: 1e100) },
        ]
        for change in changes {
            var bad = valid
            change(&bad)
            #expect(!bad.isValid)
        }
    }
}
