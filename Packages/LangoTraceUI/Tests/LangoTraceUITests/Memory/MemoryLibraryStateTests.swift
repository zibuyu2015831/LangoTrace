import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Memory library state")
struct MemoryLibraryStateTests {
    @Test("An explicit next page is single flight, retries in place and keeps the search hit")
    func retryMore() async throws {
        let workspace = MemoryWorkspace(spaceID: "s")
        let state = workspace.items
        workspace.focusedItemID = "pin"
        await state.refresh { request in
            #expect(request.spaceID == "s")
            #expect(request.focusedItemID == "pin")
            #expect(request.limit == 50)
            return DepositedMemoryPage(
                items: [card("a")], focused: card("pin"), next: request.continuing(after: 1, id: "a")
            )
        }
        let more = try #require(state.more)
        await state.loadMore(more) { _ in throw MemoryDepositFailure.other }
        #expect(state.value?.map(\.id) == ["pin", "a"])
        #expect(state.more == more)
        #expect(state.moreFailed)
        await state.loadMore(more) { request in
            #expect(request.after?.id == "a")
            await state.loadMore(more) { _ in
                Issue.record("Duplicate page read")
                return .empty
            }
            return DepositedMemoryPage(items: [card("b")])
        }
        #expect(state.value?.map(\.id) == ["pin", "a", "b"])
        #expect(state.more == nil)
        #expect(!state.moreFailed)
    }

    @Test("A new filter invalidates pending pages and search always starts in all cards")
    func changeScope() async throws {
        let workspace = MemoryWorkspace(spaceID: "s")
        let state = workspace.items
        await state.refresh { request in
            DepositedMemoryPage(items: [card("a")], next: request.continuing(after: 1, id: "a"))
        }
        let old = try #require(state.more)
        await state.loadMore(old) { _ in
            await state.setFilter(.mastered)
            return DepositedMemoryPage(items: [card("b")])
        }
        #expect(state.value == nil)
        #expect(!state.loadingMore)
        await state.refresh { request in
            #expect(request.filter == .mastered)
            return .empty
        }
        #expect(state.value == [])
        workspace.focusedItemID = "other"
        #expect(state.filter == .all)
        #expect(state.value == nil)
        await state.loadMore(old) { _ in
            Issue.record("Stale continuation")
            return .empty
        }
    }

    @Test("Read failures retain the first page but cannot append to an invalidated snapshot")
    func invalidation() async throws {
        let state = MemoryWorkspace(spaceID: "s").items
        await state.refresh { request in
            DepositedMemoryPage(items: [card("a")], next: request.continuing(after: 1, id: "a"))
        }
        let token = try #require(state.more)
        state.invalidate()
        #expect(state.more == nil)
        await state.refresh { _ in throw MemoryDepositFailure.unavailable }
        #expect(state.value?.map(\.id) == ["a"])
        #expect(state.failure == .unavailable)
        await state.loadMore(token) { _ in
            Issue.record("Invalidated continuation")
            return .empty
        }
    }

    @Test("SQLite-distinct IDs remain distinct even when Swift treats their spelling as equivalent")
    func exactIdentity() async {
        let state = MemoryLibraryState(spaceID: "s")
        await state.refresh { _ in
            DepositedMemoryPage(items: [card("é"), card("e\u{301}"), card("é")])
        }
        #expect(state.value?.count == 2)
        state.focus("é")
        await state.refresh { _ in DepositedMemoryPage(items: [], focused: card("e\u{301}")) }
        #expect(state.failure == .other)
        #expect(state.value == nil)
    }

    @Test("An invalid continuation cannot direct the next request to another space")
    func foreignNext() async {
        let state = MemoryLibraryState(spaceID: "s")
        await state.refresh { _ in
            let invalid = MemoryPageRequest(spaceID: "t").continuing(after: 2, id: "other")
            return DepositedMemoryPage(items: [card("a")], next: invalid)
        }
        #expect(state.more == nil)
        #expect(state.failure == .other)
    }

