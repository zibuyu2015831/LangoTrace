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
        let actions = PagedDeletedReadingLibraryActions(delaysCursorPage: true)
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        let staleLoad = Task { await store.loadMoreDeleted() }
        try? await Task.sleep(for: .milliseconds(20))
        store.replaceLanguageSpace(.preview(id: "space-b", targetLanguageCode: "ja"))
        await store.reload()
        await staleLoad.value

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

    private let delaysCursorPage: Bool
    private(set) var deletedPageRequests: [DeletedPageRequest] = []

    init(delaysCursorPage: Bool = false) {
        self.delaysCursorPage = delaysCursorPage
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
            if delaysCursorPage {
                try? await Task.sleep(for: .milliseconds(300))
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
