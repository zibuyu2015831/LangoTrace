import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Reading block deletion")
struct ReadingBlockCascadeTests {
    private let deleteBlocks = """
    DELETE FROM reading_structure_blocks WHERE document_id = 'edit' AND space_id = 'a'
    """

    @Test("Fresh and upgraded stores use the sentence child key without losing unrelated rows",
          arguments: [false, true])
    func indexedDeletion(upgrade: Bool) throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        if upgrade {
            try migrator.migrate(queue, upTo: "v40_create_prompt_preset_preferences")
        } else {
            try migrator.migrate(queue)
        }
        try seed(queue, blocks: 3, otherSentences: 6)
        try migrator.migrate(queue)
        try queue.write { db in
            #expect(try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") == true)
            let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + deleteBlocks).map { $0["detail"] as String }
            #expect(plan.contains { $0.contains("idx_reading_sentence_block") }, "Plan: \(plan)")
            #expect(!plan.contains { $0.contains("SCAN reading_sentences") })
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading_sentences") == 10)
            try db.execute(sql: deleteBlocks)
            let survivors = try String.fetchAll(db, sql: "SELECT id FROM reading_sentences ORDER BY id")
            #expect(survivors == ["detached", "s1", "s2", "s3", "s4", "s5", "s6"])
            #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        }
    }

    @Test("A failed migration leaves v40 intact and can be retried")
    func migrationFailure() throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: "v40_create_prompt_preset_preferences")
        try seed(queue, blocks: 1, otherSentences: 1)
        try queue.write { db in
            try db.execute(sql: "CREATE INDEX idx_reading_sentence_block ON reading_sentences(sentence_index)")
        }
        #expect(throws: DatabaseError.self) { try migrator.migrate(queue) }
        try queue.write { db in
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading_sentences") == 3)
            try db.execute(sql: "DROP INDEX idx_reading_sentence_block")
        }
        try migrator.migrate(queue)
        try queue.read { db in
            let columns = try String.fetchAll(
                db, sql: "SELECT name FROM pragma_index_info('idx_reading_sentence_block')"
            )
            #expect(columns == ["block_id"])
        }
    }

    @Test("Do not mark v41 applied to a broken reading schema")
    func missingSentenceTable() throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: "v40_create_prompt_preset_preferences")
        try queue.write { try $0.execute(sql: "DROP TABLE reading_sentences") }
        #expect(throws: DatabaseError.self) { try migrator.migrate(queue) }
    }

    @Test("Compare a complete repository edit with and without the block index",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_CASCADE_BENCHMARK"] == "1"))
    func benchmarkRepositoryEdit() throws {
        let queue = try DatabaseQueue()
        let database = try AppDatabase(databaseQueue: queue)
        try seed(queue, blocks: 400, otherSentences: 30000)
        let repository = GRDBReadingLibraryRepository(database: database)
        var original = try #require(try repository.documentContent(id: "edit", spaceID: "a"))
        // Alternate execution order to avoid assigning all warm runs to the indexed case.
        var samples: [Bool: [Duration]] = [:]
        for round in 0 ..< 6 {
            for indexed in [round.isMultiple(of: 2), !round.isMultiple(of: 2)] {
                try queue.write { db in
                    if indexed {
                        try db.execute(sql: """
                        CREATE INDEX IF NOT EXISTS idx_reading_sentence_block ON reading_sentences(block_id)
                        """)
                    } else {
                        try db.execute(sql: "DROP INDEX IF EXISTS idx_reading_sentence_block")
                    }
                }
                let body = (1 ... 400)
                    .map { "Paragraph \($0) in edit \(original.contentRevision)." }
                    .joined(separator: "\n")
                let change = try ReadingDocumentUpdateInput(original: original, title: original.title, body: body)
                let start = ContinuousClock.now
                original = try repository.updateDocument(change)
                samples[indexed, default: []].append(start.duration(to: .now))
                #expect(original.body == body)
                try queue.read { db in
                    let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading_sentences WHERE space_id='b'")
                    #expect(count == 30000)
                }
            }
        }
        for (indexed, times) in samples {
            print("Full edit indexed=\(indexed): median=\(times.dropFirst().sorted()[2]) samples=\(times)")
        }
    }

    @Test("Compare cleanup on the same database across migration",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_CASCADE_BENCHMARK"] == "1"))
    func benchmarkBlockCleanup() throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: "v40_create_prompt_preset_preferences")
        try seed(queue, blocks: 400, otherSentences: 30000)
        try measure(queue, label: "v40")
        let start = ContinuousClock.now
        try migrator.migrate(queue)
        print("Migration: \(start.duration(to: .now))")
        try measure(queue, label: "current")
    }

    private func measure(_ queue: DatabaseQueue, label: String) throws {
        try queue.write { db in
            var samples: [Duration] = []
            for _ in 0 ..< 6 {
                try db.inSavepoint {
                    let start = ContinuousClock.now
                    try db.execute(sql: """
                    DELETE FROM reading_source_anchors WHERE document_id = 'edit' AND space_id = 'a'
                    """)
                    try db.execute(sql: "DELETE FROM reading_sentences WHERE document_id = 'edit' AND space_id = 'a'")
                    try db.execute(sql: deleteBlocks)
                    samples.append(start.duration(to: .now))
                    #expect(db.changesCount == 400)
                    return .rollback
                }
            }
            let bytes = try Int.fetchOne(
                db, sql: "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size"
            )
            print("Cleanup \(label): median=\(samples.dropFirst().sorted()[2]) bytes=\(bytes ?? 0) samples=\(samples)")
        }
    }

    private func seed(_ queue: DatabaseQueue, blocks: Int, otherSentences: Int) throws {
        try queue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level, display_name,
             display_name_normalized, created_at, updated_at)
            VALUES ('a','zh-Hans','en','b1','A','a',0,0), ('b','zh-Hans','ja','b1','B','b',0,0);
            INSERT INTO reading_documents
            (id, space_id, title, source_kind, source_format, adapter_id, adapter_version,
             body_storage_kind, body, body_hash, content_revision, structure_version,
             target_language_code, import_status, library_status, created_at, updated_at)
            SELECT CASE id WHEN 'a' THEN 'edit' ELSE 'keep' END, id, 'sample', 'pastedText',
                   'pastedText','text',1,'inline','sample','hash',1,1,target_language_code,'ready','active',0,0
            FROM language_spaces;
            WITH RECURSIVE seq(n) AS (VALUES (1) UNION ALL SELECT n+1 FROM seq WHERE n < ?)
            INSERT INTO reading_structure_blocks
            (id,document_id,space_id,structure_version,block_index,block_kind,
             source_start_offset,source_length,plain_text)
            SELECT 'p'||n,'edit','a',1,n,'paragraph',0,1,'A' FROM seq
            UNION ALL SELECT 'other','keep','b',1,0,'paragraph',0,1,'B';
            WITH RECURSIVE seq(n) AS (VALUES (1) UNION ALL SELECT n+1 FROM seq WHERE n < ?)
            INSERT INTO reading_sentences
            (id,document_id,block_id,space_id,structure_version,sentence_index,
             character_offset,character_length,text_hash)
            SELECT 's'||n,'keep','other','b',1,n,n,1,'hash' FROM seq
            UNION ALL SELECT 't'||id,'edit',id,'a',1,block_index,0,1,'hash' FROM reading_structure_blocks
            WHERE space_id = 'a'
            UNION ALL SELECT 'detached','edit',NULL,'a',1,0,0,1,'hash';
            """, arguments: [blocks, otherSentences])
        }
    }
}
