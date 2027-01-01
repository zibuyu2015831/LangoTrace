import GRDB
import LangoTraceCore

/// All work here runs in the same write transaction as the freshness check
/// and the final revision stamp. Both modes use the same source projections.
struct SearchIndexRefresh {
    private let db: Database
    private let spaceID: String
    private let objectID: String?
    private let rowID: Int64?

    private var arguments: StatementArguments {
        if let objectID { return [spaceID, objectID] }
        return [spaceID]
    }

    static func apply(in db: Database, spaceID: String, force: Bool) throws {
        if !force, try refreshChanges(in: db, spaceID: spaceID) { return }

        try SearchIndexWriter.removeAll(spaceID: spaceID, in: db)
        try db.execute(sql: "DELETE FROM search_index_objects WHERE space_id = ?", arguments: [spaceID])
        let all = Self(db: db, spaceID: spaceID, objectID: nil, rowID: nil)
        try all.rebuildEntries()
        try all.rebuildMemoryItems()
        try all.rebuildReadingDocuments()
    }

    static let pendingSummarySQL = """
    SELECT count(*) AS objects, sum(pending) AS revisions
    FROM search_index_objects INDEXED BY idx_search_pending WHERE space_id = ? AND pending > 0
    """

    static let pendingBatchSQL = """
    SELECT object_kind, object_id, fts_rowid FROM search_index_objects INDEXED BY idx_search_pending
    WHERE space_id = ? AND pending > 0 LIMIT 256
    """

    private static func refreshChanges(in db: Database, spaceID: String) throws -> Bool {
        guard let delta = try Int64.fetchOne(db, sql: """
        SELECT source_revision - indexed_source_revision FROM search_index_space_state
        WHERE space_id = ? AND index_schema_version = ?
        """, arguments: [spaceID, AppDatabase.localSearchIndexSchemaVersion]), delta > 0 else { return false }

        let summary = try Row.fetchOne(db, sql: pendingSummarySQL, arguments: [spaceID])
        guard let summary, summary["revisions"] as Int64? == delta else { return false }
        let count: Int = summary["objects"]
        // Point writes are more expensive per object than a sequential rebuild.
        // Probe only up to the break-even ratio, never count the whole space for a small edit.
        if count > 16 {
            let enoughRows = try Int.fetchOne(db, sql: """
            SELECT 1 FROM search_index_objects WHERE space_id = ? LIMIT 1 OFFSET ?
            """, arguments: [spaceID, count * 2])
            guard enoughRows != nil else { return false }
        }
        var remaining = count
        while remaining > 0 {
            let changes = try Row.fetchAll(db, sql: pendingBatchSQL, arguments: [spaceID])
            guard !changes.isEmpty else { return false }
            for change in changes {
                try Task.checkCancellation()
                guard try refresh(change, in: db, spaceID: spaceID) else { return false }
            }
            remaining -= changes.count
        }
        return true
    }

    private static func refresh(_ change: Row, in db: Database, spaceID: String) throws -> Bool {
        guard let kind = SearchObjectKind(rawValue: change["object_kind"]) else { return false }
        let id: String = change["object_id"]
        let old: Int64? = change["fts_rowid"]
        if let old {
            let delete = try db.cachedStatement(sql: """
            DELETE FROM search_index WHERE rowid = ? AND space_id = ? AND object_kind = ? AND object_id = ?
            """)
            try delete.execute(arguments: [old, spaceID, kind.rawValue, id])
            guard db.changesCount == 1 else { return false }
        }
        let clear = try db.cachedStatement(sql: """
        DELETE FROM search_index_objects WHERE space_id = ? AND object_kind = ? AND object_id = ?
        """)
        try clear.execute(arguments: [spaceID, kind.rawValue, id])
        let item = Self(db: db, spaceID: spaceID, objectID: id, rowID: old)
        switch kind {
        case .entry: try item.rebuildEntries()
        case .memoryItem: try item.rebuildMemoryItems()
        case .readingDocument: try item.rebuildReadingDocuments()
        }
        return true
    }

