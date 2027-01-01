import Foundation
import LangoTraceCore
import LangoTraceUI

/// Assembles the E8 local memory-review-queue actions over the E7 `memory_items`
/// columns. Extracted from `AppEnvironment.swift` to keep that file under the
/// file-length budget. Fully local — no network, no AI.
func makeMemoryReviewActions(memoryItemRepository: (any MemoryItemRepository)?) -> MemoryReviewActions {
    MemoryReviewActions(
        loadDueBatch: { spaceID, limit in
            guard let memoryItemRepository else { throw MemoryReviewActionError.unavailable }
            return try await memoryItemRepository.dueItems(spaceID: spaceID, limit: limit, now: Date())
        },
        recordOutcome: { item, outcome in
            guard let memoryItemRepository else { throw MemoryReviewActionError.unavailable }
            _ = try await memoryItemRepository.recordReviewOutcome(item: item, outcome: outcome, now: Date())
        },
        markMastered: { item in
            guard let memoryItemRepository else { throw MemoryReviewActionError.unavailable }
            try await memoryItemRepository.markMastered(item: item, now: Date())
        },
        resumeReview: { item in
            guard let memoryItemRepository else { throw MemoryReviewActionError.unavailable }
            return try await memoryItemRepository.resumeReview(item: item, now: Date())
        },
        statistics: { spaceID in
            guard let memoryItemRepository else { throw MemoryReviewActionError.unavailable }
            return try await memoryItemRepository.memoryStatistics(spaceID: spaceID, now: Date())
        }
    )
}
