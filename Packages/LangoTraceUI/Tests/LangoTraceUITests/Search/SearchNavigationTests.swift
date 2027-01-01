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
        navigation.openSearchResult(.readingDocument("two"))
        #expect(navigation.selectedTab == .reading)
        #expect(navigation.readingPath == [.readingDocument("two")])
        navigation.openSearchResult(.memoryItem("three"))
        #expect(navigation.selectedTab == .memory)
        #expect(navigation.practicePath == [.settingsList])
        #expect(navigation.readingPath == [.readingDocument("two")])
    }

    @Test("A memory result is promoted only while focused without changing the stored order")
    func focusMemory() async {
        let workspace = MemoryWorkspace(spaceID: "en")
        await workspace.items.refresh { space in
            ["one", "two", "three"].map { id in
                DepositedMemoryItem(
                    id: id, spaceID: space, entryID: nil, sourceKind: .candidate, sourceCandidateID: id,
                    kind: .wordPhrase, text: id, note: "", exampleTarget: "", exampleNative: "",
                    difficulty: .easy, createdAt: Date()
                )
            }
        }
        workspace.focusedItemID = "two"
        #expect(workspace.displayItems.map(\.id) == ["two", "one", "three"])
        workspace.focusedItemID = nil
        #expect(workspace.displayItems.map(\.id) == ["one", "two", "three"])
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
            if file != "PhoneMainView" { #expect(view.contains("readingLibraryStore.openDocument(")) }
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
