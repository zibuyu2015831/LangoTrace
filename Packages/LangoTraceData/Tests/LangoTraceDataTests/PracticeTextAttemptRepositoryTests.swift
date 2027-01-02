import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("GRDB practice text attempt repository (听写/回译作答)")
struct PracticeTextAttemptRepositoryTests {
    @Test("Migration creates practice_text_attempts table with the expected columns")
    func migrationCreatesPracticeTextAttemptsTable() async throws {
        let database = try AppDatabase.inMemory()
        let columns = try await database.databaseQueue.read { db in
            try Set(Row.fetchAll(db, sql: "PRAGMA table_info(practice_text_attempts)").compactMap { row in
                row["name"] as String?
            })
        }
        let expected: Set = [
            "id", "session_id", "language_space_id", "exercise_type", "attempt_number",
            "attempt_text", "reference_text_snapshot", "diff_difference_count",
            "diff_summary_json", "listen_count", "created_at", "soft_deleted_at",
        ]
        #expect(expected.isSubset(of: columns))
    }

    @Test("Repository creates and restores a dictation session via the generalized seam")
    func repositoryCreatesDictationSessionViaGeneralizedSeam() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: { "dictation-session-1" }
        )

        let created = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot()
        )

        #expect(created.id == "dictation-session-1")
        #expect(created.exerciseType == .dictation)
    }

    @Test("Recording text attempts assigns incrementing attempt numbers and reports the latest")
    func recordsTextAttemptsWithIncrementingAttemptNumber() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator(prefix: "attempt").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot()
        )

        let first = try await repository.recordTextAttempt(
            draft: attemptDraft(sessionID: session.id, text: "I booked the train this morning", differenceCount: 0)
        )
        let second = try await repository.recordTextAttempt(
            draft: attemptDraft(sessionID: session.id, text: "I book the train", differenceCount: 2)
        )
        let latest = try await repository.latestTextAttempt(sessionID: session.id)

        #expect(first.attemptNumber == 1)
        #expect(second.attemptNumber == 2)
        #expect(latest?.attemptNumber == 2)
        #expect(latest?.attemptText == "I book the train")
        #expect(latest?.diffDifferenceCount == 2)
    }

    @Test("Text attempts disappear when their language space is deleted")
    func hidesTextAttemptsForDeletedLanguageSpace() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database, idGenerator: SequentialIDGenerator(prefix: "attempt").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot()
        )
        let draft = attemptDraft(sessionID: session.id, text: "I booked the train this morning", differenceCount: 0)
        _ = try await repository.recordTextAttempt(draft: draft)

        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 2 WHERE id = 'space-1'")
        }

        #expect(try await repository.latestTextAttempt(sessionID: session.id) == nil)
        await #expect(throws: PracticeRepositoryError.sessionNotFound) {
            _ = try await repository.recordTextAttempt(draft: draft)
        }
    }

    @Test("Dictation completed sentences derive from a submitted attempt, not a recording")
    func dictationCompletedSentencesDeriveFromAttempt() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator(prefix: "session").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot()
        )
        _ = try await repository.recordTextAttempt(
            draft: attemptDraft(sessionID: session.id, text: "I booked the train this morning", differenceCount: 0)
        )

        let dictationDone = try await repository.completedSentenceIDs(
            materialID: "material-1",
            exerciseType: .dictation
        )
        let shadowingDone = try await repository.completedSentenceIDs(
            materialID: "material-1",
            exerciseType: .shadowing
        )

        #expect(dictationDone == ["sentence-1"])
        #expect(shadowingDone.isEmpty)
    }

    @Test("Soft-deleted attempts are excluded from latest and from completion derivation")
    func softDeletedAttemptsAreExcluded() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator(prefix: "only").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot()
        )
        let attempt = try await repository.recordTextAttempt(
            draft: attemptDraft(sessionID: session.id, text: "I booked the train this morning", differenceCount: 0)
        )
        try await database.databaseQueue.write { db in
            try db.execute(
                sql: "UPDATE practice_text_attempts SET soft_deleted_at = 1 WHERE id = ?",
                arguments: [attempt.id]
            )
        }

        let latest = try await repository.latestTextAttempt(sessionID: session.id)
        let dictationDone = try await repository.completedSentenceIDs(
            materialID: "material-1",
            exerciseType: .dictation
        )

        #expect(latest == nil)
        #expect(dictationDone.isEmpty)
    }

    @Test("Backtranslation attempts store null diff fields")
    func backtranslationAttemptStoresNullDiff() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator(prefix: "bt").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot(exerciseType: .backtranslation)
        )
        let attempt = try await repository.recordTextAttempt(
            draft: PracticeTextAttemptDraft(
                sessionID: session.id,
                languageSpaceID: "space-1",
                exerciseType: .backtranslation,
                attemptText: "I booked it",
                referenceTextSnapshot: "I booked the train this morning.",
                diffDifferenceCount: nil,
                diffSummaryJSON: nil,
                listenCount: 0
            )
        )

        #expect(attempt.diffDifferenceCount == nil)
        #expect(attempt.diffSummaryJSON == nil)
    }

    @Test("Backtranslation diff columns are forced NULL by the repository even if a draft carries them")
    func backtranslationRepositoryForcesNullDiffEvenWhenDraftCarriesIt() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator(prefix: "bt").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot(exerciseType: .backtranslation)
        )

        // A misbehaving caller passes non-nil diff fields and a listen count;
        // "回译不判对错" is a North-Star boundary, so the repository (the sole
        // write path) must neutralize them regardless of the caller.
        let attempt = try await repository.recordTextAttempt(
            draft: PracticeTextAttemptDraft(
                sessionID: session.id,
                languageSpaceID: "space-1",
                exerciseType: .backtranslation,
                attemptText: "I booked it",
                referenceTextSnapshot: "I booked the train this morning.",
                diffDifferenceCount: 5,
                diffSummaryJSON: "{\"differenceCount\":5,\"segments\":[]}",
                listenCount: 3
            )
        )

        #expect(attempt.diffDifferenceCount == nil)
        #expect(attempt.diffSummaryJSON == nil)
        #expect(attempt.listenCount == 0)

        // Extract Sendable values inside the read closure; GRDB's `Row` is not
        // Sendable and must not cross the async boundary.
        let stored = try await database.databaseQueue.read { db -> (Int?, String?, Int?) in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT diff_difference_count, diff_summary_json, listen_count FROM practice_text_attempts WHERE id = ?",
                arguments: [attempt.id]
            ) else {
                return (nil, nil, nil)
            }
            return (row["diff_difference_count"], row["diff_summary_json"], row["listen_count"])
        }
        #expect(stored.0 == nil)
        #expect(stored.1 == nil)
        #expect(stored.2 == 0)
    }

    @Test("Backtranslation completed sentences derive from an attempt and stay isolated from other modes")
    func backtranslationCompletedSentencesAreIsolatedByMode() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator(prefix: "session").next
        )
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1",
            snapshot: dictationSnapshot(exerciseType: .backtranslation)
        )
        _ = try await repository.recordTextAttempt(
            draft: PracticeTextAttemptDraft(
                sessionID: session.id,
                languageSpaceID: "space-1",
                exerciseType: .backtranslation,
                attemptText: "I booked it",
                referenceTextSnapshot: "I booked the train this morning.",
                diffDifferenceCount: nil,
                diffSummaryJSON: nil,
                listenCount: 0
            )
        )

        let backtranslationDone = try await repository.completedSentenceIDs(
            materialID: "material-1",
            exerciseType: .backtranslation
        )
        let shadowingDone = try await repository.completedSentenceIDs(
            materialID: "material-1",
            exerciseType: .shadowing
        )
        let dictationDone = try await repository.completedSentenceIDs(
            materialID: "material-1",
            exerciseType: .dictation
        )

        #expect(backtranslationDone == ["sentence-1"])
        #expect(shadowingDone.isEmpty)
        #expect(dictationDone.isEmpty)
    }

    @Test("Reanalysis preserves prior attempts for the same sentence, never for a replacement")
    func resumesAfterReanalysis() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(database: database)
        let content = GRDBLearningContentRepository(database: database)
        var snapshot = dictationSnapshot()
        let original = try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
        let attempt = try await repository.recordTextAttempt(
            draft: attemptDraft(sessionID: original.id, text: "Train", differenceCount: 1)
        )

        for _ in 0 ..< 2 {
            let analysis = replacementAnalysis(target: snapshot.targetTextSnapshot)
            _ = try content.replaceAnalysis(analysis, materialID: "material-1")
            snapshot.sentenceID = "material-1-new"
            let completed = try await repository.completedSentenceIDs(materialID: "material-1", exerciseType: .dictation)
            #expect(completed == ["material-1-new"])
            let resumed = try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
            #expect(resumed.id == original.id)
            #expect(resumed.snapshot.sentenceID == snapshot.sentenceID)
            #expect(try await repository.latestTextAttempt(sessionID: resumed.id)?.id == attempt.id)
        }

        _ = try content.replaceAnalysis(replacementAnalysis(target: "A different sentence."), materialID: "material-1")
        #expect(try await repository.completedSentenceIDs(materialID: "material-1", exerciseType: .dictation).isEmpty)
        await #expect(throws: PracticeRepositoryError.sessionNotFound) {
            _ = try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
        }
        snapshot.targetTextSnapshot = "A different sentence."
        snapshot.targetTextHash = "changed"
        let fresh = try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
        #expect(fresh.id != original.id)
        #expect(try await repository.latestTextAttempt(sessionID: fresh.id) == nil)
        #expect(try await repository.latestTextAttempt(sessionID: original.id)?.id == attempt.id)
    }

    @Test("A draft cannot put a dictation answer in another exercise or language space")
    func refusesMismatchedAttempts() async throws {
        let database = try await makeSeededDatabase()
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces (id, native_language_code, target_language_code, level,
                display_name, display_name_normalized, created_at, updated_at)
            VALUES ('other', 'zh-Hans', 'fr', 'b1', 'French', 'french', 1, 1)
            """)
        }
        let repository = GRDBPracticeRepository(database: database)
        let session = try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: dictationSnapshot())
        var draft = attemptDraft(sessionID: session.id, text: "Answer", differenceCount: 0)
        draft.languageSpaceID = "other"
        await #expect(throws: PracticeRepositoryError.sessionNotFound) {
            _ = try await repository.recordTextAttempt(draft: draft)
        }
        draft.languageSpaceID = "space-1"
        draft.exerciseType = .backtranslation
        await #expect(throws: PracticeRepositoryError.sessionNotFound) {
            _ = try await repository.recordTextAttempt(draft: draft)
        }
        #expect(try await repository.latestTextAttempt(sessionID: session.id) == nil)
    }

    @Test("Recording an attempt for a missing session fails without writing a row")
    func recordingAttemptForMissingSessionFails() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(database: database)

        await #expect(throws: (any Error).self) {
            _ = try await repository.recordTextAttempt(
                draft: attemptDraft(sessionID: "missing-session", text: "x", differenceCount: 0)
            )
        }
        let count = try await database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM practice_text_attempts") ?? 0
        }
        #expect(count == 0)
    }
}

private func makeSeededDatabase() async throws -> AppDatabase {
    let database = try AppDatabase.inMemory()
    try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
    try await database.databaseQueue.write { db in
        try db.execute(
            sql: """
            INSERT INTO learning_material_sentences (
                id, material_id, position, native_sentence, target_sentence,
                literal_translation, natural_translation, grammar_notes_json,
                key_points_json, created_at, updated_at
            ) VALUES (
                'sentence-1', 'material-1', 0, '我今天早上订了火车票。',
                'I booked the train this morning.', 'I booked the train this morning.',
                '我今天早上订了火车票。', '{"schemaVersion":1,"values":[]}', '{"schemaVersion":1,"values":[]}', 1, 1
            )
            """
        )
    }
    return database
}

private func dictationSnapshot(exerciseType: PracticeExerciseType = .dictation) -> PracticeSentenceSnapshot {
    PracticeSentenceSnapshot(
        entryID: "entry-1",
        learningMaterialID: "material-1",
        sentenceID: "sentence-1",
        sentenceIndex: 0,
        targetTextSnapshot: "I booked the train this morning.",
        targetTextHash: "target-hash-1",
        targetLanguageCode: "en",
        translationSnapshot: "我今天早上订了火车票。",
        noteSnapshot: nil,
        sourceEntryBodyHash: "source-hash",
        materialAnalysisSourceHash: "analysis-hash",
        exerciseType: exerciseType,
        capturedAt: Date(timeIntervalSince1970: 100)
    )
}

private func attemptDraft(sessionID: String, text: String, differenceCount: Int) -> PracticeTextAttemptDraft {
    PracticeTextAttemptDraft(
        sessionID: sessionID,
        languageSpaceID: "space-1",
        exerciseType: .dictation,
        attemptText: text,
        referenceTextSnapshot: "I booked the train this morning.",
        diffDifferenceCount: differenceCount,
        diffSummaryJSON: "{\"differenceCount\":\(differenceCount),\"segments\":[]}",
        listenCount: 1
    )
}

private final class SequentialIDGenerator: @unchecked Sendable {
    private let prefix: String
    private var counter = 0
    private let lock = NSLock()

    init(prefix: String) {
        self.prefix = prefix
    }

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        counter += 1
        return "\(prefix)-\(counter)"
    }
}

private func replacementAnalysis(target: String) -> LearningMaterialAnalysisResult {
    LearningMaterialAnalysisResult(
        materialID: "material-1",
        analysis: LearningMaterialAnalysis(
            status: .fresh,
            sourceTextHash: "",
            sentences: [
                LearningSentenceAnalysis(
                    id: "new", nativeSentence: "题面", targetSentence: target,
                    literalTranslation: target, naturalTranslation: target,
                    grammarNotes: [], keyPoints: [], position: 0
                ),
            ],
            memoryCandidates: [],
            practiceCandidates: []
        )
    )
}

extension PracticeTextAttemptRepositoryTests {
    @Test("A truncated text attempt must not advance progress or replace the latest answer",
          arguments: [PracticeExerciseType.dictation, .backtranslation])
    func evidenceIntegrity(mode: PracticeExerciseType) async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(database: database)
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1", snapshot: dictationSnapshot(exerciseType: mode)
        )
        let original = "前\r\nCafe\u{301} 🧑🏽‍💻\\0"
        var draft = attemptDraft(sessionID: session.id, text: original, differenceCount: 2)
        draft.exerciseType = mode
        var invalid = draft
        invalid.attemptText += "\0after"
        await #expect(throws: StorageTextError.embeddedNUL) { try await repository.recordTextAttempt(draft: invalid) }
        #expect(try await repository.latestTextAttempt(sessionID: session.id) == nil)
        #expect(try await repository.completedSentenceIDs(materialID: "material-1", exerciseType: mode).isEmpty)
        let first = try await repository.recordTextAttempt(draft: draft)
        #expect(first.attemptNumber == 1 && first.attemptText.utf8.elementsEqual(original.utf8))
        invalid = draft
        invalid.referenceTextSnapshot += "\0after"
        await #expect(throws: StorageTextError.embeddedNUL) { try await repository.recordTextAttempt(draft: invalid) }
        invalid = draft
        invalid.diffSummaryJSON = "a\0after"
        if mode == .dictation {
            await #expect(throws: StorageTextError.embeddedNUL) {
                try await repository.recordTextAttempt(draft: invalid)
            }
        } else {
            draft = invalid
        }
        #expect(try await repository.latestTextAttempt(sessionID: session.id) == first)
        let next = try await repository.recordTextAttempt(draft: draft)
        #expect(next.attemptNumber == 2)
        if mode == .backtranslation { #expect(next.diffSummaryJSON == nil && next.listenCount == 0) }
    }

    @Test("Malformed practice keys cannot access or update the matching prefix")
    func keyIntegrity() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(database: database)
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1", snapshot: dictationSnapshot()
        )
        let draft = attemptDraft(sessionID: session.id, text: "valid", differenceCount: 0)
        _ = try await repository.recordTextAttempt(draft: draft)
        let invalid = session.id + "\0after"
        #expect(try await repository.latestTextAttempt(sessionID: invalid) == nil)
        #expect(try await repository.session(id: invalid) == nil)
        let completed = try await repository.completedSentenceIDs(
            materialID: "material-1\0after", exerciseType: .dictation
        )
        #expect(completed.isEmpty)
        let projection = GRDBLearningContentRepository(database: database)
        #expect(try projection.learningPracticeProgress(for: "space-1\0after").isEmpty)
        #expect(try projection.learningPracticeReadiness(for: "space-1\0after").isEmpty)
        for key in [\PracticeTextAttemptDraft.sessionID, \.languageSpaceID] {
            var changed = draft
            changed[keyPath: key] += "\0after"
            await #expect(throws: PracticeRepositoryError.sessionNotFound) {
                try await repository.recordTextAttempt(draft: changed)
            }
        }
        #expect(try await repository.latestTextAttempt(sessionID: session.id)?.attemptNumber == 1)
    }

    @Test("Invalid snapshot fields must be rejected before creation or restoration")
    func snapshotIntegrity() async throws {
        let database = try await makeSeededDatabase()
        let repository = GRDBPracticeRepository(database: database)
        let optionalFields = [
            \PracticeSentenceSnapshot.translationSnapshot, \.noteSnapshot,
            \.sourceEntryBodyHash, \.materialAnalysisSourceHash,
        ]
        for field in optionalFields {
            var snapshot = dictationSnapshot()
            snapshot[keyPath: field] = "text\0after"
            await #expect(throws: StorageTextError.embeddedNUL) {
                try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
            }
        }
        for field in [\PracticeSentenceSnapshot.targetTextSnapshot, \.targetTextHash, \.targetLanguageCode] {
            var snapshot = dictationSnapshot()
            snapshot[keyPath: field] += "\0after"
            await #expect(throws: StorageTextError.embeddedNUL) {
                try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
            }
        }
        for field in [\PracticeSentenceSnapshot.entryID, \.learningMaterialID] {
            var snapshot = dictationSnapshot()
            snapshot[keyPath: field] += "\0after"
            await #expect(throws: PracticeRepositoryError.sessionNotFound) {
                try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
            }
        }
        await #expect(throws: PracticeRepositoryError.sessionNotFound) {
            try await repository.createOrRestoreSession(
                languageSpaceID: "space-1\0after", snapshot: dictationSnapshot()
            )
        }
        let count = try await database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM practice_sessions")
        }
        #expect(count == 0)
        let session = try await repository.createOrRestoreSession(
            languageSpaceID: "space-1", snapshot: dictationSnapshot()
        )
        var changed = dictationSnapshot()
        changed.targetTextSnapshot += "\0after"
        await #expect(throws: StorageTextError.embeddedNUL) {
            try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: changed)
        }
        changed = dictationSnapshot()
        changed.sentenceID = "sentence-1\0after"
        await #expect(throws: PracticeRepositoryError.sessionNotFound) {
            try await repository.createOrRestoreSession(languageSpaceID: "space-1", snapshot: changed)
        }
        #expect(try await repository.session(id: session.id) == session)
    }
}

extension PracticeTextAttemptRepositoryTests {
    @Test("Invalid generated IDs never create truncated evidence")
    func generatedKeyIntegrity() async throws {
        let database = try await makeSeededDatabase()
        let invalid = GRDBPracticeRepository(database: database, idGenerator: { "prefix\0suffix" })
        await #expect(throws: StorageTextError.embeddedNUL) {
            try await invalid.createOrRestoreSession(languageSpaceID: "space-1", snapshot: dictationSnapshot())
        }
        let valid = GRDBPracticeRepository(database: database)
        #expect(try await valid.session(id: "prefix") == nil)
        let session = try await valid.createOrRestoreSession(languageSpaceID: "space-1", snapshot: dictationSnapshot())
        let draft = attemptDraft(sessionID: session.id, text: "value", differenceCount: 0)
        await #expect(throws: StorageTextError.embeddedNUL) { try await invalid.recordTextAttempt(draft: draft) }
        #expect(try await valid.latestTextAttempt(sessionID: session.id) == nil)
    }
}
