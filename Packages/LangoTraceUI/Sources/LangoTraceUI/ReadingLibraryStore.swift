import Combine
import Foundation
import LangoTraceCore

// The store intentionally keeps list, import, and document-selection state in
// one presentation model so generation invalidation remains visible at each
// mutation boundary.
// swiftlint:disable type_body_length

@MainActor
final class ReadingLibraryStore: ObservableObject {
    private let actions: ReadingLibraryActions
    private let searchReloadDebounce: Duration
    private let fileImportLoader: ReadingFileImportLoader
    private var listGeneration = 0
    private var deletedGeneration = 0
    private var documentGeneration = 0
    private var openingDocumentID: String?
    private(set) var spaceGeneration = 0
    @Published private(set) var readingOpenToken = 0
    private var searchAnchor: ReadingPosition.Anchor?
    private var progressTask: Task<Void, Never>?
    private var pendingPositions: [ReadingSourceVersion: ReadingPosition] = [:]
    private var searchReloadTask: Task<Void, Never>?
    private var loadMoreTask: Task<Void, Never>?
    private var deletedLoadMoreTask: Task<Void, Never>?

    @Published private(set) var languageSpace: LanguageSpacePreview
    @Published private(set) var documents: [ReadingLibraryDocumentSummary] = [] {
        didSet { filteredSnapshot = nil }
    }

    @Published private(set) var deletedDocuments: [ReadingLibraryDocumentSummary] = []
    @Published private(set) var searchText = ""
    @Published private(set) var selectedCollectionFilter: String? {
        didSet { filteredSnapshot = nil }
    }

    @Published private(set) var selectedTagFilter: String? {
        didSet { filteredSnapshot = nil }
    }

    @Published private(set) var selectedLibraryFilter: ReadingLibraryFilter = .all {
        didSet { filteredSnapshot = nil }
    }

    @Published private(set) var canLoadMore = false
    @Published private(set) var isLoadingMore = false
    @Published private(set) var canLoadMoreDeleted = false
    @Published private(set) var isLoadingMoreDeleted = false
    @Published private var activeState: ReadingAsyncState = .idle
    @Published private var deletedState: ReadingAsyncState = .idle

    var loadState: ReadingAsyncState {
        if activeState == .failed || deletedState == .failed { return .failed }
        if activeState == .loading || deletedState == .loading { return .loading }
        return .idle
    }