    @Test("Resume updates the card in place and refreshes only statistics")
    func resume() async throws {
        let workspace = MemoryWorkspace(spaceID: "s")
        let state = workspace.items
        await state.refresh { request in
            DepositedMemoryPage(
                items: [card("a"), knownCard("b")], next: request.continuing(after: 1, id: "b")
            )
        }
        let token = try #require(state.more)
        await workspace.resume(knownCard("b")) { item in
            await workspace.resume(item) { _ in
                Issue.record("Duplicate write")
                throw MemoryDepositFailure.other
            }
            return scheduled(item)
        }
        #expect(state.value == [card("a"), scheduled(knownCard("b"))])
        #expect(state.more == token)
        #expect(workspace.statistics.revision == 1)
        #expect(workspace.candidates.revision == 0)
        await workspace.resume(knownCard("b")) { _ in
            Issue.record("Stale row")
            throw MemoryDepositFailure.other
        }
    }

    @Test("The mastered filter retains its continuation through a failed write and successful retry")
    func resumeRetry() async throws {
        let workspace = MemoryWorkspace(spaceID: "s")
        let state = workspace.items
        state.setFilter(.mastered)
        await state.refresh { request in
            DepositedMemoryPage(items: [knownCard("b")], next: request.continuing(after: 1, id: "b"))
        }
        let token = try #require(state.more)
        await workspace.resume(knownCard("b")) { _ in throw MemoryReviewActionError.unavailable }
        #expect(state.resumeFailureID == knownCard("b").libraryID)
        #expect(state.value == [knownCard("b")])
        #expect(workspace.statistics.revision == 0)
        await workspace.resume(knownCard("b")) { scheduled($0) }
        #expect(state.resumeFailureID == nil)
        #expect(state.value == [])
        #expect(state.more == token)
        await state.loadMore(token) { _ in DepositedMemoryPage(items: [knownCard("c")]) }
        #expect(state.value == [knownCard("c")])
    }

    @Test("Conflicts and scope changes never restore stale cards")
    func staleResume() async {
        let workspace = MemoryWorkspace(spaceID: "s")
        let state = workspace.items
        await state.refresh { _ in DepositedMemoryPage(items: [knownCard("a")]) }
        await workspace.resume(knownCard("a")) { _ in throw MemoryReviewError.changed }
        #expect(state.revision == 1)
        #expect(state.resumeFailureID == nil)
        #expect(workspace.statistics.revision == 1)
        await workspace.resume(knownCard("a")) { _ in
            Issue.record("Conflict was replayed")
            throw MemoryDepositFailure.other
        }
        await state.refresh { _ in DepositedMemoryPage(items: [knownCard("a")]) }
        await workspace.resume(knownCard("a")) { item in
            await state.setFilter(.mastered)
            return scheduled(item)
        }
        #expect(state.filter == .mastered)
        #expect(state.value == nil)
        #expect(workspace.statistics.revision == 2)
    }

    @Test("Paging and filter controls have text in every interface language")
    func translations() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        for key in [
            "source", "sourceMissing", "viewSource",
            "filter", "all", "more", "retryMore", "noneKnown", "missing", "resume", "nextReview", "resumeFailed",
        ] {
            let localized = try #require(strings["memory.library." + key]?["localizations"] as? [String: Any])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                #expect(localized[code] != nil)
            }
        }
    }
}

private func card(_ id: String) -> DepositedMemoryItem {
    DepositedMemoryItem(
        id: id, spaceID: "s", entryID: nil, sourceKind: .candidate, sourceCandidateID: nil,
        kind: .sentence, text: id, note: "", exampleTarget: "", exampleNative: "", difficulty: .easy,
        createdAt: Date(timeIntervalSince1970: 1)
    )
}

private func knownCard(_ id: String) -> DepositedMemoryItem {
    var item = card(id)
    item.reviewState = .mastered
    item.masteredAt = Date(timeIntervalSince1970: 2)
    return item
}

private func scheduled(_ item: DepositedMemoryItem) -> DepositedMemoryItem {
    var updated = item
    updated.reviewState = .scheduled
    updated.reviewDueAt = Date(timeIntervalSince1970: 86402)
    updated.masteredAt = nil
    return updated
}
