import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

extension LocalSearchTests {
    private func seed(_ database: AppDatabase, count: Int) async throws {
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM series WHERE n < ?)
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
            SELECT 'e' || n, 'space-en', 'Morning', 'coffee ' || printf('%0300d', n), 'typedText', '', 0, 0 FROM series
            """, arguments: [count])
        }
    }

    @Test("Editing one entry twice does not rewrite unrelated FTS documents")
    func incrementalWrites() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 500)
        try await search.ensureSearchIndex(spaceID: "space-en")
        let before = try await database.writer.write { db in
            try db.execute(sql: """
            UPDATE entries SET body = 'transient' WHERE id = 'e1';
            UPDATE entries SET body = 'final edit' WHERE id = 'e1';
            """)
            return try Int.fetchOne(db, sql: "SELECT total_changes()") ?? 0
        }
        let hits = try await search.search(query: "final", spaceID: "space-en", perGroupLimit: 1)
        #expect(hits.groups.first?.hits.first?.objectID == "e1")
        let after = try await database.writer.read { db in try Int.fetchOne(db, sql: "SELECT total_changes()") ?? 0 }
        #expect(after - before < 100)
        #expect(try await search.search(query: "transient", spaceID: "space-en", perGroupLimit: 1).isEmpty)
    }

    @Test("A space change invalidates both sides even without a timestamp update")
    func movingSearchSource() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 1)
        for space in ["space-en", "space-ja"] { try await search.ensureSearchIndex(spaceID: space) }
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE entries SET space_id = 'space-ja' WHERE id = 'e1'")
        }
        #expect(try await search.search(query: "coffee", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        let moved = try await search.search(query: "coffee", spaceID: "space-ja", perGroupLimit: 1)
        #expect(moved.groups.first?.hits.first?.objectID == "e1")
    }

    @Test("Soft-deleted current learning material never reaches a snippet or a repair")
    func deletedLearningText() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 2)
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try db.execute(sql: """
            INSERT INTO learning_materials
             (id,entry_id,space_id,input_kind,prompt_mode,learning_text,original_generated_text,analysis_source_hash,
              analysis_status,prompt_id,prompt_version,provider_preset_id,model_name,is_current,created_at,updated_at)
            VALUES ('m','e1','space-en','nativeRecord','automaticLearningMaterial','privatephrase','original','hash',
                    'fresh','test','1','p','none',1,0,0)
            """)
        }
        let found = try await search.search(query: "privatephrase", spaceID: "space-en", perGroupLimit: 1)
        #expect(found.groups.first?.hits.first?.objectID == "e1")
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE learning_materials SET deleted_at = 1 WHERE id = 'm'")
        }
        #expect(try await search.search(query: "privatephrase", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        try await search.rebuildSearchIndex(spaceID: "space-en")
        #expect(try await search.search(query: "privatephrase", spaceID: "space-en", perGroupLimit: 1).isEmpty)
    }

    @Test(
        "Refresh cost after editing a single entry",
        .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_REFRESH_BENCHMARK"] == "1")
    )
    func refreshBenchmark() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 5000)
        try await search.ensureSearchIndex(spaceID: "space-en")
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for iteration in 0 ..< 8 {
            try await database.writer.write { db in
                try db.execute(sql: "UPDATE entries SET body = ? WHERE id = 'e25'", arguments: ["edit \(iteration)"])
            }
            let elapsed = try await clock.measure { try await search.ensureSearchIndex(spaceID: "space-en") }
            if iteration > 0 { samples.append(elapsed) }
            let hits = try await search.search(query: "edit \(iteration)", spaceID: "space-en", perGroupLimit: 1)
            #expect(hits.groups.first?.hits.first?.objectID == "e25")
        }
        print("times: refresh median \(samples.sorted()[3])")
    }
}

extension LocalSearchTests {
    @Test("A raw repair write cannot leave an untracked hit after a normal edit")
    func untrackedRepair() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try SearchIndexWriter.upsert(
                SearchIndexRecord(kind: .entry, objectID: "e1", spaceID: "space-en", title: "stale", body: ""),
                in: db
            )
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "current", body: "today")
        }
        #expect(try await search.search(query: "stale", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        let hits = try await search.search(query: "current", spaceID: "space-en", perGroupLimit: 1)
        #expect(hits.groups.first?.hits.first?.objectID == "e1")
    }

    @Test("Lost pending edits and mismatched row references require repair without touching another space")
    func invalidChangeMap() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 2)
        try await database.writer.write { db in
            try insertEntry(db, id: "other", spaceID: "space-ja", title: "preserved", body: "today")
        }
        for space in ["space-en", "space-ja"] { try await search.ensureSearchIndex(spaceID: space) }
        try await database.writer.write { db in
            try db.execute(sql: """
            UPDATE entries SET body = 'water' WHERE id = 'e1';
            UPDATE entries SET body = 'bread' WHERE id = 'e2';
            DELETE FROM search_index_objects WHERE object_id = 'e2';
            """)
        }
        #expect(try await search.search(query: "coffee", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        try await database.writer.write { db in
            try db.execute(sql: """
            UPDATE entries SET deleted_at = 1 WHERE id = 'e1';
            UPDATE search_index_objects SET fts_rowid =
                (SELECT rowid FROM search_index WHERE space_id = 'space-ja') WHERE object_id = 'e1';
            """)
        }
        #expect(try await search.search(query: "water", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        let other = try await search.search(query: "preserved", spaceID: "space-ja", perGroupLimit: 1)
        #expect(other.groups.first?.hits.first?.objectID == "other")
    }

    @Test("A bulk refresh and subsequent deletes and restores converge with a full repair")
    func bulkThenDelta() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await seed(database, count: 300)
        try await search.ensureSearchIndex(spaceID: "space-en")
        for change in [
            "UPDATE entries SET deleted_at = 1 WHERE id = 'e100'",
            "UPDATE entries SET deleted_at = NULL WHERE id = 'e100'",
            "DELETE FROM entries WHERE id = 'e299'",
            "UPDATE entries SET id = 'renamed', body = 'new' WHERE id = 'e1'",
        ] {
            try await database.writer.write { db in try db.execute(sql: change) }
            try await search.ensureSearchIndex(spaceID: "space-en")
            try await database.reader.read { db in
                let stale = try Int.fetchOne(db, sql: """
                SELECT count(*) FROM search_index AS s
                LEFT JOIN entries AS e ON e.id = s.object_id AND e.deleted_at IS NULL
                WHERE e.id IS NULL OR e.body <> s.body
                """)
                #expect(stale == 0)
                let live = try Int.fetchOne(db, sql: "SELECT count(*) FROM entries WHERE deleted_at IS NULL")
                #expect(try Int.fetchOne(db, sql: "SELECT count(DISTINCT object_id) FROM search_index") == live)
                let mapped = try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index_objects WHERE pending = 0")
                #expect(mapped == live)
            }
        }
    }
}

extension LocalSearchTests {
    @Test("Upgrade a current v37 index lazily, retry after migration failure, then reopen without reindexing")
    func searchIndexUpgrade() async throws {
        let queue = try DatabaseQueue()
        try AppDatabase.makeMigrator().migrate(queue, upTo: "v37_add_companion_memory_index")
        try await queue.write { db in
            try insertSpace(db, id: "space-en")
            try insertEntry(db, id: "e", spaceID: "space-en", title: "original", body: "real")
            try db.execute(sql: """
            INSERT INTO search_index(object_kind, object_id, space_id, title, body)
            VALUES ('entry', 'e', 'space-en', 'original', 'outdated');
            UPDATE search_index_space_state SET indexed_source_revision = source_revision;
            CREATE TRIGGER refuse_upgrade BEFORE UPDATE OF index_schema_version ON search_index_space_state
            BEGIN SELECT RAISE(ABORT, 'fault'); END;
            """)
        }
        #expect(throws: DatabaseError.self) { _ = try AppDatabase(databaseQueue: queue) }
        try await queue.write { db in
            #expect(try !db.tableExists("search_index_objects"))
            #expect(try String.fetchOne(db, sql: "SELECT body FROM entries") == "real")
            try db.execute(sql: "DROP TRIGGER refuse_upgrade")
        }
        let database = try AppDatabase(databaseQueue: queue)
        try await queue.read { db throws in
            #expect(try Int.fetchOne(db, sql: "SELECT index_schema_version FROM search_index_space_state") == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index_objects") == 0)
        }
        let search = GRDBLocalSearchRepository(database: database)
        #expect(try await search.search(query: "outdated", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        _ = try AppDatabase(databaseQueue: queue)
        try await queue.read { db throws in
            #expect(try String.fetchOne(db, sql: "SELECT body FROM search_index") == "real")
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index_objects WHERE pending = 0") == 1)
        }
    }
}

extension LocalSearchTests {
    @Test("A sparse edit that spans multiple batches leaves unrelated row mappings untouched")
    func sparseRefreshBatches() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 1600)
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try db.execute(sql: """
            UPDATE entries SET body = 'replacement' WHERE rowid <= 257;
            CREATE TRIGGER keep_clean_rows BEFORE DELETE ON search_index_objects WHEN OLD.pending = 0
            BEGIN SELECT RAISE(ABORT, 'unexpected full rebuild'); END;
            """)
        }
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await database.reader.read { db throws in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index WHERE body = 'replacement'") == 257)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index_objects WHERE pending > 0") == 0)
        }
    }
}

extension LocalSearchTests {
    @Test("Pending summaries and batches use the partial index even before ANALYZE")
    func pendingIndexPlans() async throws {
        let database = try makeDatabase()
        try await database.reader.read { db in
            for query in [SearchIndexRefresh.pendingSummarySQL, SearchIndexRefresh.pendingBatchSQL] {
                let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + query, arguments: ["space-en"])
                let steps = plan.map { $0["detail"] as String }
                #expect(steps.contains { $0.contains("idx_search_pending") })
            }
        }
    }
}

extension LocalSearchTests {
    @Test("Unindexed metadata changes leave search current and mapped edits retain the row identifier")
    func metadataAndIdentity() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await seed(database, count: 3)
        try await search.ensureSearchIndex(spaceID: "space-en")
        let rowID = try await database.writer.write { db in
            try db.execute(sql: "UPDATE entries SET updated_at = 10 WHERE id = 'e1'")
            let delta = try Int.fetchOne(db, sql: """
            SELECT source_revision - indexed_source_revision FROM search_index_space_state
            WHERE space_id = 'space-en'
            """)
            #expect(delta == 0)
            try db.execute(sql: "UPDATE entries SET title = 'Changed' WHERE id = 'e1'")
            return try Int64.fetchOne(db, sql: "SELECT rowid FROM search_index WHERE object_id = 'e1'")
        }
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await database.reader.read { db in
            let after = try Int64.fetchOne(db, sql: "SELECT rowid FROM search_index WHERE title = 'Changed'")
            #expect(after != nil && after == rowID)
        }
    }
}
