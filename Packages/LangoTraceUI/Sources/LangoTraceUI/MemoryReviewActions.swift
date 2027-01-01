import LangoTraceCore
import SwiftUI

/// Local review-queue seam (E8), injected from App Shell and backed by
/// `GRDBMemoryItemRepository`. Fully local — no external requests.
public struct MemoryReviewActions: Sendable {
    public var loadDueBatch: @Sendable (_ spaceID: String, _ limit: Int) async throws -> [DepositedMemoryItem]
    public var recordOutcome: @Sendable (DepositedMemoryItem, MemoryReviewOutcome) async throws -> Void
    public var markMastered: @Sendable (_ item: DepositedMemoryItem) async throws -> Void
    public var statistics: @Sendable (_ spaceID: String) async throws -> MemoryStatistics

    public init(
        loadDueBatch: @escaping @Sendable (String, Int) async throws -> [DepositedMemoryItem],
        recordOutcome: @escaping @Sendable (DepositedMemoryItem, MemoryReviewOutcome) async throws -> Void,
        markMastered: @escaping @Sendable (DepositedMemoryItem) async throws -> Void,
        statistics: @escaping @Sendable (String) async throws -> MemoryStatistics
    ) {
        self.loadDueBatch = loadDueBatch
        self.recordOutcome = recordOutcome
        self.markMastered = markMastered
        self.statistics = statistics
    }

    public static let disabled = MemoryReviewActions(
        loadDueBatch: { _, _ in [] },
        recordOutcome: { _, _ in },
        markMastered: { _ in },
        statistics: { _ in .zero }
    )
}

public enum MemoryReviewActionError: Error, Equatable, Sendable {
    case unavailable
}

public extension EnvironmentValues {
    @Entry var memoryReviewActions = MemoryReviewActions.disabled
}

/// Drives one low-pressure review session: load a small due batch, show each
/// item's target text, reveal its note/example on demand, take a two-option
/// feedback, advance, and summarize. Mid-exit is safe — submitted feedback is
/// already persisted; unreviewed items quietly stay in the queue.
@MainActor
final class MemoryReviewSessionViewModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case reviewing
        case finished
        case empty
        case failed
    }

    enum Failure: Equatable, Sendable {
        case load
        case save
        case changed

        var messageKey: String {
            switch self {
            case .load: "memory.review.loadFailed"
            case .save: "common.errorSaveFailedRetry"
            case .changed: "memory.review.changed"
            }
        }
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var batch: [DepositedMemoryItem] = []
    @Published private(set) var index = 0
    @Published private(set) var isRevealed = false
    @Published private(set) var reviewedCount = 0
    @Published private(set) var failure: Failure?
    @Published private(set) var isMutating = false

    private let spaceID: String
    private var actions: MemoryReviewActions
    private let batchLimit: Int
    private enum PendingMutation {
        case outcome(DepositedMemoryItem, MemoryReviewOutcome)
        case finish(DepositedMemoryItem)
    }

    private var pendingMutation: PendingMutation?

    init(spaceID: String, actions: MemoryReviewActions, batchLimit: Int = 10) {
        self.spaceID = spaceID
        self.actions = actions
        self.batchLimit = batchLimit
    }

    /// Swaps in the environment-injected actions (created with `.disabled`
    /// before the SwiftUI environment is available).
    func reconnect(_ actions: MemoryReviewActions) {
        self.actions = actions
    }

    var currentItem: DepositedMemoryItem? {
        index < batch.count ? batch[index] : nil
    }

    var totalCount: Int {
        batch.count
    }

    private var loadGeneration = 0

    func load() async {
        guard !isMutating, !Task.isCancelled else { return }
        loadGeneration &+= 1
        let generation = loadGeneration
        phase = .loading
        failure = nil
        pendingMutation = nil
        batch = []
        index = 0
        isRevealed = false
        reviewedCount = 0
        do {
            let cards = try await actions.loadDueBatch(spaceID, batchLimit)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            guard cards.allSatisfy({ $0.spaceID.utf8.elementsEqual(spaceID.utf8) }) else {
                throw MemoryReviewActionError.unavailable
            }
            batch = cards
            phase = cards.isEmpty ? .empty : .reviewing
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            phase = .failed
            failure = .load
        }
    }

    func retry() async {
        guard failure != nil, !isMutating else { return }
        if pendingMutation == nil {
            await load()
        } else {
            await applyPendingMutation()
        }
    }

    func reveal() {
        isRevealed = true
    }

    func submit(_ outcome: MemoryReviewOutcome, for item: DepositedMemoryItem) async {
        guard canAnswer(item) else { return }
        pendingMutation = .outcome(item, outcome)
        await applyPendingMutation()
    }

    func master(_ item: DepositedMemoryItem) async {
        guard canAnswer(item) else { return }
        pendingMutation = .finish(item)
        await applyPendingMutation()
    }

    private func canAnswer(_ card: DepositedMemoryItem) -> Bool {
        guard phase == .reviewing, !isMutating, let currentItem else { return false }
        return currentItem.id.utf8.elementsEqual(card.id.utf8) && currentItem == card
    }

    private func applyPendingMutation() async {
        guard let pendingMutation, !isMutating else { return }
        isMutating = true
        defer { isMutating = false }
        do {
            switch pendingMutation {
            case let .outcome(item, outcome):
                try await actions.recordOutcome(item, outcome)
            case let .finish(item):
                try await actions.markMastered(item)
            }
            self.pendingMutation = nil
            reviewedCount += 1
            failure = nil
            advance()
        } catch MemoryReviewError.changed {
            self.pendingMutation = nil
            batch = []
            isRevealed = false
            failure = .changed
            phase = .failed
        } catch {
            failure = .save
            phase = .reviewing
        }
    }

    private func advance() {
        index += 1
        isRevealed = false
        if index >= batch.count {
            phase = .finished
        }
    }
}
