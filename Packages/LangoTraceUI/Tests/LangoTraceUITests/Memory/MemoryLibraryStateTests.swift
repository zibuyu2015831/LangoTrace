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

    @Test("Paging and filter controls have text in every interface language")
    func translations() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        for key in ["filter", "all", "more", "retryMore", "noneKnown", "missing"] {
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
