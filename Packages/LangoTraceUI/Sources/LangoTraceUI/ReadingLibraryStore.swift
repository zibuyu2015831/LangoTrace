import Combine
import Foundation
import LangoTraceCore

// The store intentionally keeps list, import, and document-selection state in
// one presentation model so generation invalidation remains visible at each
// mutation boundary.
// swiftlint:disable type_body_length

typealias ReadingFileImportLoader = @Sendable (
    URL,
    String,
    ReadingImportPreflightLimits
) throws -> ReadingImportPreflightResult

@MainActor
final class ReadingLibraryStore: ObservableObject {
    private let actions: ReadingLibraryActions
    private let searchReloadDebounce: Duration
    private let fileImportLoader: ReadingFileImportLoader
    private var listGeneration = 0
    private var documentGeneration = 0
    private var openingDocumentID: String?
    private var spaceGeneration = 0
    @Published private(set) var readingOpenToken = 0
    private var searchAnchor: ReadingPosition.Anchor?
    private var progressTask: Task<Void, Never>?
    private var pendingPositions: [ReadingSourceVersion: ReadingPosition] = [:]
    private var searchReloadTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?
    private var deletedLoadMoreTask: Task<Void, Never>?

    @Published private(set) var languageSpace: LanguageSpacePreview
    @Published private(set) var documents: [ReadingLibraryDocumentSummary] = []
    @Published private(set) var deletedDocuments: [ReadingLibraryDocumentSummary] = []
    @Published private(set) var searchText = ""
    @Published private(set) var selectedCollectionFilter: String?
    @Published private(set) var selectedTagFilter: String?
    @Published private(set) var selectedLibraryFilter: ReadingLibraryFilter = .all
    @Published private(set) var canLoadMore = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var canLoadMoreDeleted = false
    @Published private(set) var isLoadingMoreDeleted = false
    @Published private(set) var loadState: ReadingAsyncState = .idle
    @Published private(set) var importState: ReadingAsyncState = .idle
    @Published private(set) var selectedDocument: ReadingLibraryDocumentContent?
    @Published private(set) var selectedPresentation: ReadingDocumentPresentation?
    private var pageCursor: ReadingLibraryPageCursor?
    private var deletedPageCursor: ReadingDeletedLibraryPageCursor?
    private var facetCollectionFilters: [String] = []
    private var facetTagFilters: [String] = []

    init(
        languageSpace: LanguageSpacePreview,
        actions: ReadingLibraryActions = .disabled,
        searchReloadDebounce: Duration = .milliseconds(250),
        fileImportLoader: @escaping ReadingFileImportLoader = { url, filename, limits in
            let data = try Data(contentsOf: url, options: [.mappedIfSafe])
            return ReadingImportPreflight.decodeTextData(data, filename: filename, limits: limits)
        }
    ) {
        self.languageSpace = languageSpace
        self.actions = actions
        self.searchReloadDebounce = searchReloadDebounce
        self.fileImportLoader = fileImportLoader
    }

    deinit {
        searchReloadTask?.cancel()
        loadMoreTask?.cancel()
        deletedLoadMoreTask?.cancel()
    }

    func replaceLanguageSpace(_ languageSpace: LanguageSpacePreview) {
        guard self.languageSpace.id != languageSpace.id else {
            self.languageSpace = languageSpace
            return
        }
        self.languageSpace = languageSpace
        spaceGeneration += 1
        openingDocumentID = nil
        searchAnchor = nil
        loadState = .idle
        importState = .idle
        documents = []
        deletedDocuments = []
        selectedDocument = nil
        selectedPresentation = nil
        searchText = ""
        selectedCollectionFilter = nil
        selectedTagFilter = nil
        selectedLibraryFilter = .all
        invalidateInFlightWork()
    }

