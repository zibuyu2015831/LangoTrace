import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Reading deleted library store", .serialized)
struct ReadingDeletedLibraryStoreTests {
    @Test("reload loads the first deleted page")
    func reloadLoadsFirstDeletedPage() async {
        let actions = PagedDeletedReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()

        #expect(store.deletedDocuments.map(\.id) == ["deleted-space-a-a", "deleted-space-a-b"])
        #expect(store.canLoadMoreDeleted)
        #expect(await actions.deletedPageRequests.count == 1)
        #expect(await actions.deletedPageRequests.first?.cursor == nil)
    }

    @Test("load more deleted documents appends the next page without duplicates")
    func loadMoreDeletedDocumentsAppendsWithoutDuplicates() async {
        let actions = PagedDeletedReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        await store.loadMoreDeleted()

        #expect(store.deletedDocuments.map(\.id) == [
            "deleted-space-a-a",
            "deleted-space-a-b",
            "deleted-space-a-c",
        ])
        #expect(store.canLoadMoreDeleted == false)
        #expect(await actions.deletedPageRequests.count == 2)
    }

    @Test("stale deleted load cannot overwrite a newer language space")
    func staleDeletedLoadCannotOverwriteNewSpace() async {
        let gate = ReadingMutationGate()
        let actions = PagedDeletedReadingLibraryActions(cursorGate: gate)
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        let staleLoad = Task {
            defer { gate.entered.continuation.finish() }
            await store.loadMoreDeleted()
        }
        await gate.waitForEntry()
        #expect(store.isLoadingMoreDeleted)
        store.replaceLanguageSpace(.preview(id: "space-b", targetLanguageCode: "ja"))
        await store.reload()
        gate.release.continuation.finish()
        await staleLoad.value
        #expect(await actions.deletedPageRequests.contains { $0.spaceID == "space-a" && $0.cursor != nil })

        #expect(store.deletedDocuments.map(\.id) == ["deleted-space-b-a", "deleted-space-b-b"])
        #expect(store.deletedDocuments.allSatisfy { $0.spaceID == "space-b" })
    }

    @Test("restoring a document resets deleted pagination")
    func restoreResetsDeletedPagination() async {
        let actions = PagedDeletedReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        await store.loadMoreDeleted()
        #expect(store.canLoadMoreDeleted == false)

        await store.restore("deleted-space-a-a")
        let didReload = await waitUntilDeletedLibraryCondition {
            store.canLoadMoreDeleted && store.deletedDocuments.map(\.id) == [
                "deleted-space-a-a",
                "deleted-space-a-b",
            ]
        }

        #expect(didReload)
        #expect(await actions.deletedPageRequests.last?.cursor == nil)
    }
}

private actor PagedDeletedReadingLibraryActions {
    struct DeletedPageRequest: Sendable {
        var spaceID: String
        var cursor: ReadingDeletedLibraryPageCursor?
    }

    private let cursorGate: ReadingMutationGate?
    private(set) var deletedPageRequests: [DeletedPageRequest] = []

    init(cursorGate: ReadingMutationGate? = nil) {
        self.cursorGate = cursorGate
    }

    nonisolated var actions: ReadingLibraryActions {
        ReadingLibraryActions(
            listDocuments: { _, _, _, _ in [] },
            listDocumentsPage: { _, _ in
                ReadingLibraryPage(documents: [], nextCursor: nil)
            },
            listDeletedDocuments: { _ in [] },
            listDeletedDocumentsPage: { [self] spaceID, request in
                await deletedPage(spaceID: spaceID, request: request)
            },
            importPastedText: { _ in throw ReadingLibraryActionError.unavailable },
            loadDocument: { _, _ in nil },
            updateDocument: { _ in throw ReadingLibraryActionError.unavailable },
            softDeleteDocument: { _, _ in },
            restoreDocument: { _, _ in },
            markDocumentOpened: { _, _ in }
        )
    }

    private func deletedPage(
        spaceID: String,
        request: ReadingDeletedLibraryPageRequest
    ) async -> ReadingDeletedLibraryPage {
        deletedPageRequests.append(DeletedPageRequest(spaceID: spaceID, cursor: request.cursor))
        if request.cursor != nil {
            if let cursorGate {
                // Deliver the old page only after the new one is visible,
                // even if the store has already requested cancellation.
                await Task { await cursorGate.suspend() }.value
            }
            return ReadingDeletedLibraryPage(
                documents: [
                    .summary(id: "deleted-\(spaceID)-b", spaceID: spaceID, title: "Duplicate", status: .softDeleted),
                    .summary(id: "deleted-\(spaceID)-c", spaceID: spaceID, title: "Deleted C", status: .softDeleted),
                    .summary(id: "deleted-\(spaceID)-c", spaceID: spaceID, title: "Duplicate C", status: .softDeleted),
                ],
                nextCursor: nil
            )
        }
        return ReadingDeletedLibraryPage(
            documents: [
                .summary(id: "deleted-\(spaceID)-a", spaceID: spaceID, title: "Deleted A", status: .softDeleted),
                .summary(id: "deleted-\(spaceID)-b", spaceID: spaceID, title: "Deleted B", status: .softDeleted),
            ],
            nextCursor: ReadingDeletedLibraryPageCursor(
                deletedAt: Date(timeIntervalSince1970: 100),
                updatedAt: Date(timeIntervalSince1970: 100),
                title: "Deleted B",
                id: "deleted-\(spaceID)-b"
            )
        )
    }
}

