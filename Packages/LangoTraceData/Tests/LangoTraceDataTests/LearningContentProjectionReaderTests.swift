import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Learning content projection reader")
struct LearningContentProjectionReaderTests {
    @Test("Projection loads one active space snapshot and excludes stale rows")
    func projectionLoadsActiveSnapshot() async throws {
        let database = try AppDatabase.inMemory()
        try await database.databaseQueue.write { db in
            try insertSpace(id: "space-1", db: db)
            try insertSpace(id: "space-2", db: db)
            try insertEntry(id: "entry-active", spaceID: "space-1", title: "Active", createdAt: 3, db: db)
            try insertEntry(id: "entry-deleted", spaceID: "space-1", title: "Deleted", createdAt: 2, deletedAt: 4, db: db)
            try insertEntry(id: "entry-other", spaceID: "space-2", title: "Other", createdAt: 1, db: db)
            try insertMaterial(id: "material-current", entryID: "entry-active", spaceID: "space-1", isCurrent: true, db: db)
            try insertMaterial(id: "material-old", entryID: "entry-active", spaceID: "space-1", isCurrent: false, db: db)
            try insertSentence(id: "sentence-1", materialID: "material-current", position: 1, db: db)
            try insertSentence(id: "sentence-0", materialID: "material-current", position: 0, db: db)
            try insertMemory(id: "memory-active", entryID: "entry-active", spaceID: "space-1", materialID: "material-current", db: db)
            try insertPracticeCandidate(id: "practice-active", entryID: "entry-active", spaceID: "space-1", materialID: "material-current", db: db)
            try insertMemory(id: "memory-other", entryID: "entry-other", spaceID: "space-2", materialID: "material-current", db: db)
        }

        let reader = LearningContentProjectionReader(database: database)
        let projection = try await reader.load(spaceID: "space-1")

        #expect(projection.entries.map(\.id) == ["entry-active"])
        #expect(projection.selectedEntry?.id == "entry-active")
        #expect(projection.memoryItems.map(\.id) == ["memory-active"])
        #expect(projection.practiceItemsByEntryID["entry-active"]?.map(\.id) == ["practice-active"])
        #expect(projection.practiceReadiness == ["entry-active": false])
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
