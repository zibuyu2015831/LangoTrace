import LangoTraceCore
import Observation

/// Scoped to the lifetime of a language space. A failed read retains the last successful snapshot.
@MainActor @Observable
final class MemoryReadState<Value: Sendable> {
    private let spaceID: String
    @ObservationIgnored private var generation = 0
    private(set) var revision = 0

    struct Request: Equatable {
        let owner: ObjectIdentifier
        let revision: Int
    }

    var request: Request {
        Request(owner: ObjectIdentifier(self), revision: revision)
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
    private(set) var depositFailure: MemoryDepositFailure?

    var focusedItemID: String?

    var displayItems: [DepositedMemoryItem] {
        var rows = items.value ?? []
        if let focusedItemID, let index = rows.firstIndex(where: { $0.id == focusedItemID }), index > 0 {
            let selected = rows.remove(at: index)
            rows.insert(selected, at: 0)
        }
        return rows
    }

    let entries: MemoryReadState<Set<String>>
    let candidates: MemoryReadState<Set<String>>
    let items: MemoryReadState<[DepositedMemoryItem]>
    let statistics: MemoryReadState<MemoryStatistics>

    init(spaceID: String) {
        self.spaceID = spaceID
        entries = MemoryReadState(spaceID: spaceID)
        candidates = MemoryReadState(spaceID: spaceID)
        items = MemoryReadState(spaceID: spaceID)
        statistics = MemoryReadState(spaceID: spaceID)
    }

    func deposit(_ candidateID: String, using write: @Sendable (String, String) async throws -> Bool) async {
        guard !isDepositing, !Task.isCancelled, let ids = candidates.value, !ids.contains(candidateID) else { return }
        isDepositing = true
        defer { isDepositing = false }
        depositFailure = nil
        do {
            guard try await write(candidateID, spaceID) else {
                depositFailure = .other
                return
            }
            candidates.include(candidateID)
            invalidate()
        } catch {
            guard !Task.isCancelled, !(error is CancellationError) else { return }
            depositFailure = error as? MemoryDepositFailure ?? .other
        }
    }

    func didDepositCompanionItems(spaceID: String) {
        guard self.spaceID.utf8.elementsEqual(spaceID.utf8) else { return }
        candidates.invalidate()
        items.invalidate()
        statistics.invalidate()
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
