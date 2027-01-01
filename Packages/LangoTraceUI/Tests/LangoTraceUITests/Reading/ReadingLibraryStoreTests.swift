import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Reading library store", .serialized)
struct ReadingLibraryStoreTests {
    @Test("loads documents for the current language space only")
    func loadsCurrentSpaceOnly() async {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "A"),
                .summary(id: "doc-b", spaceID: "space-b", title: "B"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()

        #expect(store.documents.map(\.id) == ["doc-a"])
        #expect(await actions.listRequests.map(\.spaceID) == ["space-a"])
        #expect(await actions.listRequests.map(\.filter) == [.all])
        #expect(await actions.deletedListRequests == ["space-a"])
    }

    @Test("imports pasted text through the registry adapter and reloads")
    func importsPastedText() async throws {
        let actions = FakeReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        try await store.importPastedText(title: "Essay", body: "Read this carefully.")

        #expect(store.documents.map(\.title) == ["Essay"])
        let imported = await actions.importedInputs.first
        #expect(imported?.spaceID == "space-a")
        #expect(imported?.sourceFormat == .pastedText)
        let descriptor = try #require(ReadingImportFormatRegistry.verticalSliceDefaults().adapter(for: .pastedText))
        #expect(imported?.adapterID == descriptor.id)
        #expect(imported?.adapterVersion == descriptor.version)
    }

    @Test("File imports use registered metadata without storing the external path", arguments: ["md", "Md", "TXT"])
    func importsRegisteredFile(ext: String) async throws {
        let actions = FakeReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingStore-\(UUID().uuidString)")
            .appendingPathExtension(ext)
        try Data("# Heading\n\nBody".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try await store.importFile(url: url)

        let imported = await actions.importedInputs.first
        let registry = ReadingImportFormatRegistry.verticalSliceDefaults()
        let descriptor = try #require(registry.adapter(forFileExtension: ext))
        #expect(imported?.sourceFormat == descriptor.sourceFormat)
        #expect(imported?.adapterID == descriptor.id)
        #expect(imported?.adapterVersion == descriptor.version)
        #expect(imported?.originalFilename == url.lastPathComponent)
        #expect(imported?.originalFileExtension == ext.lowercased())
        #expect(imported?.body == "# Heading\n\nBody")
    }

    @Test("imports markdown files off the main actor")
    func importsMarkdownFilesOffMainActor() async throws {
        let actions = FakeReadingLibraryActions()
        let probe = ReadingFileImportThreadProbe()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            fileImportLoader: { _, filename, limits in
                probe.record()
                return ReadingImportPreflight.decodeTextData(
                    Data("# Heading\n\nBody".utf8),
                    filename: filename,
                    limits: limits
                )
            }
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingStore-" + UUID().uuidString)
            .appendingPathExtension("md")
        try Data("unused".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        try await store.importFile(url: url)

        #expect(probe.wasMainThread == false)
        #expect(await (actions.importedInputs.first)?.body == "# Heading\n\nBody")
    }

    @Test("file body loader failures surface failed import state")
    func fileBodyLoaderFailuresSurfaceFailedImportState() async throws {
        let actions = FakeReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            fileImportLoader: { _, _, _ in
                throw ReadingLibraryActionError.unavailable
            }
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingStore-" + UUID().uuidString)
            .appendingPathExtension("md")
        try Data("will fail".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: ReadingLibraryActionError.unavailable) {
            try await store.importFile(url: url)
        }

        #expect(store.importState == .failed)
        #expect(await actions.importedInputs.isEmpty)
    }

    @Test("rejects unsupported files before invoking the body loader")
    func rejectsUnsupportedFilesBeforeReadingBody() async throws {
        let actions = FakeReadingLibraryActions()
        let probe = ReadingFileImportThreadProbe()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            fileImportLoader: { _, _, _ in
                probe.record()
                return ReadingImportPreflightResult(decision: .accept, text: "unexpected")
            }
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingStore-" + UUID().uuidString)
            .appendingPathExtension("pdf")
        try Data("unsupported".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        do {
            try await store.importFile(url: url)
            Issue.record("unsupported file unexpectedly imported")
        } catch let error as ReadingLibraryStoreError {
            #expect(error == .preflightRejected)
        } catch {
            Issue.record("unexpected file import error: \(error)")
        }

        #expect(probe.wasMainThread == nil)
        #expect(await actions.importedInputs.isEmpty)
    }

    @Test("cancelling a file import prevents repository writes")
    func cancellingFileImportPreventsRepositoryWrites() async throws {
        let actions = FakeReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingStore-" + UUID().uuidString)
            .appendingPathExtension("md")
        try Data("# Heading".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let task = Task { try await store.importFile(url: url) }
        task.cancel()

        do {
            try await task.value
            Issue.record("cancelled file import unexpectedly succeeded")
        } catch is CancellationError {
            // expected
        } catch {
            Issue.record("unexpected file import error: \(error)")
        }

        #expect(await actions.importedInputs.isEmpty)
    }

    @Test("search uses normalized query and active document scope")
    func searchUsesNormalizedQuery() async {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "Travel Notes"),
                .summary(id: "doc-b", spaceID: "space-a", title: "Cooking"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            searchReloadDebounce: .zero
        )

        store.updateSearchText(" travel ")
        let didLoad = await waitUntilLibraryCondition {
            store.documents.map(\.id) == ["doc-a"]
        }

        #expect(didLoad)
        let requests = await actions.listRequests
        #expect(requests.contains { $0.query?.normalized == "travel" && !$0.includeDeleted })
    }

    @Test("library filter change reloads with favorites filter")
    func libraryFilterChangeReloadsWithFavoritesFilter() async {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "Favorite", isFavorite: true),
                .summary(id: "doc-b", spaceID: "space-a", title: "Other", isFavorite: false),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            searchReloadDebounce: .zero
        )

        await store.reload()
        store.updateLibraryFilter(.favoritesOnly)

        let didLoad = await waitUntilLibraryCondition {
            store.documents.map(\.id) == ["doc-a"]
        }

        #expect(didLoad)
        #expect(store.filteredDocuments.map(\.id) == ["doc-a"])
        #expect(await actions.listRequests.contains { $0.filter == .favoritesOnly && !$0.includeDeleted })
    }

    @Test("typing updates search text synchronously and keeps the latest value")
    func typingUpdatesSearchTextSynchronously() async {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "Travel Notes"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            searchReloadDebounce: .zero
        )

        store.updateSearchText("t")
        #expect(store.searchText == "t")
        store.updateSearchText("tr")
        #expect(store.searchText == "tr")
        store.updateSearchText("tra")

        // The source of truth must reflect the latest keystroke immediately,
        // without waiting for any reload to complete.
        #expect(store.searchText == "tra")

        let didLoad = await waitUntilLibraryCondition {
            store.documents.map(\.id) == ["doc-a"]
        }
        #expect(didLoad)
    }