    func reload(includeDeleted: Bool = true) async {
        loadState = .loading
        loadMoreTask?.cancel()
        loadMoreTask = nil
        deletedLoadMoreTask?.cancel()
        deletedLoadMoreTask = nil
        isLoadingMore = false
        isLoadingMoreDeleted = false
        resetActivePagination()
        if includeDeleted {
            resetDeletedPagination()
        }
        let token = nextListToken()
        let spaceID = languageSpace.id
        let request = makePageRequest()
        do {
            let loadedActive: ReadingLibraryPage
            let loadedDeleted: ReadingDeletedLibraryPage
            if includeDeleted {
                async let active = actions.listDocumentsPage(spaceID, request)
                async let deleted = actions.listDeletedDocumentsPage(spaceID, makeDeletedPageRequest())
                loadedActive = try await active
                loadedDeleted = try await deleted
            } else {
                loadedActive = try await actions.listDocumentsPage(spaceID, request)
                loadedDeleted = ReadingDeletedLibraryPage(
                    documents: deletedDocuments,
                    nextCursor: deletedPageCursor
                )
            }
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            documents = loadedActive.documents
            deletedDocuments = loadedDeleted.documents
            pageCursor = loadedActive.nextCursor
            canLoadMore = loadedActive.nextCursor != nil
            deletedPageCursor = loadedDeleted.nextCursor
            canLoadMoreDeleted = loadedDeleted.nextCursor != nil
            facetCollectionFilters = loadedActive.availableCollectionFilters
            facetTagFilters = loadedActive.availableTagFilters
            loadState = .idle
        } catch {
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            loadState = .failed
        }
    }

    /// Updates the search text synchronously so typing and IME composition stay responsive,
    /// then schedules a debounced reload that coalesces rapid keystrokes into one query.
    func updateSearchText(_ text: String) {
        guard searchText != text else {
            return
        }
        searchText = text
        invalidateListForPendingReload()
        searchReloadTask?.cancel()
        let debounce = searchReloadDebounce
        searchReloadTask = Task { @MainActor [weak self] in
            if debounce > .zero {
                try? await Task.sleep(for: debounce)
            }
            guard !Task.isCancelled, let self else { return }
            await reload(includeDeleted: false)
        }
    }

    func importPastedText(title: String, body: String) async throws {
        let result = ReadingImportPreflight.evaluatePastedText(
            body,
            limits: .verticalSliceDefaults
        )
        guard result.decision == .accept else {
            importState = .failed
            throw ReadingLibraryStoreError.preflightRejected
        }

        importState = .loading
        let input = ReadingInlineDocumentImportInput(
            spaceID: languageSpace.id,
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? String(body.prefix(40))
                : title.trimmingCharacters(in: .whitespacesAndNewlines),
            body: body,
            sourceFormat: .pastedText,
            adapterID: "builtin.pasted_text",
            adapterVersion: 1,
            targetLanguageCode: languageSpace.targetLanguageCode,
            originalFilename: nil,
            originalFileExtension: nil,
            originalMimeType: "text/plain",
            originalUTI: "public.plain-text",
            originalByteSize: Data(body.utf8).count
        )
        do {
            try Task.checkCancellation()
            _ = try await actions.importPastedText(input)
            importState = .idle
            await reload()
        } catch {
            importState = .failed
            throw error
        }
    }

    func importFile(url: URL) async throws {
        do {
            try await performFileImport(url: url)
        } catch is CancellationError {
            importState = .idle
            throw CancellationError()
        } catch {
            importState = .failed
            throw error
        }
    }

    private func performFileImport(url: URL) async throws {
        let hasScopedAccess = url.startAccessingSecurityScopedResource()
        defer {
            if hasScopedAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let values = try url.resourceValues(forKeys: [.fileSizeKey, .nameKey, .typeIdentifierKey])
        let filename = values.name ?? url.lastPathComponent
        let byteSize = values.fileSize ?? 0
        let metadata = ReadingImportPreflight.evaluateFileMetadata(
            filename: filename,
            byteSize: byteSize,
            limits: .verticalSliceDefaults
        )
        guard metadata.decision == .accept, metadata.shouldReadFileBody else {
            importState = .failed
            throw ReadingLibraryStoreError.preflightRejected
        }

        try Task.checkCancellation()
        let decoded = try await loadFileImport(
            url: url,
            filename: filename,
            limits: .verticalSliceDefaults
        )
        try Task.checkCancellation()
        guard decoded.decision == .accept, let body = decoded.text else {
            importState = .failed
            throw ReadingLibraryStoreError.preflightRejected
        }

        importState = .loading
        let input = fileImportInput(
            url: url,
            filename: filename,
            typeIdentifier: values.typeIdentifier,
            body: body,
            byteSize: decoded.byteSize ?? byteSize
        )
        _ = try await actions.importPastedText(input)
        importState = .idle
        await reload()
    }

    func updateCollectionFilter(_ value: String?) {
        let normalized = normalizedFilter(value)
        guard selectedCollectionFilter != normalized else { return }
        selectedCollectionFilter = normalized
        scheduleFilterReload()
    }

    func updateTagFilter(_ value: String?) {
        let normalized = normalizedFilter(value)
        guard selectedTagFilter != normalized else { return }
        selectedTagFilter = normalized
        scheduleFilterReload()
    }

    func updateLibraryFilter(_ filter: ReadingLibraryFilter) {
        guard selectedLibraryFilter != filter else {
            return
        }
        selectedLibraryFilter = filter
        invalidateListForPendingReload()
        searchReloadTask?.cancel()
        searchReloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await reload(includeDeleted: false)
        }
    }

