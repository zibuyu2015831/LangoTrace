import GRDB

extension AppDatabase {
    /// v36 tracks the source revision of each space's rebuildable FTS index.
    /// SQLite triggers advance the revision only for columns that can change
    /// searchable content, so opening the palette can skip unchanged rebuilds
    /// without scanning or hashing every long text body.
    static func createSearchIndexFreshnessInfrastructure(_ db: Database) throws {
        try db.execute(sql: """
        CREATE TABLE search_index_space_state (
          space_id TEXT PRIMARY KEY REFERENCES language_spaces(id) ON DELETE CASCADE,
          index_schema_version INTEGER NOT NULL,
          source_revision INTEGER NOT NULL,
          indexed_source_revision INTEGER NOT NULL,
          updated_at REAL NOT NULL
        )
        """)

        let upsert = """
        INSERT INTO search_index_space_state
          (space_id, index_schema_version, source_revision, indexed_source_revision, updated_at)
        VALUES (SPACE_ID, SCHEMA_VERSION, 1, 0, strftime('%s', 'now'))
        ON CONFLICT(space_id) DO UPDATE SET
          source_revision = search_index_space_state.source_revision + 1,
          updated_at = excluded.updated_at
        """

        func createTrigger(
            _ name: String,
            event: String,
            table: String,
            columns: String? = nil,
            spaceExpression: String
        ) throws {
            let tableExists = try Bool.fetchOne(
                db,
                sql: "SELECT count(*) > 0 FROM sqlite_master WHERE type = 'table' AND name = ?",
                arguments: [table]
            ) ?? false
            guard tableExists else { return }
            let updateClause = columns.map { "UPDATE OF " + $0 + " " } ?? ""
            let action = upsert
                .replacingOccurrences(of: "SPACE_ID", with: spaceExpression)
                .replacingOccurrences(of: "SCHEMA_VERSION", with: String(AppDatabase.localSearchIndexSchemaVersion))
            let eventClause = columns == nil ? event : updateClause
            let sql = "CREATE TRIGGER " + name
                + "\nAFTER " + eventClause + " ON " + table
                + "\nBEGIN\n  " + action + ";\nEND;"
            try db.execute(sql: sql)
        }

        try createTrigger("search_index_entries_insert", event: "INSERT", table: "entries", spaceExpression: "NEW.space_id")
        try createTrigger(
            "search_index_entries_update",
            event: "UPDATE",
            table: "entries",
            columns: "title, body, deleted_at, updated_at",
            spaceExpression: "NEW.space_id"
        )
        try createTrigger("search_index_entries_delete", event: "DELETE", table: "entries", spaceExpression: "OLD.space_id")

        try createTrigger("search_index_materials_insert", event: "INSERT", table: "learning_materials", spaceExpression: "NEW.space_id")
        try createTrigger(
            "search_index_materials_update",
            event: "UPDATE",
            table: "learning_materials",
            columns: "learning_text, is_current, deleted_at",
            spaceExpression: "NEW.space_id"
        )
        try createTrigger("search_index_materials_delete", event: "DELETE", table: "learning_materials", spaceExpression: "OLD.space_id")

        try createTrigger("search_index_memory_insert", event: "INSERT", table: "memory_items", spaceExpression: "NEW.space_id")
        try createTrigger(
            "search_index_memory_update",
            event: "UPDATE",
            table: "memory_items",
            columns: "text, note, example_target, example_native, soft_deleted_at",
            spaceExpression: "NEW.space_id"
        )
        try createTrigger("search_index_memory_delete", event: "DELETE", table: "memory_items", spaceExpression: "OLD.space_id")

        try createTrigger("search_index_reading_documents_insert", event: "INSERT", table: "reading_documents", spaceExpression: "NEW.space_id")
        try createTrigger(
            "search_index_reading_documents_update",
            event: "UPDATE",
            table: "reading_documents",
            columns: "title, body, content_revision, structure_version, library_status, deleted_at",
            spaceExpression: "NEW.space_id"
        )
        try createTrigger("search_index_reading_documents_delete", event: "DELETE", table: "reading_documents", spaceExpression: "OLD.space_id")

        try createTrigger("search_index_reading_blocks_insert", event: "INSERT", table: "reading_structure_blocks", spaceExpression: "NEW.space_id")
        try createTrigger(
            "search_index_reading_blocks_update",
            event: "UPDATE",
            table: "reading_structure_blocks",
            columns: "structure_version, block_index, plain_text, space_id, document_id",
            spaceExpression: "NEW.space_id"
        )
        try createTrigger("search_index_reading_blocks_delete", event: "DELETE", table: "reading_structure_blocks", spaceExpression: "OLD.space_id")
    }
}