    @Test("soft delete hides active document and restore returns it")
    func deleteAndRestore() async {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "A"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        await store.softDelete("doc-a")
        #expect(store.documents.isEmpty)
        #expect(store.deletedDocuments.map(\.id) == ["doc-a"])

        await store.restore("doc-a")
        #expect(store.documents.map(\.id) == ["doc-a"])
        #expect(store.deletedDocuments.isEmpty)
    }

    @Test("soft deleting the selected document clears reader selection and restore does not reselect it")
    func deletingSelectedDocumentClearsSelection() async {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "A"),
            ],
            loadedDocuments: [
                "doc-a": .content(id: "doc-a", spaceID: "space-a", title: "A", body: "Body"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        await store.openDocument("doc-a", platform: .pad)
        #expect(store.selectedDocument?.id == "doc-a")
        #expect(store.selectedPresentation != nil)

        await store.softDelete("doc-a")

        #expect(store.selectedDocument == nil)
        #expect(store.selectedPresentation == nil)
        #expect(store.documents.isEmpty)
        #expect(store.deletedDocuments.map(\.id) == ["doc-a"])

        await store.restore("doc-a")

        #expect(store.selectedDocument == nil)
        #expect(store.selectedPresentation == nil)
        #expect(store.documents.map(\.id) == ["doc-a"])
    }

    @Test("assigning collection and tag reloads filterable summaries")
    func collectionAndTagFilters() async throws {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "A"),
                .summary(id: "doc-b", spaceID: "space-a", title: "B"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        try await store.assignCollection(documentID: "doc-a", title: "Essays")
        try await store.tagDocument(documentID: "doc-a", name: "Travel")
        store.updateCollectionFilter("Essays")
        store.updateTagFilter("Travel")

        #expect(store.availableCollectionFilters == ["Essays"])
        #expect(store.availableTagFilters == ["Travel"])
        #expect(store.filteredDocuments.map(\.id) == ["doc-a"])
        #expect(await actions.assignedCollections == ["doc-a:space-a:Essays"])
        #expect(await actions.assignedTags == ["doc-a:space-a:Travel"])
    }

    @Test("collection assignment propagates repository failures")
    func collectionAssignmentPropagatesRepositoryFailures() async {
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: failingMetadataActions()
        )

        await #expect(throws: ReadingLibraryActionError.unavailable) {
            try await store.assignCollection(documentID: "doc-a", title: "Essays")
        }
    }

    @Test("tag assignment propagates repository failures")
    func tagAssignmentPropagatesRepositoryFailures() async {
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: failingMetadataActions()
        )

        await #expect(throws: ReadingLibraryActionError.unavailable) {
            try await store.tagDocument(documentID: "doc-a", name: "Travel")
        }
    }

    @Test("unsupported file import fails before body import")
    func unsupportedFileImportFailsBeforeImport() async throws {
        let actions = FakeReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ReadingStore-\(UUID().uuidString)")
            .appendingPathExtension("pdf")
        try Data([0x25, 0x50, 0x44, 0x46]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: ReadingLibraryStoreError.preflightRejected) {
            try await store.importFile(url: url)
        }
        #expect(await actions.importedInputs.isEmpty)
    }

    @Test("stale load from prior language space is ignored")
    func staleLoadIgnoredAfterSpaceSwitch() async {
        let actions = ControlledReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        let firstLoad = Task { await store.reload() }
        await actions.waitForListRequestCount(2)
        store.replaceLanguageSpace(.preview(id: "space-b", targetLanguageCode: "ja"))
        let secondLoad = Task { await store.reload() }
        await actions.waitForListRequestCount(4)
        await actions.completeNextList(spaceID: "space-a", includeDeleted: false, [
            .summary(id: "doc-a", spaceID: "space-a", title: "A"),
        ])
        await actions.completeNextList(spaceID: "space-a", includeDeleted: true, [])
        await actions.completeNextList(spaceID: "space-b", includeDeleted: false, [
            .summary(id: "doc-b", spaceID: "space-b", title: "B"),
        ])
        await actions.completeNextList(spaceID: "space-b", includeDeleted: true, [])
        await firstLoad.value
        await secondLoad.value

        #expect(store.documents.map(\.id) == ["doc-b"])
    }

    @Test("save refreshes library title without dropping current document selection")
    func saveRefreshesLibraryTitleWithoutDroppingCurrentDocumentSelection() async throws {
        let actions = FakeReadingLibraryActions(
            documents: [
                .summary(id: "doc-a", spaceID: "space-a", title: "Original"),
            ],
            loadedDocuments: [
                "doc-a": .content(id: "doc-a", spaceID: "space-a", title: "Original", body: "Body"),
            ]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        await store.openDocument("doc-a", platform: .phone)
        let updated = try ReadingDocumentUpdateInput(
            original: #require(store.selectedDocument),
            title: "Updated",
            body: "# Updated"
        )

        let content = try await store.saveDocumentEdits(updated, platform: .phone)

        #expect(content.title == "Updated")
        #expect(store.documents.map(\.title) == ["Updated"])
        #expect(store.selectedDocument?.id == "doc-a")
        #expect(store.selectedDocument?.title == "Updated")
        #expect(store.selectedPresentation != nil)
    }

    @Test("load more appends the next cursor page without duplicates")
    func loadMoreAppendsNextCursorPage() async {
        let actions = PagedReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        #expect(store.documents.map(\.id) == ["doc-a", "doc-b"])
        #expect(store.canLoadMore)

        await store.loadMore()

        #expect(store.documents.map(\.id) == ["doc-a", "doc-b", "doc-c"])
        #expect(store.canLoadMore == false)
        #expect(await actions.pageRequests.count == 2)
    }

    @Test("changing search cancels stale load more and resets the cursor")
    func changingSearchCancelsStaleLoadMore() async {
        let gate = ReadingMutationGate()
        let actions = PagedReadingLibraryActions(cursorGate: gate)
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions,
            searchReloadDebounce: .zero
        )

        await store.reload()
        let staleLoad = Task {
            defer { gate.entered.continuation.finish() }
            await store.loadMore()
        }
        await gate.waitForEntry()
        #expect(store.isLoadingMore)
        store.updateSearchText("fresh")

        let didReload = await waitUntilLibraryCondition {
            store.documents.map(\.id) == ["doc-fresh"] && !store.canLoadMore
        }
        gate.release.continuation.finish()
        await staleLoad.value
        #expect(didReload)
        #expect(store.documents.map(\.id) == ["doc-fresh"])
        #expect(await actions.pageRequests.contains { $0.cursor != nil })
        #expect(await actions.pageRequests.contains {
            $0.search?.normalized == "fresh" && $0.cursor == nil
        })
        #expect(store.documents.contains(where: { $0.id == "doc-c" }) == false)
    }

    @Test("changing collection filter resets the cursor and reloads the first page")
    func changingCollectionFilterResetsCursor() async {
        let actions = PagedReadingLibraryActions()
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "space-a", targetLanguageCode: "en"),
            actions: actions.actions
        )

        await store.reload()
        store.updateCollectionFilter("Essays")

        let didReload = await waitUntilLibraryCondition {
            store.documents.map(\.id) == ["doc-essay"] && !store.canLoadMore
        }
        #expect(didReload)
        #expect(await actions.pageRequests.contains {
            $0.collectionTitle == "Essays" && $0.cursor == nil
        })
    }
}

