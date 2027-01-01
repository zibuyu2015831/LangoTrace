import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("GRDB practice readiness query")
struct GRDBPracticeReadinessTests {
    @Test("Entry with current material but no practice session returns false")
    func noSessionReturnsFalse() throws {
        let (_, repo) = try makeRepositoryWithEntryAndMaterial()
        let readiness = try repo.learningPracticeReadiness(for: "space-1")
        #expect(readiness == ["entry-1": false])
    }

    @Test("Entry with in-progress session (no completed recording) returns false")
    func inProgressSessionReturnsFalse() throws {
        let (database, repo) = try makeRepositoryWithEntryAndMaterial()
        try database.databaseQueue.write { db in
            try insertPracticeSession(id: "session-1", entryID: "entry-1", db: db)
        }
        let readiness = try repo.learningPracticeReadiness(for: "space-1")
        #expect(readiness == ["entry-1": false])
    }

    enum RecordingCase: CaseIterable, Sendable {
        case current, invalidatedMedia, deletedSession, wrongMode, wrongSpace, replacedSentence, previousMaterial
    }

    @Test("Only current shadowing completions count in both timeline readers", arguments: RecordingCase.allCases)
    func currentRecordingReadiness(scenario: RecordingCase) async throws {
        let (database, repo) = try makeRepositoryWithEntryAndMaterial()
        try await database.databaseQueue.write { db in
            try insertPracticeSession(id: "session-1", entryID: "entry-1", db: db)
            try insertMediaArtifact(id: "artifact-1", db: db)
            try insertPracticeRecording(id: "recording-1", sessionID: "session-1", artifactID: "artifact-1", db: db)
            try db.execute(
                sql: "UPDATE practice_sessions SET completed_recording_id = 'recording-1', status = 'completed', completed_at = 20"
            )
            switch scenario {
            case .current:
                try db.execute(sql: "UPDATE practice_sessions SET sentence_id = 'sentence-0'")
            case .invalidatedMedia:
                try db.execute(sql: "UPDATE media_artifacts SET invalidated_at = 21")
            case .deletedSession:
                try db.execute(sql: "UPDATE practice_sessions SET soft_deleted_at = 22")
            case .wrongSpace:
                try insertLanguageSpace(id: "space-2", db: db)
                try db.execute(sql: "UPDATE practice_sessions SET language_space_id = 'space-2'")
            case .wrongMode:
                try db.execute(sql: "UPDATE practice_sessions SET exercise_type = 'dictation'")
            case .replacedSentence:
                try db.execute(sql: "UPDATE practice_sessions SET target_text_snapshot = 'Replaced'")
            case .previousMaterial:
                try db.execute(sql: "UPDATE learning_materials SET is_current = 0")
                try insertLearningMaterial(id: "replacement", entryID: "entry-1", db: db)
            }
        }

        let expected = ["entry-1": scenario == .current || scenario == .invalidatedMedia]
        #expect(try repo.learningPracticeReadiness(for: "space-1") == expected)
        let projection = try await LearningContentProjectionReader(database: database).load(spaceID: "space-1")
        #expect(projection.practiceReadiness == expected)
    }

