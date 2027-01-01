import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

private func libraryPage(_ request: ReadingLibraryPageRequest, count: Int, size: Int) -> ReadingLibraryPage {
    let start = request.cursor.flatMap { Int($0.id) }.map { $0 + 1 } ?? 0
    let end = min(count, start + size)
    let rows = (start ..< end).map { index in
        ReadingLibraryDocumentSummary(
            id: String(index), spaceID: "s", title: "Article", sourceFormat: .plainText, importStatus: .ready,
            libraryStatus: .active, tagNames: ["Trip"], collectionTitles: ["Stories"],
            lastOpenedAt: nil, isFavorite: true
        )
    }
    return ReadingLibraryPage(
        documents: rows, nextCursor: end < count ? ReadingLibraryPageCursor(
            lastOpenedAt: nil, updatedAt: .distantPast, title: "Article", id: String(end - 1)
        ) : nil
    )
}

@MainActor
@Suite(.serialized)
struct ReadingLibraryProjectionTests {
    private let space = LanguageSpacePreview(
        id: "s", name: "English", nativeLanguage: "zh", targetLanguage: "en", level: .a2
    )

    @Test("Removing the only loaded favorite reveals the next page")
    func unfavoriteLastVisible() async {
        var actions = ReadingLibraryActions.disabled
        actions.listDocumentsPage = { _, request in libraryPage(request, count: 2, size: 1) }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        store.updateLibraryFilter(.favoritesOnly)
        #expect(await waitUntilLibraryCondition { !store.documents.isEmpty })
        #expect(store.filteredDocuments.map(\.id) == ["0"])
        #expect(store.canLoadMore)
        await store.setFavorite(documentID: "0", isFavorite: false)
        #expect(store.filteredDocuments.map(\.id) == ["1"])
        #expect(!store.canLoadMore)
    }

    @Test("A late favorite write does not change another session, even with the same space ID")
    func oldFavorite() async {
        let gate = ReadingMutationGate()
        var actions = ReadingLibraryActions.disabled
        actions.listDocumentsPage = { _, request in libraryPage(request, count: 1, size: 1) }
        actions.setFavorite = { _, _, _ in await gate.suspend() }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        await store.reload()
        let task = Task { await store.setFavorite(documentID: "0", isFavorite: false) }
        await gate.waitForEntry()
        store.replaceLanguageSpace(.init(id: "b", name: "B", nativeLanguage: "zh", targetLanguage: "ja", level: .a2))
        store.replaceLanguageSpace(space)
        await store.reload()
        gate.release.continuation.finish()
        await task.value
        #expect(store.filteredDocuments.first?.isFavorite == true)
    }

    @Test("Filters match database casing, react immediately")
    func filterInvalidation() async {
        var actions = ReadingLibraryActions.disabled
        actions.listDocumentsPage = { _, request in libraryPage(request, count: 1, size: 1) }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        await store.reload()
        store.updateCollectionFilter(" stories ")
        store.updateTagFilter("TRIP")
        #expect(store.filteredDocuments.first?.id == "0")
        store.updateTagFilter("missing")
        #expect(store.filteredDocuments.isEmpty)
    }

    @Test("Cached filtered rows include new reading progress")
    func progressInvalidation() async {
        var actions = ReadingLibraryActions.disabled
        actions.listDocumentsPage = { _, request in libraryPage(request, count: 1, size: 1) }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        store.updateCollectionFilter("Stories")
        #expect(await waitUntilLibraryCondition { !store.documents.isEmpty })
        #expect(store.filteredDocuments.first?.readingProgressState == .unstarted)
        let source = ReadingSourceVersion(documentID: "0", spaceID: "s", revision: 1, structure: 1)
        let anchor = ReadingPosition.Anchor(blockIndex: 0, characterOffset: 0, structureVersion: 1, contentRevision: 1)
        store.saveReadingProgress(.init(percent: 14, anchor: anchor, completedAt: nil), for: source)
        await store.waitForReadingProgress()
        #expect(store.filteredDocuments.first?.readingProgressState == .reading(percent: 14))
    }

    @Test("Paged rows preserve order and no cached summaries survive space replacement")
    func pageInvalidation() async {
        var actions = ReadingLibraryActions.disabled
        actions.listDocumentsPage = { _, request in libraryPage(request, count: 3, size: 2) }
        let store = ReadingLibraryStore(languageSpace: space, actions: actions)
        store.updateTagFilter("trip")
        #expect(await waitUntilLibraryCondition { !store.documents.isEmpty })
        #expect(store.filteredDocuments.map(\.id) == ["0", "1"])
        await store.loadMore()
        #expect(store.filteredDocuments.map(\.id) == ["0", "1", "2"])
        store.replaceLanguageSpace(.init(id: "b", name: "B", nativeLanguage: "zh", targetLanguage: "ja", level: .a2))
        #expect(store.filteredDocuments.isEmpty)
        store.updateTagFilter("trip")
        #expect(store.filteredDocuments.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_READING_BENCHMARK"] == "1"))
    func benchmarkReadingRowCheck() async {
        for count in [50, 500, 2000] {
            for filtered in [false, true] {
                var actions = ReadingLibraryActions.disabled
                actions.listDocumentsPage = { _, request in libraryPage(request, count: count, size: request.limit) }
                let store = ReadingLibraryStore(languageSpace: space, actions: actions)
                if filtered {
                    store.updateTagFilter("Trip")
                    #expect(await waitUntilLibraryCondition { !store.documents.isEmpty })
                } else {
                    await store.reload()
                }
                while store.canLoadMore { await store.loadMore() }
                #expect(store.filteredDocuments.count == count)
                let expected = String(count - 1)
                var times = [Double]()
                for _ in 0 ..< 5 {
                    var hits = 0
                    let start = DispatchTime.now().uptimeNanoseconds
                    for _ in 0 ..< 100 where store.filteredDocuments.last?.id == expected { hits += 1 }
                    times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                    #expect(hits == 100)
                }
                print("row-sample n=\(count) filtered=\(filtered) median-ms=\(times.sorted()[2])")
            }
        }
    }
}
