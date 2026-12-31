import Foundation
import LangoTraceCore
import SwiftUI

/// Local search seam injected from App Shell (E9). Pure local — backed by
/// `GRDBLocalSearchRepository`. `rebuildIndex` ensures the FTS index is current
/// and can throw when the local database is unavailable.
public struct LocalSearchActions: Sendable {
    public var search: @Sendable (_ query: String, _ spaceID: String, _ perGroupLimit: Int) async throws -> SearchResults
    /// Compatibility name retained for existing injections. App Shell wires it
    /// to the freshness-aware ensure operation.
    public var rebuildIndex: @Sendable (_ spaceID: String) async throws -> Void

    public init(
        search: @escaping @Sendable (String, String, Int) async throws -> SearchResults,
        rebuildIndex: @escaping @Sendable (String) async throws -> Void
    ) {
        self.search = search
        self.rebuildIndex = rebuildIndex
    }

    public static let disabled = LocalSearchActions(
        search: { query, _, _ in .empty(query: query) },
        rebuildIndex: { _ in }
    )
}

public extension EnvironmentValues {
    @Entry var localSearchActions = LocalSearchActions.disabled
}

/// Drives the search palette / overlay: debounced query, cancel-safe in-flight
/// search, keyboard selection across groups, and zero/indexing states. Memory
/// results are scoped to active deposited `memory_items` in the current space.
@MainActor
final class SearchPaletteStore: ObservableObject {
    @Published private(set) var query = ""
    @Published private(set) var results: SearchResults = .empty(query: "")
    @Published private(set) var isSearching = false
    @Published private(set) var isIndexing = false
    @Published private(set) var preparationFailed = false
    @Published private(set) var searchFailed = false
    @Published private(set) var selectedHitID: String?

    private let spaceID: String
    private var actions: LocalSearchActions
    private let perGroupLimit: Int
    private let debounceMilliseconds: Int
    private var searchTask: Task<Void, Never>?
    private var didPrepare = false

    init(
        spaceID: String,
        actions: LocalSearchActions,
        perGroupLimit: Int = 5,
        debounceMilliseconds: Int = 150
    ) {
        self.spaceID = spaceID
        self.actions = actions
        self.perGroupLimit = perGroupLimit
        self.debounceMilliseconds = debounceMilliseconds
    }

    /// All hits flattened in group order — the keyboard selection order.
    var flatHits: [SearchHit] {
        results.groups.flatMap(\.hits)
    }

    var selectedHit: SearchHit? {
        guard let selectedHitID else { return nil }
        return flatHits.first { $0.id == selectedHitID }
    }

    var showsZeroState: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSearching
            && !searchFailed
            && results.isEmpty
    }

    /// Swaps in the environment-injected actions (the store is created with
    /// `.disabled` before the SwiftUI environment is available).
    func reconnect(_ actions: LocalSearchActions) {
        self.actions = actions
    }

    /// Ensures the index on open. A duplicate call while preparation is in
    /// flight returns without starting a second database write.
    func prepare() async {
        guard !didPrepare, !isIndexing else { return }
        isIndexing = true
        preparationFailed = false
        do {
            try await actions.rebuildIndex(spaceID)
            try Task.checkCancellation()
            didPrepare = true
        } catch is CancellationError {
            didPrepare = false
        } catch {
            didPrepare = false
            preparationFailed = true
        }
        isIndexing = false
    }

    func retryPreparation() async {
        guard !isIndexing else { return }
        didPrepare = false
        preparationFailed = false
        await prepare()
    }

    /// Updates the query and schedules a debounced, cancel-safe search.
    func updateQuery(_ newValue: String) {
        query = newValue
        searchTask?.cancel()
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = .empty(query: newValue)
            isSearching = false
            selectedHitID = nil
            return
        }
        isSearching = true
        searchFailed = false
        searchTask = Task { [weak self, debounceMilliseconds] in
            if debounceMilliseconds > 0 {
                try? await Task.sleep(nanoseconds: UInt64(debounceMilliseconds) * 1_000_000)
            }
            if Task.isCancelled {
                return
            }
            guard let self else { return }
            do {
                let fetched = try await actions.search(newValue, spaceID, perGroupLimit)
                if Task.isCancelled {
                    return
                }
                // Only the latest query's result is applied (stale results dropped).
                guard newValue == query else { return }
                results = fetched
                searchFailed = false
                isSearching = false
                selectedHitID = fetched.groups.first?.hits.first?.id
            } catch is CancellationError {
                // Cancellation is an expected part of debounced search.
            } catch {
                guard !Task.isCancelled, newValue == query else { return }
                results = .empty(query: newValue)
                searchFailed = true
                isSearching = false
                selectedHitID = nil
            }
        }
    }

    func retrySearch() async {
        guard !isSearching else { return }
        updateQuery(query)
        await drainForTesting()
    }

    func moveSelectionDown() {
        moveSelection(by: 1)
    }

    func moveSelectionUp() {
        moveSelection(by: -1)
    }

    func close() {
        searchTask?.cancel()
        query = ""
        results = .empty(query: "")
        isSearching = false
        searchFailed = false
        selectedHitID = nil
    }

    /// Test seam: await the in-flight debounced search.
    func drainForTesting() async {
        await searchTask?.value
    }

    private func moveSelection(by delta: Int) {
        let hits = flatHits
        guard !hits.isEmpty else {
            selectedHitID = nil
            return
        }
        guard let currentID = selectedHitID,
              let index = hits.firstIndex(where: { $0.id == currentID })
        else {
            selectedHitID = hits.first?.id
            return
        }
        let next = (index + delta + hits.count) % hits.count
        selectedHitID = hits[next].id
    }
}
