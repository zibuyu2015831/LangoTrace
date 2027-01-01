import Foundation
import GRDB
import LangoTraceCore

public enum ReadingLibraryRepositoryError: Error, Equatable, Sendable {
    case documentNotFound
    case softDeletedDocumentNotEditable
    case sourceFormatChangeNotAllowed
    case invalidReadingPosition
    case staleReadingPosition
}

public struct GRDBReadingLibraryRepository: @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    private let diagnosticLogger: any DiagnosticLogging
    private let clock: @Sendable () -> Date
    private let idGenerator: @Sendable () -> String

    public init(
        database: AppDatabase,
        diagnosticLogger: any DiagnosticLogging = DisabledDiagnosticLogger(),
        clock: @escaping @Sendable () -> Date = Date.init,
        idGenerator: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        databaseQueue = database.databaseQueue
        self.diagnosticLogger = diagnosticLogger
        self.clock = clock
        self.idGenerator = idGenerator
    }

    /// Internal transfer helper. The export service supplies its transaction's
    /// database so reading rows and their derived structure are restored
    /// atomically with the rest of a portable import.
    init(
        databaseWriter: any DatabaseWriter,
        diagnosticLogger: any DiagnosticLogging = DisabledDiagnosticLogger(),
        clock: @escaping @Sendable () -> Date = Date.init,
        idGenerator: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        databaseQueue = databaseWriter
        self.diagnosticLogger = diagnosticLogger
        self.clock = clock
        self.idGenerator = idGenerator
    }
}

public struct ReadingAIExplanationOperationRecord: Sendable {
    public var documentID: String = ""
    public var spaceID: String = ""
    public var sourceAnchorID: String?
    public var promptID: String = ""
    public var promptVersion: String = ""
    public var providerProfileID: String?
    public var providerEndpointID: String?
    public var providerPresetID: String?
    public var modelName: String?
    public var selectedText: String = ""
    public var sentenceText: String?
    public var contextCharacterCount: Int = 0
    public var status: String = ""
    public var failureCategory: String?
    public var completedAt: Date?

    public init() {}
}

public extension GRDBReadingLibraryRepository {
    func insertPortableDocument(
        _ snapshot: PortableReadingDocumentSnapshot,
        into spaceID: String,
        db: Database
    ) throws {
        guard let sourceFormat = ReadingSourceFormat(rawValue: snapshot.sourceFormat) else {
            throw ReadingLibraryRepositoryError.sourceFormatChangeNotAllowed
        }
        let bodyHash = StableHashing.sha256Hex(snapshot.body)
        let wordCount = ReadingWordCounter.wordCount(
            for: snapshot.body,
            languageCode: snapshot.targetLanguageCode
        )
        try db.execute(
            sql: """
            INSERT INTO reading_documents (
                id, space_id, title, source_kind, source_format, adapter_id,
                adapter_version, body_storage_kind, body, managed_body_artifact_id,
                source_metadata_json, original_filename, original_file_extension,
                original_mime_type, original_uti, original_byte_size, body_hash,
                content_revision, structure_version, target_language_code,
                import_status, library_status, created_at, updated_at,
                imported_at, deleted_at, restored_at, last_opened_at, body_word_count,
                reading_progress_percent, last_read_block_index, last_read_character_offset,
                last_read_structure_version, last_read_content_revision, read_completed_at
            ) VALUES (
                ?, ?, ?, ?, ?, 'portable-transfer', 1, 'inline', ?, NULL,
                NULL, NULL, NULL, NULL, NULL, NULL, ?, ?, ?, ?, 'ready', 'active',
                ?, ?, ?, NULL, NULL, NULL, ?, ?, ?, ?, ?, ?, ?
            )
            ON CONFLICT(id) DO NOTHING
            """,
            arguments: [
                snapshot.id,
                spaceID,
                snapshot.title,
                sourceFormat == .pastedText ? "pastedText" : "fileImport",
                snapshot.sourceFormat,
                snapshot.body,
                bodyHash,
                snapshot.contentRevision,
                snapshot.structureVersion,
                snapshot.targetLanguageCode,
                snapshot.createdAt.timeIntervalSince1970,
                snapshot.updatedAt.timeIntervalSince1970,
                snapshot.createdAt.timeIntervalSince1970,
                wordCount,
                snapshot.readingProgressPercent,
                snapshot.lastReadBlockIndex,
                snapshot.lastReadCharacterOffset,
                snapshot.lastReadStructureVersion,
                snapshot.lastReadContentRevision,
                snapshot.readCompletedAt?.timeIntervalSince1970,
            ]
        )
        guard db.changesCount == 1 else { return }
        try rebuildStructure(
            documentID: snapshot.id,
            spaceID: spaceID,
            sourceFormat: sourceFormat,
            body: snapshot.body,
            structureVersion: snapshot.structureVersion,
            contentRevision: snapshot.contentRevision,
            db: db
        )
        try rebuildSearchIndex(
            documentID: snapshot.id,
            spaceID: spaceID,
            title: snapshot.title,
            body: snapshot.body,
            db: db
        )
        try recordLifecycle(documentID: snapshot.id, spaceID: spaceID, eventType: .imported, db: db)
    }

