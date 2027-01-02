import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Learning content projection reader")
struct LearningContentProjectionReaderTests {
    @Test("Production settings expose portable transfer on every platform")
    func productionTransferAvailable() {
        let capabilities = LearningContentProjection.defaultSettingsCapabilities
        #expect(capabilities.first { $0.kind == .importExport }?.status == .ready)
    }

    @Test("Projection uses narrow column queries for every read pass")
    func projectionUsesNarrowColumnQueries() async throws {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            try insertEntry(id: "entry-1", spaceID: "space-1", title: "Entry", createdAt: 1, db: db)
            try insertMaterial(id: "material-1", entryID: "entry-1", spaceID: "space-1", isCurrent: true, db: db)
            try insertSentence(id: "sentence-1", materialID: "material-1", position: 0, db: db)
            try insertMemory(id: "memory-1", entryID: "entry-1", spaceID: "space-1", materialID: "material-1", db: db)
            try insertPracticeCandidate(
                id: "practice-1",
                entryID: "entry-1",
                spaceID: "space-1",
                materialID: "material-1",
                db: db
            )
        }

        let trace = SQLTraceCollector()
        try await database.databaseQueue.writeWithoutTransaction { db in
            db.trace { event in
                if case let .statement(statement) = event {
                    trace.append(statement.sql)
                }
            }
        }

        _ = try await LearningContentProjectionReader(database: database).load(spaceID: "space-1")
        try await database.databaseQueue.writeWithoutTransaction { db in
            db.trace(options: [])
        }

