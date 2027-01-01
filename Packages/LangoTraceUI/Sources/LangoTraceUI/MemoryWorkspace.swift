import LangoTraceCore
import Observation

struct MemoryReadRequest: Equatable {
    let owner: ObjectIdentifier
    let revision: Int
}

/// Scoped to the lifetime of a language space. A failed read retains the last successful snapshot.
@MainActor @Observable
final class MemoryReadState<Value: Sendable> {
    private let spaceID: String
    @ObservationIgnored private var generation = 0
    private(set) var revision = 0

    var request: MemoryReadRequest {
        MemoryReadRequest(owner: ObjectIdentifier(self), revision: revision)
    }

    private(set) var value: Value?
    private(set) var failure: MemoryDepositFailure?

    init(spaceID: String) {
        self.spaceID = spaceID
    }

    func invalidate() {
        generation &+= 1
        revision &+= 1
    }

    func refresh(_ load: @Sendable (String) async throws -> Value) async {
        guard !Task.isCancelled else { return }
        generation &+= 1
        let token = generation
        do {
            let snapshot = try await load(spaceID)
            guard token == generation, !Task.isCancelled else { return }
            value = snapshot
            failure = nil
        } catch {
            guard token == generation, !Task.isCancelled, !(error is CancellationError) else { return }
            failure = error as? MemoryDepositFailure ?? .other
        }
    }
}

extension MemoryReadState where Value == Set<String> {
    var ids: Set<String> { value ?? [] }

    fileprivate func include(_ id: String) {
        value = ids.union([id])
    }
}

@MainActor @Observable
final class MemoryWorkspace {
    let spaceID: String
    private(set) var isDepositing = false
    enum SourceRefresh { case idle, loading, failed }
    private(set) var staleCandidates = Set<String>()
    private(set) var sourceRefresh = SourceRefresh.idle
    private var failedDeposit: (id: String, reason: MemoryDepositFailure)?
    var failedCandidateID: String? { failedDeposit?.id }
    var depositFailure: MemoryDepositFailure? { failedDeposit?.reason }

    var focusedItemID: String? {
        get { items.focusedItemID }
        set { items.focus(newValue) }
    }

    let entries: MemoryReadState<Set<String>>
    let candidates: MemoryReadState<Set<String>>
    let items: MemoryLibraryState
    let statistics: MemoryReadState<MemoryStatistics>

    init(spaceID: String) {
        self.spaceID = spaceID
        entries = MemoryReadState(spaceID: spaceID)
        candidates = MemoryReadState(spaceID: spaceID)
        items = MemoryLibraryState(spaceID: spaceID)
        statistics = MemoryReadState(spaceID: spaceID)
    }

    func deposit(_ candidateID: String, using write: @Sendable (String, String) async throws -> Bool) async {
        guard !isDepositing, !Task.isCancelled, !staleCandidates.contains(candidateID),
              let ids = candidates.value, !ids.contains(candidateID) else { return }
        isDepositing = true
        defer { isDepositing = false }
        failedDeposit = nil
        do {
            guard try await write(candidateID, spaceID) else {
                guard !Task.isCancelled else { return }
                staleCandidates.insert(candidateID)
                return
            }
            candidates.include(candidateID)
            invalidate()
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            failedDeposit = (candidateID, error as? MemoryDepositFailure ?? .other)
        }
    }

    func beginSourceRefresh() -> Bool {
        guard !staleCandidates.isEmpty, sourceRefresh != .loading else { return false }
        sourceRefresh = .loading
        return true
    }

    func didLoadSources(_ ids: some Sequence<String>) {
        guard !staleCandidates.isEmpty else { return }
        staleCandidates.formIntersection(ids)
        if sourceRefresh == .loading { candidates.invalidate() }
        sourceRefresh = staleCandidates.isEmpty ? .idle : .failed
    }

    func sourceRefreshFailed() {
        if sourceRefresh == .loading { sourceRefresh = .failed }
    }

    func didDepositCompanionItems(spaceID: String) {
        guard self.spaceID.utf8.elementsEqual(spaceID.utf8) else { return }
        candidates.invalidate()
        items.invalidate()
        statistics.invalidate()
    }

    func resume(_ item: DepositedMemoryItem, using write: MemoryLibraryState.Resume) async {
        if await items.resume(item, using: write) {
            statistics.invalidate()
        }
    }

    func didReview() {
        items.invalidate()
        statistics.invalidate()
    }

    func invalidate() {
        entries.invalidate()
        candidates.invalidate()
        items.invalidate()
        statistics.invalidate()
    }
}