    func importInlineDocument(_ input: ReadingInlineDocumentImportInput) throws -> ReadingLibraryDocumentSummary {
        try databaseQueue.write { db in
            let id = idGenerator()
            let now = clock()
            let hash = StableHashing.sha256Hex(input.body)
            let wordCount = ReadingWordCounter.wordCount(for: input.body, languageCode: input.targetLanguageCode)
            try db.execute(
                sql: """
                INSERT INTO reading_documents (
                    id, space_id, title, source_kind, source_format, adapter_id,
                    adapter_version, body_storage_kind, body, managed_body_artifact_id,
                    source_metadata_json, original_filename, original_file_extension,
                    original_mime_type, original_uti, original_byte_size, body_hash,
                    content_revision, structure_version, target_language_code,
                    import_status, library_status, created_at, updated_at,
                    imported_at, deleted_at, restored_at, last_opened_at, body_word_count
                ) VALUES (
                    ?, ?, ?, ?, ?, ?, ?, 'inline', ?, NULL, NULL, ?, ?, ?, ?, ?, ?,
                    1, 1, ?, 'ready', 'active', ?, ?, ?, NULL, NULL, ?, ?
                )
                """,
                arguments: [
                    id,
                    input.spaceID,
                    input.title,
                    input.sourceFormat == .pastedText ? "pastedText" : "fileImport",
                    input.sourceFormat.rawValue,
                    input.adapterID,
                    input.adapterVersion,
                    input.body,
                    input.originalFilename,
                    input.originalFileExtension,
                    input.originalMimeType,
                    input.originalUTI,
                    input.originalByteSize,
                    hash,
                    input.targetLanguageCode,
                    now.timeIntervalSince1970,
                    now.timeIntervalSince1970,
                    now.timeIntervalSince1970,
                    now.timeIntervalSince1970,
                    wordCount,
                ]
            )
            try rebuildStructure(
                documentID: id,
                spaceID: input.spaceID,
                sourceFormat: input.sourceFormat,
                body: input.body,
                structureVersion: 1,
                contentRevision: 1,
                db: db
            )
            try rebuildSearchIndex(documentID: id, spaceID: input.spaceID, title: input.title, body: input.body, db: db)
            try recordLifecycle(documentID: id, spaceID: input.spaceID, eventType: .imported, db: db)
            return try summary(documentID: id, spaceID: input.spaceID, db: db)
        }
    }

    func listDocuments(
        spaceID: String,
        includeDeleted: Bool = false,
        filter: ReadingLibraryFilter = .all,
        search: ReadingLibrarySearchQuery? = nil
    ) throws -> [ReadingLibraryDocumentSummary] {
        try listDocuments(
            spaceID: spaceID,
            includeDeleted: includeDeleted,
            filter: filter,
            search: search,
            requiredStatus: nil
        )
    }

    func listDeletedDocuments(spaceID: String) throws -> [ReadingLibraryDocumentSummary] {
        try listDocuments(
            spaceID: spaceID,
            includeDeleted: false,
            filter: .all,
            search: nil,
            requiredStatus: .softDeleted
        )
    }

