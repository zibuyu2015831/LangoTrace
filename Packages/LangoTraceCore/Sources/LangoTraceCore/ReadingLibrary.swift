import Foundation

public enum ReadingSourceFormat: String, Equatable, Hashable, Sendable {
    case pastedText
    case plainText
    case markdown
    case epub
    case pdf
    case htmlClip
    case webArticle
}

public enum ReadingImportStatus: String, Equatable, Hashable, Sendable {
    case pending
    case ready
    case failed
}

public enum ReadingLibraryStatus: String, Equatable, Hashable, Sendable {
    case active
    case softDeleted

    public var isVisibleInActiveLibrary: Bool {
        self == .active
    }

    public var isRestorable: Bool {
        self == .softDeleted
    }
}

public enum ReadingProgressState: Equatable, Sendable {
    case unstarted
    case reading(percent: Int)
    case completed(at: Date)
}

public enum ReadingLibraryFilter: Equatable, Sendable {
    case all
    case favoritesOnly
}

/// Stable keyset cursor for the reading library ordering.
///
/// The cursor mirrors `last_opened_at DESC, updated_at DESC, title ASC, id ASC`
/// so pagination remains deterministic when rows share the same display title.
public struct ReadingLibraryPageCursor: Equatable, Hashable, Sendable {
    public let lastOpenedAt: Date?
    public let updatedAt: Date
    public let title: String
    public let id: String

    public init(lastOpenedAt: Date?, updatedAt: Date, title: String, id: String) {
        self.lastOpenedAt = lastOpenedAt
        self.updatedAt = updatedAt
        self.title = title
        self.id = id
    }
}

public struct ReadingLibraryPageRequest: Equatable, Sendable {
    public static let defaultPageSize = 50
    public static let maximumPageSize = 100

    public let filter: ReadingLibraryFilter
    public let search: ReadingLibrarySearchQuery?
    public let collectionTitle: String?
    public let tagName: String?
    public let cursor: ReadingLibraryPageCursor?
    public let limit: Int

    public init(
        filter: ReadingLibraryFilter = .all,
        search: ReadingLibrarySearchQuery? = nil,
        collectionTitle: String? = nil,
        tagName: String? = nil,
        cursor: ReadingLibraryPageCursor? = nil,
        limit: Int = ReadingLibraryPageRequest.defaultPageSize
    ) {
        self.filter = filter
        self.search = search
        self.collectionTitle = Self.normalizedOptional(collectionTitle)
        self.tagName = Self.normalizedOptional(tagName)
        self.cursor = cursor
        self.limit = min(max(limit, 1), Self.maximumPageSize)
    }