private extension ReadingLibraryDocumentSummary {
    static func summary(
        id: String,
        spaceID: String,
        title: String,
        format: ReadingSourceFormat = .plainText,
        isFavorite: Bool = false,
        status: ReadingLibraryStatus = .active
    ) -> ReadingLibraryDocumentSummary {
        ReadingLibraryDocumentSummary(
            id: id,
            spaceID: spaceID,
            title: title,
            sourceFormat: format,
            importStatus: .ready,
            libraryStatus: status,
            tagNames: [],
            collectionTitles: [],
            lastOpenedAt: nil,
            isFavorite: isFavorite
        )
    }
}

private extension LanguageSpacePreview {
    static func preview(id: String, targetLanguageCode: String) -> LanguageSpacePreview {
        LanguageSpacePreview(
            id: id,
            name: "Space \(id)",
            nativeLanguage: "中文",
            targetLanguage: targetLanguageCode,
            targetLanguageCode: targetLanguageCode,
            level: .a2
        )
    }
}

@MainActor
private func waitUntilDeletedLibraryCondition(
    timeoutNanoseconds: UInt64 = 1_000_000_000,
    condition: @escaping () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + .nanoseconds(Int(timeoutNanoseconds))
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
    }
    return condition()
}

extension ReadingDeletedLibraryStoreTests {
    @Test("Searching while deleted documents first load preserves both independent results")
    func searchDuringDeletedReload() async {
        let gate = ReadingMutationGate()
        let probe = PagedDeletedReadingLibraryActions()
        var actions = probe.actions
        let deleted = actions.listDeletedDocumentsPage
        actions.listDeletedDocumentsPage = { space, request in
            await gate.suspend()
            return try await deleted(space, request)
        }
        actions.listDocumentsPage = { space, request in
            let id = request.search?.normalized ?? "original"
            return ReadingLibraryPage(documents: [.summary(id: id, spaceID: space, title: id)], nextCursor: nil)
        }
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"),
            actions: actions, searchReloadDebounce: .zero
        )
        let initial = Task {
            defer { gate.entered.continuation.finish() }
            await store.reload()
        }
        await gate.waitForEntry()
        store.updateSearchText("fresh")
        let found = await waitUntilLibraryCondition { store.documents.first?.id == "fresh" }
        #expect(found)
        #expect(store.loadState == .loading)
        gate.release.continuation.finish()
        await initial.value
        #expect(store.documents.map(\.id) == ["fresh"])
        #expect(store.deletedDocuments.map(\.id) == ["deleted-s-a", "deleted-s-b"])
        #expect(store.canLoadMoreDeleted)
        #expect(store.loadState == .idle)
        #expect(await probe.deletedPageRequests.count == 1)
    }

    @Test("Active-only refresh preserves in-flight deleted pagination")
    func activeRefreshDuringDeletedPage() async {
        let gate = ReadingMutationGate()
        let probe = PagedDeletedReadingLibraryActions(cursorGate: gate)
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: probe.actions
        )
        await store.reload()
        let next = Task {
            defer { gate.entered.continuation.finish() }
            await store.loadMoreDeleted()
        }
        await gate.waitForEntry()
        await store.reload(includeDeleted: false)
        #expect(store.isLoadingMoreDeleted)
        gate.release.continuation.finish()
        await next.value
        #expect(store.deletedDocuments.map(\.id) == ["deleted-s-a", "deleted-s-b", "deleted-s-c"])
        #expect(!store.canLoadMoreDeleted)
        #expect(!store.isLoadingMoreDeleted)
        #expect(await probe.deletedPageRequests.count == 2)
    }

    @Test("Deleted refresh failure does not hide active documents or disappear on search")
    func deletedFailurePersistsDuringSearch() async {
        var actions = PagedDeletedReadingLibraryActions().actions
        actions.listDocumentsPage = { space, _ in
            ReadingLibraryPage(documents: [.summary(id: "one", spaceID: space, title: "Title")], nextCursor: nil)
        }
        actions.listDeletedDocumentsPage = { _, _ in throw ReadingLibraryActionError.unavailable }
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions
        )
        await store.reload()
        #expect(store.documents.map(\.id) == ["one"])
        #expect(store.loadState == .failed)
        await store.reload(includeDeleted: false)
        #expect(store.loadState == .failed)
    }

    @Test("Active load failure does not hide deleted documents")
    func activeFailureKeepsDeleted() async {
        var actions = PagedDeletedReadingLibraryActions().actions
        actions.listDocumentsPage = { _, _ in throw ReadingLibraryActionError.unavailable }
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions
        )
        await store.reload()
        #expect(store.deletedDocuments.map(\.id) == ["deleted-s-a", "deleted-s-b"])
        #expect(store.canLoadMoreDeleted)
        #expect(store.loadState == .failed)
    }
}

