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

    @Test("A changed query cannot submit a result left over from the previous query")
    func staleSelection() async {
        let store = makeStore(onSearch: { query, _, _ in makeResults([query]) })
        store.updateQuery("old")
        await store.drainForTesting()
        #expect(store.destination(for: makeHit("old")) == .entry("old"))
        store.updateQuery("new")
        #expect(store.destination(for: makeHit("old")) == nil)
        #expect(store.selectedHit == nil)
        #expect(store.flatHits.isEmpty)
        await store.drainForTesting()
        #expect(store.selectedHit?.id == "new")
    }

    @Test("Foreign hits and group mismatches never reach the palette")
    func keepsCurrentSpaceOnly() async {
        let store = makeStore(onSearch: { query, _, _ in
            var foreign = makeHit("foreign")
            foreign.spaceID = "other"
            return SearchResults(query: query, groups: [
                SearchResultGroup(kind: .entry, hits: [foreign, makeHit("", kind: .entry), makeHit("safe")]),
                SearchResultGroup(kind: .readingDocument, hits: [makeHit("wrong")]),
            ])
        })
        store.updateQuery("test")
        await store.drainForTesting()
        #expect(store.flatHits.map(\.id) == ["safe"])
        #expect(store.selectedHit?.id == "safe")
        #expect(store.results.groups.count == 1)
    }

    @Test("Clearing a failed search clears the error and a cancelled search stops waiting")
    func failureResetAndCancellation() async {
        let store = makeStore(onSearch: { query, _, _ in
            if query == "failed" { throw SearchFailure.test }
            throw CancellationError()
        })
        store.updateQuery("failed")
        await store.drainForTesting()
        store.updateQuery("")
        #expect(!store.searchFailed)
        store.updateQuery("cancelled")
        await store.drainForTesting()
        #expect(!store.isSearching)
        #expect(!store.searchFailed)
        #expect(!store.showsZeroState)
    }

    @Test("prepare rebuilds the index on open")
    func prepareRebuilds() async {
        let counter = RebuildCounter()
        let store = makeStore(
            onSearch: { query, _, _ in .empty(query: query) },
            onRebuild: { _ in await counter.increment() }
        )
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
        #expect(!store.isReady)
        await store.prepare()
        #expect(!store.isReady)
        await store.retryPreparation()
        #expect(store.isReady)
        #expect(await counter.value == 2)
        #expect(!store.preparationFailed)
    }

    @Test("An interrupted index offers retry unless the presentation itself was cancelled")
    func interruptedPreparation() async {
        let store = makeStore(
            onSearch: { query, _, _ in .empty(query: query) },
            onRebuild: { _ in throw CancellationError() }
        )
        await store.prepare()
        #expect(store.preparationFailed)
        #expect(!store.isIndexing)

        let dismissed = makeStore(
            onSearch: { query, _, _ in .empty(query: query) },
            onRebuild: { _ in throw PreparationFailure.test }
        )
        let work = Task { @MainActor in await dismissed.prepare() }
        work.cancel()
        await work.value
        #expect(!dismissed.preparationFailed)
        #expect(!dismissed.isIndexing)
    }

    @Test("Reopening always checks freshness again")
    func reopening() async {
        let counter = RebuildCounter()
        let store = makeStore(
            onSearch: { _, _, _ in makeResults(["e"]) },
            onRebuild: { _ in await counter.increment() }
        )
        await store.prepare()
        store.updateQuery("coffee")
        await store.drainForTesting()
        store.close()
        #expect(!store.isReady)
        #expect(store.flatHits.isEmpty)
        #expect(store.selectedHit == nil)
        await store.prepare()
        #expect(await counter.value == 2)
        #expect(store.isReady)
    }

    @Test("Close cancels preparation and a stale failure cannot replace a newer success")
    func closeDuringPreparation() async {
        let gate = SearchPreparationGate()
        let store = makeStore(
            onSearch: { _, _, _ in makeResults([]) },
            onRebuild: { _ in try await gate.prepare() }
        )
        let first = Task { await store.prepare() }
        await gate.started()
        store.close()
        #expect(!store.isIndexing)
        await store.prepare()
        #expect(store.isReady)
        await gate.finish()
        await first.value
        #expect(await gate.wasCancelled)
        #expect(store.isReady)
        #expect(!store.preparationFailed)
    }

    @Test("A cancelled presentation propagates cancellation during active preparation")
    func cancelledParent() async {
        let gate = SearchPreparationGate()
        let store = makeStore(
            onSearch: { _, _, _ in makeResults([]) },
            onRebuild: { _ in try await gate.prepare() }
        )
        let presentation = Task { await store.prepare() }
        await gate.started()
        presentation.cancel()
        await gate.finish()
        await presentation.value
        #expect(await gate.wasCancelled)
        #expect(!store.isIndexing)
        #expect(!store.preparationFailed)
        #expect(!store.isReady)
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

private actor SearchPreparationGate {
    private var waiter: CheckedContinuation<Void, Never>?
    private(set) var wasCancelled = false

    func prepare() async throws {
        guard waiter == nil else { return }
        await withCheckedContinuation { waiter = $0 }
        wasCancelled = Task.isCancelled
        throw PreparationFailure.test
    }

    func started() async {
        let deadline = ContinuousClock.now + .seconds(3)
        while waiter == nil, ContinuousClock.now < deadline { await Task.yield() }
        if waiter == nil { Issue.record("Index preparation did not start") }
    }

    func finish() {
        waiter?.resume()
        waiter = nil
    }
}
