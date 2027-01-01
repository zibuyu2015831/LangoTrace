import Foundation
import GRDB
import LangoTraceCore

/// One row to (re)index in the local FTS `search_index` table (系列 E9).
public struct SearchIndexRecord: Equatable, Sendable {
    public var kind: SearchObjectKind
    public var objectID: String
    public var spaceID: String
    public var title: String
    public var body: String
    public var readingBlockIndex: Int?

    public init(
        kind: SearchObjectKind,
        objectID: String,
        spaceID: String,
        title: String,
        body: String,
        readingBlockIndex: Int? = nil
    ) {
        self.kind = kind
        self.objectID = objectID
        self.spaceID = spaceID
        self.title = title
        self.body = body
        self.readingBlockIndex = readingBlockIndex
    }
}

/// Application-layer maintenance of the local FTS index (系列 E9, 决策 12.1).
///
/// Rebuild and explicit repair writes go through this writer so callers can
/// compose them into one `Database` transaction. Source freshness is tracked by
/// v38 object and revision triggers, while the FTS table remains rebuildable derived
/// data. `removeAll` plus a repopulate from main data fully repairs it.
public enum SearchIndexWriter {
    /// Inserts a row during a rebuild after the caller has removed the space's
    /// previous rows. Keeping this separate from upsert avoids a redundant FTS
    /// DELETE for every record in a full rebuild transaction.
    static func insertForRebuild(_ record: SearchIndexRecord, rowID: Int64? = nil, in db: Database) throws {
        let statement = try db.cachedStatement(sql: """
        INSERT INTO search_index (rowid, object_kind, object_id, space_id, reading_block_index, title, body)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        """)
        try statement.execute(arguments: [
            rowID, record.kind.rawValue, record.objectID, record.spaceID,
            record.readingBlockIndex, record.title, record.body,
        ])
    }

    /// Replaces all rows for one object (kind + id), then inserts the given rows.
    /// Reading documents may map to multiple rows (one per block); pass them all.
    public static func upsert(
        objectKind: SearchObjectKind, objectID: String, rows: [SearchIndexRecord], in db: Database
    ) throws {
        try remove(objectKind: objectKind, objectID: objectID, in: db)
        for row in rows {
            try invalidate(row.spaceID, in: db)
            try insertForRebuild(row, in: db)
        }
    }

    public static func upsert(_ record: SearchIndexRecord, in db: Database) throws {
        try upsert(objectKind: record.kind, objectID: record.objectID, rows: [record], in: db)
    }

    public static func remove(objectKind: SearchObjectKind, objectID: String, in db: Database) throws {
        try db.execute(sql: """
        UPDATE search_index_space_state SET index_schema_version = 0
        WHERE space_id IN (SELECT space_id FROM search_index WHERE object_kind = ? AND object_id = ?)
        """, arguments: [objectKind.rawValue, objectID])
        try db.execute(
            sql: "DELETE FROM search_index WHERE object_kind = ? AND object_id = ?",
            arguments: [objectKind.rawValue, objectID]
        )
    }

    /// Removes every row for a kind within a space (used before a kind rebuild).
    public static func removeAll(objectKind: SearchObjectKind, spaceID: String, in db: Database) throws {
        try invalidate(spaceID, in: db)
        try db.execute(
            sql: "DELETE FROM search_index WHERE object_kind = ? AND space_id = ?",
            arguments: [objectKind.rawValue, spaceID]
        )
    }

    /// Removes every row for a space (full rebuild).
    public static func removeAll(spaceID: String, in db: Database) throws {
        try invalidate(spaceID, in: db)
        try db.execute(sql: "DELETE FROM search_index WHERE space_id = ?", arguments: [spaceID])
    }

    /// Raw maintenance may write multiple rows per object or rows with no
    /// source. Only a full projection can certify the space again.
    private static func invalidate(_ spaceID: String, in db: Database) throws {
        try db.execute(
            sql: "UPDATE search_index_space_state SET index_schema_version = 0 WHERE space_id = ?",
            arguments: [spaceID]
        )
    }
}
