import Foundation
import LangoTraceCore
import Observation

extension DepositedMemoryItem {
    /// SQLite compares these identifiers with BINARY collation.
    var libraryID: Data { Data(id.utf8) }
}

/// One list per language space. Filter and search changes discard the snapshot.
/// Same-scope refresh failures keep readable cards but retire their continuation.
@MainActor @Observable
final class MemoryLibraryState {
    typealias Resume = @Sendable (DepositedMemoryItem) async throws -> DepositedMemoryItem
    typealias Read = @Sendable (MemoryPageRequest) async throws -> DepositedMemoryPage

    private let spaceID: String
    private(set) var filter: MemoryPageRequest.Filter = .all
    private(set) var focusedItemID: String?
    private(set) var value: [DepositedMemoryItem]?
    private(set) var failure: MemoryDepositFailure?
    private(set) var resumingID: Data?
    private(set) var resumeFailureID: Data?
    private(set) var isCurrent = false
    private(set) var moreFailed = false
    private(set) var loadingMore = false
    private(set) var more: UUID?
    private(set) var revision = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var next: MemoryPageRequest?
    @ObservationIgnored private var seen: Set<Data> = []

    init(spaceID: String) {
        self.spaceID = spaceID
    }

    var focusedID: Data? { focusedItemID.map { Data($0.utf8) } }

    var request: MemoryReadRequest {
        MemoryReadRequest(owner: ObjectIdentifier(self), revision: revision)
    }

    func setFilter(_ filter: MemoryPageRequest.Filter) {
        guard filter != self.filter else { return }
        self.filter = filter
        focusedItemID = nil
        reset()
    }

    func focus(_ id: String?) {
        guard id != nil || focusedItemID != nil else { return }
        focusedItemID = id
        if id != nil { filter = .all }
        reset()
    }

    private func reset() {
        value = nil
        failure = nil
        seen.removeAll()
        invalidate()
    }

    func invalidate() {
        revision &+= 1
        retirePage()
    }

    private func retirePage() {
        generation &+= 1
        isCurrent = false
        resumeFailureID = nil
        next = nil
        more = nil
        moreFailed = false
        loadingMore = false
    }

    func refresh(_ read: Read) async {
        guard !Task.isCancelled else { return }
        retirePage()
        let token = generation
        let first = MemoryPageRequest(spaceID: spaceID, filter: filter, focusedItemID: focusedItemID)
        do {
            let page = try await read(first)
            guard token == generation, !Task.isCancelled else { return }
            try validate(page, for: first)
            seen.removeAll(keepingCapacity: true)
            var rows = page.focused.map { [$0] } ?? []
            rows.append(contentsOf: page.items)
            value = rows.filter { seen.insert($0.libraryID).inserted }
            failure = nil
            isCurrent = true
            offer(page.next)
        } catch {
            guard token == generation, !Task.isCancelled, !(error is CancellationError) else { return }
            failure = error as? MemoryDepositFailure ?? .other
        }
    }

    func loadMore(_ id: UUID, using read: Read) async {
        guard more == id, let next, !loadingMore, !Task.isCancelled else { return }
        loadingMore = true
        let token = generation
        defer { if token == generation { loadingMore = false } }
        do {
            let page = try await read(next)
            guard token == generation, !Task.isCancelled else { return }
            try validate(page, for: next)
            value?.append(contentsOf: page.items.filter { seen.insert($0.libraryID).inserted })
            offer(page.next)
        } catch {
            guard token == generation, !Task.isCancelled, !(error is CancellationError) else { return }
            moreFailed = true
        }
    }

    /// Return whether the dashboard must re-read its counts. Only apply a
    /// committed row locally if the original page is still on screen.
    func resume(_ item: DepositedMemoryItem, using write: Resume) async -> Bool {
        let id = item.libraryID
        guard isCurrent, resumingID == nil, !Task.isCancelled, item.reviewState == .mastered,
              let index = value?.firstIndex(where: { $0.libraryID == id && $0 == item }) else { return false }
        resumingID = id
        resumeFailureID = nil
        let token = generation
        defer { resumingID = nil }
        do {
            let saved = try await write(item)
            guard token == generation, saved.libraryID == id, saved.spaceID.utf8.elementsEqual(spaceID.utf8),
                  saved.reviewState == .scheduled, saved.reviewDueAt != nil
            else {
                invalidate()
                return true
            }
            if filter == .mastered {
                value?.remove(at: index)
            } else {
                value?[index] = saved
            }
            return true
        } catch MemoryReviewError.changed {
            invalidate()
            return true
        } catch {
            guard token == generation, !Task.isCancelled, !(error is CancellationError) else { return false }
            resumeFailureID = id
            return false
        }
    }

    private func offer(_ request: MemoryPageRequest?) {
        next = request
        more = request == nil ? nil : UUID()
        moreFailed = false
    }

    private func validate(_ page: DepositedMemoryPage, for query: MemoryPageRequest) throws {
        if let hit = page.focused {
            guard query.after == nil, hit.libraryID == focusedID, accepts(hit) else {
                throw MemoryDepositFailure.other
            }
        }
        guard page.items.count <= query.limit, page.items.allSatisfy({ accepts($0) }) else {
            throw MemoryDepositFailure.other
        }
        if let cursor = page.next {
            guard cursor.spaceID.utf8.elementsEqual(spaceID.utf8),
                  cursor.filter == filter, cursor.focusedItemID.map({ Data($0.utf8) }) == focusedID,
                  let after = cursor.after, let last = page.items.last,
                  last.id.utf8.elementsEqual(after.id.utf8)
            else {
                throw MemoryDepositFailure.other
            }
            if let before = query.after {
                let older = after.createdAt < before.createdAt ||
                    (after.createdAt == before.createdAt && after.id.utf8.lexicographicallyPrecedes(before.id.utf8))
                guard older else { throw MemoryDepositFailure.other }
            }
        }
    }

    private func accepts(_ item: DepositedMemoryItem) -> Bool {
        item.spaceID.utf8.elementsEqual(spaceID.utf8) && (filter == .all || item.reviewState == .mastered)
    }
}