    private static func normalizedOptional(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

public struct ReadingLibraryPage: Equatable, Sendable {
    public let documents: [ReadingLibraryDocumentSummary]
    public let nextCursor: ReadingLibraryPageCursor?
    public let availableCollectionFilters: [String]
    public let availableTagFilters: [String]

    public init(
        documents: [ReadingLibraryDocumentSummary],
        nextCursor: ReadingLibraryPageCursor?,
        availableCollectionFilters: [String] = [],
        availableTagFilters: [String] = []
    ) {
        self.documents = documents
        self.nextCursor = nextCursor
        self.availableCollectionFilters = availableCollectionFilters
        self.availableTagFilters = availableTagFilters
    }
}

/// Stable keyset cursor for the deleted-only reading library ordering.
///
/// Deleted documents have their own lifecycle ordering. Keeping this cursor
/// separate from the active-library cursor prevents a restore or a never-opened
/// document from being ordered by an unrelated last-opened timestamp.
public struct ReadingDeletedLibraryPageCursor: Equatable, Hashable, Sendable {
    public let deletedAt: Date?
    public let updatedAt: Date
    public let title: String
    public let id: String

    public init(deletedAt: Date?, updatedAt: Date, title: String, id: String) {
        self.deletedAt = deletedAt
        self.updatedAt = updatedAt
        self.title = title
        self.id = id
    }
}

public struct ReadingDeletedLibraryPageRequest: Equatable, Sendable {
    public static let defaultPageSize = 50
    public static let maximumPageSize = 100

    public let cursor: ReadingDeletedLibraryPageCursor?
    public let limit: Int

    public init(
        cursor: ReadingDeletedLibraryPageCursor? = nil,
        limit: Int = ReadingDeletedLibraryPageRequest.defaultPageSize
    ) {
        self.cursor = cursor
        self.limit = min(max(limit, 1), Self.maximumPageSize)
    }
}

public struct ReadingDeletedLibraryPage: Equatable, Sendable {
    public let documents: [ReadingLibraryDocumentSummary]
    public let nextCursor: ReadingDeletedLibraryPageCursor?

    public init(
        documents: [ReadingLibraryDocumentSummary],
        nextCursor: ReadingDeletedLibraryPageCursor?
    ) {
        self.documents = documents
        self.nextCursor = nextCursor
    }
}

public struct ReadingLibraryDocumentSummary: Equatable, Sendable {
    public var id: String
    public var spaceID: String
    public var title: String
    public var sourceFormat: ReadingSourceFormat
    public var importStatus: ReadingImportStatus
    public var libraryStatus: ReadingLibraryStatus
    public var tagNames: [String]
    public var collectionTitles: [String]
    public var lastOpenedAt: Date?
    public var isFavorite: Bool
    public var readingProgressState: ReadingProgressState
    public var bodyWordCount: Int

    public init(
        id: String,
        spaceID: String,
        title: String,
        sourceFormat: ReadingSourceFormat,
        importStatus: ReadingImportStatus,
        libraryStatus: ReadingLibraryStatus,
        tagNames: [String],
        collectionTitles: [String],
        lastOpenedAt: Date?,
        isFavorite: Bool = false,
        readingProgressState: ReadingProgressState = .unstarted,
        bodyWordCount: Int = 0
    ) {
        self.id = id
        self.spaceID = spaceID
        self.title = title
        self.sourceFormat = sourceFormat
        self.importStatus = importStatus
        self.libraryStatus = libraryStatus
        self.tagNames = tagNames
        self.collectionTitles = collectionTitles
        self.lastOpenedAt = lastOpenedAt
        self.isFavorite = isFavorite
        self.readingProgressState = readingProgressState
        self.bodyWordCount = bodyWordCount
    }

    public func withFavorite(_ value: Bool) -> ReadingLibraryDocumentSummary {
        var copy = self
        copy.isFavorite = value
        return copy
    }
}

/// A percentage may survive a missing or stale text anchor.
public struct ReadingPosition: Equatable, Sendable {
    public struct Anchor: Equatable, Sendable {
        public let blockIndex: Int
        public let characterOffset: Int
        public let structureVersion: Int
        public let contentRevision: Int

        public init(blockIndex: Int, characterOffset: Int, structureVersion: Int, contentRevision: Int) {
            self.blockIndex = blockIndex
            self.characterOffset = characterOffset
            self.structureVersion = structureVersion
            self.contentRevision = contentRevision
        }
    }

    public let percent: Int
    public let anchor: Anchor?
    public let completedAt: Date?

    public init(percent: Int, anchor: Anchor?, completedAt: Date?) {
        self.percent = min(max(percent, 0), 100)
        self.anchor = anchor
        self.completedAt = completedAt
    }
}

public struct ReadingLibraryDocumentContent: Equatable, Sendable {
    public var id: String
    public var spaceID: String
    public var title: String
    public var body: String
    public var sourceFormat: ReadingSourceFormat
    public var targetLanguageCode: String
    public var contentRevision: Int
    public var structureVersion: Int
    public var readingPosition: ReadingPosition?

    public init(
        id: String,
        spaceID: String,
        title: String,
        body: String,
        sourceFormat: ReadingSourceFormat,
        targetLanguageCode: String,
        contentRevision: Int,
        structureVersion: Int,
        readingPosition: ReadingPosition? = nil
    ) {
        self.id = id
        self.spaceID = spaceID
        self.title = title
        self.body = body
        self.sourceFormat = sourceFormat
        self.targetLanguageCode = targetLanguageCode
        self.contentRevision = contentRevision
        self.structureVersion = structureVersion
        self.readingPosition = readingPosition
    }
}

public struct ReadingDocumentUpdateInput: Equatable, Sendable {
    /// Keep the snapshot from when editing began, even if the selection reloads.
    public let original: ReadingLibraryDocumentContent
    public let title: String
    public let body: String
    public var documentID: String { original.id }
    public var spaceID: String { original.spaceID }
    public var sourceFormat: ReadingSourceFormat { original.sourceFormat }

    public init(original: ReadingLibraryDocumentContent, title: String, body: String) throws {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else {
            throw ReadingDocumentUpdateError.emptyBody
        }
        self.original = original
        self.title = trimmedTitle.isEmpty ? String(trimmedBody.prefix(40)) : trimmedTitle
        self.body = body
    }
}

public enum ReadingDocumentUpdateError: Error, Equatable, Sendable {
    case emptyBody
    case conflict
}

public struct ReadingInlineDocumentImportInput: Equatable, Sendable {
    public var spaceID: String
    public var title: String
    public var body: String
    public var sourceFormat: ReadingSourceFormat
    public var adapterID: String
    public var adapterVersion: Int
    public var targetLanguageCode: String
    public var originalFilename: String?
    public var originalFileExtension: String?
    public var originalMimeType: String?
    public var originalUTI: String?
    public var originalByteSize: Int?

    public init(
        spaceID: String,
        title: String,
        body: String,
        sourceFormat: ReadingSourceFormat,
        adapterID: String,
        adapterVersion: Int,
        targetLanguageCode: String,
        originalFilename: String?,
        originalFileExtension: String?,
        originalMimeType: String?,
        originalUTI: String?,
        originalByteSize: Int?
    ) {
        self.spaceID = spaceID
        self.title = title
        self.body = body
        self.sourceFormat = sourceFormat
        self.adapterID = adapterID
        self.adapterVersion = adapterVersion
        self.targetLanguageCode = targetLanguageCode
        self.originalFilename = originalFilename
        self.originalFileExtension = originalFileExtension
        self.originalMimeType = originalMimeType
        self.originalUTI = originalUTI
        self.originalByteSize = originalByteSize
    }
}

public enum ReadingImportBatchStatus: String, Equatable, Hashable, Sendable {
    case pending
    case completed
    case partialFailure
    case failed
    case cancelled
}

public struct ReadingImportBatchCreateInput: Equatable, Sendable {
    public var spaceID: String
    public var adapterID: String
    public var adapterVersion: Int
    public var itemCount: Int

    public init(spaceID: String, adapterID: String, adapterVersion: Int, itemCount: Int) {
        self.spaceID = spaceID
        self.adapterID = adapterID
        self.adapterVersion = adapterVersion
        self.itemCount = itemCount
    }
}

public struct ReadingImportBatchSummary: Equatable, Sendable {
    public var id: String
    public var spaceID: String
    public var status: ReadingImportBatchStatus
    public var itemCount: Int
    public var successCount: Int
    public var failureCount: Int

    public init(
        id: String,
        spaceID: String,
        status: ReadingImportBatchStatus,
        itemCount: Int,
        successCount: Int,
        failureCount: Int
    ) {
        self.id = id
        self.spaceID = spaceID
        self.status = status
        self.itemCount = itemCount
        self.successCount = successCount
        self.failureCount = failureCount
    }
}

public struct ReadingImportItemRecordInput: Equatable, Sendable {
    public var batchID: String
    public var spaceID: String
    public var documentID: String?
    public var sourceFormat: ReadingSourceFormat
    public var adapterID: String
    public var adapterVersion: Int
    public var originalFilename: String?
    public var originalFileExtension: String?
    public var originalMimeType: String?
    public var originalUTI: String?
    public var originalByteSize: Int?
    public var byteSizeBucket: String?
    public var status: ReadingImportStatus
    public var failureCategory: String?

    public init(
        batchID: String,
        spaceID: String,
        documentID: String?,
        sourceFormat: ReadingSourceFormat,
        adapterID: String,
        adapterVersion: Int,
        originalFilename: String?,
        originalFileExtension: String?,
        originalMimeType: String?,
        originalUTI: String?,
        originalByteSize: Int?,
        byteSizeBucket: String?,
        status: ReadingImportStatus,
        failureCategory: String?
    ) {
        self.batchID = batchID
        self.spaceID = spaceID
        self.documentID = documentID
        self.sourceFormat = sourceFormat
        self.adapterID = adapterID
        self.adapterVersion = adapterVersion
        self.originalFilename = originalFilename
        self.originalFileExtension = originalFileExtension
        self.originalMimeType = originalMimeType
        self.originalUTI = originalUTI
        self.originalByteSize = originalByteSize
        self.byteSizeBucket = byteSizeBucket
        self.status = status
        self.failureCategory = failureCategory
    }
}
