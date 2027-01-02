import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import SQLite3
import Testing

@Suite("Learning material reanalysis indexes")
struct LearningAnalysisIndexTests {
    private let previous = "v41_index_reading_sentence_block"
    private let migration = "v42_index_learning_analysis_children"
    private let indexNames = [
        "idx_memory_candidates_material", "idx_practice_candidates_material",
        "idx_memory_candidates_sentence", "idx_practice_candidates_sentence", "idx_practice_sessions_sentence",
    ]

    @Test("Reanalysis locates all child rows by index on fresh and upgraded stores", arguments: [false, true])
    func indexedChildren(upgrade: Bool) throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        if upgrade {
            try migrator.migrate(queue, upTo: previous)
        } else {
            try migrator.migrate(queue)
        }
        try seed(queue, count: 4)
        try migrator.migrate(queue)
        try migrator.migrate(queue)
        try queue.write { db in
            #expect(try Bool.fetchOne(db, sql: "PRAGMA foreign_keys") == true)
            let tables = ["memory_candidates", "practice_candidates", "learning_material_sentences"]
            for table in tables {
                let sql = "DELETE FROM \(table) WHERE material_id = 'm1'"
                let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql).map { $0["detail"] as String }
                let indexes = table == "learning_material_sentences"
                    ? Array(indexNames.suffix(3)) : ["idx_\(table)_material"]
                for name in indexes {
                    #expect(plan.contains { $0.contains(name) }, "Missing \(name) in \(plan)")
                }
                try db.execute(sql: sql)
            }
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM memory_candidates") == 30)
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM practice_candidates") == 18)
            #expect(try Int.fetchOne(db, sql: """
            SELECT count(*) FROM practice_sessions WHERE learning_material_id = 'm1'
            AND sentence_id IS NULL AND target_text_snapshot = 'Target'
            """) == 6)
            let linked = try Int.fetchOne(
                db, sql: "SELECT count(*) FROM practice_sessions WHERE sentence_id IS NOT NULL"
            )
            #expect(linked == 18)
            #expect(try Row.fetchAll(db, sql: "PRAGMA foreign_key_check").isEmpty)
        }
    }

    @Test("A partial migration rolls back all five indexes and is retryable")
    func migrationRollback() throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: previous)
        try seed(queue, count: 2)
        try queue.write { db in
            try db.execute(sql: "CREATE INDEX idx_practice_sessions_sentence ON practice_sessions(created_at)")
        }
        #expect(throws: DatabaseError.self) { try migrator.migrate(queue) }
        try queue.write { db in
            let applied = try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
            #expect(!applied.contains(migration))
            let names = try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index'")
            #expect(Set(names).intersection(indexNames) == ["idx_practice_sessions_sentence"])
            try db.execute(sql: "DROP INDEX idx_practice_sessions_sentence")
        }
        try migrator.migrate(queue)
        try queue.read { db in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM practice_sessions") == 12)
            let columns = try String.fetchAll(
                db, sql: "SELECT name FROM pragma_index_info('idx_practice_sessions_sentence')"
            )
            #expect(columns == ["sentence_id"])
        }
    }

    @Test("An incomplete learning domain must fail the upgrade", arguments: [
        ["learning_materials"], ["learning_material_sentences"], ["practice_candidates"],
        ["memory_candidates"], ["practice_sessions"],
        ["learning_materials", "learning_material_sentences", "practice_candidates", "memory_candidates"],
    ])
    func missingChildren(_ tables: [String]) throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: previous)
        try queue.write { db in
            for table in tables {
                try db.execute(sql: "DROP TABLE \(table)")
            }
        }
        #expect(throws: DatabaseError.self) { try migrator.migrate(queue) }
        let applied = try queue.read { try String.fetchAll($0, sql: "SELECT identifier FROM grdb_migrations") }
        #expect(!applied.contains(migration))
    }

    @Test("Unrelated material growth does not multiply the SQLite work per sentence")
    func boundedWork() throws {
        func steps(_ count: Int) throws -> Int32 {
            let queue = try DatabaseQueue()
            try AppDatabase.makeMigrator().migrate(queue)
            try seed(queue, count: count)
            return try queue.write { db in
                var total: Int32 = 0
                for table in ["memory_candidates", "practice_candidates", "learning_material_sentences"] {
                    let statement = try db.makeStatement(sql: "DELETE FROM \(table) WHERE material_id = 'm1'")
                    try statement.execute()
                    total += sqlite3_stmt_status(statement.sqliteStatement, SQLITE_STMTSTATUS_VM_STEP, 0)
                }
                return total
            }
        }
        let small = try steps(2)
        let large = try steps(128)
        if ProcessInfo.processInfo.environment["LANGOTRACE_ANALYSIS_BENCHMARK"] == "1" {
            print("Analysis deletion VM steps: small=\(small), large=\(large)")
        }
        #expect(large < small * 2)
    }

    private func seed(_ queue: DatabaseQueue, count: Int) throws {
        try queue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces(id, native_language_code, target_language_code, level, display_name,
                display_name_normalized, created_at, updated_at)
            VALUES ('s', 'zh-Hans', 'en', 'b1', 'English', 'english', 0, 0);
            WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i + 1 FROM seq WHERE i < ?)
            INSERT INTO entries(id, space_id, title, body, source, scene, created_at, updated_at)
            SELECT 'e' || i, 's', 'Test', 'Source', 'typedText', '', i, i FROM seq;
            INSERT INTO learning_materials(
                id, entry_id, space_id, input_kind, prompt_mode, learning_text, original_generated_text,
                analysis_source_hash, analysis_status, prompt_id, prompt_version, provider_preset_id, model_name,
                is_current, created_at, updated_at)
            SELECT 'm' || substr(id, 2), id, 's', 'nativeRecord', 'automaticLearningMaterial', 'Target', 'Target',
                'hash', 'fresh', 'prompt', '1', 'preset', 'model', 1, 0, 0 FROM entries;
            WITH RECURSIVE seq(n) AS (VALUES(0) UNION ALL SELECT n + 1 FROM seq WHERE n < 9)
            INSERT INTO learning_material_sentences(
                id, material_id, position, native_sentence, target_sentence, literal_translation,
                natural_translation, grammar_notes_json, key_points_json, created_at, updated_at)
            SELECT id || '-' || n, id, n, 'Native', 'Target', 'Literal', 'Natural',
                '{"schemaVersion":1,"values":[]}', '{"schemaVersion":1,"values":[]}', 0, 0
            FROM learning_materials CROSS JOIN seq;
            INSERT INTO memory_candidates
            SELECT s.id, 's', m.entry_id, m.id, s.id, 'phrase', 'Test', 'Note', 'Target', 'Native',
                   'easy', 'candidate', 0, 0
            FROM learning_material_sentences s JOIN learning_materials m ON s.material_id = m.id;
            INSERT INTO practice_candidates
            SELECT s.id, 's', m.entry_id, m.id, s.id, 'shadowing', 'Test', 'Prompt', 'Answer', 'candidate', 0, 0
            FROM learning_material_sentences s JOIN learning_materials m ON s.material_id = m.id WHERE s.position < 6;
            INSERT INTO practice_sessions(
                id, language_space_id, entry_id, learning_material_id, sentence_id, sentence_index,
                target_text_snapshot, target_text_hash, target_language_code, exercise_type, status, problem_marked,
                created_at, updated_at)
            SELECT s.id, 's', m.entry_id, m.id, s.id, s.position, 'Target', 'hash', 'en', 'shadowing',
                   'completed', 0, 0, 0
            FROM learning_material_sentences s JOIN learning_materials m ON s.material_id = m.id WHERE s.position < 6;
            """, arguments: [count])
        }
    }
}