    @Published private(set) var importState: ReadingAsyncState = .idle
    @Published private(set) var failedDocumentID: String?
    @Published private(set) var selectedDocument: ReadingLibraryDocumentContent?
    @Published private(set) var selectedPresentation: ReadingDocumentPresentation?
    // Reuse the same projection for row rendering and every onAppear pagination check.
    private var filteredSnapshot: [ReadingLibraryDocumentSummary]?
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
        failedDocumentID = nil
        openingDocumentID = nil
        searchAnchor = nil
        activeState = .idle
        deletedState = .idle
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
        // A search replaces only the active query. A full reload also
        // supersedes pending search work and starts a new recycle bin read.
        if includeDeleted {
            searchReloadTask?.cancel()
            searchReloadTask = nil
        }
        invalidateActivePages()
        activeState = .loading
        let token = listGeneration
        let spaceID = languageSpace.id
        let request = makePageRequest()
        if includeDeleted {
            invalidateDeletedPages()
            deletedState = .loading
            let deletedToken = deletedGeneration
            async let deleted: Void = reloadDeleted(spaceID: spaceID, token: deletedToken)
            await reloadActive(spaceID: spaceID, token: token, request: request)
            await deleted
        } else {
            await reloadActive(spaceID: spaceID, token: token, request: request)
        }
    }

    private func reloadActive(spaceID: String, token: Int, request: ReadingLibraryPageRequest) async {
        do {
            let page = try await actions.listDocumentsPage(spaceID, request)
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            documents = page.documents
            pageCursor = page.nextCursor
            canLoadMore = page.nextCursor != nil
            facetCollectionFilters = page.availableCollectionFilters
            facetTagFilters = page.availableTagFilters
            activeState = .idle
        } catch {
            guard isCurrentList(token: token, spaceID: spaceID) else { return }
            activeState = .failed
        }
    }

    private func reloadDeleted(spaceID: String, token: Int) async {
        guard isCurrentDeletedList(token: token, spaceID: spaceID) else { return }
        do {
            let page = try await actions.listDeletedDocumentsPage(spaceID, ReadingDeletedLibraryPageRequest())
            guard isCurrentDeletedList(token: token, spaceID: spaceID) else { return }
            deletedDocuments = page.documents
            deletedPageCursor = page.nextCursor
            canLoadMoreDeleted = page.nextCursor != nil
            deletedState = .idle
        } catch {
            guard isCurrentDeletedList(token: token, spaceID: spaceID) else { return }
            deletedState = .failed
        }
    }

    /// Updates the search text synchronously so typing and IME composition stay responsive,
    /// then schedules a debounced reload that coalesces rapid keystrokes into one query.
    func updateSearchText(_ text: String) {
        guard searchText != text else {
            return
        }
        searchText = text
        invalidateActivePages()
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
        try await performImport { space in
            try ReadingImportPreparation.paste(title: title, body: body, space: space)
        }
    }

    func importFile(url: URL) async throws {
        try await performImport { space in
            try await ReadingImportPreparation.file(url: url, space: space, loader: fileImportLoader)
        }
    }

    /// Records a system file-picker result without allowing a callback from an
    /// older language-space session to overwrite the current import state.
    /// User cancellation is a neutral outcome and does not show an error.
    func handleFileImportFailure(for session: Int, error: Error) {
        guard session == spaceGeneration else { return }
        if let cocoaError = error as? CocoaError, cocoaError.code == .userCancelled {
            importState = .idle
        } else {
            importState = .failed
        }
    }

    private func performImport(
        prepare: (LanguageSpacePreview) async throws -> ReadingInlineDocumentImportInput
    ) async throws {
        guard importState != .loading else { throw CancellationError() }
        let session = spaceGeneration
        let space = languageSpace
        importState = .loading
        do {
            try Task.checkCancellation()
            let input = try await prepare(space)
            try Task.checkCancellation()
            guard session == spaceGeneration else { throw CancellationError() }
            _ = try await actions.importPastedText(input)
            guard session == spaceGeneration else { throw CancellationError() }
            await reload()
            guard session == spaceGeneration else { throw CancellationError() }
            importState = .idle
        } catch {
            guard session == spaceGeneration else { throw CancellationError() }
            importState = error is CancellationError ? .idle : .failed
            throw error
        }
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
        scheduleFilterReload()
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
        let token = deletedGeneration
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
        if token == deletedGeneration {
            deletedLoadMoreTask = nil
        }
    }

    func setFavorite(documentID: String, isFavorite: Bool) async {
        let session = spaceGeneration
        do {
            try await actions.setFavorite(documentID, languageSpace.id, isFavorite)
            guard session == spaceGeneration,
                  let index = documents.firstIndex(where: { $0.id == documentID }) else { return }
            documents[index] = documents[index].withFavorite(isFavorite)
            // No remaining visible row can trigger the next page's onAppear.
            if !isFavorite, selectedLibraryFilter == .favoritesOnly, canLoadMore, filteredDocuments.isEmpty {
                await loadMore()
            }
        } catch {
            if session == spaceGeneration { activeState = .failed }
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
        searchQuery: String? = nil,
        onCurrentFailure: () -> Void = {}
    ) async -> Bool {
        let token = nextDocumentToken()
        failedDocumentID = nil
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
            else { throw ReadingLibraryActionError.unavailable }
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
            searchAnchor = nil
            failedDocumentID = id
            onCurrentFailure()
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
        guard updated.id.utf8.elementsEqual(input.documentID.utf8),
              updated.spaceID.utf8.elementsEqual(input.spaceID.utf8)
        else { throw ReadingLibraryActionError.unavailable }
        if selectedPresentation == nil || selectedDocument?.hasSameReadingSource(as: updated) != true {
            let (presentation, _) = await Self.renderPresentation(document: updated, platform: platform)
            try checkSelection()
            searchAnchor = nil
            selectedPresentation = presentation
        }
        selectedDocument = updated
        await reload()
        try checkSelection()
        return updated
    }

    func softDelete(_ id: String) async {
        let session = spaceGeneration
        do {
            try await actions.softDeleteDocument(id, languageSpace.id)
            guard session == spaceGeneration else { return }
            // The move committed. A failed refresh must not keep a stale action in both lists.
            documents.removeAll { $0.id == id }
            if failedDocumentID == id { failedDocumentID = nil }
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
            if session == spaceGeneration { activeState = .failed }
        }
    }

    func restore(_ id: String) async {
        let session = spaceGeneration
        do {
            try await actions.restoreDocument(id, languageSpace.id)
            guard session == spaceGeneration else { return }
            deletedDocuments.removeAll { $0.id == id }
            await reload()
        } catch {
            if session == spaceGeneration { deletedState = .failed }
        }
    }

    private func invalidateInFlightWork() {
        searchReloadTask?.cancel()
        searchReloadTask = nil
        invalidateActivePages()
        invalidateDeletedPages()
        documentGeneration += 1
    }

    private func nextDocumentToken() -> Int {
        documentGeneration += 1
        return documentGeneration
    }

    private func isCurrentList(token: Int, spaceID: String) -> Bool {
        token == listGeneration && languageSpace.id == spaceID
    }

    private func isCurrentDeletedList(token: Int, spaceID: String) -> Bool {
        token == deletedGeneration && languageSpace.id == spaceID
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

    private func scheduleFilterReload() {
        invalidateActivePages()
        searchReloadTask?.cancel()
        searchReloadTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled, let self else { return }
            await reload(includeDeleted: false)
        }
    }

    private func invalidateActivePages() {
        listGeneration += 1
        loadMoreTask?.cancel()
        loadMoreTask = nil
        isLoadingMore = false
        pageCursor = nil
        canLoadMore = false
        facetCollectionFilters = []
        facetTagFilters = []
    }

    private func invalidateDeletedPages() {
        deletedGeneration += 1
        deletedLoadMoreTask?.cancel()
        deletedLoadMoreTask = nil
        isLoadingMoreDeleted = false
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
            activeState = .failed
        }
    }

    private func performLoadMoreDeleted(
        token: Int,
        spaceID: String,
        request: ReadingDeletedLibraryPageRequest
    ) async {
        defer {
            if token == deletedGeneration {
                isLoadingMoreDeleted = false
            }
        }
        do {
            try Task.checkCancellation()
            let page = try await actions.listDeletedDocumentsPage(spaceID, request)
            try Task.checkCancellation()
            guard isCurrentDeletedList(token: token, spaceID: spaceID) else { return }
            var seenIDs = Set(deletedDocuments.map(\.id))
            let newDocuments = page.documents.filter { seenIDs.insert($0.id).inserted }
            deletedDocuments.append(contentsOf: newDocuments)
            deletedPageCursor = page.nextCursor
            canLoadMoreDeleted = page.nextCursor != nil
        } catch is CancellationError {
            return
        } catch {
            guard isCurrentDeletedList(token: token, spaceID: spaceID) else { return }
            isLoadingMoreDeleted = false
            deletedState = .failed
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
        if let filteredSnapshot { return filteredSnapshot }
        guard selectedCollectionFilter != nil || selectedTagFilter != nil || selectedLibraryFilter != .all
        else { return documents }
        let result = makePageRequest().matchingRows(in: documents)
        filteredSnapshot = result
        return result
    }
}