    func loadMore() async {
        guard !Task.isCancelled, canLoadMore, !isLoadingMore, let cursor = pageCursor else { return }
        isLoadingMore = true
        let token = listGeneration
        let spaceID = languageSpace.id
        let request = makePageRequest(cursor: cursor)
        let task: Task<Void, Never> = Task { @MainActor [weak self] in
            guard let self else { return }
            await performLoadMore(token: token, spaceID: spaceID, request: request)
        }
        loadMoreTask = task
        await withTaskCancellationHandler(operation: {
            await task.value
        }, onCancel: {
            task.cancel()
        })
        if token == listGeneration {
            loadMoreTask = nil
        }
    }

    func loadMoreDeleted() async {
        guard !Task.isCancelled, canLoadMoreDeleted, !isLoadingMoreDeleted,
              let cursor = deletedPageCursor
        else { return }
        isLoadingMoreDeleted = true
        let token = listGeneration
        let spaceID = languageSpace.id
        let request = ReadingDeletedLibraryPageRequest(cursor: cursor)
        let task: Task<Void, Never> = Task { @MainActor [weak self] in
            guard let self else { return }
            await performLoadMoreDeleted(token: token, spaceID: spaceID, request: request)
        }
        deletedLoadMoreTask = task
        await withTaskCancellationHandler(operation: {
            await task.value
        }, onCancel: {
            task.cancel()
        })
        if token == listGeneration {
            deletedLoadMoreTask = nil
        }
    }

    func setFavorite(documentID: String, isFavorite: Bool) async {
        do {
            try await actions.setFavorite(documentID, languageSpace.id, isFavorite)
            if let idx = documents.firstIndex(where: { $0.id == documentID }) {
                documents[idx] = documents[idx].withFavorite(isFavorite)
            }
        } catch {
            loadState = .failed
        }
    }

    /// Keep the most recent pending position per document while one database write is in flight.
    func saveReadingProgress(_ position: ReadingPosition, for source: ReadingSourceVersion) {
        guard let anchor = position.anchor, source.matches(anchor) else { return }
        let previous = pendingPositions[source]
        pendingPositions[source] = ReadingPosition(
            percent: position.percent, anchor: anchor, completedAt: previous?.completedAt ?? position.completedAt
        )
        guard progressTask == nil else { return }
        progressTask = Task {
            while let (source, position) = pendingPositions.first {
                pendingPositions[source] = nil
                await persist(position, for: source)
            }
            progressTask = nil
        }
    }

    func waitForReadingProgress() async {
        await progressTask?.value
    }

    private func persist(_ position: ReadingPosition, for source: ReadingSourceVersion) async {
        guard let anchor = position.anchor else { return }
        do {
            try await actions.updateReadingProgress(
                source.documentID, source.spaceID, position.percent, anchor.blockIndex, anchor.characterOffset,
                source.structure, source.revision, position.completedAt
            )
        } catch {
            // A deleted document or a superseded version must not publish a successful bookmark.
            return
        }
        guard source.spaceID == languageSpace.id else { return }
        var completed = position.completedAt
        if let document = selectedDocument, document.id == source.documentID {
            guard ReadingSourceVersion(document) == source else { return }
            completed = document.readingPosition?.completedAt ?? completed
            selectedDocument?.readingPosition = ReadingPosition(
                percent: position.percent, anchor: anchor, completedAt: completed
            )
        }
        guard let index = documents.firstIndex(where: {
            $0.id == source.documentID && $0.spaceID == source.spaceID
        }) else { return }
        if case .completed = documents[index].readingProgressState { return }
        documents[index].readingProgressState = completed.map { .completed(at: $0) }
            ?? .reading(percent: position.percent)
    }

