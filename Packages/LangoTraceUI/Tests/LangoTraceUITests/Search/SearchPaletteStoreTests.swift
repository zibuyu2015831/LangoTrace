import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

/// Covers the E9 search palette state machine: debounced cancel-safe search,
/// keyboard selection across groups, zero state, and rebuild-on-open.
private func makeHit(_ id: String, kind: SearchObjectKind = .entry) -> SearchHit {
    SearchHit(id: id, kind: kind, spaceID: "s", objectID: id, title: id, snippet: id)
}

private func makeResults(_ ids: [String]) -> SearchResults {
    SearchResults(query: "q", groups: [SearchResultGroup(kind: .entry, hits: ids.map { makeHit($0) })])
}

@Suite("Search palette store")
@MainActor
struct SearchPaletteStoreTests {
    private func makeStore(
        onSearch: @escaping @Sendable (String, String, Int) async throws -> SearchResults,
        onRebuild: @escaping @Sendable (String) async throws -> Void = { _ in }
    ) -> SearchPaletteStore {
        SearchPaletteStore(
            spaceID: "s",
            actions: LocalSearchActions(search: onSearch, rebuildIndex: onRebuild),
            perGroupLimit: 5,
            debounceMilliseconds: 0
        )
    }

    @Test("an empty query clears results without searching")
    func emptyQueryClears() async {
        let store = makeStore(onSearch: { _, _, _ in makeResults(["e1"]) })
        store.updateQuery("   ")
        await store.drainForTesting()
        #expect(store.results.isEmpty)
        #expect(!store.isSearching)
    }

    @Test("a query produces grouped results and selects the first hit")
    func queryProducesResults() async {
        let store = makeStore(onSearch: { _, _, _ in makeResults(["e1", "e2"]) })
        store.updateQuery("coffee")
        await store.drainForTesting()
        #expect(store.flatHits.map(\.id) == ["e1", "e2"])
        #expect(store.selectedHitID == "e1")
    }

    @Test("only the latest query's result is applied (stale result dropped)")
    func staleResultDropped() async {
        // First search resolves to old; but query changes before it applies.
        let store = makeStore(onSearch: { query, _, _ in
            query == "old" ? makeResults(["OLD"]) : makeResults(["NEW"])
        })
        store.updateQuery("old")
        store.updateQuery("new")
        await store.drainForTesting()
        #expect(store.flatHits.map(\.id) == ["NEW"])
    }

    @Test("keyboard selection wraps across the flattened hit list")
    func keyboardSelectionWraps() async {
        let store = makeStore(onSearch: { _, _, _ in makeResults(["a", "b", "c"]) })
        store.updateQuery("x")
        await store.drainForTesting()
        #expect(store.selectedHitID == "a")
        store.moveSelectionDown()
        #expect(store.selectedHitID == "b")
        store.moveSelectionUp()
        store.moveSelectionUp()
        #expect(store.selectedHitID == "c") // wrapped past the top
    }

    @Test("zero state shows when a non-empty query returns nothing")
    func zeroState() async {
        let store = makeStore(onSearch: { query, _, _ in .empty(query: query) })
        store.updateQuery("zzz")
        await store.drainForTesting()
        #expect(store.showsZeroState)
    }

    @Test("search failure is distinct from zero results and can be retried")
    func searchFailureCanRetry() async {
        let counter = SearchCounter()
        let store = makeStore(onSearch: { query, _, _ in
            let attempt = await counter.incrementAndReturn()
            if attempt == 1 { throw SearchFailure.test }
            return .empty(query: query)
        })

        store.updateQuery("broken")
        await store.drainForTesting()
        #expect(store.searchFailed)
        #expect(!store.showsZeroState)
        #expect(!store.isSearching)

        await store.retrySearch()
        #expect(await counter.value == 2)
        #expect(!store.searchFailed)
        #expect(store.showsZeroState)
    }

    @Test("prepare rebuilds the index on open")
    func prepareRebuilds() async {
        let counter = RebuildCounter()
        let store = makeStore(onSearch: { query, _, _ in .empty(query: query) }, onRebuild: { _ in await counter.increment() })
        await store.prepare()
        #expect(await counter.value == 1)
        #expect(!store.isIndexing)
    }

    @Test("prepare does not mark the index ready when preparation fails")
    func prepareDoesNotMarkReadyWhenIndexPreparationFails() async {
        let counter = RebuildCounter()
        let store = makeStore(
            onSearch: { query, _, _ in .empty(query: query) },
            onRebuild: { _ in
                await counter.increment()
                throw PreparationFailure.test
            }
        )
        await store.prepare()
        #expect(await counter.value == 1)
        #expect(store.preparationFailed)
        #expect(!store.isIndexing)
    }

    @Test("prepare can retry after a failed preparation")
    func prepareCanRetryAfterFailure() async {
        let counter = RebuildCounter()
        let store = makeStore(
            onSearch: { query, _, _ in .empty(query: query) },
            onRebuild: { _ in
                let attempt = await counter.incrementAndReturn()
                if attempt == 1 { throw PreparationFailure.test }
            }
        )
        await store.prepare()
        await store.retryPreparation()
        #expect(await counter.value == 2)
        #expect(!store.preparationFailed)
    }

    @Test("duplicate prepare calls share one preparation")
    func duplicatePrepareCallsShareOnePreparation() async {
        let counter = RebuildCounter()
        let store = makeStore(
            onSearch: { query, _, _ in .empty(query: query) },
            onRebuild: { _ in
                await counter.increment()
                try await Task.sleep(for: .milliseconds(20))
            }
        )
        async let first: Void = store.prepare()
        async let second: Void = store.prepare()
        _ = await (first, second)
        #expect(await counter.value == 1)
    }
}

private actor RebuildCounter {
    private(set) var value = 0
    func increment() {
        value += 1
    }

    func incrementAndReturn() -> Int {
        value += 1
        return value
    }
}

private actor SearchCounter {
    private(set) var value = 0

    func incrementAndReturn() -> Int {
        value += 1
        return value
    }
}

private enum PreparationFailure: Error {
    case test
}

private enum SearchFailure: Error {
    case test
}
