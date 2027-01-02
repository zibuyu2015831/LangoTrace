import Foundation
import GRDB
import LangoTraceCore

/// Scoped to one read snapshot. Both passes use the same allowlist and Swift ID order.
struct PortableReadingRows {
    private static let selection = """
    FROM reading_documents
    WHERE space_id = ? AND library_status = 'active'
      AND body_storage_kind = 'inline' AND body IS NOT NULL
      AND source_format IN ('pastedText', 'plainText', 'markdown')
    """
    private static let projection = """
    SELECT id, space_id, title, body, source_format, target_language_code,
           content_revision, structure_version, reading_progress_percent,
           last_read_block_index, last_read_character_offset,
           last_read_structure_version, last_read_content_revision,
           read_completed_at, created_at, updated_at
    """
    private static let order = "ORDER BY id COLLATE swiftCompare ASC"

    private let db: Database
    private let arguments: StatementArguments
    private let compact: Bool
    let textBytes: Int?

    init(_ db: Database, spaceID: String) throws {
        try Task.checkCancellation()
        self.db = db
        arguments = [spaceID]
        // Avoid a per-row lookup for many short notes. SQLite can measure UTF-8 TEXT
        // from record headers without loading the payload on SQLite 3.43 and newer.
        guard Database.sqliteLibVersionNumber >= 3_043_000 else {
            textBytes = nil
            compact = false
            return
        }
        let stats = try Row.fetchOne(db, sql: """
        SELECT COUNT(*) AS documents, COALESCE(SUM(
            octet_length(body) + octet_length(title) + octet_length(id)
            + octet_length(space_id) + octet_length(target_language_code)
        ), 0) AS bytes
        \(Self.selection)
        """, arguments: arguments)
        textBytes = stats?["bytes"]
        let count: Int = stats?["documents"] ?? 0
        compact = count <= 4096 && (textBytes ?? Int.max) <= 512 * 1024
    }

    func forEach(_ consume: (PortableReadingDocumentSnapshot) throws -> Void) throws {
        try Task.checkCancellation()
        if compact {
            let sql = "\(Self.projection) \(Self.selection) \(Self.order)"
            let cursor = try Row.fetchCursor(db, sql: sql, arguments: arguments)
            while let row = try cursor.next() {
                try Task.checkCancellation()
                try consume(snapshot(row))
            }
            return
        }

        // Only integer keys and sort keys enter the large sorter. Row IDs remain
        // inside the same snapshot, and a failed sink stops subsequent lookups.
        let sql = "SELECT rowid \(Self.selection) \(Self.order)"
        let keys = try Int64.fetchCursor(db, sql: sql, arguments: arguments)
        let lookup = try db.makeStatement(sql: "\(Self.projection) FROM reading_documents WHERE rowid = ?")
        while let key = try keys.next() {
            try Task.checkCancellation()
            let cursor = try Row.fetchCursor(lookup, arguments: [key])
            let document = try withExtendedLifetime(cursor) {
                guard let row = try cursor.next() else { throw ImportError(reason: .malformed) }
                return snapshot(row)
            }
            try consume(document)
        }
    }

    private func snapshot(_ row: Row) -> PortableReadingDocumentSnapshot {
        PortableReadingDocumentSnapshot(
            id: row["id"], spaceID: row["space_id"], title: row["title"], body: row["body"],
            sourceFormat: row["source_format"], targetLanguageCode: row["target_language_code"],
            contentRevision: row["content_revision"], structureVersion: row["structure_version"],
            readingProgressPercent: row["reading_progress_percent"],
            lastReadBlockIndex: row["last_read_block_index"],
            lastReadCharacterOffset: row["last_read_character_offset"],
            lastReadStructureVersion: row["last_read_structure_version"],
            lastReadContentRevision: row["last_read_content_revision"],
            readCompletedAt: (row["read_completed_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"])
        )
    }
}