    func assignCollection(documentID: String, title: String) async throws {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try await actions.assignCollection(documentID, languageSpace.id, trimmed)
        await reload()
    }

    func tagDocument(documentID: String, name: String) async throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try await actions.tagDocument(documentID, languageSpace.id, trimmed)
        await reload()
    }

    func takeSearchAnchor(for source: ReadingSourceVersion, token: Int) -> ReadingPosition.Anchor? {
        guard token == readingOpenToken, token == documentGeneration, let document = selectedDocument,
              ReadingSourceVersion(document) == source, let searchAnchor, source.matches(searchAnchor)
        else { return nil }
        self.searchAnchor = nil
        return searchAnchor
    }

    @discardableResult
    func openDocument(
        _ id: String,
        platform: ReadingPlatformRole = .phone,
        searchQuery: String? = nil
    ) async -> Bool {
        let token = nextDocumentToken()
        openingDocumentID = id
        defer {
            if token == documentGeneration { openingDocumentID = nil }
        }
        let spaceID = languageSpace.id
        do {
            await waitForReadingProgress()
            guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: spaceID) else { return false }
            try await actions.markDocumentOpened(id, spaceID)
            guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: spaceID) else { return false }
            guard let document = try await actions.loadDocument(id, spaceID),
                  document.id == id, document.spaceID == spaceID
            else {
                guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: spaceID) else { return false }
                selectedDocument = nil
                selectedPresentation = nil
                return false
            }
            guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: spaceID) else { return false }
            let (presentation, anchor) = await Self.renderPresentation(
                document: document, platform: platform, searchQuery: searchQuery
            )
            guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: spaceID) else { return false }
            searchAnchor = anchor
            readingOpenToken = token
            selectedDocument = document
            selectedPresentation = presentation
            return true
        } catch {
            guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: spaceID) else { return false }
            selectedDocument = nil
            selectedPresentation = nil
            return false
        }
    }

    func saveDocumentEdits(
        _ input: ReadingDocumentUpdateInput,
        platform: ReadingPlatformRole
    ) async throws -> ReadingLibraryDocumentContent {
        let token = documentGeneration
        func checkSelection() throws {
            guard !Task.isCancelled, isCurrentDocument(token: token, spaceID: input.spaceID),
                  openingDocumentID == nil, selectedDocument?.id == input.documentID
            else { throw CancellationError() }
        }

        try checkSelection()
        let updated = try await actions.updateDocument(input)
        try checkSelection()
        guard updated.id == input.documentID, updated.spaceID == input.spaceID else {
            throw ReadingLibraryActionError.unavailable
        }
        let (presentation, _) = await Self.renderPresentation(document: updated, platform: platform)
        try checkSelection()
        searchAnchor = nil
        selectedDocument = updated
        selectedPresentation = presentation
        await reload()
        try checkSelection()
        return updated
    }

    func softDelete(_ id: String) async {
        let session = spaceGeneration
        do {
            try await actions.softDeleteDocument(id, languageSpace.id)
            guard session == spaceGeneration else { return }
            // A can still be visible while B is opening. Invalidate only the matching request.
            if openingDocumentID == id || (openingDocumentID == nil && selectedDocument?.id == id) {
                documentGeneration += 1
                openingDocumentID = nil
            }
            if selectedDocument?.id == id {
                searchAnchor = nil
                selectedDocument = nil
                selectedPresentation = nil
            }
            await reload()
        } catch {
            if session == spaceGeneration { loadState = .failed }
        }
    }

    func restore(_ id: String) async {
        let session = spaceGeneration
        do {
            try await actions.restoreDocument(id, languageSpace.id)
            guard session == spaceGeneration else { return }
            await reload()
        } catch {
            if session == spaceGeneration { loadState = .failed }
        }
    }

    private func nextListToken() -> Int {
        listGeneration += 1
        return listGeneration
    }

    private func invalidateInFlightWork() {
        searchReloadTask?.cancel()
        searchReloadTask = nil
        loadMoreTask?.cancel()
        loadMoreTask = nil
        deletedLoadMoreTask?.cancel()
        deletedLoadMoreTask = nil
        isLoadingMore = false
        isLoadingMoreDeleted = false
        resetPagination()
        listGeneration += 1
        documentGeneration += 1
    }

    private func nextDocumentToken() -> Int {
        documentGeneration += 1
        return documentGeneration
    }

    private func isCurrentList(token: Int, spaceID: String) -> Bool {
        token == listGeneration && languageSpace.id == spaceID
    }

    private func isCurrentDocument(token: Int, spaceID: String) -> Bool {
        token == documentGeneration && languageSpace.id == spaceID
    }

    private static func renderPresentation(
        document: ReadingLibraryDocumentContent,
        platform: ReadingPlatformRole,
        searchQuery: String? = nil
    ) async -> (ReadingDocumentPresentation, ReadingPosition.Anchor?) {
        await Task.detached(priority: .userInitiated) {
            let presentation = ReadingMarkdownBlockRenderer.render(
                document: ReadingMarkdownParser.parse(document.body, sourceFormat: document.sourceFormat),
                appearance: .default,
                platform: platform,
                identity: ReadingDocumentRenderIdentity(
                    documentID: document.id,
                    contentRevision: document.contentRevision,
                    structureVersion: document.structureVersion
                )
            )
            guard let searchQuery, !searchQuery.isEmpty else { return (presentation, nil) }
            for (index, block) in presentation.blocks.enumerated() {
                if let match = block.text.range(of: searchQuery, options: .caseInsensitive) {
                    let offset = block.text.distance(from: block.text.startIndex, to: match.lowerBound)
                    return (presentation, ReadingPosition.Anchor(
                        blockIndex: index, characterOffset: offset,
                        structureVersion: document.structureVersion, contentRevision: document.contentRevision
                    ))
                }
            }
            return (presentation, nil)
        }.value
    }

    private func normalizedFilter(_ value: String?) -> String? {
        let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    private func fileImportInput(
        url: URL,
        filename: String,
        typeIdentifier: String?,
        body: String,
        byteSize: Int
    ) -> ReadingInlineDocumentImportInput {
        let ext = url.pathExtension.lowercased()
        let sourceFormat: ReadingSourceFormat = ext == "md" ? .markdown : .plainText
        let fallbackUTI = sourceFormat == .markdown
            ? "net.daringfireball.markdown"
            : "public.plain-text"
        return ReadingInlineDocumentImportInput(
            spaceID: languageSpace.id,
            title: url.deletingPathExtension().lastPathComponent,
            body: body,
            sourceFormat: sourceFormat,
            adapterID: sourceFormat == .markdown ? "builtin.markdown" : "builtin.plain_text",
            adapterVersion: 1,
            targetLanguageCode: languageSpace.targetLanguageCode,
            originalFilename: filename,
            originalFileExtension: ext.isEmpty ? nil : ext,
            originalMimeType: sourceFormat == .markdown ? "text/markdown" : "text/plain",
            originalUTI: typeIdentifier ?? fallbackUTI,
            originalByteSize: byteSize
        )
    }

    private func loadFileImport(
        url: URL,
        filename: String,
        limits: ReadingImportPreflightLimits
    ) async throws -> ReadingImportPreflightResult {
        try Task.checkCancellation()
        let loader = fileImportLoader
        let task = Task.detached(priority: .utility) {
            try Task.checkCancellation()
            let result = try loader(url, filename, limits)
            try Task.checkCancellation()
            return result
        }
        let result = try await withTaskCancellationHandler(operation: {
            try await task.value
        }, onCancel: {
            task.cancel()
        })
        try Task.checkCancellation()
        return result
    }

    private func scheduleFilterReload() {
        invalidateListForPendingReload()
        searchReloadTask?.cancel()
        searchReloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await reload(includeDeleted: false)
        }
    }

    private func invalidateListForPendingReload() {
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        deletedLoadMoreTask?.cancel()
        deletedLoadMoreTask = nil
        isLoadingMoreDeleted = false
        resetActivePagination()
        listGeneration += 1
    }

    private func resetPagination() {
        resetActivePagination()
        resetDeletedPagination()
    }

    private func resetActivePagination() {
        pageCursor = nil
        canLoadMore = false
        facetCollectionFilters = []
        facetTagFilters = []
    }

    private func resetDeletedPagination() {
        deletedPageCursor = nil
        canLoadMoreDeleted = false
    }

    private func performLoadMore(
        token: Int,
        spaceID: String,
        request: ReadingLibraryPageRequest
    ) async {
        defer {
            if token == listGeneration {
                isLoadingMore = false
            }
        }
        do {
            try Task.checkCancellation()
            let page = try await actions.listDocumentsPage(spaceID, request)
            try Task.checkCancellation()
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            var seenIDs = Set(documents.map(\.id))
            let newDocuments = page.documents.filter { seenIDs.insert($0.id).inserted }
            documents.append(contentsOf: newDocuments)
            pageCursor = page.nextCursor
            canLoadMore = page.nextCursor != nil
            if !page.availableCollectionFilters.isEmpty {
                facetCollectionFilters = page.availableCollectionFilters
            }
            if !page.availableTagFilters.isEmpty {
                facetTagFilters = page.availableTagFilters
            }
        } catch is CancellationError {
            return
        } catch {
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            isLoadingMore = false
            loadState = .failed
        }
    }

    private func performLoadMoreDeleted(
        token: Int,
        spaceID: String,
        request: ReadingDeletedLibraryPageRequest
    ) async {
        defer {
            if token == listGeneration {
                isLoadingMoreDeleted = false
            }
        }
        do {
            try Task.checkCancellation()
            let page = try await actions.listDeletedDocumentsPage(spaceID, request)
            try Task.checkCancellation()
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            var seenIDs = Set(deletedDocuments.map(\.id))
            let newDocuments = page.documents.filter { seenIDs.insert($0.id).inserted }
            deletedDocuments.append(contentsOf: newDocuments)
            deletedPageCursor = page.nextCursor
            canLoadMoreDeleted = page.nextCursor != nil
        } catch is CancellationError {
            return
        } catch {
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            isLoadingMoreDeleted = false
            loadState = .failed
        }
    }

    private func makePageRequest(cursor: ReadingLibraryPageCursor? = nil) -> ReadingLibraryPageRequest {
        ReadingLibraryPageRequest(
            filter: selectedLibraryFilter,
            search: ReadingLibrarySearchQuery(rawValue: searchText),
            collectionTitle: selectedCollectionFilter,
            tagName: selectedTagFilter,
            cursor: cursor
        )
    }

    private func makeDeletedPageRequest(
        cursor: ReadingDeletedLibraryPageCursor? = nil
    ) -> ReadingDeletedLibraryPageRequest {
        ReadingDeletedLibraryPageRequest(cursor: cursor)
    }
}

enum ReadingLibraryStoreError: Error, Equatable {
    case preflightRejected
}

// swiftlint:enable type_body_length

extension ReadingLibraryStore {
    var availableCollectionFilters: [String] {
        facetCollectionFilters.isEmpty
            ? Array(Set(documents.flatMap(\.collectionTitles))).sorted()
            : facetCollectionFilters
    }

    var availableTagFilters: [String] {
        facetTagFilters.isEmpty
            ? Array(Set(documents.flatMap(\.tagNames))).sorted()
            : facetTagFilters
    }

    var filteredDocuments: [ReadingLibraryDocumentSummary] {
        documents.filter { document in
            let collectionMatches = selectedCollectionFilter.map {
                document.collectionTitles.contains($0)
            } ?? true
            let tagMatches = selectedTagFilter.map {
                document.tagNames.contains($0)
            } ?? true
            let favoriteMatches = selectedLibraryFilter == .favoritesOnly ? document.isFavorite : true
            return collectionMatches && tagMatches && favoriteMatches
        }
    }
}
