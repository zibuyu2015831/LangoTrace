import GRDB

extension AppDatabase {
    /// Indexes for the read paths that are exercised by the timeline, reading
    /// library, practice history, settings diagnostics and local search. They
    /// are additive and safe for existing databases. The names are prefixed so
    /// schema inspection can verify the performance contract without depending
    /// on SQLite's generated auto-index names.
    static func createDeletedLibraryPageIndex(_ db: Database) throws {
        guard try db.tableExists("reading_documents") else { return }
        try db.execute(sql: """
        CREATE INDEX IF NOT EXISTS idx_perf_reading_documents_space_deleted_order
        ON reading_documents(
          space_id, library_status, deleted_at DESC, updated_at DESC, title ASC, id ASC
        )
        """)
    }

    static func createHotReadPerformanceIndexes(_ db: Database) throws {
        if try db.tableExists("reading_documents") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_reading_documents_space_status_opened
            ON reading_documents(
              space_id, library_status, last_opened_at DESC, updated_at DESC, title ASC, id ASC
            )
            """)
        }
        if try db.tableExists("reading_document_collections") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_reading_document_collections_collection_document
            ON reading_document_collections(space_id, collection_id, document_id)
            """)
        }
        if try db.tableExists("reading_document_tags") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_reading_document_tags_tag_document
            ON reading_document_tags(space_id, tag_id, document_id)
            """)
        }
        if try db.tableExists("practice_text_attempts") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_practice_text_attempts_session_status_number
            ON practice_text_attempts(session_id, soft_deleted_at, attempt_number DESC)
            """)
        }
        if try db.tableExists("ai_request_logs") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_ai_request_logs_created
            ON ai_request_logs(created_at DESC, id DESC)
            """)
        }
        if try db.tableExists("diagnostic_events") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_diagnostic_events_created
            ON diagnostic_events(created_at DESC, id DESC)
            """)
        }
        if try db.tableExists("memory_items") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_memory_items_space_status_created
            ON memory_items(space_id, soft_deleted_at, created_at DESC, id DESC)
            """)
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_memory_items_due
            ON memory_items(space_id, soft_deleted_at, review_state, review_due_at, created_at)
            """)
        }
        if try db.tableExists("learning_materials") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_learning_materials_space_current
            ON learning_materials(space_id, is_current, entry_id)
            """)
        }
        if try db.tableExists("reading_source_anchors") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_reading_source_anchors_document_revision
            ON reading_source_anchors(document_id, source_revision, structure_version)
            """)
        }
        if try db.tableExists("reading_document_lifecycle_events") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_reading_lifecycle_document_created
            ON reading_document_lifecycle_events(document_id, created_at DESC)
            """)
        }
        if try db.tableExists("reading_ai_explanation_operations") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_reading_ai_operations_document_created
            ON reading_ai_explanation_operations(document_id, created_at DESC)
            """)
        }
        if try db.tableExists("companion_messages") {
            try db.execute(sql: """
            CREATE INDEX IF NOT EXISTS idx_perf_companion_messages_thread_role_created
            ON companion_messages(thread_id, role, created_at)
            """)
        }
    }
}

extension AppDatabase {
    static func createLearningAnalysisIndexes(_ db: Database) throws {
        // Legacy media-only migration fixtures omit the learning domain. Never
        // treat a partial learning schema as a successful upgrade.
        let tables = ["learning_materials", "learning_material_sentences", "memory_candidates", "practice_candidates"]
        let domain = tables + ["learning_material_revision_notes", "learning_material_operations"]
        guard try domain.contains(where: { try db.tableExists($0) }) else { return }
        let required = tables + ["practice_sessions"]
        guard try required.allSatisfy({ try db.tableExists($0) }) else {
            throw DatabaseError(resultCode: .SQLITE_ERROR, message: "Incomplete learning analysis schema")
        }
        // Reanalysis removes candidates by material. Each subsequent sentence
        // deletion still has to resolve all three ON DELETE SET NULL actions.
        try db.execute(sql: """
        CREATE INDEX idx_memory_candidates_material ON memory_candidates(material_id);
        CREATE INDEX idx_practice_candidates_material ON practice_candidates(material_id);
        CREATE INDEX idx_memory_candidates_sentence ON memory_candidates(sentence_id) WHERE sentence_id IS NOT NULL;
        CREATE INDEX idx_practice_candidates_sentence ON practice_candidates(sentence_id) WHERE sentence_id IS NOT NULL;
        CREATE INDEX idx_practice_sessions_sentence ON practice_sessions(sentence_id) WHERE sentence_id IS NOT NULL;
        """)
    }
}