        let projectionSQL = trace.statements().map(Self.normalizeSQL)
        let expectedSelects = [
            "select id, space_id, title, body, source, scene, created_at, updated_at from entries",
            "select lm.id, lm.entry_id, lm.learning_text, lm.prompt_id, lm.model_name, "
                + "lm.source_entry_body_hash from learning_materials",
            "select lms.id, lms.material_id, lms.native_sentence, lms.target_sentence, "
                + "lms.grammar_notes_json from learning_material_sentences",
            "select memory_candidates.id, memory_candidates.space_id, memory_candidates.entry_id, "
                + "memory_candidates.text, memory_candidates.explanation_native from memory_candidates",
            "select practice_candidates.id, practice_candidates.entry_id, practice_candidates.kind, "
                + "practice_candidates.title, practice_candidates.prompt_text from practice_candidates",
        ]
        for expectedSelect in expectedSelects {
            #expect(projectionSQL.contains(where: { $0.contains(expectedSelect) }))
        }
        #expect(projectionSQL.allSatisfy { !$0.contains("select *") })
    }

    @Test("Projection loads one active space snapshot and excludes stale rows")
    func projectionLoadsActiveSnapshot() async throws {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            try insertSpace(id: "space-2", db: db)
            try insertEntry(id: "entry-active", spaceID: "space-1", title: "Active", createdAt: 3, db: db)
            try insertEntry(id: "entry-deleted", spaceID: "space-1", title: "Deleted", createdAt: 2, deletedAt: 4, db: db)
            try insertEntry(id: "entry-other", spaceID: "space-2", title: "Other", createdAt: 1, db: db)
            try insertEntry(id: "entry-material-mismatch", spaceID: "space-1", title: "Mismatch", createdAt: 0, db: db)
            try insertEntry(id: "entry-other-active", spaceID: "space-1", title: "Other active", createdAt: -1, deletedAt: 2, db: db)
            try insertMaterial(id: "material-current", entryID: "entry-active", spaceID: "space-1", isCurrent: true, db: db)
            try insertMaterial(id: "material-old", entryID: "entry-active", spaceID: "space-1", isCurrent: false, db: db)
            try insertMaterial(id: "material-cross-space", entryID: "entry-other", spaceID: "space-1", isCurrent: true, db: db)
            try insertMaterial(id: "material-space-mismatch", entryID: "entry-material-mismatch", spaceID: "space-2", isCurrent: true, db: db)
            try insertMaterial(id: "material-other-entry", entryID: "entry-other-active", spaceID: "space-1", isCurrent: true, db: db)
            try insertSentence(id: "sentence-1", materialID: "material-current", position: 1, db: db)
            try insertSentence(id: "sentence-0", materialID: "material-current", position: 0, db: db)
            try insertMemory(id: "memory-active", entryID: "entry-active", spaceID: "space-1", materialID: "material-current", db: db)
            try insertMemory(id: "memory-material-mismatch", entryID: "entry-active", spaceID: "space-1", materialID: "material-space-mismatch", db: db)
            try insertMemory(id: "memory-other-entry", entryID: "entry-active", spaceID: "space-1", materialID: "material-other-entry", db: db)
            try insertPracticeCandidate(id: "practice-active", entryID: "entry-active", spaceID: "space-1", materialID: "material-current", db: db)
            try insertPracticeCandidate(id: "practice-material-mismatch", entryID: "entry-active", spaceID: "space-1", materialID: "material-space-mismatch", db: db)
            try insertPracticeCandidate(id: "practice-other-entry", entryID: "entry-active", spaceID: "space-1", materialID: "material-other-entry", db: db)
            try insertMemory(id: "memory-other", entryID: "entry-other", spaceID: "space-2", materialID: "material-current", db: db)
            try db.execute(
                sql: """
                INSERT INTO practice_sessions (
                    id, language_space_id, entry_id, learning_material_id, sentence_id,
                    sentence_index, target_text_snapshot, translation_snapshot, note_snapshot,
                    target_text_hash, target_language_code, source_entry_body_hash,
                    material_analysis_source_hash, exercise_type, status, problem_marked,
                    completed_recording_id, completed_at, created_at, updated_at, soft_deleted_at
                ) VALUES (
                    'practice-session-active', 'space-1', 'entry-active', 'material-current', NULL,
                    0, 'Target 0', NULL, NULL,
                    'text-hash', 'en', NULL,
                    NULL, 'shadowing', 'completed', 0,
                    NULL, 20, 10, 20, NULL
                )
                """
            )
        }

        let reader = LearningContentProjectionReader(database: database)
        let projection = try await reader.load(spaceID: "space-1")

        #expect(projection.entries.map(\.id) == ["entry-active", "entry-material-mismatch"])
        #expect(projection.selectedEntry?.id == "entry-active")
        #expect(projection.memoryItems.map(\.id) == ["memory-active"])
        #expect(projection.practiceItemsByEntryID["entry-active"]?.map(\.id) == ["practice-active"])
        #expect(projection.practiceItemsByEntryID.values.flatMap(\.self).map(\.id) == ["practice-active"])
        #expect(projection.practiceReadiness == ["entry-active": false])
        #expect(projection.practiceProgressByEntryID == ["entry-active": PracticeProgress(completedCount: 1, problemCount: 0)])
        #expect(Array(projection.renderingsByEntryID.keys) == ["entry-active"])
        #expect(projection.renderingsByEntryID["entry-active"]?.sentences.map(\.id) == ["sentence-0", "sentence-1"])
        #expect(projection.renderingsByEntryID["entry-active"]?.sentences.first?.targetText == "Target 0")
    }

    @Test("Projection returns empty isolated data for a missing space")
    func projectionIsSpaceIsolated() async throws {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            try insertEntry(id: "entry-1", spaceID: "space-1", title: "Entry", createdAt: 1, db: db)
        }

        let projection = try await LearningContentProjectionReader(database: database).load(spaceID: "space-2")

        #expect(projection.entries.isEmpty)
        #expect(projection.renderingsByEntryID.isEmpty)
        #expect(projection.memoryItems.isEmpty)
        #expect(projection.practiceItemsByEntryID.isEmpty)
        #expect(projection.practiceReadiness.isEmpty)
    }

    @Test("Projection handles more than SQLite's usual bind parameter limit")
    func projectionDoesNotUseMaterialBindList() async throws {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            for index in 0 ..< 1005 {
                let id = "entry-\(index)"
                try insertEntry(id: id, spaceID: "space-1", title: id, createdAt: Double(index), db: db)
                try insertMaterial(id: "material-\(index)", entryID: id, spaceID: "space-1", isCurrent: true, db: db)
            }
        }

        let projection = try await LearningContentProjectionReader(database: database).load(spaceID: "space-1")

        #expect(projection.entries.count == 1005)
        #expect(projection.renderingsByEntryID.count == 1005)
    }

    @Test("Compare progress refresh to rebuilding the same space",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_BENCHMARK_PROGRESS"] == "1"))
    func benchmarkProgressRefresh() async throws {
        let environment = ProcessInfo.processInfo.environment
        let length = try #require(Int(environment["LANGOTRACE_BENCHMARK_SENTENCES"] ?? "5"))
        try #require([5, 10, 20, 40].contains(length))
        let dense = environment["LANGOTRACE_BENCHMARK_PROGRESS_DENSE"] == "1"
        let database = try await progressFixture(length: length, dense: dense)
        let reader = LearningContentProjectionReader(database: database)
        let repository = GRDBLearningContentRepository(database: database)
        let clock = ContinuousClock()
        var full: [Duration] = []
        var progress: [Duration] = []
        // Alternate order so neither path always benefits from reading second.
        for iteration in 0 ... 9 {
            let snapshot: LearningContentProjection
            let counts: [String: PracticeProgress]
            let start = clock.now
            let middle: ContinuousClock.Instant
            let fullFirst = iteration.isMultiple(of: 2)
            if fullFirst {
                snapshot = try await reader.load(spaceID: "space-1")
                middle = clock.now
                counts = try await repository.refreshedPracticeProgress(for: "space-1")
            } else {
                counts = try await repository.refreshedPracticeProgress(for: "space-1")
                middle = clock.now
                snapshot = try await reader.load(spaceID: "space-1")
            }
            let end = clock.now
            #expect(snapshot.renderingsByEntryID.values.reduce(0) { $0 + $1.sentences.count } == 1000 * length)
            #expect(counts.values.allSatisfy { $0.completedCount == 1 && $0.problemCount == 0 })
            #expect(counts.count == (dense ? 1000 : 100))
            #expect(counts == snapshot.practiceProgressByEntryID)
            if iteration > 0 {
                full.append(fullFirst ? middle - start : end - middle)
                progress.append(fullFirst ? end - middle : middle - start)
            }
        }
        let fullMedian = full.sorted()[full.count / 2]
        let progressMedian = progress.sorted()[progress.count / 2]
        print("Median sentences=\(length) dense=\(dense) full snapshot \(fullMedian), progress only \(progressMedian)")
    }

    private func progressFixture(length: Int, dense: Bool) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            for index in 0 ..< 1000 {
                let id = "entry-\(index)"
                let material = "material-\(index)"
                try insertEntry(id: id, spaceID: "space-1", title: id, createdAt: Double(index), db: db)
                try insertMaterial(id: material, entryID: id, spaceID: "space-1", isCurrent: true, db: db)
                for position in 0 ..< length {
                    try insertSentence(id: "\(id)-\(position)", materialID: material, position: position, db: db)
                }
                if dense || index.isMultiple(of: 10) {
                    try db.execute(
                        sql: """
                        INSERT INTO practice_sessions (
                            id, language_space_id, entry_id, learning_material_id, sentence_id,
                            sentence_index, target_text_snapshot, target_text_hash, target_language_code,
                            exercise_type, status, problem_marked, created_at, updated_at
                        ) VALUES (?, 'space-1', ?, ?, ?, 0, 'Target 0', 'hash', 'en', 'shadowing', 'completed', 0, 1, 1)
                        """,
                        arguments: ["session-\(index)", id, material, "\(id)-0"]
                    )
                }
            }
            if dense {
                try db.execute(sql: "UPDATE practice_sessions SET exercise_type = 'dictation', status = 'inProgress'")
                try db.execute(sql: """
                WITH RECURSIVE tries(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM tries WHERE n<5)
                INSERT INTO practice_text_attempts (
                    id, session_id, language_space_id, exercise_type, attempt_number, attempt_text,
                    reference_text_snapshot, diff_difference_count, created_at
                )
                SELECT ps.id || '-' || n, ps.id, ps.language_space_id, 'dictation', n, 'Target', 'Target', 0, n
                FROM practice_sessions ps CROSS JOIN tries
                """)
            }
        }
        return database
    }

    @Test("Projection read failures emit a diagnostic event")
    func projectionReadFailureEmitsDiagnosticEvent() async throws {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            try insertEntry(id: "entry-1", spaceID: "space-1", title: "Broken", createdAt: 1, db: db)
            try insertMaterial(id: "material-1", entryID: "entry-1", spaceID: "space-1", isCurrent: true, db: db)
            try db.execute(
                sql: """
                INSERT INTO learning_material_sentences (
                    id, material_id, position, native_sentence, target_sentence,
                    literal_translation, natural_translation, grammar_notes_json,
                    key_points_json, created_at, updated_at
                ) VALUES ('sentence-broken', 'material-1', 0, 'Native', 'Target',
                          'Literal', 'Natural', '{broken', '{broken', 1, 1)
                """
            )
        }
        let logger = InMemoryDiagnosticLogger()
        let reader = LearningContentProjectionReader(
            database: database,
            diagnosticLogger: logger,
            clock: { Date(timeIntervalSince1970: 100) }
        )

        await #expect(throws: (any Error).self) {
            try await reader.load(spaceID: "space-1")
        }

        let events = await logger.events()
        #expect(events.count == 1)
        let event = try #require(events.first)
        #expect(event.name == .learningContentRepositoryReadFailed)
        #expect(event.createdAt == Date(timeIntervalSince1970: 100))
        let operation = event.attributes.first { $0.key == "repository_read_operation" }
        #expect(operation?.valueDescription == "learningContentProjection")
        let errorCategory = event.attributes.first { $0.key == "error_category" }
        #expect(errorCategory?.valueDescription != "{broken")
        #expect(errorCategory?.valueDescription != "")
    }
}

