import Foundation
import GRDB
import LangoTraceCore

/// GRDB-backed local full-text search (系列 E9).
///
/// `ensureSearchIndex(spaceID:)` keeps the FTS index current from a per-space
/// source revision. `rebuildSearchIndex(spaceID:)` remains the explicit repair
/// path. Both operate only on local derived data.
/// `search` uses FTS5 trigram for queries ≥ 3 characters and falls back to a
/// `LIKE` scan for shorter queries (trigram needs ≥ 3 chars). Search is fully
/// local — no Provider/network dependency.
public struct GRDBLocalSearchRepository: LocalSearchRepository, @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    /// Queries shorter than this (in characters) use the LIKE fallback.
    private let minimumTrigramLength = 3

    public init(database: AppDatabase) {
        databaseQueue = database.databaseQueue
    }

    public func search(query: String, spaceID: String, perGroupLimit: Int) async throws -> SearchResults {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, perGroupLimit > 0 else {
            return .empty(query: trimmed)
        }
        let rows = try await databaseQueue.read { db in
            try fetchRows(db, query: trimmed, spaceID: spaceID, perGroupLimit: perGroupLimit)
        }
        let groups = SearchObjectKind.allCases.compactMap { kind -> SearchResultGroup? in
            let hits = rows.filter { $0.kind == kind }
            return hits.isEmpty ? nil : SearchResultGroup(kind: kind, hits: hits)
        }
        return SearchResults(query: trimmed, groups: groups)
    }

    public func rebuildSearchIndex(spaceID: String) async throws {
        try await databaseQueue.write { db in
            try rebuildSearchIndex(spaceID: spaceID, db: db)
        }
    }

    public func ensureSearchIndex(spaceID: String) async throws {
        try await databaseQueue.write { db in
            let sourceRevision = try Int.fetchOne(
                db,
                sql: """
                SELECT source_revision
                FROM search_index_space_state
                WHERE space_id = ?
                """,
                arguments: [spaceID]
            )
            let state = try Row.fetchOne(
                db,
                sql: """
                SELECT index_schema_version, indexed_source_revision
                FROM search_index_space_state
                WHERE space_id = ?
                """,
                arguments: [spaceID]
            )
            if let sourceRevision,
               let state,
               (state["index_schema_version"] as Int) == AppDatabase.localSearchIndexSchemaVersion,
               (state["indexed_source_revision"] as Int) == sourceRevision
            {
                return
            }
            try rebuildSearchIndex(spaceID: spaceID, db: db)
        }
    }
}

private extension GRDBLocalSearchRepository {
    func rebuildSearchIndex(spaceID: String, db: Database) throws {
        try SearchIndexWriter.removeAll(spaceID: spaceID, in: db)
        try rebuildEntries(db, spaceID: spaceID)
        try rebuildMemoryItems(db, spaceID: spaceID)
        try rebuildReadingDocuments(db, spaceID: spaceID)
        let sourceRevision = try Int.fetchOne(
            db,
            sql: "SELECT COALESCE(source_revision, 0) FROM search_index_space_state WHERE space_id = ?",
            arguments: [spaceID]
        ) ?? 0
        try db.execute(
            sql: """
            INSERT INTO search_index_space_state
              (space_id, index_schema_version, source_revision, indexed_source_revision, updated_at)
            VALUES (?, ?, ?, ?, strftime('%s', 'now'))
            ON CONFLICT(space_id) DO UPDATE SET
              index_schema_version = excluded.index_schema_version,
              source_revision = excluded.source_revision,
              indexed_source_revision = excluded.indexed_source_revision,
              updated_at = excluded.updated_at
            """,
            arguments: [spaceID, AppDatabase.localSearchIndexSchemaVersion, sourceRevision, sourceRevision]
        )
    }

    func fetchRows(_ db: Database, query: String, spaceID: String, perGroupLimit: Int) throws -> [SearchHit] {
        let useTrigram = query.count >= minimumTrigramLength
        let sql: String
        let arguments: StatementArguments
        if useTrigram {
            sql = """
            SELECT object_kind, object_id, space_id, reading_block_index, title, body
            FROM (
              SELECT object_kind, object_id, space_id, reading_block_index, title, body,
                     rank AS match_rank,
                     ROW_NUMBER() OVER (
                       PARTITION BY object_kind ORDER BY rank, rowid
                     ) AS group_rank
              FROM search_index
              WHERE space_id = ? AND search_index MATCH ?
            )
            WHERE group_rank <= ?
            ORDER BY match_rank, object_kind
            """
            arguments = [spaceID, trigramMatch(query), perGroupLimit]
        } else {
            let like = "%\(escapeLike(query))%"
            sql = """
            SELECT object_kind, object_id, space_id, reading_block_index, title, body
            FROM (
              SELECT object_kind, object_id, space_id, reading_block_index, title, body,
                     ROW_NUMBER() OVER (
                       PARTITION BY object_kind ORDER BY rowid
                     ) AS group_rank
              FROM search_index
              WHERE space_id = ? AND (title LIKE ? ESCAPE '\\' OR body LIKE ? ESCAPE '\\')
            )
            WHERE group_rank <= ?
            ORDER BY object_kind, group_rank
            """
            arguments = [spaceID, like, like, perGroupLimit]
        }
        var perGroupCount: [SearchObjectKind: Int] = [:]
        var hits: [SearchHit] = []
        let rows = try Row.fetchAll(db, sql: sql, arguments: arguments)
        for row in rows {
            guard let kind = SearchObjectKind(rawValue: row["object_kind"] as String) else { continue }
            let count = perGroupCount[kind] ?? 0
            guard count < perGroupLimit else { continue }
            perGroupCount[kind] = count + 1
            let title = row["title"] as String
            let body = row["body"] as String
            let snippet = Self.snippet(from: body, query: query)
            let objectID = row["object_id"] as String
            let blockIndex = row["reading_block_index"] as Int?
            hits.append(
                SearchHit(
                    id: "\(kind.rawValue):\(objectID):\(blockIndex.map(String.init) ?? "-")",
                    kind: kind,
                    spaceID: row["space_id"],
                    objectID: objectID,
                    title: title,
                    snippet: snippet,
                    titleHighlights: SearchHighlighting.ranges(of: query, in: title),
                    snippetHighlights: SearchHighlighting.ranges(of: query, in: snippet),
                    readingBlockIndex: blockIndex
                )
            )
        }
        return hits
    }