private func failingMetadataActions() -> ReadingLibraryActions {
    ReadingLibraryActions(
        listDocuments: { _, _, _, _ in [] },
        importPastedText: { _ in
            throw ReadingLibraryActionError.unavailable
        },
        loadDocument: { _, _ in nil },
        updateDocument: { _ in
            throw ReadingLibraryActionError.unavailable
        },
        softDeleteDocument: { _, _ in },
        restoreDocument: { _, _ in },
        markDocumentOpened: { _, _ in },
        assignCollection: { _, _, _ in
            throw ReadingLibraryActionError.unavailable
        },
        tagDocument: { _, _, _ in
            throw ReadingLibraryActionError.unavailable
        }
    )
}

private actor PagedReadingLibraryActions {
    private let cursorGate: ReadingMutationGate?
    private(set) var pageRequests: [ReadingLibraryPageRequest] = []

    init(cursorGate: ReadingMutationGate? = nil) {
        self.cursorGate = cursorGate
    }

    nonisolated var actions: ReadingLibraryActions {
        ReadingLibraryActions(
            listDocuments: { _, _, _, _ in [] },
            listDocumentsPage: { [self] spaceID, request in
                await page(spaceID: spaceID, request: request)
            },
            listDeletedDocuments: { _ in [] },
            importPastedText: { _ in throw ReadingLibraryActionError.unavailable },
            loadDocument: { _, _ in nil },
            updateDocument: { _ in throw ReadingLibraryActionError.unavailable },
            softDeleteDocument: { _, _ in },
            restoreDocument: { _, _ in },
            markDocumentOpened: { _, _ in }
        )
    }

    private func page(spaceID: String, request: ReadingLibraryPageRequest) async -> ReadingLibraryPage {
        pageRequests.append(request)
        if request.cursor != nil {
            if let cursorGate {
                // Deliver the old page only after the new one is visible,
                // even if the store has already requested cancellation.
                await Task { await cursorGate.suspend() }.value
            }
            return ReadingLibraryPage(
                documents: [
                    .summary(id: "doc-b", spaceID: spaceID, title: "Duplicate"),
                    .summary(id: "doc-c", spaceID: spaceID, title: "Cursor Page"),
                    .summary(id: "doc-c", spaceID: spaceID, title: "Duplicate in Page"),
                ],
                nextCursor: nil
            )
        }
        if request.search?.normalized == "fresh" {
            return ReadingLibraryPage(
                documents: [.summary(id: "doc-fresh", spaceID: spaceID, title: "Fresh")],
                nextCursor: nil
            )
        }
        if request.collectionTitle == "Essays" {
            return ReadingLibraryPage(
                documents: [.summary(id: "doc-essay", spaceID: spaceID, title: "Essay")],
                nextCursor: nil
            )
        }
        return ReadingLibraryPage(
            documents: [
                .summary(id: "doc-a", spaceID: spaceID, title: "A"),
                .summary(id: "doc-b", spaceID: spaceID, title: "B"),
            ],
            nextCursor: ReadingLibraryPageCursor(
                lastOpenedAt: nil,
                updatedAt: Date(timeIntervalSince1970: 100),
                title: "B",
                id: "doc-b"
            )
        )
    }
}