    private func insert(_ record: SearchIndexRecord) throws {
        try Task.checkCancellation()
        try SearchIndexWriter.insertForRebuild(record, rowID: rowID, in: db)
        let inserted = db.lastInsertedRowID
        let mapping = try db.cachedStatement(sql: """
        INSERT INTO search_index_objects(space_id, object_kind, object_id, fts_rowid)
        VALUES (?, ?, ?, ?)
        """)
        try mapping.execute(arguments: [spaceID, record.kind.rawValue, record.objectID, inserted])
    }

    private func rebuildEntries() throws {
        // Fold the current learning text into the entry body so a single entry
        // row covers both the user's record and its generated learning material.
        let entries = try Row.fetchCursor(
            db.cachedStatement(sql: """
            SELECT entries.id, entries.title, entries.body,
                   COALESCE(learning_materials.learning_text, '') AS learning_text
            FROM entries
            LEFT JOIN learning_materials
              ON learning_materials.entry_id = entries.id
             AND learning_materials.space_id = entries.space_id
             AND learning_materials.is_current = 1 AND learning_materials.deleted_at IS NULL
            WHERE entries.space_id = ? AND entries.deleted_at IS NULL
            \(objectID == nil ? "" : "AND entries.id = ?")
            ORDER BY entries.id ASC
            """),
            arguments: arguments
        )
        while let row = try entries.next() {
            let id = row["id"] as String
            var body = row["body"] as String
            let extra = row["learning_text"] as String
            if !extra.isEmpty {
                body += "\n" + extra
            }
            try insert(
                SearchIndexRecord(kind: .entry, objectID: id, spaceID: spaceID, title: row["title"], body: body)
            )
        }
    }

    private func rebuildMemoryItems() throws {
        let memories = try Row.fetchCursor(
            db.cachedStatement(sql: """
            SELECT id, space_id, text, note, example_target, example_native
            FROM memory_items
            WHERE space_id = ? AND soft_deleted_at IS NULL
            \(objectID == nil ? "" : "AND id = ?")
            ORDER BY id ASC
            """),
            arguments: arguments
        )
        while let row = try memories.next() {
            let body = [
                row["note"] as String,
                row["example_target"] as String,
                row["example_native"] as String,
            ]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            try insert(
                SearchIndexRecord(
                    kind: .memoryItem,
                    objectID: row["id"],
                    spaceID: row["space_id"],
                    title: row["text"],
                    body: body
                )
            )
        }
    }

    private func rebuildReadingDocuments() throws {
        let rows = try Row.fetchCursor(
            db.cachedStatement(sql: """
            SELECT documents.id, documents.title, blocks.plain_text
            FROM reading_documents AS documents
            LEFT JOIN reading_structure_blocks AS blocks
              ON blocks.document_id = documents.id
             AND blocks.structure_version = documents.structure_version
             AND blocks.space_id = documents.space_id
            WHERE documents.space_id = ? AND documents.library_status = 'active' AND documents.deleted_at IS NULL
            \(objectID == nil ? "" : "AND documents.id = ?")
            ORDER BY documents.id, blocks.block_index
            """),
            arguments: arguments
        )

        var currentDocumentID: String?
        var currentTitle = ""
        var currentBlocks: [String] = []

        func flushCurrentDocument() throws {
            guard let currentDocumentID else { return }
            try insert(
                SearchIndexRecord(
                    kind: .readingDocument,
                    objectID: currentDocumentID,
                    spaceID: spaceID,
                    title: currentTitle,
                    body: currentBlocks.joined(separator: "\n")
                )
            )
        }

        while let row = try rows.next() {
            try Task.checkCancellation()
            let documentID: String = row["id"]
            if documentID != currentDocumentID {
                try flushCurrentDocument()
                currentDocumentID = documentID
                currentTitle = row["title"]
                currentBlocks.removeAll(keepingCapacity: true)
            }
            if let blockText = row["plain_text"] as String? {
                currentBlocks.append(blockText)
            }
        }
        try flushCurrentDocument()
    }
}
