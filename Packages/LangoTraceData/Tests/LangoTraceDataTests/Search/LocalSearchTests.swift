import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

/// Covers the E9 local FTS infrastructure: FTS5 trigram availability, the
/// content-free `search_index` schema, the index writer, and the grouped /
/// space-scoped / CJK / short-query-fallback search + rebuild behavior.
@Suite("Local FTS search")
struct LocalSearchTests {
    func makeDatabase() throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.write { db in
            try insertSpace(db, id: "space-en")
            try insertSpace(db, id: "space-ja")
        }
        return database
    }

    func insertSpace(_ db: Database, id: String) throws {
        try db.execute(
            sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level,
             display_name, display_name_normalized, created_at, updated_at)
            VALUES (?, 'zh-Hans', 'en', 'b1', ?, ?, 0, 0)
            """,
            arguments: [id, id, id]
        )
    }

    func insertEntry(_ db: Database, id: String, spaceID: String, title: String, body: String) throws {
        try db.execute(
            sql: """
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
            VALUES (?, ?, ?, ?, 'typedText', '生活', 0, 0)
            """,
            arguments: [id, spaceID, title, body]
        )
    }

    @Test("FTS5 trigram virtual table is created by the v25 migration")
    func ftsTrigramTableExists() async throws {
        let database = try makeDatabase()
        let exists = try await database.databaseQueue.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT count(*) > 0 FROM sqlite_master WHERE type = 'table' AND name = 'search_index'"
            ) ?? false
        }
        #expect(exists)
        // A trigram MATCH query must execute without error (tokenizer available).
        try await database.databaseQueue.read { db in
            _ = try Row.fetchAll(
                db, sql: "SELECT * FROM search_index WHERE search_index MATCH ?", arguments: ["\"abc\""]
            )
        }
    }

    @Test("v36 creates per-space search freshness state")
    func migrationCreatesSearchIndexSpaceState() async throws {
        let database = try makeDatabase()
        let exists = try await database.databaseQueue.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT count(*) > 0 FROM sqlite_master WHERE type = 'table' AND name = 'search_index_space_state'"
            ) ?? false
        }
        #expect(exists)
    }

    @Test("ensure skips a rebuild when the source revision is unchanged")
    func ensureSearchIndexSkipsRebuildWhenSourceRevisionIsUnchanged() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "Morning", body: "coffee")
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.ensureSearchIndex(spaceID: "space-en")
        let firstUpdatedAt = try await database.databaseQueue.read { db in
            try Double.fetchOne(
                db,
                sql: "SELECT updated_at FROM search_index_space_state WHERE space_id = ?",
                arguments: ["space-en"]
            )
        }
        try await repository.ensureSearchIndex(spaceID: "space-en")
        let secondUpdatedAt = try await database.databaseQueue.read { db in
            try Double.fetchOne(
                db,
                sql: "SELECT updated_at FROM search_index_space_state WHERE space_id = ?",
                arguments: ["space-en"]
            )
        }
        #expect(firstUpdatedAt != nil)
        #expect(secondUpdatedAt == firstUpdatedAt)
    }

    @Test("ensure rebuilds after an entry mutation")
    func ensureSearchIndexRebuildsAfterEntryMutation() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "Morning", body: "old token")
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.ensureSearchIndex(spaceID: "space-en")
        try await database.databaseQueue.write { db in
            try db.execute(
                sql: "UPDATE entries SET body = ?, updated_at = ? WHERE id = ?",
                arguments: ["fresh token", 2, "e1"]
            )
        }
        try await repository.ensureSearchIndex(spaceID: "space-en")
        #expect(try await repository.search(query: "fresh", spaceID: "space-en", perGroupLimit: 5).isEmpty == false)
        #expect(try await repository.search(query: "old", spaceID: "space-en", perGroupLimit: 5).isEmpty)
    }

    @Test("the index writer upserts and removes rows")
    func writerUpsertAndRemove() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try SearchIndexWriter.upsert(
                SearchIndexRecord(
                    kind: .entry, objectID: "e1", spaceID: "space-en", title: "Coffee", body: "morning coffee"
                ),
                in: db
            )
        }
        let countAfterInsert = try await database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index WHERE object_id = 'e1'") ?? 0
        }
        #expect(countAfterInsert == 1)
        try await database.databaseQueue.write { db in
            try SearchIndexWriter.remove(objectKind: .entry, objectID: "e1", in: db)
        }
        let countAfterRemove = try await database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index WHERE object_id = 'e1'") ?? 0
        }
        #expect(countAfterRemove == 0)
    }
}

extension LocalSearchTests {
    @Test("an indexed entry is found by a body keyword")
    func indexedEntryIsFoundByBodyKeyword() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(
                db, id: "e1", spaceID: "space-en", title: "Morning", body: "I had a delicious croissant at the cafe"
            )
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.ensureSearchIndex(spaceID: "space-en")

        let results = try await repository.search(query: "croissant", spaceID: "space-en", perGroupLimit: 5)
        let entryGroup = results.groups.first { $0.kind == .entry }
        #expect(entryGroup?.hits.first?.objectID == "e1")
        #expect(entryGroup?.hits.first?.snippetHighlights.isEmpty == false)
    }

    @Test("CJK substring is found via trigram")
    func cjkSubstringIsFound() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "咖啡馆", body: "今天我去了图书馆看书")
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.rebuildSearchIndex(spaceID: "space-en")

        let results = try await repository.search(query: "图书馆", spaceID: "space-en", perGroupLimit: 5)
        #expect(results.groups.first?.hits.first?.objectID == "e1")
    }

    @Test("active memory items are searchable and soft deleted items are excluded")
    func activeMemoryItemsAreSearchableAndSoftDeletedItemsAreExcluded() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO memory_items (
                    id, space_id, entry_id, source_kind, source_candidate_id, kind, text, note,
                    example_target, example_native, difficulty, review_state, review_rung,
                    review_due_at, last_reviewed_at, review_count, mastered_at, created_at
                ) VALUES
                    ('memory-active', 'space-en', NULL, 'candidate', NULL, 'wordPhrase',
                     'croissant', 'A flaky pastry', 'I ordered a croissant.', '我点了可颂。',
                     'easy', 'new', 0, NULL, NULL, 0, NULL, 1),
                    ('memory-deleted', 'space-en', NULL, 'candidate', NULL, 'wordPhrase',
                     'obsolete pastry', 'should be hidden', '', '', 'easy', 'new', 0, NULL, NULL, 0, NULL, 1)
                """
            )
            try db.execute(
                sql: "UPDATE memory_items SET soft_deleted_at = 2 WHERE id = 'memory-deleted'"
            )
        }

        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.ensureSearchIndex(spaceID: "space-en")

        let active = try await repository.search(query: "croissant", spaceID: "space-en", perGroupLimit: 5)
        #expect(active.groups.first?.kind == .memoryItem)
        #expect(active.groups.first?.hits.first?.objectID == "memory-active")

        let deleted = try await repository.search(query: "obsolete", spaceID: "space-en", perGroupLimit: 5)
        #expect(deleted.isEmpty)

        try await database.databaseQueue.write { db in
            try db.execute(
                sql: "UPDATE memory_items SET soft_deleted_at = 3 WHERE id = 'memory-active'"
            )
        }
        try await repository.ensureSearchIndex(spaceID: "space-en")
        #expect(try await repository.search(query: "croissant", spaceID: "space-en", perGroupLimit: 5).isEmpty)
    }

    @Test("A two-character Chinese query matches a literal substring")
    func shortChineseSubstring() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "咖啡", body: "我喜欢咖啡")
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.rebuildSearchIndex(spaceID: "space-en")

        let results = try await repository.search(query: "咖啡", spaceID: "space-en", perGroupLimit: 5)
        #expect(results.groups.first?.hits.first?.objectID == "e1")
    }

    @Test("search is scoped to a single language space")
    func searchIsSpaceScoped() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "A", body: "shared keyword token")
            try insertEntry(db, id: "e2", spaceID: "space-ja", title: "B", body: "shared keyword token")
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.rebuildSearchIndex(spaceID: "space-en")
        try await repository.rebuildSearchIndex(spaceID: "space-ja")

        let results = try await repository.search(query: "keyword", spaceID: "space-en", perGroupLimit: 5)
        let ids = results.groups.flatMap { $0.hits.map(\.objectID) }
        #expect(ids == ["e1"])
    }

    @Test("search applies the per-group limit before returning matches")
    func searchAppliesPerGroupLimit() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            for index in 0 ..< 20 {
                try insertEntry(
                    db,
                    id: "e-\(index)",
                    spaceID: "space-en",
                    title: "Keyword \(index)",
                    body: "keyword body \(index)"
                )
            }
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.rebuildSearchIndex(spaceID: "space-en")

        let results = try await repository.search(query: "keyword", spaceID: "space-en", perGroupLimit: 3)
        #expect(results.groups.first(where: { $0.kind == .entry })?.hits.count == 3)
    }

    @Test("an empty query returns empty results")
    func emptyQueryReturnsEmpty() async throws {
        let database = try makeDatabase()
        let repository = GRDBLocalSearchRepository(database: database)
        let results = try await repository.search(query: "   ", spaceID: "space-en", perGroupLimit: 5)
        #expect(results.isEmpty)
    }

    @Test("rebuild drops stale rows for deleted entries (rebuildable derived data)")
    func rebuildDropsDeletedEntries() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try insertEntry(db, id: "e1", spaceID: "space-en", title: "Keep", body: "alpha token here")
        }
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.rebuildSearchIndex(spaceID: "space-en")
        #expect(try await repository.search(query: "alpha", spaceID: "space-en", perGroupLimit: 5).isEmpty == false)

        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE entries SET deleted_at = 1 WHERE id = 'e1'")
        }
        try await repository.rebuildSearchIndex(spaceID: "space-en")
        #expect(try await repository.search(query: "alpha", spaceID: "space-en", perGroupLimit: 5).isEmpty)
    }

    @Test("rebuild indexes only the current reading document structure")
    func rebuildIndexesOnlyCurrentReadingStructure() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO reading_documents (
                    id, space_id, title, source_kind, source_format, adapter_id,
                    adapter_version, body_storage_kind, body, managed_body_artifact_id,
                    source_metadata_json, original_filename, original_file_extension,
                    original_mime_type, original_uti, original_byte_size, body_hash,
                    content_revision, structure_version, target_language_code,
                    import_status, library_status, created_at, updated_at,
                    imported_at, deleted_at, restored_at, last_opened_at
                ) VALUES (
                    'doc-current', 'space-en', 'Current', 'pastedText', 'pastedText',
                    'builtin.pasted_text', 1, 'inline', 'Body', NULL, NULL, NULL, NULL,
                    'text/plain', 'public.plain-text', 4, 'hash', 2, 2, 'en',
                    'ready', 'active', 1, 1, 1, NULL, NULL, NULL
                )
                """
            )
            for (version, text) in [(1, "stale structure token"), (2, "fresh structure token")] {
                try db.execute(
                    sql: """
                    INSERT INTO reading_structure_blocks (
                        id, document_id, space_id, structure_version, block_index,
                        block_kind, source_start_offset, source_length, plain_text, metadata_json
                    ) VALUES (?, 'doc-current', 'space-en', ?, 0, 'paragraph', 0, ?, ?, NULL)
                    """,
                    arguments: ["block-\(version)", version, text.count, text]
                )
            }
        }

        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.rebuildSearchIndex(spaceID: "space-en")

        #expect(try await repository.search(query: "stale", spaceID: "space-en", perGroupLimit: 5).isEmpty)
        #expect(try await repository.search(query: "fresh", spaceID: "space-en", perGroupLimit: 5).isEmpty == false)
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE reading_structure_blocks SET plain_text = 'changed' WHERE structure_version = 2"
            )
        }
        let changed = try await repository.search(query: "changed", spaceID: "space-en", perGroupLimit: 1)
        #expect(changed.groups.first?.hits.first?.objectID == "doc-current")
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE reading_structure_blocks SET space_id = 'space-ja' WHERE structure_version = 2")
        }
        #expect(try await repository.search(query: "changed", spaceID: "space-en", perGroupLimit: 1).isEmpty)
        #expect(try await repository.search(query: "changed", spaceID: "space-ja", perGroupLimit: 1).isEmpty)
    }
}

extension LocalSearchTests {
    @Test("An import with only new memories refreshes the target index and leaves other spaces untouched")
    func searchAfterIncrementalImport() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in
            try insertEntry(db, id: "entry", spaceID: "space-en", title: "Breakfast", body: "croissant")
        }
        let exporter = GRDBLocalExportService(database: source)
        let entriesOnly = try await exporter.exportPackageData(spaceID: "space-en")
        let memory = try await GRDBMemoryItemRepository(database: source).deposit(MemoryDepositInput(
            spaceID: "space-en", entryID: "entry", sourceCandidateID: "word", kind: .wordPhrase,
            text: "croissant", note: "pastry", exampleTarget: "bread", exampleNative: "早餐", difficulty: .easy
        ))
        let combined = try await exporter.exportPackageData(spaceID: "space-en")

        let target = try makeDatabase()
        let importer = GRDBLocalExportService(database: target)
        let search = GRDBLocalSearchRepository(database: target)
        try await search.ensureSearchIndex(spaceID: "space-en")
        try await search.ensureSearchIndex(spaceID: "space-ja")

        _ = try await importer.importPackage(packageData: entriesOnly, expectedSpaceID: "space-en")
        try await search.ensureSearchIndex(spaceID: "space-en")
        let before = try await search.search(query: "croissant", spaceID: "space-en", perGroupLimit: 5)
        #expect(before.groups.map(\.kind) == [.entry])
        let original = try await sourceRevisions(target)
        #expect(try importer.preview(packageData: combined).memoryCount == 1)
        #expect(try await sourceRevisions(target) == original)

        let result = try await importer.importPackage(packageData: combined, expectedSpaceID: "space-en")
        #expect(result.skippedEntries == 1)
        #expect(result.importedMemories == 1)
        try await search.ensureSearchIndex(spaceID: "space-en")
        let after = try await search.search(query: "croissant", spaceID: "space-en", perGroupLimit: 5)
        #expect(after.groups.map(\.kind) == [.entry, .memoryItem])
        #expect(after.groups.flatMap(\.hits).map(\.objectID) == ["entry", memory.id])
        let other = try await search.search(query: "croissant", spaceID: "space-ja", perGroupLimit: 5)
        #expect(other.isEmpty)
        let updated = try await sourceRevisions(target)
        #expect(updated["space-ja"] == original["space-ja"])
        #expect(updated["space-en"] != original["space-en"])

        _ = try await importer.importPackage(packageData: combined, expectedSpaceID: "space-en")
        #expect(try await sourceRevisions(target) == updated)
    }

    private func sourceRevisions(_ database: AppDatabase) async throws -> [String: Int] {
        try await database.databaseQueue.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT space_id, source_revision FROM search_index_space_state")
            return Dictionary(uniqueKeysWithValues: rows.map { row in
                (row["space_id"] as String, row["source_revision"] as Int)
            })
        }
    }
}

extension LocalSearchTests {
    @Test("Queries repair stale content while the same palette stays open")
    func liveChanges() async throws {
        let database = try makeDatabase()
        let repository = GRDBLocalSearchRepository(database: database)
        try await repository.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try insertEntry(db, id: "e", spaceID: "space-en", title: "one", body: "morning coffee")
        }
        let added = try await repository.search(query: "coffee", spaceID: "space-en", perGroupLimit: 5)
        #expect(added.groups.first?.hits.first?.objectID == "e")
        try await repository.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE entries SET body = 'tea' WHERE id = 'e'")
        }
        async let previous = repository.search(query: "coffee", spaceID: "space-en", perGroupLimit: 5)
        async let current = repository.search(query: "te", spaceID: "space-en", perGroupLimit: 5)
        let (old, new) = try await (previous, current)
        #expect(old.isEmpty)
        #expect(new.groups.first?.hits.first?.objectID == "e")
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE entries SET deleted_at = 1 WHERE id = 'e'")
        }
        #expect(try await repository.search(query: "tea", spaceID: "space-en", perGroupLimit: 5).isEmpty)
    }

    @Test("An indexed soft-deleted space cannot be queried, prepared, or rebuilt")
    func inactiveSpace() async throws {
        let database = try makeDatabase()
        let repository = GRDBLocalSearchRepository(database: database)
        try await database.writer.write { db in
            try insertEntry(db, id: "e", spaceID: "space-en", title: "old", body: "coffee")
        }
        try await repository.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 'space-en'")
        }
        await #expect(throws: LanguageSpaceError.deleted) {
            try await repository.search(query: "coffee", spaceID: "space-en", perGroupLimit: 5)
        }
        await #expect(throws: LanguageSpaceError.deleted) {
            try await repository.ensureSearchIndex(spaceID: "space-en")
        }
        await #expect(throws: LanguageSpaceError.deleted) {
            try await repository.rebuildSearchIndex(spaceID: "space-en")
        }
        await #expect(throws: LanguageSpaceError.notFound) {
            try await repository.search(query: "c", spaceID: "missing", perGroupLimit: 5)
        }
    }

    @Test("A failed refresh never exposes the old result and is retried without reopening")
    func refreshFailure() async throws {
        let database = try makeDatabase()
        let repository = GRDBLocalSearchRepository(database: database)
        try await database.writer.write { db in
            try insertEntry(db, id: "e", spaceID: "space-en", title: "example", body: "coffee")
        }
        try await repository.ensureSearchIndex(spaceID: "space-en")
        try await database.writer.write { db in
            try db.execute(sql: """
            UPDATE entries SET body = 'water' WHERE id = 'e';
            CREATE TRIGGER fail_index_update BEFORE UPDATE OF indexed_source_revision ON search_index_space_state
            BEGIN SELECT RAISE(ABORT, 'test refresh failure'); END;
            """)
        }
        await #expect(throws: DatabaseError.self) {
            try await repository.search(query: "coffee", spaceID: "space-en", perGroupLimit: 5)
        }
        try await database.writer.write { db in try db.execute(sql: "DROP TRIGGER fail_index_update") }
        let refreshed = try await repository.search(query: "water", spaceID: "space-en", perGroupLimit: 5)
        #expect(refreshed.groups.first?.hits.first?.objectID == "e")
        #expect(try await repository.search(query: "coffee", spaceID: "space-en", perGroupLimit: 5).isEmpty)
    }
}

extension LocalSearchTests {
    @Test("A scene-only edit survives a local file transfer without indexing or rebuilding the label")
    func transferEntrySceneWithoutSearch() async throws {
        let source = try makeDatabase()
        let entries = GRDBLearningContentRepository(database: source)
        let draft = NewLearningEntryDraft(title: "One", body: "Coffee", source: .typedText, scene: "")
        let entry = try entries.createEntry(draft, in: "space-en")
        let search = GRDBLocalSearchRepository(database: source)
        try await search.ensureSearchIndex(spaceID: "space-en")
        let before = try await sourceRevisions(source)
        let edited = try entries.updateEntryScene(entry, to: "Unlisted %@")
        #expect(try await sourceRevisions(source) == before)
        #expect(try await search.search(query: "Unlisted", spaceID: "space-en", perGroupLimit: 1).isEmpty)

        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-en")
        let target = try makeDatabase()
        let importer = GRDBLocalExportService(database: target)
        let result = try await importer.importPackage(packageData: data)
        #expect(result.importedEntries == 1)
        let restored = try GRDBLearningContentRepository(database: target).entry(id: entry.id)
        #expect(restored?.scene == edited.scene)
        #expect(restored?.body == entry.body)
    }
}