private actor FakeReadingLibraryActions {
    struct ListRequest {
        var spaceID: String
        var includeDeleted: Bool
        var filter: ReadingLibraryFilter
        var query: ReadingLibrarySearchQuery?
    }

    private var storedDocuments: [ReadingLibraryDocumentSummary]
    private var storedLoadedDocuments: [String: ReadingLibraryDocumentContent]
    private(set) var importedInputs: [ReadingInlineDocumentImportInput] = []
    private(set) var listRequests: [ListRequest] = []
    private(set) var deletedListRequests: [String] = []
    private(set) var assignedCollections: [String] = []
    private(set) var assignedTags: [String] = []

    init(
        documents: [ReadingLibraryDocumentSummary] = [],
        loadedDocuments: [String: ReadingLibraryDocumentContent] = [:]
    ) {
        storedDocuments = documents
        storedLoadedDocuments = loadedDocuments
    }

    nonisolated var actions: ReadingLibraryActions {
        ReadingLibraryActions(
            listDocuments: { [self] spaceID, includeDeleted, filter, query in
                await list(spaceID: spaceID, includeDeleted: includeDeleted, filter: filter, query: query)
            },
            listDeletedDocuments: { [self] spaceID in
                await listDeleted(spaceID: spaceID)
            },
            importPastedText: { [self] input in
                await importInput(input)
            },
            loadDocument: { [self] id, _ in
                await loadDocument(id: id)
            },
            updateDocument: { [self] input in
                try await updateDocument(input)
            },
            softDeleteDocument: { [self] id, spaceID in
                await softDelete(id: id, spaceID: spaceID)
            },
            restoreDocument: { [self] id, spaceID in
                await restore(id: id, spaceID: spaceID)
            },
            markDocumentOpened: { _, _ in },
            assignCollection: { [self] id, spaceID, title in
                await assignCollection(id: id, spaceID: spaceID, title: title)
            },
            tagDocument: { [self] id, spaceID, name in
                await tag(id: id, spaceID: spaceID, name: name)
            }
        )
    }

    private func list(
        spaceID: String,
        includeDeleted: Bool,
        filter: ReadingLibraryFilter,
        query: ReadingLibrarySearchQuery?
    ) -> [ReadingLibraryDocumentSummary] {
        listRequests.append(.init(spaceID: spaceID, includeDeleted: includeDeleted, filter: filter, query: query))
        return storedDocuments.filter { document in
            document.spaceID == spaceID
                && (includeDeleted || document.libraryStatus == .active)
                && (filter == .all || document.isFavorite)
                && (query == nil || document.title.lowercased().contains(query?.normalized ?? ""))
        }
    }

    private func listDeleted(spaceID: String) -> [ReadingLibraryDocumentSummary] {
        deletedListRequests.append(spaceID)
        return storedDocuments.filter { document in
            document.spaceID == spaceID && document.libraryStatus == .softDeleted
        }
    }

    private func importInput(_ input: ReadingInlineDocumentImportInput) -> ReadingLibraryDocumentSummary {
        importedInputs.append(input)
        let document = ReadingLibraryDocumentSummary.summary(
            id: "doc-\(storedDocuments.count + 1)",
            spaceID: input.spaceID,
            title: input.title,
            format: input.sourceFormat
        )
        storedDocuments.append(document)
        storedLoadedDocuments[document.id] = .content(
            id: document.id,
            spaceID: input.spaceID,
            title: input.title,
            body: input.body,
            format: input.sourceFormat
        )
        return document
    }

    private func loadDocument(id: String) -> ReadingLibraryDocumentContent? {
        storedLoadedDocuments[id]
    }

    private func updateDocument(_ input: ReadingDocumentUpdateInput) throws -> ReadingLibraryDocumentContent {
        guard var document = storedLoadedDocuments[input.documentID] else {
            throw ReadingLibraryActionError.unavailable
        }
        document.title = input.title
        document.body = input.body
        document.contentRevision += 1
        document.structureVersion += 1
        storedLoadedDocuments[input.documentID] = document
        storedDocuments = storedDocuments.map { summary in
            guard summary.id == input.documentID else { return summary }
            var copy = summary
            copy.title = input.title
            return copy
        }
        return document
    }

    private func softDelete(id: String, spaceID: String) {
        storedDocuments = storedDocuments.map { document in
            guard document.id == id, document.spaceID == spaceID else { return document }
            var copy = document
            copy.libraryStatus = .softDeleted
            return copy
        }
    }

    private func restore(id: String, spaceID: String) {
        storedDocuments = storedDocuments.map { document in
            guard document.id == id, document.spaceID == spaceID else { return document }
            var copy = document
            copy.libraryStatus = .active
            return copy
        }
    }

    private func assignCollection(id: String, spaceID: String, title: String) {
        assignedCollections.append("\(id):\(spaceID):\(title)")
        storedDocuments = storedDocuments.map { document in
            guard document.id == id, document.spaceID == spaceID else { return document }
            var copy = document
            if !copy.collectionTitles.contains(title) {
                copy.collectionTitles.append(title)
            }
            return copy
        }
    }

    private func tag(id: String, spaceID: String, name: String) {
        assignedTags.append("\(id):\(spaceID):\(name)")
        storedDocuments = storedDocuments.map { document in
            guard document.id == id, document.spaceID == spaceID else { return document }
            var copy = document
            if !copy.tagNames.contains(name) {
                copy.tagNames.append(name)
            }
            return copy
        }
    }
}

