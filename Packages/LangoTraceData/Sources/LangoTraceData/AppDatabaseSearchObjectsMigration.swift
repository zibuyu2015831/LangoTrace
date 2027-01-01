import GRDB

extension AppDatabase {
    /// Version zero marks spaces without a complete row map. Leave old FTS
    /// content alone until the space is next searched, then rebuild it once.
    static func createSearchIndexObjects(_ db: Database) throws {
        try db.execute(sql: """
        CREATE TABLE search_index_objects (
          space_id TEXT NOT NULL REFERENCES language_spaces(id) ON DELETE CASCADE,
          object_kind TEXT NOT NULL,
          object_id TEXT NOT NULL,
          fts_rowid INTEGER,
          pending INTEGER NOT NULL DEFAULT 0,
          PRIMARY KEY(space_id, object_kind, object_id)
        ) WITHOUT ROWID;
        CREATE INDEX idx_search_pending ON search_index_objects(space_id) WHERE pending > 0;
        UPDATE search_index_space_state SET index_schema_version = 0;
        """)

        // Every source change belongs to one searchable projection. Changes to
        // a parent key also remove the projection from its former location.
        let sources = [
            ("entries", "entries", "entry", "id", "title, body, deleted_at"),
            ("materials", "learning_materials", "entry", "entry_id", "learning_text, is_current, deleted_at"),
            (
                "memory", "memory_items", "memoryItem", "id",
                "text, note, example_target, example_native, soft_deleted_at"
            ),
            (
                "reading_documents", "reading_documents", "readingDocument", "id",
                "title, body, content_revision, structure_version, library_status, deleted_at"
            ),
            (
                "reading_blocks", "reading_structure_blocks", "readingDocument", "document_id",
                "structure_version, block_index, plain_text"
            ),
        ]
        for (name, table, kind, key, fields) in sources where try db.tableExists(table) {
            let prefix = "search_index_" + name
            let old = searchChangeAction(row: "OLD", kind: kind, key: key)
            let new = searchChangeAction(row: "NEW", kind: kind, key: key)
            try db.execute(sql: """
            DROP TRIGGER IF EXISTS \(prefix)_insert;
            DROP TRIGGER IF EXISTS \(prefix)_update;
            DROP TRIGGER IF EXISTS \(prefix)_delete;
            CREATE TRIGGER \(prefix)_insert AFTER INSERT ON \(table) BEGIN \(new) END;
            CREATE TRIGGER \(prefix)_delete AFTER DELETE ON \(table) BEGIN \(old) END;
            CREATE TRIGGER \(prefix)_update AFTER UPDATE OF space_id, \(key), \(fields) ON \(table)
            BEGIN \(new) END;
            CREATE TRIGGER \(prefix)_move AFTER UPDATE OF space_id, \(key) ON \(table)
            WHEN OLD.space_id IS NOT NEW.space_id OR OLD.\(key) IS NOT NEW.\(key)
            BEGIN \(old) END;
            """)
        }
    }

    private static func searchChangeAction(row: String, kind: String, key: String) -> String {
        // Skip cascades from a hard-deleted space. Before the first build there
        // is no need to queue every object in a large import.
        """
        INSERT INTO search_index_space_state
          (space_id, index_schema_version, source_revision, indexed_source_revision, updated_at)
        SELECT id, 0, 1, 0, strftime('%s', 'now') FROM language_spaces WHERE id = \(row).space_id
        ON CONFLICT(space_id) DO UPDATE SET
          source_revision = source_revision + 1, updated_at = excluded.updated_at;
        INSERT INTO search_index_objects(space_id, object_kind, object_id, pending)
        SELECT space_id, '\(kind)', \(row).\(key), 1 FROM search_index_space_state
        WHERE space_id = \(row).space_id AND index_schema_version = 1
        ON CONFLICT(space_id, object_kind, object_id) DO UPDATE SET pending = pending + 1;
        """
    }
}