private func insertSpace(id: String, db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO language_spaces (
            id, native_language_code, target_language_code, level,
            display_name, display_name_normalized, created_at, updated_at,
            last_opened_at, deleted_at
        ) VALUES (?, 'zh-Hans', 'en', 'b1', 'English', 'english', 1, 1, 1, NULL)
        """,
        arguments: [id]
    )
}

private func insertEntry(
    id: String,
    spaceID: String,
    title: String,
    createdAt: Double,
    deletedAt: Double? = nil,
    db: Database
) throws {
    try db.execute(
        sql: """
        INSERT INTO entries (
            id, space_id, title, body, source, scene, created_at, updated_at, deleted_at
        ) VALUES (?, ?, ?, 'Body', 'typedText', '生活记录', ?, ?, ?)
        """,
        arguments: [id, spaceID, title, createdAt, createdAt, deletedAt]
    )
}

private func insertMaterial(
    id: String,
    entryID: String,
    spaceID: String,
    isCurrent: Bool,
    db: Database
) throws {
    try db.execute(
        sql: """
        INSERT INTO learning_materials (
            id, entry_id, space_id, input_kind, prompt_mode, learning_text,
            original_generated_text, source_entry_body_hash, analysis_source_hash,
            analysis_status, prompt_id, prompt_version, provider_profile_id,
            provider_endpoint_id, provider_preset_id, model_name, is_current,
            created_at, updated_at, deleted_at
        ) VALUES (?, ?, ?, 'nativeRecord', 'automaticLearningMaterial',
                  'Learning text', 'Learning text', 'source-hash', 'analysis-hash',
                  'fresh', 'prompt', '1', 'profile', 'endpoint', 'preset', 'model', ?, 1, 1, NULL)
        """,
        arguments: [id, entryID, spaceID, isCurrent]
    )
}

private func insertSentence(id: String, materialID: String, position: Int, db: Database) throws {
    let notes = #"{"schemaVersion":1,"values":["note"]}"#
    try db.execute(
        sql: """
        INSERT INTO learning_material_sentences (
            id, material_id, position, native_sentence, target_sentence,
            literal_translation, natural_translation, grammar_notes_json,
            key_points_json, created_at, updated_at
        ) VALUES (?, ?, ?, ?, ?, 'Literal', 'Natural', ?, ?, 1, 1)
        """,
        arguments: [id, materialID, position, "Native \(position)", "Target \(position)", notes, notes]
    )
}

private func insertMemory(
    id: String,
    entryID: String,
    spaceID: String,
    materialID: String,
    db: Database
) throws {
    try db.execute(
        sql: """
        INSERT INTO memory_candidates (
            id, space_id, entry_id, material_id, sentence_id, kind, text,
            explanation_native, example_target, example_native, difficulty,
            status, created_at, updated_at
        ) VALUES (?, ?, ?, ?, NULL, 'word', 'memory', 'note', 'target', 'native',
                  'easy', 'candidate', 1, 1)
        """,
        arguments: [id, spaceID, entryID, materialID]
    )
    try db.execute(
        sql: """
        INSERT INTO memory_items (
            id, space_id, entry_id, source_kind, source_candidate_id, kind, text,
            note, example_target, example_native, difficulty,
            review_state, review_rung, review_due_at, last_reviewed_at,
            review_count, mastered_at, created_at, soft_deleted_at
        ) VALUES (?, ?, ?, 'candidate', ?, 'wordPhrase', 'memory', 'note', 'target', 'native',
                  'easy', 'new', 0, NULL, NULL, 0, NULL, 1, NULL)
        """,
        arguments: ["\(id)-item", spaceID, entryID, id]
    )
}

private func insertPracticeCandidate(
    id: String,
    entryID: String,
    spaceID: String,
    materialID: String,
    db: Database
) throws {
    try db.execute(
        sql: """
        INSERT INTO practice_candidates (
            id, space_id, entry_id, material_id, sentence_id, kind, title,
            prompt_text, answer_text, status, created_at, updated_at
        ) VALUES (?, ?, ?, ?, NULL, 'shadowing', 'Practice', 'Prompt', 'Answer', 'candidate', 1, 1)
        """,
        arguments: [id, spaceID, entryID, materialID]
    )
}

private final class SQLTraceCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    func append(_ value: String) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    func statements() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private extension LearningContentProjectionReaderTests {
    static func normalizeSQL(_ sql: String) -> String {
        sql
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}

extension LearningContentProjectionReaderTests {
    @Test("A projection cannot read a valid prefix or a removed space")
    func inactiveLearningSpace() async throws {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { db in
            try insertSpace(id: "s", db: db)
            try insertEntry(id: "e", spaceID: "s", title: "Entry", createdAt: 1, db: db)
            try insertMaterial(id: "m", entryID: "e", spaceID: "s", isCurrent: true, db: db)
            try insertSentence(id: "sentence", materialID: "m", position: 0, db: db)
            try insertMemory(id: "memory", entryID: "e", spaceID: "s", materialID: "m", db: db)
            try insertPracticeCandidate(id: "practice", entryID: "e", spaceID: "s", materialID: "m", db: db)
            try db.execute(sql: """
            INSERT INTO practice_sessions (
                id, language_space_id, entry_id, learning_material_id, sentence_id,
                sentence_index, target_text_snapshot, target_text_hash, target_language_code,
                exercise_type, status, problem_marked, created_at, updated_at
            ) VALUES ('ps', 's', 'e', 'm', 'sentence', 0, 'Target 0', 'hash', 'en', 'shadowing', 'completed', 0, 1, 1)
            """)
        }
        let reader = LearningContentProjectionReader(database: database)
        let repository = GRDBLearningContentRepository(database: database)
        let active = try await reader.load(spaceID: "s")
        #expect(active.selectedEntry?.id == "e")
        #expect(active.practiceProgressByEntryID["e"]?.completedCount == 1)
        #expect(active.practiceReadiness["e"] == false)
        #expect(active.memoryItems.count == 1)
        #expect(try repository.practiceItems(for: "e").count == 1)
        let empty = LearningContentProjection(
            entries: [], selectedEntry: nil, memoryItems: [],
            settingsCapabilities: LearningContentProjection.defaultSettingsCapabilities,
            practiceReadiness: [:], practiceItemsByEntryID: [:], renderingsByEntryID: [:]
        )
        #expect(try await reader.load(spaceID: "s\0tail") == empty)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 2 WHERE id = 's'")
        }
        #expect(try await reader.load(spaceID: "s") == empty)
        #expect(try repository.entries(for: "s").isEmpty)
        #expect(try repository.practiceItems(for: "e").isEmpty)
        #expect(try repository.learningPracticeReadiness(for: "s").isEmpty)
        #expect(try repository.learningPracticeProgress(for: "s").isEmpty)
        #expect(try await repository.refreshedPracticeProgress(for: "s").isEmpty)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = NULL WHERE id = 's'")
        }
        #expect(try await reader.load(spaceID: "s") == active)
    }

    @Test("Candidates must match the entry, space and optional sentence in both list paths")
    func practiceCandidateScope() async throws {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { db in
            try insertSpace(id: "s", db: db)
            try insertSpace(id: "other", db: db)
            for id in ["one", "two"] {
                try insertEntry(id: id, spaceID: "s", title: id, createdAt: 1, db: db)
                try insertMaterial(id: id, entryID: id, spaceID: "s", isCurrent: true, db: db)
            }
            try insertSentence(id: "own", materialID: "one", position: 0, db: db)
            try insertSentence(id: "other-sentence", materialID: "two", position: 0, db: db)
            try insertPracticeCandidate(id: "cross", entryID: "one", spaceID: "s", materialID: "one", db: db)
            try db.execute(sql: "UPDATE practice_candidates SET sentence_id = 'other-sentence' WHERE id = 'cross'")
            try insertPracticeCandidate(id: "good", entryID: "one", spaceID: "s", materialID: "one", db: db)
            try db.execute(sql: "UPDATE practice_candidates SET sentence_id = 'own' WHERE id = 'good'")
            for id in ["linked", "unlinked", "saved", "unsaved"] {
                try insertMemory(id: id, entryID: "one", spaceID: "s", materialID: "one", db: db)
            }
            try db.execute(sql: """
            DELETE FROM memory_items WHERE source_candidate_id = 'unsaved';
            UPDATE memory_candidates SET sentence_id = 'own' WHERE id = 'linked';
            UPDATE memory_candidates SET sentence_id = 'other-sentence' WHERE id IN ('saved', 'unsaved');
            """)
            try insertPracticeCandidate(id: "foreign", entryID: "one", spaceID: "other", materialID: "one", db: db)
            try insertPracticeCandidate(id: "wrong", entryID: "one", spaceID: "s", materialID: "two", db: db)
        }
        let reader = LearningContentProjectionReader(database: database)
        let projection = try await reader.load(spaceID: "s")
        let synchronous = try GRDBLearningContentRepository(database: database).practiceItems(for: "one")
        #expect(projection.practiceItemsByEntryID["one"]?.map(\.id) == ["good"])
        #expect(synchronous.map(\.id) == ["good"])
        let memory = GRDBMemoryItemRepository(database: database)
        let visible: Set = ["linked", "unlinked"]
        #expect(try await memory.depositedEntryCandidateIDs(spaceID: "s\0suffix").isEmpty)
        #expect(Set(projection.memoryItems.map(\.id)) == visible)
        #expect(try await memory.depositedEntryCandidateIDs(spaceID: "s") == visible)
        #expect(try await memory.depositCandidate(candidateID: "unsaved", spaceID: "s") == nil)
        #expect(try await memory.depositCandidate(candidateID: "saved", spaceID: "s") == nil)
        let saved = try await memory.listMemoryItems(spaceID: "s")
        #expect(Set(saved.map(\.id)) == ["linked-item", "unlinked-item", "saved-item"])
    }
}

extension LearningContentProjectionReaderTests {
    @Test("An unavailable space never decodes its malformed rows or emits a read failure")
    func unavailableSpaceSkipsDecoding() async throws {
        let database = try AppDatabase.inMemory()
        try await database.writer.write { db in
            try insertSpace(id: "space", db: db)
            try insertEntry(id: "entry", spaceID: "space", title: "Private", createdAt: 1, db: db)
            try insertMaterial(id: "material", entryID: "entry", spaceID: "space", isCurrent: true, db: db)
            try insertSentence(id: "sentence", materialID: "material", position: 0, db: db)
            try db.execute(sql: "UPDATE learning_material_sentences SET grammar_notes_json = '{invalid'")
        }
        let logger = InMemoryDiagnosticLogger()
        let reader = LearningContentProjectionReader(database: database, diagnosticLogger: logger)
        #expect(try await reader.load(spaceID: "space\0").entries.isEmpty)
        try await database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 2")
        }
        #expect(try await reader.load(spaceID: "space").renderingsByEntryID.isEmpty)
        #expect(await logger.events().isEmpty)
    }
}