    /// Returns one bounded deleted-only page. The deleted lifecycle has its own
    /// cursor because active-library `last_opened_at` ordering is unrelated to
    /// when a document entered the recycle bin.
    func listDeletedDocumentsPage(
        spaceID: String,
        request: ReadingDeletedLibraryPageRequest
    ) throws -> ReadingDeletedLibraryPage {
        try databaseQueue.read { db in
            var conditions = ["d.space_id = ?", "d.library_status = 'softDeleted'"]
            var arguments: StatementArguments = [spaceID]
            if let cursor = request.cursor {
                let updatedAt = cursor.updatedAt.timeIntervalSince1970
                if let deletedAt = cursor.deletedAt {
                    let deletedTimestamp = deletedAt.timeIntervalSince1970
                    conditions.append("""
                    (
                        d.deleted_at IS NULL
                        OR d.deleted_at < ?
                        OR (
                            d.deleted_at = ? AND (
                                d.updated_at < ?
                                OR (d.updated_at = ? AND (
                                    d.title > ?
                                    OR (d.title = ? AND d.id > ?)
                                ))
                            )
                        )
                    )
                    """)
                    arguments += [
                        deletedTimestamp,
                        deletedTimestamp,
                        updatedAt,
                        updatedAt,
                        cursor.title,
                        cursor.title,
                        cursor.id,
                    ]
                } else {
                    conditions.append("""
                    d.deleted_at IS NULL AND (
                        d.updated_at < ?
                        OR (d.updated_at = ? AND (
                            d.title > ?
                            OR (d.title = ? AND d.id > ?)
                        ))
                    )
                    """)
                    arguments += [updatedAt, updatedAt, cursor.title, cursor.title, cursor.id]
                }
            }

            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT d.id, d.space_id, d.title, d.source_format,
                       d.import_status, d.library_status, d.last_opened_at,
                       d.updated_at, d.deleted_at, d.is_favorite,
                       d.reading_progress_percent, d.read_completed_at,
                       d.body_word_count
                FROM reading_documents d
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY d.deleted_at DESC, d.updated_at DESC, d.title ASC, d.id ASC
                LIMIT ?
                """,
                arguments: arguments + [request.limit + 1]
            )
            let hasNextPage = rows.count > request.limit
            let pageRows = hasNextPage ? Array(rows.prefix(request.limit)) : rows
            let visibleDocumentsSQL = """
            SELECT d.id, d.space_id
            FROM reading_documents d
            WHERE \(conditions.joined(separator: " AND "))
            ORDER BY d.deleted_at DESC, d.updated_at DESC, d.title ASC, d.id ASC
            LIMIT ?
            """
            let summaries = try summaries(
                from: pageRows,
                visibleDocumentsSQL: visibleDocumentsSQL,
                arguments: arguments + [pageRows.count],
                db: db
            )
            let nextCursor = hasNextPage ? pageRows.last.map(deletedLibraryPageCursor(from:)) : nil
            return ReadingDeletedLibraryPage(documents: summaries, nextCursor: nextCursor)
        }
    }

    private func listDocuments(
        spaceID: String,
        includeDeleted: Bool,
        filter: ReadingLibraryFilter,
        search: ReadingLibrarySearchQuery?,
        requiredStatus: ReadingLibraryStatus?
    ) throws -> [ReadingLibraryDocumentSummary] {
        try databaseQueue.read { db in
            var conditions = ["d.space_id = ?"]
            var arguments: StatementArguments = [spaceID]
            if let requiredStatus {
                conditions.append("d.library_status = ?")
                arguments += [requiredStatus.rawValue]
            } else if !includeDeleted {
                conditions.append("d.library_status = 'active'")
            }
            if filter == .favoritesOnly {
                conditions.append("d.is_favorite = 1")
            }
            if let search {
                conditions.append("""
                (
                    LOWER(d.title) LIKE ? ESCAPE '\\'
                    OR LOWER(COALESCE(si.indexed_body_excerpt, '')) LIKE ? ESCAPE '\\'
                )
                """)
                let pattern = "%\(escapedLikePattern(search.normalized.lowercased()))%"
                arguments += [pattern, pattern]
            }
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT d.id, d.space_id, d.title, d.source_format,
                       d.import_status, d.library_status, d.last_opened_at,
                       d.is_favorite, d.reading_progress_percent,
                       d.read_completed_at, d.body_word_count
                FROM reading_documents d
                LEFT JOIN reading_document_search_index si ON si.document_id = d.id
                WHERE \(conditions.joined(separator: " AND "))
                ORDER BY d.last_opened_at DESC, d.updated_at DESC, d.title ASC, d.id ASC
                """,
                arguments: arguments
            )
            let visibleDocumentsSQL = """
            SELECT d.id, d.space_id
            FROM reading_documents d
            LEFT JOIN reading_document_search_index si ON si.document_id = d.id
            WHERE \(conditions.joined(separator: " AND "))
            """
            return try summaries(
                from: rows,
                visibleDocumentsSQL: visibleDocumentsSQL,
                arguments: arguments,
                db: db
            )
        }
    }

    /// Returns one stable keyset page and the independent facet values used by
    /// the reading library filters. Relation rows are prefetched only for the
    /// page, so a large library never materializes every card in memory.
    func listDocumentsPage(spaceID: String, request: ReadingLibraryPageRequest) throws -> ReadingLibraryPage {
        try databaseQueue.read { db in
            let query = readingLibraryQueryParts(spaceID: spaceID, request: request)
            let pageArguments = query.arguments + [request.limit + 1]
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT d.id, d.space_id, d.title, d.source_format,
                       d.import_status, d.library_status, d.last_opened_at,
                       d.updated_at, d.is_favorite, d.reading_progress_percent,
                       d.read_completed_at, d.body_word_count
                FROM reading_documents d
                LEFT JOIN reading_document_search_index si ON si.document_id = d.id
                WHERE \(query.conditions.joined(separator: " AND "))
                ORDER BY d.last_opened_at DESC, d.updated_at DESC, d.title ASC, d.id ASC
                LIMIT ?
                """,
                arguments: pageArguments
            )

            let hasNextPage = rows.count > request.limit
            let pageRows = hasNextPage ? Array(rows.prefix(request.limit)) : rows
            let visibleDocumentsSQL = """
            SELECT d.id, d.space_id
            FROM reading_documents d
            LEFT JOIN reading_document_search_index si ON si.document_id = d.id
            WHERE \(query.conditions.joined(separator: " AND "))
            ORDER BY d.last_opened_at DESC, d.updated_at DESC, d.title ASC, d.id ASC
            LIMIT ?
            """
            let summaries = try summaries(
                from: pageRows,
                visibleDocumentsSQL: visibleDocumentsSQL,
                arguments: query.arguments + [pageRows.count],
                db: db
            )
            let nextCursor = hasNextPage ? pageRows.last.map(readingLibraryPageCursor(from:)) : nil
            let facets = request.cursor == nil
                ? try readingLibraryFacets(spaceID: spaceID, db: db)
                : (collections: [], tags: [])
            return ReadingLibraryPage(
                documents: summaries,
                nextCursor: nextCursor,
                availableCollectionFilters: facets.collections,
                availableTagFilters: facets.tags
            )
        }
    }

    func documentContent(id: String, spaceID: String) throws -> ReadingLibraryDocumentContent? {
        try databaseQueue.read { db in
            try documentContent(id: id, spaceID: spaceID, db: db)
        }
    }

    func updateDocument(_ input: ReadingDocumentUpdateInput) throws -> ReadingLibraryDocumentContent {
        try databaseQueue.write { db in
            let change = try ReadingDocumentChange(
                checking: input, in: db, diagnosticLogger: diagnosticLogger, clock: clock
            )
            switch change {
            case .unchanged: break
            case let .replaceBody(languageCode):
                try updateBody(input, languageCode: languageCode, db: db)
            case .rename:
                try db.execute(sql: """
                UPDATE reading_documents SET title = ?, updated_at = ? WHERE id = ? AND space_id = ?
                """, arguments: [input.title, clock().timeIntervalSince1970, input.documentID, input.spaceID])
            }
            if change != .unchanged {
                try rebuildSearchIndex(
                    documentID: input.documentID, spaceID: input.spaceID, title: input.title, body: input.body, db: db
                )
                try recordLifecycle(documentID: input.documentID, spaceID: input.spaceID, eventType: .updated, db: db)
            }
            guard let updated = try documentContent(id: input.documentID, spaceID: input.spaceID, db: db) else {
                throw ReadingLibraryRepositoryError.documentNotFound
            }
            return updated
        }
    }

    func setFavorite(documentID: String, spaceID: String, isFavorite: Bool) throws {
        try databaseQueue.write { db in
            try requireDocument(id: documentID, spaceID: spaceID, db: db)
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET is_favorite = ?, updated_at = ?
                WHERE id = ? AND space_id = ?
                """,
                arguments: [isFavorite ? 1 : 0, clock().timeIntervalSince1970, documentID, spaceID]
            )
        }
    }

    func updateReadingProgress(
        documentID: String,
        spaceID: String,
        percent: Int,
        blockIndex: Int,
        characterOffset: Int,
        structureVersion: Int,
        contentRevision: Int,
        completedAt: Date?
    ) throws {
        guard (0 ... 100).contains(percent), blockIndex >= 0, characterOffset >= 0 else {
            throw ReadingLibraryRepositoryError.invalidReadingPosition
        }
        // Progress must not move a row across an active keyset pagination cursor.
        try databaseQueue.write { db in
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET reading_progress_percent = ?,
                    last_read_block_index = ?,
                    last_read_character_offset = ?,
                    last_read_structure_version = structure_version,
                    last_read_content_revision = content_revision,
                    read_completed_at = COALESCE(read_completed_at, ?)
                WHERE id = ? AND space_id = ? AND library_status = 'active'
                  AND structure_version = ? AND content_revision = ?
                """,
                arguments: [
                    percent, blockIndex, characterOffset, completedAt.map(\.timeIntervalSince1970),
                    documentID, spaceID, structureVersion, contentRevision,
                ]
            )
            guard db.changesCount == 1 else { throw ReadingLibraryRepositoryError.staleReadingPosition }
        }
    }

    func markDocumentOpened(id: String, spaceID: String) throws {
        try databaseQueue.write { db in
            try requireDocument(id: id, spaceID: spaceID, db: db)
            let now = clock().timeIntervalSince1970
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET last_opened_at = ?, updated_at = ?
                WHERE id = ? AND space_id = ? AND library_status = 'active'
                """,
                arguments: [now, now, id, spaceID]
            )
            try recordLifecycle(documentID: id, spaceID: spaceID, eventType: .opened, db: db)
        }
    }

    func softDeleteDocument(id: String, spaceID: String) throws {
        try databaseQueue.write { db in
            try requireDocument(id: id, spaceID: spaceID, db: db)
            let now = clock().timeIntervalSince1970
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET library_status = 'softDeleted', deleted_at = ?, updated_at = ?
                WHERE id = ? AND space_id = ?
                """,
                arguments: [now, now, id, spaceID]
            )
            try recordLifecycle(documentID: id, spaceID: spaceID, eventType: .softDeleted, db: db)
        }
    }

    func restoreDocument(id: String, spaceID: String) throws {
        try databaseQueue.write { db in
            try requireDocument(id: id, spaceID: spaceID, db: db)
            let now = clock().timeIntervalSince1970
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET library_status = 'active', restored_at = ?, deleted_at = NULL, updated_at = ?
                WHERE id = ? AND space_id = ?
                """,
                arguments: [now, now, id, spaceID]
            )
            try recordLifecycle(documentID: id, spaceID: spaceID, eventType: .restored, db: db)
        }
    }

    func assignCollection(documentID: String, spaceID: String, title: String) throws {
        try databaseQueue.write { db in
            try requireDocument(id: documentID, spaceID: spaceID, db: db)
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmedTitle.lowercased()
            let collectionID = try upsertCollection(spaceID: spaceID, title: trimmedTitle, normalized: normalized, db: db)
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO reading_document_collections (
                    document_id, collection_id, space_id, assigned_at
                ) VALUES (?, ?, ?, ?)
                """,
                arguments: [documentID, collectionID, spaceID, clock().timeIntervalSince1970]
            )
            try recordLifecycle(documentID: documentID, spaceID: spaceID, eventType: .assignedCollection, db: db)
        }
    }

    func tagDocument(documentID: String, spaceID: String, name: String) throws {
        try databaseQueue.write { db in
            try requireDocument(id: documentID, spaceID: spaceID, db: db)
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmedName.lowercased()
            let tagID = try upsertTag(spaceID: spaceID, name: trimmedName, normalized: normalized, db: db)
            try db.execute(
                sql: """
                INSERT OR IGNORE INTO reading_document_tags (
                    document_id, tag_id, space_id, tagged_at
                ) VALUES (?, ?, ?, ?)
                """,
                arguments: [documentID, tagID, spaceID, clock().timeIntervalSince1970]
            )
            try recordLifecycle(documentID: documentID, spaceID: spaceID, eventType: .tagged, db: db)
        }
    }

    func createImportBatch(_ input: ReadingImportBatchCreateInput) throws -> ReadingImportBatchSummary {
        try databaseQueue.write { db in
            let id = idGenerator()
            try db.execute(
                sql: """
                INSERT INTO reading_import_batches (
                    id, space_id, adapter_id, adapter_version, status, item_count,
                    success_count, failure_count, created_at, completed_at
                ) VALUES (?, ?, ?, ?, 'pending', ?, 0, 0, ?, NULL)
                """,
                arguments: [
                    id,
                    input.spaceID,
                    input.adapterID,
                    input.adapterVersion,
                    input.itemCount,
                    clock().timeIntervalSince1970,
                ]
            )
            return ReadingImportBatchSummary(
                id: id,
                spaceID: input.spaceID,
                status: .pending,
                itemCount: input.itemCount,
                successCount: 0,
                failureCount: 0
            )
        }
    }

    func recordImportItem(_ input: ReadingImportItemRecordInput) throws {
        try databaseQueue.write { db in
            if let documentID = input.documentID {
                try requireDocument(id: documentID, spaceID: input.spaceID, db: db)
            }
            try db.execute(
                sql: """
                INSERT INTO reading_import_items (
                    id, batch_id, space_id, document_id, source_format, adapter_id,
                    adapter_version, original_filename, original_file_extension,
                    original_mime_type, original_uti, original_byte_size,
                    byte_size_bucket, status, failure_category, created_at, completed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    idGenerator(),
                    input.batchID,
                    input.spaceID,
                    input.documentID,
                    input.sourceFormat.rawValue,
                    input.adapterID,
                    input.adapterVersion,
                    input.originalFilename,
                    input.originalFileExtension,
                    input.originalMimeType,
                    input.originalUTI,
                    input.originalByteSize,
                    input.byteSizeBucket,
                    input.status.rawValue,
                    input.failureCategory,
                    clock().timeIntervalSince1970,
                    clock().timeIntervalSince1970,
                ]
            )
        }
    }

    func completeImportBatch(id: String, spaceID: String) throws {
        try databaseQueue.write { db in
            let success = try Int.fetchOne(
                db,
                sql: """
                SELECT COUNT(*)
                FROM reading_import_items
                WHERE batch_id = ? AND space_id = ? AND status = 'ready'
                """,
                arguments: [id, spaceID]
            ) ?? 0
            let failure = try Int.fetchOne(
                db,
                sql: """
                SELECT COUNT(*)
                FROM reading_import_items
                WHERE batch_id = ? AND space_id = ? AND status = 'failed'
                """,
                arguments: [id, spaceID]
            ) ?? 0
            let status: ReadingImportBatchStatus = if failure > 0, success > 0 {
                .partialFailure
            } else if failure > 0 {
                .failed
            } else {
                .completed
            }
            try db.execute(
                sql: """
                UPDATE reading_import_batches
                SET status = ?, success_count = ?, failure_count = ?, completed_at = ?
                WHERE id = ? AND space_id = ?
                """,
                arguments: [status.rawValue, success, failure, clock().timeIntervalSince1970, id, spaceID]
            )
        }
    }

    func importBatch(id: String, spaceID: String) throws -> ReadingImportBatchSummary? {
        try databaseQueue.read { db in
            try Row.fetchOne(
                db,
                sql: """
                SELECT id, space_id, status, item_count, success_count, failure_count
                FROM reading_import_batches
                WHERE id = ? AND space_id = ?
                """,
                arguments: [id, spaceID]
            ).map(batchSummary(from:))
        }
    }

    func recordAIExplanationOperation(_ record: ReadingAIExplanationOperationRecord) throws {
        try databaseQueue.write { db in
            try requireDocument(id: record.documentID, spaceID: record.spaceID, db: db)
            try db.execute(
                sql: """
                INSERT INTO reading_ai_explanation_operations (
                    id, document_id, space_id, source_anchor_id, prompt_id,
                    prompt_version, provider_profile_id, provider_endpoint_id,
                    provider_preset_id, model_name, selected_text_hash,
                    sentence_text_hash, context_character_count, status,
                    failure_category, created_at, completed_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    idGenerator(),
                    record.documentID,
                    record.spaceID,
                    record.sourceAnchorID,
                    record.promptID,
                    record.promptVersion,
                    record.providerProfileID,
                    record.providerEndpointID,
                    record.providerPresetID,
                    record.modelName,
                    StableHashing.sha256Hex(record.selectedText),
                    record.sentenceText.map { StableHashing.sha256Hex($0) },
                    record.contextCharacterCount,
                    record.status,
                    record.failureCategory,
                    clock().timeIntervalSince1970,
                    record.completedAt?.timeIntervalSince1970,
                ]
            )
        }
    }
}

private extension GRDBReadingLibraryRepository {
    func updateBody(_ input: ReadingDocumentUpdateInput, languageCode: String, db: Database) throws {
        let nextContentRevision = input.original.contentRevision + 1
        let nextStructureVersion = input.original.structureVersion + 1
        let now = clock().timeIntervalSince1970

        try db.execute(
            sql: """
            UPDATE reading_documents
            SET title = ?, body = ?, body_hash = ?, content_revision = ?,
                structure_version = ?, body_word_count = ?, updated_at = ?
            WHERE id = ? AND space_id = ?
            """,
            arguments: [
                input.title,
                input.body,
                StableHashing.sha256Hex(input.body),
                nextContentRevision,
                nextStructureVersion,
                ReadingWordCounter.wordCount(for: input.body, languageCode: languageCode),
                now,
                input.documentID,
                input.spaceID,
            ]
        )
        try rebuildStructure(
            documentID: input.documentID,
            spaceID: input.spaceID,
            sourceFormat: input.sourceFormat,
            body: input.body,
            structureVersion: nextStructureVersion,
            contentRevision: nextContentRevision,
            db: db
        )
    }

    struct ReadingLibraryQueryParts {
        var conditions: [String]
        var arguments: StatementArguments
    }

    func readingLibraryQueryParts(spaceID: String, request: ReadingLibraryPageRequest) -> ReadingLibraryQueryParts {
        var conditions = ["d.space_id = ?", "d.library_status = 'active'"]
        var arguments: StatementArguments = [spaceID]
        if request.filter == .favoritesOnly {
            conditions.append("d.is_favorite = 1")
        }
        if let search = request.search {
            conditions.append("""
            (
                LOWER(d.title) LIKE ? ESCAPE '\\'
                OR LOWER(COALESCE(si.indexed_body_excerpt, '')) LIKE ? ESCAPE '\\'
            )
            """)
            let pattern = "%\(escapedLikePattern(search.normalized.lowercased()))%"
            arguments += [pattern, pattern]
        }
        if let collectionTitle = request.collectionTitle {
            conditions.append("""
            EXISTS (
                SELECT 1
                FROM reading_document_collections dc
                JOIN reading_collections c ON c.id = dc.collection_id
                WHERE dc.document_id = d.id
                  AND dc.space_id = d.space_id
                  AND c.space_id = d.space_id
                  AND c.deleted_at IS NULL
                  AND c.title_normalized = ?
            )
            """)
            arguments += [collectionTitle.lowercased()]
        }
        if let tagName = request.tagName {
            conditions.append("""
            EXISTS (
                SELECT 1
                FROM reading_document_tags dt
                JOIN reading_tags t ON t.id = dt.tag_id
                WHERE dt.document_id = d.id
                  AND dt.space_id = d.space_id
                  AND t.space_id = d.space_id
                  AND t.deleted_at IS NULL
                  AND t.name_normalized = ?
            )
            """)
            arguments += [tagName.lowercased()]
        }
        if let cursor = request.cursor {
            let updatedAt = cursor.updatedAt.timeIntervalSince1970
            if let lastOpenedAt = cursor.lastOpenedAt {
                let openedAt = lastOpenedAt.timeIntervalSince1970
                conditions.append("""
                (
                    d.last_opened_at IS NULL
                    OR d.last_opened_at < ?
                    OR (
                        d.last_opened_at = ? AND (
                            d.updated_at < ?
                            OR (d.updated_at = ? AND (
                                d.title > ?
                                OR (d.title = ? AND d.id > ?)
                            ))
                        )
                    )
                )
                """)
                arguments += [openedAt, openedAt, updatedAt, updatedAt, cursor.title, cursor.title, cursor.id]
            } else {
                conditions.append("""
                d.last_opened_at IS NULL AND (
                    d.updated_at < ?
                    OR (d.updated_at = ? AND (
                        d.title > ?
                        OR (d.title = ? AND d.id > ?)
                    ))
                )
                """)
                arguments += [updatedAt, updatedAt, cursor.title, cursor.title, cursor.id]
            }
        }
        return ReadingLibraryQueryParts(conditions: conditions, arguments: arguments)
    }

    func readingLibraryPageCursor(from row: Row) -> ReadingLibraryPageCursor {
        ReadingLibraryPageCursor(
            lastOpenedAt: (row["last_opened_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"] as Double),
            title: row["title"],
            id: row["id"]
        )
    }

    func deletedLibraryPageCursor(from row: Row) -> ReadingDeletedLibraryPageCursor {
        ReadingDeletedLibraryPageCursor(
            deletedAt: (row["deleted_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"] as Double),
            title: row["title"],
            id: row["id"]
        )
    }

    func readingLibraryFacets(spaceID: String, db: Database) throws -> (collections: [String], tags: [String]) {
        let collections = try String.fetchAll(
            db,
            sql: """
            SELECT DISTINCT c.title
            FROM reading_collections c
            JOIN reading_document_collections dc ON dc.collection_id = c.id
            JOIN reading_documents d ON d.id = dc.document_id AND d.space_id = dc.space_id
            WHERE c.space_id = ? AND c.deleted_at IS NULL AND d.library_status = 'active'
            ORDER BY c.title COLLATE NOCASE ASC
            """,
            arguments: [spaceID]
        )
        let tags = try String.fetchAll(
            db,
            sql: """
            SELECT DISTINCT t.name
            FROM reading_tags t
            JOIN reading_document_tags dt ON dt.tag_id = t.id
            JOIN reading_documents d ON d.id = dt.document_id AND d.space_id = dt.space_id
            WHERE t.space_id = ? AND t.deleted_at IS NULL AND d.library_status = 'active'
            ORDER BY t.name COLLATE NOCASE ASC
            """,
            arguments: [spaceID]
        )
        return (collections, tags)
    }

    func requireDocument(id: String, spaceID: String, db: Database) throws {
        _ = try requireDocumentRow(id: id, spaceID: spaceID, db: db)
    }

    func requireDocumentRow(id: String, spaceID: String, db: Database) throws -> Row {
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT * FROM reading_documents WHERE id = ? AND space_id = ?",
            arguments: [id, spaceID]
        ) else {
            throw ReadingLibraryRepositoryError.documentNotFound
        }
        return row
    }

    func summary(documentID: String, spaceID: String, db: Database) throws -> ReadingLibraryDocumentSummary {
        try summary(from: requireDocumentRow(id: documentID, spaceID: spaceID, db: db), db: db)
    }

    func summary(from row: Row, db: Database) throws -> ReadingLibraryDocumentSummary {
        let documentID: String = row["id"]
        let spaceID: String = row["space_id"]
        let tagNames = try String.fetchAll(
            db,
            sql: """
            SELECT t.name
            FROM reading_tags t
            JOIN reading_document_tags dt ON dt.tag_id = t.id
            WHERE dt.document_id = ? AND dt.space_id = ?
            ORDER BY t.name ASC
            """,
            arguments: [documentID, spaceID]
        )
        let collectionTitles = try String.fetchAll(
            db,
            sql: """
            SELECT c.title
            FROM reading_collections c
            JOIN reading_document_collections dc ON dc.collection_id = c.id
            WHERE dc.document_id = ? AND dc.space_id = ?
            ORDER BY c.title ASC
            """,
            arguments: [documentID, spaceID]
        )
        return makeSummary(
            from: row,
            tagNames: tagNames,
            collectionTitles: collectionTitles,
            diagnosticLogger: diagnosticLogger,
            clock: clock
        )
    }

    /// Builds all visible summaries with two relation queries instead of two
    /// tag/collection reads per document. The list path intentionally receives
    /// only metadata columns, so large inline reading bodies never enter the
    /// library card projection.
    func summaries(
        from rows: [Row],
        visibleDocumentsSQL: String,
        arguments: StatementArguments,
        db: Database
    ) throws -> [ReadingLibraryDocumentSummary] {
        guard !rows.isEmpty else { return [] }

        var tagsByDocument: [String: [String]] = [:]
        let tagCursor = try Row.fetchCursor(
            db,
            sql: """
            WITH visible_documents AS (\(visibleDocumentsSQL))
            SELECT dt.document_id, t.name
            FROM reading_document_tags dt
            JOIN visible_documents v
              ON v.id = dt.document_id AND v.space_id = dt.space_id
            JOIN reading_tags t ON t.id = dt.tag_id
            ORDER BY t.name ASC
            """,
            arguments: arguments
        )
        while let row = try tagCursor.next() {
            tagsByDocument[row["document_id"] as String, default: []].append(row["name"] as String)
        }

        var collectionsByDocument: [String: [String]] = [:]
        let collectionCursor = try Row.fetchCursor(
            db,
            sql: """
            WITH visible_documents AS (\(visibleDocumentsSQL))
            SELECT dc.document_id, c.title
            FROM reading_document_collections dc
            JOIN visible_documents v
              ON v.id = dc.document_id AND v.space_id = dc.space_id
            JOIN reading_collections c ON c.id = dc.collection_id
            ORDER BY c.title ASC
            """,
            arguments: arguments
        )
        while let row = try collectionCursor.next() {
            collectionsByDocument[row["document_id"] as String, default: []].append(row["title"] as String)
        }

        return rows.map { row in
            let documentID: String = row["id"]
            return makeSummary(
                from: row,
                tagNames: tagsByDocument[documentID] ?? [],
                collectionTitles: collectionsByDocument[documentID] ?? [],
                diagnosticLogger: diagnosticLogger,
                clock: clock
            )
        }
    }

    private func makeSummary(
        from row: Row,
        tagNames: [String],
        collectionTitles: [String],
        diagnosticLogger: any DiagnosticLogging,
        clock: @escaping @Sendable () -> Date
    ) -> ReadingLibraryDocumentSummary {
        let documentID: String = row["id"]
        let spaceID: String = row["space_id"]
        let progressState: ReadingProgressState =
            if let completedAt = (row["read_completed_at"] as Double?).map(Date.init(timeIntervalSince1970:)) {
                .completed(at: completedAt)
            } else if let percent = row["reading_progress_percent"] as Int? {
                .reading(percent: percent)
            } else {
                .unstarted
            }
        return ReadingLibraryDocumentSummary(
            id: documentID,
            spaceID: spaceID,
            title: row["title"],
            sourceFormat: StoredEnumDecoding.decode(
                ReadingSourceFormat.self,
                from: row["source_format"] as String,
                fallback: .plainText,
                context: "reading_import_operations.source_format",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            importStatus: StoredEnumDecoding.decode(
                ReadingImportStatus.self,
                from: row["import_status"] as String,
                fallback: .failed,
                context: "reading_import_operations.import_status",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            libraryStatus: StoredEnumDecoding.decode(
                ReadingLibraryStatus.self,
                from: row["library_status"] as String,
                fallback: .softDeleted,
                context: "reading_import_operations.library_status",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            tagNames: tagNames,
            collectionTitles: collectionTitles,
            lastOpenedAt: (row["last_opened_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            isFavorite: (row["is_favorite"] as Int? ?? 0) != 0,
            readingProgressState: progressState,
            bodyWordCount: row["body_word_count"] as Int? ?? 0
        )
    }

    func upsertCollection(spaceID: String, title: String, normalized: String, db: Database) throws -> String {
        if let existing = try String.fetchOne(
            db,
            sql: "SELECT id FROM reading_collections WHERE space_id = ? AND title_normalized = ?",
            arguments: [spaceID, normalized]
        ) {
            try db.execute(
                sql: """
                UPDATE reading_collections
                SET deleted_at = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NOT NULL
                """,
                arguments: [clock().timeIntervalSince1970, existing]
            )
            return existing
        }
        let id = idGenerator()
        try db.execute(
            sql: """
            INSERT INTO reading_collections (
                id, space_id, title, title_normalized, created_at, updated_at, deleted_at
            ) VALUES (?, ?, ?, ?, ?, ?, NULL)
            """,
            arguments: [id, spaceID, title, normalized, clock().timeIntervalSince1970, clock().timeIntervalSince1970]
        )
        return id
    }

    func upsertTag(spaceID: String, name: String, normalized: String, db: Database) throws -> String {
        if let existing = try String.fetchOne(
            db,
            sql: "SELECT id FROM reading_tags WHERE space_id = ? AND name_normalized = ?",
            arguments: [spaceID, normalized]
        ) {
            try db.execute(
                sql: """
                UPDATE reading_tags
                SET deleted_at = NULL, updated_at = ?
                WHERE id = ? AND deleted_at IS NOT NULL
                """,
                arguments: [clock().timeIntervalSince1970, existing]
            )
            return existing
        }
        let id = idGenerator()
        try db.execute(
            sql: """
            INSERT INTO reading_tags (
                id, space_id, name, name_normalized, created_at, updated_at, deleted_at
            ) VALUES (?, ?, ?, ?, ?, ?, NULL)
            """,
            arguments: [id, spaceID, name, normalized, clock().timeIntervalSince1970, clock().timeIntervalSince1970]
        )
        return id
    }

    func rebuildSearchIndex(documentID: String, spaceID: String, title: String, body: String, db: Database) throws {
        try db.execute(
            sql: """
            INSERT OR REPLACE INTO reading_document_search_index (
                document_id, space_id, indexed_title, indexed_body_excerpt,
                rebuild_required, updated_at
            ) VALUES (?, ?, ?, ?, 0, ?)
            """,
            arguments: [
                documentID,
                spaceID,
                title.lowercased(),
                String(body.prefix(2000)).lowercased(),
                clock().timeIntervalSince1970,
            ]
        )
    }

    func rebuildStructure(
        documentID: String,
        spaceID: String,
        sourceFormat: ReadingSourceFormat,
        body: String,
        structureVersion: Int,
        contentRevision: Int,
        db: Database
    ) throws {
        try db.execute(
            sql: "DELETE FROM reading_source_anchors WHERE document_id = ? AND space_id = ?",
            arguments: [documentID, spaceID]
        )
        try db.execute(
            sql: "DELETE FROM reading_sentences WHERE document_id = ? AND space_id = ?",
            arguments: [documentID, spaceID]
        )
        try db.execute(
            sql: "DELETE FROM reading_structure_blocks WHERE document_id = ? AND space_id = ?",
            arguments: [documentID, spaceID]
        )

        let document = ReadingMarkdownParser.parse(body, sourceFormat: sourceFormat)
        var globalSentenceIndex = 0
        for (blockIndex, block) in document.blocks.enumerated() {
            let blockID = idGenerator()
            let sourceStartOffset = block.sourceRange?.lowerBound ?? 0
            let sourceLength = block.sourceRange?.length ?? block.text.utf16.count
            try db.execute(
                sql: """
                INSERT INTO reading_structure_blocks (
                    id, document_id, space_id, structure_version, block_index,
                    block_kind, source_start_offset, source_length, plain_text,
                    metadata_json, content_revision
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?)
                """,
                arguments: [
                    blockID,
                    documentID,
                    spaceID,
                    structureVersion,
                    blockIndex,
                    blockKindStorageValue(for: block.kind),
                    sourceStartOffset,
                    sourceLength,
                    block.text,
                    contentRevision,
                ]
            )

            let sentences = ReadingTextSegmenter.segmentSentences(
                block.text,
                documentID: documentID,
                contentRevision: contentRevision,
                structureVersion: structureVersion,
                blockID: blockID,
                paragraphIndex: blockIndex
            )
            for sentence in sentences {
                let sentenceID = idGenerator()
                try db.execute(
                    sql: """
                    INSERT INTO reading_sentences (
                        id, document_id, block_id, space_id, structure_version,
                        sentence_index, character_offset, character_length, text_hash,
                        content_revision
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        sentenceID,
                        documentID,
                        blockID,
                        spaceID,
                        structureVersion,
                        globalSentenceIndex,
                        sentence.characterOffset,
                        sentence.characterLength,
                        StableHashing.sha256Hex(sentence.text),
                        contentRevision,
                    ]
                )
                globalSentenceIndex += 1
            }
        }
    }

    func documentContent(id: String, spaceID: String, db: Database) throws -> ReadingLibraryDocumentContent? {
        try Row.fetchOne(
            db,
            sql: """
            SELECT id, space_id, title, body, source_format, target_language_code,
                   content_revision, structure_version, reading_progress_percent, read_completed_at,
                   last_read_block_index, last_read_character_offset,
                   last_read_structure_version, last_read_content_revision
            FROM reading_documents
            WHERE id = ? AND space_id = ?
            """,
            arguments: [id, spaceID]
        ).map { row in
            ReadingLibraryDocumentContent(
                id: row["id"],
                spaceID: row["space_id"],
                title: row["title"],
                body: row["body"] ?? "",
                sourceFormat: StoredEnumDecoding.decode(
                    ReadingSourceFormat.self,
                    from: row["source_format"] as String,
                    fallback: .plainText,
                    context: "reading_documents.source_format",
                    diagnosticLogger: diagnosticLogger,
                    clock: clock
                ),
                targetLanguageCode: row["target_language_code"],
                contentRevision: row["content_revision"],
                structureVersion: row["structure_version"],
                readingPosition: readingPosition(from: row)
            )
        }
    }

    func readingPosition(from row: Row) -> ReadingPosition? {
        guard let percent = row["reading_progress_percent"] as Int? else { return nil }
        var anchor: ReadingPosition.Anchor?
        if let index = row["last_read_block_index"] as Int?, index >= 0,
           let offset = row["last_read_character_offset"] as Int?, offset >= 0,
           let structure = row["last_read_structure_version"] as Int?,
           let revision = row["last_read_content_revision"] as Int?
        {
            anchor = ReadingPosition.Anchor(
                blockIndex: index, characterOffset: offset, structureVersion: structure, contentRevision: revision
            )
        }
        return ReadingPosition(
            percent: percent,
            anchor: anchor,
            completedAt: (row["read_completed_at"] as Double?).map(Date.init(timeIntervalSince1970:))
        )
    }

    func blockKindStorageValue(for kind: ReadingMarkdownBlockKind) -> String {
        switch kind {
        case let .heading(level):
            "heading:\(level)"
        case .paragraph:
            "paragraph"
        case .blockquote:
            "blockquote"
        case .unorderedList:
            "unorderedList"
        case .orderedList:
            "orderedList"
        case let .codeBlock(language):
            "codeBlock:\(language ?? "")"
        case .horizontalRule:
            "horizontalRule"
        case .unsupported:
            "unsupported"
        }
    }

    func recordLifecycle(
        documentID: String,
        spaceID: String,
        eventType: ReadingDocumentLifecycleEventType,
        db: Database
    ) throws {
        try db.execute(
            sql: """
            INSERT INTO reading_document_lifecycle_events (
                id, document_id, space_id, event_type, actor, summary_json, created_at
            ) VALUES (?, ?, ?, ?, 'user', NULL, ?)
            """,
            arguments: [idGenerator(), documentID, spaceID, eventType.rawValue, clock().timeIntervalSince1970]
        )
    }

    func batchSummary(from row: Row) -> ReadingImportBatchSummary {
        ReadingImportBatchSummary(
            id: row["id"],
            spaceID: row["space_id"],
            status: StoredEnumDecoding.decode(
                ReadingImportBatchStatus.self,
                from: row["status"] as String,
                fallback: .failed,
                context: "reading_import_batches.status",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            itemCount: row["item_count"],
            successCount: row["success_count"],
            failureCount: row["failure_count"]
        )
    }

    func escapedLikePattern(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}
