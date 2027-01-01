import Foundation
import LangoTraceCore
import SwiftUI

/// Local search seam injected from App Shell (E9). Pure local — backed by
/// `GRDBLocalSearchRepository`. `rebuildIndex` ensures the FTS index is current
/// and can throw when the local database is unavailable.
public struct LocalSearchActions: Sendable {
    public var search: @Sendable (
        _ query: String, _ spaceID: String, _ perGroupLimit: Int
    ) async throws -> SearchResults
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

enum SearchDestination: Equatable {
    case entry(String)
    case readingDocument(String, query: String? = nil)
    case memoryItem(String)

    init?(_ hit: SearchHit, in spaceID: String) {
        guard hit.spaceID == spaceID, !spaceID.isEmpty, !hit.objectID.isEmpty else { return nil }
        switch hit.kind {
        case .entry: self = .entry(hit.objectID)
        case .readingDocument: self = .readingDocument(hit.objectID)
        case .memoryItem: self = .memoryItem(hit.objectID)
        }
    }
}

/// Drives the search palette / overlay: debounced query, cancel-safe in-flight
/// search, keyboard selection across groups, and zero/indexing states. Memory
/// results are scoped to active deposited `memory_items` in the current space.
@MainActor
final class SearchPaletteStore: ObservableObject {
    @Published private(set) var query = ""
    @Published private(set) var results: SearchResults = .empty(query: "")
    @Published private(set) var isSearching = false
    @Published private(set) var searchFailed = false
    @Published private(set) var selectedHitID: String?

    private enum Preparation {
        case idle, indexing, ready, failed
    }

    @Published private var preparation = Preparation.idle
    var isReady: Bool { preparation == .ready }
    var isIndexing: Bool { preparation == .indexing }
    var preparationFailed: Bool { preparation == .failed }

    private let spaceID: String
    private var actions: LocalSearchActions
    private let perGroupLimit: Int
    private let debounceMilliseconds: Int
    private var searchTask: Task<Void, Never>?
    private var preparationTask: Task<Void, Error>?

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
            && results.query == query && results.isEmpty
    }

    /// Swaps in the environment-injected actions (the store is created with
    /// `.disabled` before the SwiftUI environment is available).
    func reconnect(_ actions: LocalSearchActions) {
        self.actions = actions
    }

    /// Ensures the index on open. A duplicate call while preparation is in
    /// flight returns without starting a second database write.
    func prepare() async {
        guard !Task.isCancelled, !isReady, !isIndexing else { return }
        preparation = .indexing
        let task = Task { [actions, spaceID] in
            try Task.checkCancellation()
            try await actions.rebuildIndex(spaceID)
        }
        preparationTask = task
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
        }
        // A close and reopen may already have started a different preparation.
        guard preparationTask == task else { return }
        preparationTask = nil
        guard !Task.isCancelled else {
            preparation = .idle
            return
        }
        switch result {
        case .success: preparation = .ready
        case .failure: preparation = .failed
        }
    }

    func retryPreparation() async {
        guard preparationFailed else { return }
        await prepare()
    }

    /// Updates the query and schedules a debounced, cancel-safe search.
    func updateQuery(_ newValue: String) {
        query = newValue
        searchTask?.cancel()
        results = .empty(query: "")
        selectedHitID = nil
        searchFailed = false
        let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            isSearching = false
            return
        }
        isSearching = true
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
                let groups = fetched.groups.compactMap { group -> SearchResultGroup? in
                    let hits = group.hits.filter {
                        $0.kind == group.kind && SearchDestination($0, in: spaceID) != nil
                    }
                    return hits.isEmpty ? nil : SearchResultGroup(kind: group.kind, hits: hits)
                }
                results = SearchResults(query: newValue, groups: groups)
                searchFailed = false
                isSearching = false
                selectedHitID = groups.first?.hits.first?.id
            } catch is CancellationError {
                guard !Task.isCancelled, newValue == query else { return }
                isSearching = false
            } catch {
                guard !Task.isCancelled, newValue == query else { return }
                results = .empty(query: newValue)
                searchFailed = true
                isSearching = false
                selectedHitID = nil
            }
        }
    }

    func destination(for hit: SearchHit) -> SearchDestination? {
        guard !isSearching, flatHits.contains(hit), let destination = SearchDestination(hit, in: spaceID) else { return nil }
        if case let .readingDocument(id, _) = destination {
            return .readingDocument(id, query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return destination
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
        preparationTask?.cancel()
        preparationTask = nil
        preparation = .idle
        searchTask?.cancel()
        searchTask = nil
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
