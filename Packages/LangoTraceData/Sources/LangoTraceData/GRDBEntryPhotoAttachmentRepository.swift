import Foundation
import GRDB
import LangoTraceCore

public struct GRDBEntryPhotoAttachmentRepository: @unchecked Sendable {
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

    // MARK: - Insert

    public func insertAttachment(
        entryID: String,
        spaceID: String,
        originalArtifactID: String,
        width: Int?,
        height: Int?
    ) throws -> EntryPhotoAttachment {
        try databaseQueue.write { db in
            try StorageText.requireBindable(entryID, spaceID, originalArtifactID)
            guard try db.hasActiveLanguageSpace(spaceID), try Bool.fetchOne(
                db,
                sql: """
                SELECT 1
                FROM entries e
                JOIN language_spaces s ON s.id = e.space_id AND s.deleted_at IS NULL
                WHERE e.id = ? AND e.space_id = ? AND e.deleted_at IS NULL
                """,
                arguments: [entryID, spaceID]
            ) == true, try Bool.fetchOne(
                db,
                sql: """
                SELECT 1 FROM media_artifacts
                WHERE id = ? AND language_space_id = ?
                  AND owner_type = 'entry' AND owner_id = ?
                  AND artifact_type = 'entryPhotoOriginal'
                  AND invalidated_at IS NULL
                """,
                arguments: [originalArtifactID, spaceID, entryID]
            ) == true else {
                throw LanguageSpaceError.notFound
            }
            let id = idGenerator()
            let now = clock()

            let sortOrder = try nextSortOrder(forEntryID: entryID, db: db)

            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id,
                    original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES (?, ?, ?, ?, NULL, 'ready', ?, ?, 1, ?, ?)
                """,
                arguments: [
                    id,
                    entryID,
                    spaceID,
                    originalArtifactID,
                    width,
                    height,
                    now.timeIntervalSince1970,
                    sortOrder,
                ]
            )

            return EntryPhotoAttachment(
                id: id,
                entryID: entryID,
                spaceID: spaceID,
                originalArtifactID: originalArtifactID,
                thumbnailArtifactID: nil,
                width: width,
                height: height,
                createdAt: now,
                sortOrder: sortOrder
            )
        }
    }

    // MARK: - Fetch

    public func attachments(forEntryID entryID: String) throws -> [EntryPhotoAttachment] {
        try databaseQueue.read { db in
            guard StorageText.isBindable(entryID) else { return [] }
            let rows = try Row.fetchAll(db, sql: """
                                        SELECT epa.id, epa.entry_id, epa.language_space_id,
                                               epa.original_artifact_id, epa.thumbnail_artifact_id,
                                               epa.width, epa.height, epa.created_at, epa.sort_order
                                        FROM entry_photo_attachments epa
                                        JOIN entries e
                                          ON e.id = epa.entry_id
                                         AND e.space_id = epa.language_space_id
                                         AND e.deleted_at IS NULL
                                        JOIN language_spaces s
                                          ON s.id = e.space_id AND s.deleted_at IS NULL
                                        WHERE epa.entry_id = ?
                                        ORDER BY epa.sort_order ASC
                                        """,
                                        arguments: [entryID])
            return rows.map(attachment(from:))
        }
    }

    // MARK: - Display path lookup

    /// Returns display candidates ordered by attachment order and thumbnail preference.
    ///
    /// A thumbnail can be missing from disk after a partial cleanup or an interrupted
    /// derivation. Keeping the original in the candidate list lets the display loader
    /// retry without forcing the caller to query the database again.
    public func photoRelativePaths(forEntryID entryID: String) throws -> [String] {
        try databaseQueue.read { db in
            guard StorageText.isBindable(entryID) else { return [] }
            let paths = try String.fetchAll(db, sql: """
            SELECT relative_file_path
            FROM (
                SELECT epa.sort_order AS sort_order,
                       0 AS preference,
                       thumbnail.relative_file_path AS relative_file_path
                FROM entry_photo_attachments epa
                JOIN entries e
                  ON e.id = epa.entry_id
                 AND e.space_id = epa.language_space_id
                 AND e.deleted_at IS NULL
                JOIN language_spaces s
                  ON s.id = e.space_id AND s.deleted_at IS NULL
                JOIN media_artifacts thumbnail
                  ON thumbnail.id = epa.thumbnail_artifact_id
                WHERE epa.entry_id = ?
                  AND thumbnail.file_state = 'ready'
                  AND thumbnail.invalidated_at IS NULL

                UNION ALL

                SELECT epa.sort_order AS sort_order,
                       1 AS preference,
                       original.relative_file_path AS relative_file_path
                FROM entry_photo_attachments epa
                JOIN entries e
                  ON e.id = epa.entry_id
                 AND e.space_id = epa.language_space_id
                 AND e.deleted_at IS NULL
                JOIN language_spaces s
                  ON s.id = e.space_id AND s.deleted_at IS NULL
                JOIN media_artifacts original
                  ON original.id = epa.original_artifact_id
                WHERE epa.entry_id = ?
                  AND original.file_state = 'ready'
                  AND original.invalidated_at IS NULL
            )
            ORDER BY sort_order ASC, preference ASC
            """, arguments: [entryID, entryID])

            var seen = Set<String>()
            return paths.filter { seen.insert($0).inserted }
        }
    }

    /// Returns the relative file path for the best available photo artifact for the given entry.
    /// Prefers a ready thumbnail over a ready original; returns nil when no attachment exists.
    public func photoRelativePath(forEntryID entryID: String) throws -> String? {
        try photoRelativePaths(forEntryID: entryID).first
    }

    // MARK: - Thumbnail update

    public func updateThumbnailArtifact(
        attachmentID: String,
        thumbnailArtifactID: String?
    ) throws {
        try databaseQueue.write { db in
            try StorageText.requireBindable(attachmentID, thumbnailArtifactID)
            guard try Row.fetchOne(
                db,
                sql: """
                SELECT epa.id
                FROM entry_photo_attachments epa
                JOIN entries e
                  ON e.id = epa.entry_id
                 AND e.space_id = epa.language_space_id
                 AND e.deleted_at IS NULL
                JOIN language_spaces s
                  ON s.id = e.space_id AND s.deleted_at IS NULL
                WHERE epa.id = ?
                """,
                arguments: [attachmentID]
            ) != nil else {
                throw LanguageSpaceError.notFound
            }
            try db.execute(
                sql: """
                UPDATE entry_photo_attachments
                SET thumbnail_artifact_id = ?
                WHERE id = ?
                """,
                arguments: [thumbnailArtifactID, attachmentID]
            )
        }
    }

    // MARK: - Private helpers

    private func nextSortOrder(forEntryID entryID: String, db: Database) throws -> Int {
        let maxOrder = try Int.fetchOne(db, sql: """
        SELECT MAX(sort_order) FROM entry_photo_attachments WHERE entry_id = ?
        """, arguments: [entryID])
        return (maxOrder ?? -1) + 1
    }

    private func attachment(from row: Row) -> EntryPhotoAttachment {
        EntryPhotoAttachment(
            id: row["id"],
            entryID: row["entry_id"],
            spaceID: row["language_space_id"],
            originalArtifactID: row["original_artifact_id"],
            thumbnailArtifactID: row["thumbnail_artifact_id"],
            width: row["width"],
            height: row["height"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            sortOrder: row["sort_order"]
        )
    }
}