private actor ControlledReadingLibraryActions {
    private struct PendingList {
        var spaceID: String
        var includeDeleted: Bool
        var continuation: CheckedContinuation<[ReadingLibraryDocumentSummary], Error>
    }

    private var continuations: [PendingList] = []

    nonisolated var actions: ReadingLibraryActions {
        ReadingLibraryActions(
            listDocuments: { [self] spaceID, includeDeleted, _, _ in
                try await list(spaceID: spaceID, includeDeleted: includeDeleted)
            },
            importPastedText: { _ in
                .summary(id: "unused", spaceID: "unused", title: "unused")
            },
            loadDocument: { _, _ in nil },
            updateDocument: { input in
                .content(
                    id: input.documentID,
                    spaceID: input.spaceID,
                    title: input.title,
                    body: input.body,
                    format: input.sourceFormat
                )
            },
            softDeleteDocument: { _, _ in },
            restoreDocument: { _, _ in },
            markDocumentOpened: { _, _ in },
            assignCollection: { _, _, _ in },
            tagDocument: { _, _, _ in }
        )
    }

    private func list(spaceID: String, includeDeleted: Bool) async throws -> [ReadingLibraryDocumentSummary] {
        try await withCheckedThrowingContinuation { continuation in
            continuations.append(PendingList(
                spaceID: spaceID,
                includeDeleted: includeDeleted,
                continuation: continuation
            ))
        }
    }

    func waitForListRequestCount(_ count: Int) async {
        while continuations.count < count {
            await Task.yield()
        }
    }

    func completeNextList(
        spaceID: String,
        includeDeleted: Bool,
        _ documents: [ReadingLibraryDocumentSummary]
    ) {
        guard let index = continuations.firstIndex(where: {
            $0.spaceID == spaceID && $0.includeDeleted == includeDeleted
        }) else {
            return
        }
        continuations.remove(at: index).continuation.resume(returning: documents)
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

private extension ReadingLibraryDocumentContent {
    static func content(
        id: String,
        spaceID: String,
        title: String,
        body: String,
        format: ReadingSourceFormat = .markdown
    ) -> ReadingLibraryDocumentContent {
        ReadingLibraryDocumentContent(
            id: id,
            spaceID: spaceID,
            title: title,
            body: body,
            sourceFormat: format,
            targetLanguageCode: "en",
            contentRevision: 1,
            structureVersion: 1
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

private final class ReadingFileImportThreadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedMainThread: Bool?

    func record() {
        lock.lock()
        recordedMainThread = Thread.isMainThread
        lock.unlock()
    }

    var wasMainThread: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return recordedMainThread
    }
}

@MainActor
func waitUntilLibraryCondition(
    timeoutNanoseconds: UInt64 = 1_000_000_000,
    condition: @escaping () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + .nanoseconds(Int(timeoutNanoseconds))
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
    }
    return condition()
}

private actor ProgressWriteLog {
    private(set) var values: [String] = []
    func append(id: String, spaceID: String, percent: Int) {
        values.append("\(spaceID)/\(id)/\(percent)")
    }
}

extension ReadingLibraryStoreTests {
    @Test("Confirmed progress updates the active row and reopening snapshot, preserving completion")
    func savesReadingPosition() async {
        let document = ReadingLibraryDocumentContent.content(id: "d", spaceID: "s", title: "Doc", body: "One")
        let fake = FakeReadingLibraryActions(
            documents: [.summary(id: "d", spaceID: "s", title: "Doc")], loadedDocuments: ["d": document]
        )
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: fake.actions
        )
        await store.reload()
        await store.openDocument("d")
        let source = ReadingSourceVersion(document)
        let first = Date(timeIntervalSince1970: 10)
        let anchor = ReadingPosition.Anchor(blockIndex: 0, characterOffset: 0, structureVersion: 1, contentRevision: 1)
        store.saveReadingProgress(.init(percent: 100, anchor: anchor, completedAt: first), for: source)
        store.saveReadingProgress(.init(percent: 10, anchor: anchor, completedAt: nil), for: source)
        await store.waitForReadingProgress()
        #expect(store.documents.first?.readingProgressState == .completed(at: first))
        #expect(store.selectedDocument?.readingPosition?.percent == 10)
        #expect(store.selectedDocument?.readingPosition?.completedAt == first)
    }

    @Test("A failed position write leaves the confirmed document and list unchanged")
    func failedProgressWrite() async {
        let document = ReadingLibraryDocumentContent.content(id: "d", spaceID: "s", title: "Doc", body: "One")
        let fake = FakeReadingLibraryActions(
            documents: [.summary(id: "d", spaceID: "s", title: "Doc")], loadedDocuments: ["d": document]
        )
        var actions = fake.actions
        actions.updateReadingProgress = { _, _, _, _, _, _, _, _ in throw CancellationError() }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        await store.reload()
        await store.openDocument("d")
        let anchor = ReadingPosition.Anchor(blockIndex: 0, characterOffset: 1, structureVersion: 1, contentRevision: 1)
        store.saveReadingProgress(
            .init(percent: 30, anchor: anchor, completedAt: nil), for: ReadingSourceVersion(document)
        )
        await store.waitForReadingProgress()
        #expect(store.documents.first?.readingProgressState == .unstarted)
        #expect(store.selectedDocument?.readingPosition == nil)
    }

    @Test("A queued write uses the original space after the store switches to a namesake document")
    func progressSpaceIsolation() async {
        let original = ReadingLibraryDocumentContent.content(id: "d", spaceID: "a", title: "Doc", body: "One")
        let fake = FakeReadingLibraryActions(documents: [.summary(id: "d", spaceID: "b", title: "Other")])
        var actions = fake.actions
        let writes = ProgressWriteLog()
        actions.updateReadingProgress = { id, spaceID, percent, _, _, _, _, _ in
            await writes.append(id: id, spaceID: spaceID, percent: percent)
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "a", targetLanguageCode: "en"), actions: actions)
        let anchor = ReadingPosition.Anchor(blockIndex: 0, characterOffset: 1, structureVersion: 1, contentRevision: 1)
        for percent in 1 ... 99 {
            store.saveReadingProgress(
                .init(percent: percent, anchor: anchor, completedAt: nil), for: ReadingSourceVersion(original)
            )
        }
        store.replaceLanguageSpace(.preview(id: "b", targetLanguageCode: "fr"))
        await store.reload()
        await store.waitForReadingProgress()
        #expect(await writes.values == ["a/d/99"])
        #expect(store.documents.first?.readingProgressState == .unstarted)
    }
}