    @Test("Practice progress aggregates completed and problem sentences across exercise sessions")
    func practiceProgressAggregatesCompletedAndProblems() throws {
        let (database, repo) = try makeRepositoryWithEntryAndMaterial()
        try database.databaseQueue.write { db in
            try insertPracticeSession(id: "session-completed", entryID: "entry-1", db: db)
            try db.execute(sql: "UPDATE practice_sessions SET status = 'completed' WHERE id = 'session-completed'")
            try insertPracticeSession(id: "session-problem", entryID: "entry-1", db: db)
            try db.execute(sql: "UPDATE practice_sessions SET sentence_index = 1, problem_marked = 1 WHERE id = 'session-problem'")
            try insertPracticeSession(id: "session-duplicate", entryID: "entry-1", db: db)
            try db.execute(sql: "UPDATE practice_sessions SET sentence_index = 1, status = 'completed' WHERE id = 'session-duplicate'")
            try insertPracticeSession(id: "session-deleted", entryID: "entry-1", db: db)
            try db.execute(sql: "UPDATE practice_sessions SET sentence_index = 2, status = 'completed', soft_deleted_at = 20 WHERE id = 'session-deleted'")
        }

        #expect(try repo.learningPracticeProgress(for: "space-1") == [
            "entry-1": PracticeProgress(completedCount: 2, problemCount: 1),
        ])
    }

    @Test("Stale sentence positions and replaced targets cannot inflate current progress")
    func staleProgressIsIgnored() throws {
        let (database, repo) = try makeRepositoryWithEntryAndMaterial()
        try database.databaseQueue.write { db in
            try insertPracticeSession(id: "removed", entryID: "entry-1", db: db)
            try insertPracticeSession(id: "replaced", entryID: "entry-1", db: db)
            try db.execute(sql: "UPDATE practice_sessions SET status = 'completed', problem_marked = 1")
            try db.execute(sql: "UPDATE practice_sessions SET sentence_index = 3 WHERE id = 'removed'")
            try db.execute(sql: "UPDATE practice_sessions SET target_text_snapshot = 'old' WHERE id = 'replaced'")
        }
        #expect(try repo.learningPracticeProgress(for: "space-1").isEmpty)
    }

    @Test("Ready recordings and live attempts count once, excluding deleted differences")
    func attemptsAndRecordingsCountOnce() throws {
        let (database, repo) = try makeRepositoryWithEntryAndMaterial()
        try database.databaseQueue.write { db in
            try insertPracticeSession(id: "session-1", entryID: "entry-1", db: db)
            try insertMediaArtifact(id: "artifact-1", db: db)
            try insertPracticeRecording(id: "recording-1", sessionID: "session-1", artifactID: "artifact-1", db: db)
            for mode in ["dictation", "backtranslation"] {
                try insertPracticeSession(id: mode, entryID: "entry-1", db: db)
                try db.execute(
                    sql: "UPDATE practice_sessions SET sentence_index = ?, exercise_type = ? WHERE id = ?",
                    arguments: [mode == "dictation" ? 0 : 1, mode, mode]
                )
            }
            try db.execute(sql: """
            INSERT INTO practice_text_attempts (
                id, session_id, language_space_id, exercise_type, attempt_number, attempt_text,
                reference_text_snapshot, diff_difference_count, created_at, soft_deleted_at
            ) VALUES
                ('a', 'dictation', 'space-1', 'dictation', 1, 'A', 'B', 1, 1, NULL),
                ('b', 'backtranslation', 'space-1', 'backtranslation', 1, 'A', 'B', NULL, 1, NULL)
            """)
        }
        let bridge = GRDBLearningContentRepositoryBridge(repository: repo)
        #expect(bridge.learningPracticeProgress(for: "space-1")["entry-1"] == PracticeProgress(completedCount: 2, problemCount: 1))
        try database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE practice_text_attempts SET soft_deleted_at = 3 WHERE id = 'a'")
        }
        #expect(try repo.learningPracticeProgress(for: "space-1")["entry-1"] == PracticeProgress(completedCount: 2))
        try database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE practice_recordings SET invalidated_at = 4")
        }
        #expect(try repo.learningPracticeProgress(for: "space-1")["entry-1"] == PracticeProgress(completedCount: 1))
        #expect(try repo.learningPracticeProgress(for: "other").isEmpty)
    }

    @Test("Entry without a current learning material is absent from readiness dict")
    func entryWithoutMaterialIsAbsent() throws {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.write { db in
            try insertLanguageSpace(id: "space-1", db: db)
            try insertEntry(id: "entry-1", spaceID: "space-1", db: db)
        }
        let repo = GRDBLearningContentRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: { "id-1" }
        )
        let readiness = try repo.learningPracticeReadiness(for: "space-1")
        #expect(readiness.isEmpty)
    }
}

// MARK: - Fixtures

