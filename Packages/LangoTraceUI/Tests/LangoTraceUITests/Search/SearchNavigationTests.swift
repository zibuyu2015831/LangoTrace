import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
struct SearchNavigationTests {
    @Test("Selection resolves the original object in this space only")
    func resolvesObject() {
        for (kind, expected) in [
            (SearchObjectKind.entry, SearchDestination.entry("id")),
            (.readingDocument, .readingDocument("id")),
            (.memoryItem, .memoryItem("id")),
        ] {
            var hit = SearchHit(id: "index", kind: kind, spaceID: "en", objectID: "id", title: "", snippet: "")
            #expect(SearchDestination(hit, in: "en") == expected)
            #expect(SearchDestination(hit, in: "fr") == nil)
            hit.objectID = ""
            #expect(SearchDestination(hit, in: "en") == nil)
        }
    }

    @Test("Opening an iPhone result preserves other navigation stacks")
    func phoneRouting() {
        let navigation = PhoneTabNavigationModel()
        navigation.push(.settingsList, on: .practice)
        navigation.openSearchResult(.entry("one"))
        #expect(navigation.entriesPath == [.entryDetail("one")])
        navigation.push(.readingDocument("previous"), on: .reading)
        navigation.openSearchResult(.readingDocument("two", query: "never saved"))
        #expect(navigation.selectedTab == .reading)
        #expect(navigation.readingPath == [.readingDocument("two")])
        navigation.openSearchResult(.memoryItem("three"))
        #expect(navigation.selectedTab == .memory)
        #expect(navigation.practicePath == [.settingsList])
        #expect(navigation.readingPath == [.readingDocument("two")])
    }

    @Test("Only a current document selection carries the trimmed query for a one-shot jump")
    func readingQuery() async {
        let hit = SearchHit(id: "index", kind: .readingDocument, spaceID: "s", objectID: "doc", title: "A", snippet: "")
        let actions = LocalSearchActions(search: { query, _, _ in
            SearchResults(query: query, groups: [.init(kind: .readingDocument, hits: [hit])])
        }, rebuildIndex: { _ in })
        let palette = SearchPaletteStore(spaceID: "s", actions: actions, debounceMilliseconds: 0)
        palette.updateQuery("  needle  ")
        await palette.drainForTesting()
        #expect(palette.destination(for: hit) == .readingDocument("doc", query: "needle"))
        palette.close()
        #expect(palette.destination(for: hit) == nil)
    }

    @Test("A memory result is promoted only while focused without changing the stored order")
    func focusMemory() async {
        let workspace = MemoryWorkspace(spaceID: "en")
        let read: @Sendable (MemoryPageRequest) async throws -> DepositedMemoryPage = { request in
            let rows = ["one", "two", "three"].map { id in
                DepositedMemoryItem(
                    id: id, spaceID: request.spaceID, entryID: nil, sourceKind: .candidate, sourceCandidateID: id,
                    kind: .wordPhrase, text: id, note: "", exampleTarget: "", exampleNative: "",
                    difficulty: .easy, createdAt: Date()
                )
            }
            return DepositedMemoryPage(
                items: rows.filter { $0.id != request.focusedItemID },
                focused: rows.first { $0.id == request.focusedItemID }
            )
        }
        workspace.focusedItemID = "two"
        await workspace.items.refresh(read)
        #expect(workspace.items.value?.map(\.id) == ["two", "one", "three"])
        workspace.focusedItemID = nil
        await workspace.items.refresh(read)
        #expect(workspace.items.value?.map(\.id) == ["one", "two", "three"])
    }

    @Test("The phone, iPad and both Mac entry points reach local search")
    func platformWiring() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LangoTraceUI")
        func source(_ file: String) throws -> String {
            try String(contentsOf: root.appendingPathComponent(file + ".swift"), encoding: .utf8)
        }
        for file in ["PhoneMainView", "PadMainView", "MacMainView"] {
            let view = try source(file)
            #expect(view.contains("SearchPaletteView("))
            #expect(view.contains("memoryWorkspace.focusedItemID"))
            #expect(view.contains("readingLibraryStore.openDocument("))
            #expect(view.contains("searchQuery:"))
        }
        let palette = try source("SearchPaletteView")
        #expect(palette.contains(".onMoveCommand"))
        #expect(palette.contains("scrollTo("))
        #expect(palette.contains(".isSelected"))
        #expect(palette.contains("store.close()"))
        #expect(palette.contains(".disabled(!store.isReady)"))
        #expect(palette.contains(".onChange(of: store.isReady"))
        let desktop = try source("MacWorkspaceContentView")
        #expect(desktop.contains("action: onShowSearch"))
        #expect(!desktop.contains(".unavailable(\"search\")"))
    }
}

extension SearchNavigationTests {
    @Test("Reading failures have a retry path across all platforms and locales")
    func readingRecovery() throws {
        for file in ["ReadingViews.swift", "ReadingViewComponents.swift"] {
            let view = try String(contentsOf: langoTraceUISourceFileURL(named: file), encoding: .utf8)
            #expect(view.contains("ReadingLibraryFeedback("))
        }
        let phone = try String(contentsOf: langoTraceUISourceFileURL(named: "PhoneMainView.swift"), encoding: .utf8)
        #expect(phone.contains("onCurrentFailure:"))
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: [String: Any]])
        for key in ["reading.library.refreshFailed", "reading.document.openFailed", "reading.retry"] {
            let languages = try #require(strings[key]?["localizations"] as? [String: Any])
            for code in ["en", "zh-Hans", "es", "ja", "fr", "de", "ko", "ru"] {
                #expect(languages[code] != nil)
            }
        }
    }
}