extension ReadingLibraryStoreTests {
    @Test("A body search resolves the current rendered block exactly once with Swift Character offsets")
    func readingSearchJump() async throws {
        let doc = ReadingLibraryDocumentContent.content(
            id: "d", spaceID: "s", title: "Title", body: "Intro.\n\n👩🏽‍💻 **Needle** here.\n\nAnother needle."
        )
        let fake = FakeReadingLibraryActions(loadedDocuments: ["d": doc])
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: fake.actions
        )
        await store.openDocument("d", searchQuery: "needle")
        let first = store.readingOpenToken
        let source = ReadingSourceVersion(doc)
        let foreign = ReadingSourceVersion(documentID: "d", spaceID: "other", revision: 1, structure: 1)
        #expect(store.takeSearchAnchor(for: foreign, token: first) == nil)
        let anchor = try #require(store.takeSearchAnchor(for: source, token: first))
        #expect(anchor.blockIndex == 1)
        let blocks = try #require(store.selectedPresentation?.blocks)
        let paragraph = try #require(blocks.dropFirst().first?.text)
        #expect(paragraph.dropFirst(anchor.characterOffset).hasPrefix("Needle"))
        #expect(source.matches(anchor))
        #expect(store.takeSearchAnchor(for: source, token: first) == nil)
        await store.openDocument("d", searchQuery: "another")
        #expect(store.readingOpenToken != first)
        #expect(store.takeSearchAnchor(for: source, token: first) == nil)
        #expect(store.takeSearchAnchor(for: source, token: store.readingOpenToken)?.blockIndex == 2)
        await store.openDocument("d", searchQuery: "Title")
        #expect(store.takeSearchAnchor(for: source, token: store.readingOpenToken) == nil)
        #expect(store.selectedDocument?.readingPosition == nil)
    }

    @Test("A document returned for a different identity cannot take over the reader")
    func wrongReadingIdentity() async {
        let other = ReadingLibraryDocumentContent.content(id: "other", spaceID: "other", title: "Doc", body: "One")
        let fake = FakeReadingLibraryActions(loadedDocuments: ["d": other])
        let store = ReadingLibraryStore(
            languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: fake.actions
        )
        await store.openDocument("d")
        #expect(store.selectedDocument == nil)
        #expect(store.selectedPresentation == nil)
    }
}