extension LearningAnalysisIndexTests {
    @Test("Compare full repository reanalysis before and after the child indexes",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_ANALYSIS_BENCHMARK"] == "1"),
          arguments: [3000, 12000])
    func benchmarkAnalysisReplacement(_ count: Int) throws {
        let queue = try DatabaseQueue()
        let migrator = AppDatabase.makeMigrator()
        try migrator.migrate(queue, upTo: previous)
        try seed(queue, count: count)
        let before = try usedBytes(queue)
        let start = ContinuousClock.now
        let database = try AppDatabase(databaseQueue: queue)
        let upgrade = start.duration(to: .now)
        let growth = try usedBytes(queue) - before
        print("Analysis v42 count=\(count) upgrade=\(upgrade), used bytes=\(before), added=\(growth)")
        let repository = GRDBLearningContentRepository(database: database)
        var analysis = sampleGenerationResult(entryID: "e1", spaceID: "s").analysis
        let sentence = analysis.sentences[0]
        analysis.sentences = (0 ..< 20).map { position in
            var item = sentence
            item.id = "sentence-\(position)"
            item.position = position
            return item
        }
        let replacement = LearningMaterialAnalysisResult(materialID: "m1", analysis: analysis)
        var samples: [Bool: [Duration]] = [:]
        var indexed = true
        for round in 0 ..< 6 {
            for desired in [round.isMultiple(of: 2), !round.isMultiple(of: 2)] {
                if desired != indexed {
                    try queue.write { db in
                        if desired {
                            try AppDatabase.createLearningAnalysisIndexes(db)
                        } else {
                            for index in indexNames {
                                try db.execute(sql: "DROP INDEX \(index)")
                            }
                        }
                    }
                    indexed = desired
                }
                var summary = LearningMaterialOperationSummary.started(
                    operationID: .init(rawValue: UUID().uuidString), entryID: "e1", kind: .analyze,
                    bucket: .short, createdAt: Date()
                )
                summary.status = .succeeded
                summary.materialID = "m1"
                summary.completedAt = Date()
                let begin = ContinuousClock.now
                let updated = try repository.replaceAnalysis(
                    replacement, materialID: "m1", sourceText: "Target", operationSummary: summary
                )
                samples[indexed, default: []].append(begin.duration(to: .now))
                #expect(updated.analysis.sentences.count == 20)
            }
        }
        for (mode, values) in samples {
            print("Analysis indexed=\(mode) count=\(count) median=\(values.dropFirst().sorted()[2]) samples=\(values)")
        }
        try queue.read { db in
            let failures = try Row.fetchAll(db, sql: "PRAGMA foreign_key_check")
            let sessions = try Int.fetchOne(db, sql: "SELECT count(*) FROM practice_sessions")
            #expect(failures.isEmpty)
            #expect(sessions == count * 6)
        }
    }

    private func usedBytes(_ queue: DatabaseQueue) throws -> Int {
        try queue.read { db in
            try Int.fetchOne(db, sql: """
            SELECT (page_count - freelist_count) * page_size
            FROM pragma_page_count, pragma_freelist_count, pragma_page_size
            """) ?? 0
        }
    }
}
