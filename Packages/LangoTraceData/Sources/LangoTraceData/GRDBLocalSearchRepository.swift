import Foundation
import GRDB
import LangoTraceCore

/// GRDB-backed local full-text search (系列 E9).
///
/// `ensureSearchIndex(spaceID:)` keeps the FTS index current from a per-space
/// source revision. `rebuildSearchIndex(spaceID:)` remains the explicit repair
/// path. Both operate only on local derived data.
/// `search` uses FTS5 trigram for queries ≥ 3 characters and uses literal or
/// ASCII case-insensitive scans for shorter queries (trigram needs ≥ 3 chars). Search is fully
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
        // Both SQLite LIKE and the quoted MATCH grammar stop at NUL.
        guard !trimmed.isEmpty, perGroupLimit > 0, !trimmed.utf8.contains(0) else {
            return .empty(query: trimmed)
        }
        // Match against the same snapshot that proved the index was current.
        // A second window may have edited the sources since the palette opened.
        let current = try await databaseQueue.read { db -> [SearchHit]? in
            guard try isCurrent(spaceID: spaceID, db: db) else { return nil }
            return try fetchRows(db, query: trimmed, spaceID: spaceID, perGroupLimit: perGroupLimit)
        }
        let rows: [SearchHit]
        if let current {
            rows = current
        } else {
            try Task.checkCancellation()
            rows = try await databaseQueue.write { db in
                try ensureCurrent(spaceID: spaceID, db: db)
                return try fetchRows(db, query: trimmed, spaceID: spaceID, perGroupLimit: perGroupLimit)
            }
        }
        let groups = SearchObjectKind.allCases.compactMap { kind -> SearchResultGroup? in
            let hits = rows.filter { $0.kind == kind }
            return hits.isEmpty ? nil : SearchResultGroup(kind: kind, hits: hits)
        }
        return SearchResults(query: trimmed, groups: groups)
    }

    public func rebuildSearchIndex(spaceID: String) async throws {
        try await databaseQueue.write { db in
            try ensureCurrent(spaceID: spaceID, db: db, force: true)
        }
    }

    public func ensureSearchIndex(spaceID: String) async throws {
        if try await databaseQueue.read({ db in try isCurrent(spaceID: spaceID, db: db) }) { return }
        try await databaseQueue.write { db in
            try ensureCurrent(spaceID: spaceID, db: db)
        }
    }
}

private extension GRDBLocalSearchRepository {
    func isCurrent(spaceID: String, db: Database) throws -> Bool {
        guard StorageText.isBindable(spaceID), let state = try Row.fetchOne(
            db,
            sql: """
            SELECT s.deleted_at IS NULL AS active,
                   COALESCE(i.index_schema_version = ? AND i.source_revision = i.indexed_source_revision, 0) AS fresh
            FROM language_spaces s LEFT JOIN search_index_space_state i ON i.space_id = s.id
            WHERE s.id = ?
            """,
            arguments: [AppDatabase.localSearchIndexSchemaVersion, spaceID]
        ) else { throw LanguageSpaceError.notFound }
        guard state["active"] as Bool else { throw LanguageSpaceError.deleted }
        return state["fresh"]
    }

    /// Always recheck in the write transaction, including when another query just rebuilt.
    func ensureCurrent(spaceID: String, db: Database, force: Bool = false) throws {
        let fresh = try isCurrent(spaceID: spaceID, db: db)
        guard force || !fresh else { return }
        try Task.checkCancellation()
        try SearchIndexRefresh.apply(in: db, spaceID: spaceID, force: force)
        try Task.checkCancellation()
        try markCurrent(spaceID: spaceID, db: db)
    }

    func markCurrent(spaceID: String, db: Database) throws {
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
        if query.count < minimumTrigramLength {
            let term = try ShortSearchTerm(query, in: db)
            var hits: [SearchHit] = []
            for kind in SearchObjectKind.allCases {
                hits += try shortHits(db, term: term, spaceID: spaceID, kind: kind, limit: perGroupLimit)
            }
            return hits
        }

        let rows = try Row.fetchCursor(db, sql: """
        WITH ranked AS (
          SELECT rowid AS hit_row, ROW_NUMBER() OVER (
            PARTITION BY object_kind ORDER BY rank, rowid
          ) AS group_rank
          FROM search_index
          WHERE space_id = ? AND search_index MATCH ?
        )
        SELECT s.object_kind, s.object_id, s.space_id, s.reading_block_index, s.title, s.body
        FROM ranked CROSS JOIN search_index AS s ON s.rowid = ranked.hit_row
        WHERE ranked.group_rank <= ?
        ORDER BY s.object_kind, ranked.group_rank
        """, arguments: [spaceID, trigramMatch(query), perGroupLimit])
        return try readHits(rows, query: query)
    }