    /// FTS5 trigram match string: wrap in double quotes so the whole query is a
    /// literal phrase; double any embedded quotes.
    func trigramMatch(_ query: String) -> String {
        "\"\(query.replacingOccurrences(of: "\"", with: "\"\""))\""
    }

    func escapeLike(_ query: String) -> String {
        query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    static func snippet(from body: String, query: String, window: Int = 80) -> String {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBody.isEmpty else { return "" }
        if let range = trimmedBody.range(of: query, options: .caseInsensitive) {
            let lower = trimmedBody.index(range.lowerBound, offsetBy: -window, limitedBy: trimmedBody.startIndex)
                ?? trimmedBody.startIndex
            let upper = trimmedBody.index(range.upperBound, offsetBy: window, limitedBy: trimmedBody.endIndex)
                ?? trimmedBody.endIndex
            let prefix = lower > trimmedBody.startIndex ? "…" : ""
            let suffix = upper < trimmedBody.endIndex ? "…" : ""
            return prefix + String(trimmedBody[lower ..< upper]) + suffix
        }
        let end = trimmedBody.index(trimmedBody.startIndex, offsetBy: window * 2, limitedBy: trimmedBody.endIndex)
            ?? trimmedBody.endIndex
        let suffix = end < trimmedBody.endIndex ? "…" : ""
        return String(trimmedBody[trimmedBody.startIndex ..< end]) + suffix
    }

    func rebuildEntries(_ db: Database, spaceID: String) throws {
        // Fold the current learning text into the entry body so a single entry
        // row covers both the user's record and its generated learning material.
        let entries = try Row.fetchCursor(
            db,
            sql: """
            SELECT entries.id, entries.title, entries.body,
                   COALESCE(learning_materials.learning_text, '') AS learning_text
            FROM entries
            LEFT JOIN learning_materials
              ON learning_materials.entry_id = entries.id
             AND learning_materials.space_id = entries.space_id
             AND learning_materials.is_current = 1
            WHERE entries.space_id = ? AND entries.deleted_at IS NULL
            ORDER BY entries.id ASC
            """,
            arguments: [spaceID]
        )
        while let row = try entries.next() {
            let id = row["id"] as String
            var body = row["body"] as String
            let extra = row["learning_text"] as String
            if !extra.isEmpty {
                body += "\n" + extra
            }
            try SearchIndexWriter.insertForRebuild(
                SearchIndexRecord(kind: .entry, objectID: id, spaceID: spaceID, title: row["title"], body: body),
                in: db
            )
        }
    }

    func rebuildMemoryItems(_ db: Database, spaceID: String) throws {
        let memories = try Row.fetchCursor(
            db,
            sql: """
            SELECT id, space_id, text, note, example_target, example_native
            FROM memory_items
            WHERE space_id = ? AND soft_deleted_at IS NULL
            ORDER BY id ASC
            """,
            arguments: [spaceID]
        )
        while let row = try memories.next() {
            let body = [
                row["note"] as String,
                row["example_target"] as String,
                row["example_native"] as String,
            ]
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            try SearchIndexWriter.insertForRebuild(
                SearchIndexRecord(
                    kind: .memoryItem,
                    objectID: row["id"],
                    spaceID: row["space_id"],
                    title: row["text"],
                    body: body
                ),
                in: db
            )
        }
    }

    func rebuildReadingDocuments(_ db: Database, spaceID: String) throws {
        let rows = try Row.fetchCursor(
            db,
            sql: """
            SELECT documents.id, documents.title, blocks.plain_text
            FROM reading_documents AS documents
            LEFT JOIN reading_structure_blocks AS blocks
              ON blocks.document_id = documents.id
             AND blocks.structure_version = documents.structure_version
            WHERE documents.space_id = ? AND documents.library_status = 'active'
            ORDER BY documents.id, blocks.block_index
            """,
            arguments: [spaceID]
        )

        var currentDocumentID: String?
        var currentTitle = ""
        var currentBlocks: [String] = []

        func flushCurrentDocument() throws {
            guard let currentDocumentID else { return }
            try SearchIndexWriter.insertForRebuild(
                SearchIndexRecord(
                    kind: .readingDocument,
                    objectID: currentDocumentID,
                    spaceID: spaceID,
                    title: currentTitle,
                    body: currentBlocks.joined(separator: "\n")
                ),
                in: db
            )
        }

        while let row = try rows.next() {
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