extension ReadingDeletedLibraryStoreTests {
    @Test("A failed restore remains visible after a filter change and clears on full retry")
    func restoreFailureSurvivesFilter() async {
        let probe = PagedDeletedReadingLibraryActions()
        var actions = probe.actions
        actions.restoreDocument = { _, _ in throw ReadingLibraryActionError.unavailable }
        actions.listDocumentsPage = { space, request in
            let id = request.collectionTitle ?? "active"
            return ReadingLibraryPage(documents: [.summary(id: id, spaceID: space, title: id)], nextCursor: nil)
        }
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions
        )
        await store.reload()
        await store.restore("deleted-s-a")
        store.updateCollectionFilter("Essays")
        let reloaded = await waitUntilLibraryCondition { store.documents.first?.id == "Essays" }
        #expect(reloaded)
        #expect(store.loadState == .failed)
        #expect(store.deletedDocuments.first?.id == "deleted-s-a")
        #expect(await probe.deletedPageRequests.count == 1)
        await store.reload()
        #expect(store.loadState == .idle)
        #expect(await probe.deletedPageRequests.count == 2)
    }

    @Test("Committed moves disappear from the source list even when its reload fails", arguments: [true, false])
    func committedMoveWithPartialFailure(restoring: Bool) async {
        let move = LibraryMove()
        var actions = PagedDeletedReadingLibraryActions().actions
        actions.listDocumentsPage = { space, _ in
            let moved = await move.completed
            if moved, !restoring { throw ReadingLibraryActionError.unavailable }
            let row = ReadingLibraryDocumentSummary.summary(id: "item", spaceID: space, title: "Item")
            return ReadingLibraryPage(documents: moved == restoring ? [row] : [], nextCursor: nil)
        }
        actions.listDeletedDocumentsPage = { space, _ in
            let moved = await move.completed
            if moved, restoring { throw ReadingLibraryActionError.unavailable }
            let row = ReadingLibraryDocumentSummary.summary(
                id: "item", spaceID: space, title: "Item", status: .softDeleted
            )
            return ReadingDeletedLibraryPage(documents: moved != restoring ? [row] : [], nextCursor: nil)
        }
        actions.restoreDocument = { _, _ in await move.commit() }
        actions.softDeleteDocument = { _, _ in await move.commit() }
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions
        )
        await store.reload()
        #expect(store.documents.count + store.deletedDocuments.count == 1)
        if restoring {
            await store.restore("item")
        } else {
            await store.softDelete("item")
        }
        #expect(store.documents.map(\.id) == (restoring ? ["item"] : []))
        #expect(store.deletedDocuments.map(\.id) == (restoring ? [] : ["item"]))
        #expect(store.loadState == .failed)
    }
}

private actor LibraryMove {
    private(set) var completed = false
    func commit() { completed = true }
}

extension ReadingDeletedLibraryStoreTests {
    @Test("A delayed deleted-page failure cannot invalidate a newer full refresh", arguments: [false, true])
    func lateDeletedFailure(switchBack: Bool) async {
        let gate = ReadingMutationGate()
        let retry = LibraryMove()
        var actions = PagedDeletedReadingLibraryActions().actions
        let deleted = actions.listDeletedDocumentsPage
        actions.listDeletedDocumentsPage = { space, request in
            if await !retry.completed {
                await gate.suspend()
                throw ReadingLibraryActionError.unavailable
            }
            return try await deleted(space, request)
        }
        let original = LanguageSpacePreview.preview(id: "s", targetLanguageCode: "en")
        let store = ReadingLibraryStore(languageSpace: original, actions: actions)
        let stale = Task {
            defer { gate.entered.continuation.finish() }
            await store.reload()
        }
        await gate.waitForEntry()
        if switchBack {
            store.replaceLanguageSpace(.preview(id: "next", targetLanguageCode: "fr"))
            store.replaceLanguageSpace(original)
        }
        await retry.commit()
        await store.reload()
        gate.release.continuation.finish()
        await stale.value
        #expect(store.deletedDocuments.map(\.id) == ["deleted-s-a", "deleted-s-b"])
        #expect(store.canLoadMoreDeleted)
        #expect(store.loadState == .idle)
    }
}