    func shortHits(
        _ db: Database, term: ShortSearchTerm, spaceID: String, kind: SearchObjectKind, limit: Int
    ) throws -> [SearchHit] {
        let window = try db.cachedStatement(sql: Self.shortWindowSQL)
        var lower = Int64.min
        var width = Self.initialWindowSize
        var hits: [SearchHit] = []
        while hits.count < limit {
            try Task.checkCancellation()
            guard let first = try Int64.fetchOne(window, arguments: [spaceID, kind.rawValue, lower, 0]) else { break }
            // The upper probe visits at most one window of narrow index keys.
            // With no upper bound the remaining tail fits a single sparse pass.
            let offset = width - 1
            let end = try Int64.fetchOne(window, arguments: [spaceID, kind.rawValue, lower, offset])
            let last = end ?? Int64.max
            let contiguous = end != nil && first <= Int64.max - offset && first + offset == last
            // Grow only for dense runs. A gap or partial tail must retry
            // from the same lower bound before switching to sparse lookups.
            if !contiguous, width > Self.initialWindowSize {
                width = Self.initialWindowSize
                continue
            }
            width = contiguous ? min(width * 2, Self.maximumWindowSize) : Self.initialWindowSize
            let sql = contiguous ? term.sql.contiguous : term.sql.sparse
            let rows = try Row.fetchCursor(
                db.cachedStatement(sql: sql),
                arguments: [first, last, term.pattern, spaceID, kind.rawValue, limit - hits.count]
            )
            hits += try readHits(rows, query: term.query)
            guard let end, end < Int64.max else { break }
            lower = end + 1
        }
        return hits
    }

    func readHits(_ rows: RowCursor, query: String) throws -> [SearchHit] {
        var hits: [SearchHit] = []
        while let row = try rows.next() {
            try Task.checkCancellation()
            guard let kind = SearchObjectKind(rawValue: row["object_kind"] as String) else { continue }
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
}

extension GRDBLocalSearchRepository {
    private static let initialWindowSize: Int64 = 1024
    private static let maximumWindowSize: Int64 = 8192

    /// Read a bounded slice of the ordered map. After a rebuild, most
    /// objects of the same kind occupy adjacent rows in the FTS table.
    static let shortWindowSQL = """
    SELECT fts_rowid FROM search_index_objects
    WHERE space_id = ? AND object_kind = ? AND fts_rowid >= ?
    ORDER BY fts_rowid LIMIT 1 OFFSET ?
    """
}

private struct ShortSearchTerm {
    let query: String
    let pattern: String
    let sql: ShortSearchSQL

    init(_ query: String, in db: Database) throws {
        self.query = query
        // Default LIKE folds ASCII letters only. A UTF-8 leading byte can
        // never match inside another scalar. UTF-16 lacks that guarantee.
        let needsFolding = query.unicodeScalars.contains { scalar in
            ("A" ... "Z").contains(scalar) || ("a" ... "z").contains(scalar)
        }
        if !needsFolding, try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-8" {
            sql = .literal
            pattern = query
        } else {
            sql = .folded
            let escaped = query
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "%", with: "\\%")
                .replacingOccurrences(of: "_", with: "\\_")
            pattern = "%\(escaped)%"
        }
    }
}

/// Only these two fixed predicates are interpolated. User text is bound as ?3.
struct ShortSearchSQL {
    let contiguous: String
    let sparse: String

    static let literal = ShortSearchSQL(predicate: """
    instr(CAST(s.title AS BLOB), CAST(?3 AS BLOB)) OR instr(CAST(s.body AS BLOB), CAST(?3 AS BLOB))
    """)
    static let folded = ShortSearchSQL(predicate: """
    s.title LIKE ?3 ESCAPE '\\' OR s.body LIKE ?3 ESCAPE '\\'
    """)

    private init(predicate: String) {
        contiguous = """
        SELECT s.object_kind, s.object_id, s.space_id, s.reading_block_index, s.title, s.body
        FROM search_index AS s
        WHERE s.rowid BETWEEN ?1 AND ?2
          AND (\(predicate))
          AND s.space_id = ?4 AND s.object_kind = ?5
          AND EXISTS (
            SELECT 1 FROM search_index_objects AS o
            WHERE o.space_id = ?4 AND o.object_kind = ?5 AND o.object_id = s.object_id AND o.fts_rowid = s.rowid
          )
        ORDER BY s.rowid LIMIT ?6
        """

        sparse = """
        SELECT s.object_kind, s.object_id, s.space_id, s.reading_block_index, s.title, s.body
        FROM search_index_objects AS o CROSS JOIN search_index AS s ON s.rowid = o.fts_rowid
        WHERE o.fts_rowid BETWEEN ?1 AND ?2 AND o.space_id = ?4 AND o.object_kind = ?5
          AND (\(predicate))
          AND s.space_id = o.space_id AND s.object_kind = o.object_kind AND s.object_id = o.object_id
        ORDER BY o.fts_rowid LIMIT ?6
        """
    }
}