private func makeRepositoryWithEntryAndMaterial() throws -> (AppDatabase, GRDBLearningContentRepository) {
    let database = try AppDatabase.inMemory()
    try database.databaseQueue.write { db in
        try insertLanguageSpace(id: "space-1", db: db)
        try insertEntry(id: "entry-1", spaceID: "space-1", db: db)
        try insertLearningMaterial(id: "material-1", entryID: "entry-1", db: db)
        for position in 0 ... 2 {
            try db.execute(
                sql: """
                INSERT INTO learning_material_sentences (
                    id, material_id, position, native_sentence, target_sentence, literal_translation,
                    natural_translation, grammar_notes_json, key_points_json, created_at, updated_at
                ) VALUES (?, 'material-1', ?, 'Native', 'I went to a cafe today.', '', '', '{"schemaVersion":1,"values":[]}', '{}', 1, 1)
                """,
                arguments: ["sentence-\(position)", position]
            )
        }
    }
    let repo = GRDBLearningContentRepository(
        database: database,
        clock: { Date(timeIntervalSince1970: 100) },
        idGenerator: { "id-1" }
    )
    return (database, repo)
}

private func insertLanguageSpace(id: String, db: Database) throws {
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

private func insertEntry(id: String, spaceID: String, db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO entries (
            id, space_id, title, body, source, scene, created_at, updated_at, deleted_at
        ) VALUES (?, ?, 'Title', 'Body', 'typedText', '生活记录', 1, 1, NULL)
        """,
        arguments: [id, spaceID]
    )
}

private func insertLearningMaterial(id: String, entryID: String, db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO learning_materials (
            id, entry_id, space_id, input_kind, prompt_mode, learning_text,
            original_generated_text, source_entry_body_hash, analysis_source_hash,
            analysis_status, prompt_id, prompt_version, provider_profile_id,
            provider_endpoint_id, provider_preset_id, model_name, is_current,
            created_at, updated_at, deleted_at
        ) VALUES (
            ?, ?, 'space-1', 'nativeRecord', 'automaticLearningMaterial',
            'I went to a cafe today.', 'I went to a cafe today.',
            'source-hash', 'analysis-hash', 'fresh',
            'prompt', '1', 'profile-1', 'endpoint-1', 'openai',
            'gpt-4o-mini', 1, 1, 1, NULL
        )
        """,
        arguments: [id, entryID]
    )
}

private func insertPracticeSession(id: String, entryID: String, db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO practice_sessions (
            id, language_space_id, entry_id, learning_material_id, sentence_id,
            sentence_index, target_text_snapshot, translation_snapshot, note_snapshot,
            target_text_hash, target_language_code, source_entry_body_hash,
            material_analysis_source_hash, exercise_type, status, problem_marked,
            completed_recording_id, completed_at, created_at, updated_at, soft_deleted_at
        ) VALUES (
            ?, 'space-1', ?, 'material-1', NULL,
            0, 'I went to a cafe today.', NULL, NULL,
            'text-hash', 'en', NULL,
            NULL, 'shadowing', 'inProgress', 0,
            NULL, NULL, 10, 10, NULL
        )
        """,
        arguments: [id, entryID]
    )
}

private func insertMediaArtifact(id: String, db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO media_artifacts (
            id, language_space_id, owner_type, owner_id, owner_sub_id,
            artifact_type, derivation_kind, derivation_key_hash,
            relative_file_path, mime_type, byte_size, duration_seconds,
            content_hash, created_at, last_accessed_at, invalidated_at,
            delete_after, backup_policy, sync_policy, export_policy
        ) VALUES (
            ?, 'space-1', 'practiceSession', 'session-1', NULL,
            'shadowingRecording', 'practiceRecording', 'derivation-hash-1',
            'practice/recording-1.m4a', 'audio/m4a', 256, 1.5,
            'content-hash-1', 1, 1, NULL,
            NULL, 'excludedFromSystemBackup', 'localOnly', 'excludedByDefault'
        )
        """,
        arguments: [id]
    )
}

private func insertPracticeRecording(id: String, sessionID: String, artifactID: String, db: Database) throws {
    try db.execute(
        sql: """
        INSERT INTO practice_recordings (
            id, session_id, language_space_id, media_artifact_id, attempt_number,
            status, duration_seconds, byte_size, content_hash, created_at,
            ready_at, invalidated_at
        ) VALUES (?, ?, 'space-1', ?, 1, 'ready', 1.5, 256, 'content-hash-1', 10, 11, NULL)
        """,
        arguments: [id, sessionID, artifactID]
    )
}
