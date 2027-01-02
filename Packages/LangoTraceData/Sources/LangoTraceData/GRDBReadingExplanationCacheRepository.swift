import Foundation
import GRDB
import LangoTraceCore

public struct GRDBReadingExplanationCacheRepository: ReadingExplanationCacheRepositoryProtocol, @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    private let clock: @Sendable () -> Date
    private let idGenerator: @Sendable () -> String

    public init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> Date = Date.init,
        idGenerator: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        databaseQueue = database.databaseQueue
        self.clock = clock
        self.idGenerator = idGenerator
    }

    public func insert(_ entry: ReadingExplanationCacheEntry) async throws {
        let resultJSON = try encodeResult(entry.result)
        let record = ReadingExplanationCacheRecord(
            id: entry.id,
            documentID: entry.documentID,
            spaceID: entry.spaceID,
            contentRevision: entry.contentRevision,
            structureVersion: entry.structureVersion,
            selectionScope: entry.selectionScope.rawValue,
            sourceAnchorID: entry.sourceAnchorID,
            explanationLanguageMode: entry.explanationLanguageMode.rawValue,
            sentenceID: entry.sentenceID,
            blockID: entry.blockID,
            charOffset: entry.charOffset,
            charLength: entry.charLength,
            selectedText: entry.selectedText,
            selectedTextHash: entry.selectedTextHash,
            resultJSON: resultJSON,
            providerID: entry.providerID,
            modelID: entry.modelID,
            createdAt: entry.createdAt.timeIntervalSince1970,
            updatedAt: entry.updatedAt.timeIntervalSince1970
        )
        try await databaseQueue.write { db in
            try StorageText.requireBindable(
                record.id, record.documentID, record.spaceID, record.sourceAnchorID,
                record.sentenceID, record.blockID, record.selectedText, record.selectedTextHash
            )
            guard try db.hasActiveLanguageSpace(record.spaceID), try Bool.fetchOne(
                db,
                sql: """
                SELECT 1
                FROM reading_documents d
                WHERE d.id = ? AND d.space_id = ? AND d.deleted_at IS NULL
                """,
                arguments: [record.documentID, record.spaceID]
            ) == true else {
                throw LanguageSpaceError.notFound
            }
            // REPLACE also deletes rows that conflict on the primary key.
            // Only the same document, anchor and mode may reuse an ID.
            if try Bool.fetchOne(db, sql: """
            SELECT 1 FROM reading_explanation_cache WHERE id = ?
              AND (space_id != ? OR document_id != ? OR source_anchor_id != ? OR explanation_language_mode != ?)
            """, arguments: [
                record.id, record.spaceID, record.documentID, record.sourceAnchorID, record.explanationLanguageMode,
            ]) == true {
                throw ReadingExplanationCacheError.identifierConflict
            }
            try record.insert(db, onConflict: .replace)
        }
    }

    public func lookup(
        documentID: String,
        sourceAnchorID: String,
        mode: ExplanationLanguageMode
    ) async throws -> ReadingExplanationCacheEntry? {
        try await databaseQueue.read { db in
            guard StorageText.isBindable(documentID, sourceAnchorID) else { return nil }
            let record = try ReadingExplanationCacheRecord.fetchOne(
                db,
                sql: """
                SELECT c.* FROM reading_explanation_cache c
                JOIN reading_documents d
                  ON d.id = c.document_id AND d.space_id = c.space_id
                 AND d.deleted_at IS NULL
                JOIN language_spaces s ON s.id = d.space_id AND s.deleted_at IS NULL
                WHERE c.document_id = ? AND c.source_anchor_id = ?
                  AND c.explanation_language_mode = ?
                """,
                arguments: [documentID, sourceAnchorID, mode.rawValue]
            )
            return record.flatMap { toEntry($0) }
        }
    }

    public func lookupBySentenceID(
        documentID: String,
        contentRevision: Int,
        sentenceID: String
    ) async throws -> ReadingExplanationCacheEntry? {
        try await databaseQueue.read { db in
            guard StorageText.isBindable(documentID, sentenceID) else { return nil }
            let record = try ReadingExplanationCacheRecord.fetchOne(
                db,
                sql: """
                SELECT c.* FROM reading_explanation_cache c
                JOIN reading_documents d
                  ON d.id = c.document_id AND d.space_id = c.space_id
                 AND d.deleted_at IS NULL
                JOIN language_spaces s ON s.id = d.space_id AND s.deleted_at IS NULL
                WHERE c.document_id = ? AND c.content_revision = ? AND c.sentence_id = ?
                """,
                arguments: [documentID, contentRevision, sentenceID]
            )
            return record.flatMap { toEntry($0) }
        }
    }

    public func loadExplainedSentenceIDs(
        documentID: String,
        contentRevision: Int
    ) async throws -> Set<String> {
        try await databaseQueue.read { db in
            guard StorageText.isBindable(documentID) else { return [] }
            let records = try ReadingExplanationCacheRecord.fetchAll(
                db,
                sql: """
                SELECT c.* FROM reading_explanation_cache c
                JOIN reading_documents d
                  ON d.id = c.document_id AND d.space_id = c.space_id
                 AND d.deleted_at IS NULL
                JOIN language_spaces s ON s.id = d.space_id AND s.deleted_at IS NULL
                WHERE c.document_id = ? AND c.content_revision = ?
                """,
                arguments: [documentID, contentRevision]
            )
            return Set(records.map(\.sentenceID))
        }
    }

    public func delete(id: String) async throws {
        guard StorageText.isBindable(id) else { return }
        try await databaseQueue.write { db in
            try db.execute(
                sql: """
                DELETE FROM reading_explanation_cache
                WHERE id = ? AND EXISTS (
                    SELECT 1 FROM reading_documents d
                    JOIN language_spaces s ON s.id = d.space_id AND s.deleted_at IS NULL
                    WHERE d.id = reading_explanation_cache.document_id
                      AND d.space_id = reading_explanation_cache.space_id
                      AND d.deleted_at IS NULL
                )
                """,
                arguments: [id]
            )
        }
    }

    public func pruneStale(documentID: String, currentContentRevision: Int) async throws {
        guard StorageText.isBindable(documentID) else { return }
        try await databaseQueue.write { db in
            try db.execute(
                sql: """
                DELETE FROM reading_explanation_cache
                WHERE document_id = ? AND content_revision != ? AND EXISTS (
                    SELECT 1 FROM reading_documents d
                    JOIN language_spaces s ON s.id = d.space_id AND s.deleted_at IS NULL
                    WHERE d.id = reading_explanation_cache.document_id
                      AND d.space_id = reading_explanation_cache.space_id
                      AND d.deleted_at IS NULL
                )
                """,
                arguments: [documentID, currentContentRevision]
            )
        }
    }
}