struct ReadingMutationGate: Sendable {
    let entered = AsyncStream<Void>.makeStream()
    let release = AsyncStream<Void>.makeStream()

    func suspend() async {
        entered.continuation.finish()
        for await _ in release.stream {}
    }

    func waitForEntry() async {
        for await _ in entered.stream {}
    }
}

extension ReadingLibraryStoreTests {
    private func raceActions() -> ReadingLibraryActions {
        var actions = FakeReadingLibraryActions(documents: [], loadedDocuments: [:]).actions
        actions.loadDocument = { id, space in .content(id: id, spaceID: space, title: id, body: id) }
        return actions
    }

    @Test("A late edit cannot replace a different document, new space or reopened document", arguments: [
        "b", "other", "a",
    ])
    func lateSave(target: String) async throws {
        let gate = ReadingMutationGate()
        var actions = raceActions()
        actions.updateDocument = { input in
            await gate.suspend()
            return .content(id: input.documentID, spaceID: input.spaceID, title: "Saved", body: "Updated")
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        await store.openDocument("a")
        let input = try ReadingDocumentUpdateInput(
            original: #require(store.selectedDocument), title: "Saved", body: "Updated"
        )
        let saving = Task { try? await store.saveDocumentEdits(input, platform: .pad) }
        await gate.waitForEntry()
        if target == "other" {
            store.replaceLanguageSpace(.preview(id: "other", targetLanguageCode: "ja"))
        }
        await store.openDocument(target)
        let current = store.selectedPresentation
        gate.release.continuation.finish()
        _ = await saving.value
        #expect(store.selectedDocument?.id == target)
        #expect(store.selectedDocument?.title == target)
        #expect(store.selectedDocument?.spaceID == store.languageSpace.id)
        #expect(store.selectedPresentation == current)
    }

    @Test("Delete invalidates only the matching load", arguments: ["a", "b"])
    func deletingDuringOpen(deletedID: String) async {
        let gate = ReadingMutationGate()
        var actions = raceActions()
        actions.loadDocument = { id, space in
            if id == "b" { await gate.suspend() }
            return .content(id: id, spaceID: space, title: id, body: id)
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        await store.openDocument("a")
        let opening = Task { await store.openDocument("b") }
        await gate.waitForEntry()
        await store.softDelete(deletedID)
        gate.release.continuation.finish()
        let result = await opening.value
        #expect(result == (deletedID == "a"))
        #expect(store.selectedDocument?.id == (deletedID == "a" ? "b" : "a"))
    }

    @Test("An old deletion failure does not mark the new library as failed")
    func deletionFailureAfterSpaceSwitch() async {
        let gate = ReadingMutationGate()
        var actions = raceActions()
        actions.softDeleteDocument = { _, _ in
            await gate.suspend()
            throw ReadingLibraryActionError.unavailable
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        let deleting = Task { await store.softDelete("a") }
        await gate.waitForEntry()
        store.replaceLanguageSpace(.preview(id: "other", targetLanguageCode: "ja"))
        gate.release.continuation.finish()
        await deleting.value
        #expect(store.loadState == .idle)
    }
}

extension ReadingLibraryStoreTests {
    @Test("Reopening the editor keeps a new draft safe from either late result", arguments: [true, false])
    func lateEditorResult(failure: Bool) async throws {
        let gate = ReadingMutationGate()
        var actions = raceActions()
        actions.updateDocument = { input in
            await gate.suspend()
            if failure { throw ReadingLibraryActionError.unavailable }
            return .content(id: input.documentID, spaceID: input.spaceID, title: "Saved", body: "Updated")
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        await store.openDocument("a")
        let document = try #require(store.selectedDocument)
        let editor = ReadingDocumentStore(
            documentID: "a", spaceID: "s",
            explanationAction: { _ in throw ReadingLibraryActionError.unavailable }, ttsAction: { _ in .cancelled }
        )
        editor.beginEditing(document: document)
        let saving = Task { await editor.saveEdits(document, in: store, platform: .phone) }
        await gate.waitForEntry()
        editor.cancelEditing()
        editor.beginEditing(document: document)
        editor.updateDraft(title: "New", body: "Keep this draft")
        gate.release.continuation.finish()
        await saving.value
        #expect(editor.isEditorPresented)
        #expect(editor.draftBody == "Keep this draft")
        #expect(editor.saveState == .idle)
        #expect(editor.saveFailure == nil)
    }

    @Test("A different document returned by a save is rejected")
    func mismatchedSave() async throws {
        var actions = raceActions()
        actions.updateDocument = { _ in .content(id: "b", spaceID: "s", title: "Wrong", body: "Wrong") }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        await store.openDocument("a")
        let input = try ReadingDocumentUpdateInput(
            original: #require(store.selectedDocument), title: "Saved", body: "Updated"
        )
        await #expect(throws: ReadingLibraryActionError.unavailable) {
            _ = try await store.saveDocumentEdits(input, platform: .phone)
        }
        #expect(store.selectedDocument?.id == "a")
        #expect(store.selectedDocument?.title == "a")
    }
}

extension ReadingLibraryStoreTests {
    @Test("File decoding cannot move an import across space sessions", arguments: [false, true])
    func changedSpaceDuringDecode(switchBack: Bool) async throws {
        let gate = ReadingMutationGate()
        let actions = FakeReadingLibraryActions()
        let initial = LanguageSpacePreview.preview(id: "s", targetLanguageCode: "en")
        let store = ReadingLibraryStore(
            languageSpace: initial, actions: actions.actions,
            fileImportLoader: { _, _, _ in
                await gate.suspend()
                return ReadingImportPreflightResult(decision: .accept, text: "Original")
            }
        )
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md")
        try Data("Original".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let task = Task { try await store.importFile(url: url) }
        await gate.waitForEntry()
        #expect(store.importState == .loading)
        store.replaceLanguageSpace(.preview(id: "other", targetLanguageCode: "ja"))
        if switchBack { store.replaceLanguageSpace(initial) }
        gate.release.continuation.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await actions.importedInputs.isEmpty)
        #expect(store.importState == .idle)
    }

    @Test("Paste rejects a duplicate save and a stale failure cannot overwrite the new space")
    func stalePasteAndReentry() async {
        let gate = ReadingMutationGate()
        var actions = raceActions()
        actions.importPastedText = { input in
            if input.body == "first" { await gate.suspend() }
            throw ReadingLibraryActionError.unavailable
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        let first = Task { try await store.importPastedText(title: "", body: "first") }
        await gate.waitForEntry()
        await #expect(throws: CancellationError.self) {
            try await store.importPastedText(title: "", body: "duplicate")
        }
        #expect(store.importState == .loading)
        store.replaceLanguageSpace(.preview(id: "other", targetLanguageCode: "ja"))
        gate.release.continuation.finish()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(store.importState == .idle)
    }

    @Test("An old successful paste cannot end another space’s active import")
    func completedPasteAfterSpaceChange() async throws {
        let old = ReadingMutationGate()
        let current = ReadingMutationGate()
        var actions = raceActions()
        actions.importPastedText = { input in
            let gate = input.spaceID == "s" ? old : current
            await gate.suspend()
            return .summary(id: "new", spaceID: input.spaceID, title: "Imported")
        }
        let store = ReadingLibraryStore(languageSpace: .preview(id: "s", targetLanguageCode: "en"), actions: actions)
        let first = Task { try await store.importPastedText(title: "", body: "first") }
        await old.waitForEntry()
        store.replaceLanguageSpace(.preview(id: "other", targetLanguageCode: "ja"))
        let second = Task { try await store.importPastedText(title: "", body: "second") }
        await current.waitForEntry()
        old.release.continuation.finish()
        await #expect(throws: CancellationError.self) { try await first.value }
        #expect(store.importState == .loading)
        current.release.continuation.finish()
        try await second.value
        #expect(store.importState == .idle)
    }
}
