import Foundation
import GRDB
import LangoTraceCore

extension GRDBReadingLibraryRepository {
    /// The caller owns the import transaction. Only the primary row determines
    /// whether this document was added, regardless of the derived writes.
    func insertPortableDocument(
        _ snapshot: PortableReadingDocumentSnapshot,
        into spaceID: String,
        db: Database
    ) throws -> Bool {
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
        guard db.changesCount == 1 else { return false }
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
        return true
    }
}