// MARK: - Private helpers

private extension GRDBReadingExplanationCacheRepository {
    func encodeResult(_ result: ReadingSelectionExplanationResult) throws -> String {
        let data = try JSONEncoder().encode(result)
        guard let json = String(data: data, encoding: .utf8) else {
            throw ReadingExplanationCacheError.encodingFailed
        }
        return json
    }

    func toEntry(_ record: ReadingExplanationCacheRecord) -> ReadingExplanationCacheEntry? {
        guard
            let resultData = record.resultJSON.data(using: .utf8),
            let result = try? JSONDecoder().decode(ReadingSelectionExplanationResult.self, from: resultData),
            let selectionScope = ReadingSelectionScope(rawValue: record.selectionScope),
            let explanationLanguageMode = ExplanationLanguageMode(rawValue: record.explanationLanguageMode)
        else {
            return nil
        }
        return ReadingExplanationCacheEntry(
            id: record.id,
            documentID: record.documentID,
            spaceID: record.spaceID,
            contentRevision: record.contentRevision,
            structureVersion: record.structureVersion,
            selectionScope: selectionScope,
            sourceAnchorID: record.sourceAnchorID,
            explanationLanguageMode: explanationLanguageMode,
            sentenceID: record.sentenceID,
            blockID: record.blockID,
            charOffset: record.charOffset,
            charLength: record.charLength,
            selectedText: record.selectedText,
            selectedTextHash: record.selectedTextHash,
            result: result,
            providerID: record.providerID,
            modelID: record.modelID,
            createdAt: Date(timeIntervalSince1970: record.createdAt),
            updatedAt: Date(timeIntervalSince1970: record.updatedAt)
        )
    }
}

// MARK: - Error

public enum ReadingExplanationCacheError: Error {
    case encodingFailed
    case identifierConflict
}

// MARK: - GRDB record

private struct ReadingExplanationCacheRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "reading_explanation_cache"

    var id: String
    var documentID: String
    var spaceID: String
    var contentRevision: Int
    var structureVersion: Int
    var selectionScope: String
    var sourceAnchorID: String
    var explanationLanguageMode: String
    var sentenceID: String
    var blockID: String
    var charOffset: Int
    var charLength: Int
    var selectedText: String
    var selectedTextHash: String
    var resultJSON: String
    var providerID: String?
    var modelID: String?
    var createdAt: Double
    var updatedAt: Double

    enum CodingKeys: String, CodingKey {
        case id
        case documentID = "document_id"
        case spaceID = "space_id"
        case contentRevision = "content_revision"
        case structureVersion = "structure_version"
        case selectionScope = "selection_scope"
        case sourceAnchorID = "source_anchor_id"
        case explanationLanguageMode = "explanation_language_mode"
        case sentenceID = "sentence_id"
        case blockID = "block_id"
        case charOffset = "char_offset"
        case charLength = "char_length"
        case selectedText = "selected_text"
        case selectedTextHash = "selected_text_hash"
        case resultJSON = "result_json"
        case providerID = "provider_id"
        case modelID = "model_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}
