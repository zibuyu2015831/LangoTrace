import Foundation
import GRDB
import LangoTraceCore

public struct GRDBPracticeRepository: PracticeRepository, @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    private let recordingRecovery: PracticeRecordingRecovery?
    private let diagnosticLogger: any DiagnosticLogging
    private let clock: @Sendable () -> Date
    private let idGenerator: @Sendable () -> String

    public init(
        database: AppDatabase,
        recordingRecovery: PracticeRecordingRecovery? = nil,
        diagnosticLogger: any DiagnosticLogging = DisabledDiagnosticLogger(),
        clock: @escaping @Sendable () -> Date = Date.init,
        idGenerator: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        databaseQueue = database.databaseQueue
        self.recordingRecovery = recordingRecovery
        self.diagnosticLogger = diagnosticLogger
        self.clock = clock
        self.idGenerator = idGenerator
    }

    public func createOrRestoreSession(
        languageSpaceID: String,
        snapshot: PracticeSentenceSnapshot
    ) async throws -> PracticeSession {
        try validateSessionInput(languageSpaceID: languageSpaceID, snapshot: snapshot)
        typealias Opened = (session: PracticeSession, pending: [PracticeRecordingRecovery.Candidate])
        let opened = try await databaseQueue.write { db -> Opened in
            let sentenceID = try currentSentenceID(for: snapshot, spaceID: languageSpaceID, db: db)
            if let existing = try restoreSession(
                for: snapshot, spaceID: languageSpaceID, sentenceID: sentenceID, db: db
            ) {
                let session = try practiceSession(from: existing, db: db)
                let pending = try recordingRecovery?.candidates(for: session.id, in: db) ?? []
                return (session, pending)
            }

            let id = idGenerator()
            try StorageText.requireBindable(id)
            let now = clock()
            try db.execute(
                sql: """
                INSERT INTO practice_sessions (
                    id, language_space_id, entry_id, learning_material_id, sentence_id,
                    sentence_index, target_text_snapshot, translation_snapshot, note_snapshot,
                    target_text_hash, target_language_code, source_entry_body_hash,
                    material_analysis_source_hash, exercise_type, status, problem_marked,
                    completed_recording_id, completed_at, created_at, updated_at, soft_deleted_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?, NULL)
                """,
                arguments: [
                    id,
                    languageSpaceID,
                    snapshot.entryID,
                    snapshot.learningMaterialID,
                    sentenceID,
                    snapshot.sentenceIndex,
                    snapshot.targetTextSnapshot,
                    snapshot.translationSnapshot,
                    snapshot.noteSnapshot,
                    snapshot.targetTextHash,
                    snapshot.targetLanguageCode,
                    snapshot.sourceEntryBodyHash,
                    snapshot.materialAnalysisSourceHash,
                    snapshot.exerciseType.rawValue,
                    PracticeSessionStatus.inProgress.rawValue,
                    false,
                    now.timeIntervalSince1970,
                    now.timeIntervalSince1970,
                ]
            )
            guard let inserted = try session(id: id, db: db) else {
                throw PracticeRepositoryError.sessionNotFound
            }
            return try (practiceSession(from: inserted, db: db), [])
        }
        guard let recordingRecovery, !opened.pending.isEmpty else { return opened.session }
        try await recordingRecovery.recover(
            opened.pending, sessionID: opened.session.id, writer: databaseQueue, now: clock()
        )
        guard let refreshed = try await session(id: opened.session.id) else {
            throw PracticeRepositoryError.sessionNotFound
        }
        return refreshed
    }

    public func session(id: String) async throws -> PracticeSession? {
        guard StorageText.isBindable(id) else { return nil }
        return try await databaseQueue.read { db in
            guard let row = try session(id: id, db: db) else {
                return nil
            }
            return try practiceSession(from: row, db: db)
        }
    }

    /// The unique index covers every attempt, including pending and invalidated
    /// ones. A concurrent writer can still win the reservation after this read.
    public func nextRecordingAttemptNumber(sessionID: String) async throws -> Int {
        guard StorageText.isBindable(sessionID) else { throw PracticeRepositoryError.sessionNotFound }
        return try await databaseQueue.read { db in
            guard let last = try Int.fetchOne(
                db,
                sql: """
                SELECT COALESCE((
                    SELECT MAX(attempt_number) FROM practice_recordings WHERE session_id = s.id
                ), 0)
                FROM practice_sessions s
                JOIN language_spaces space ON space.id = s.language_space_id AND space.deleted_at IS NULL
                WHERE s.id = ? AND s.soft_deleted_at IS NULL
                """,
                arguments: [sessionID]
            ) else { throw PracticeRepositoryError.sessionNotFound }
            guard last < Int.max else { throw MediaArtifactRepositoryError.commitFailed }
            return last + 1
        }
    }

    public func completeSession(id: String, recordingID: String) async throws -> PracticeSession {
        guard StorageText.isBindable(id, recordingID) else { throw PracticeRepositoryError.recordingNotReady }
        return try await databaseQueue.write { db in
            guard try readyRecordingExists(sessionID: id, recordingID: recordingID, db: db) else {
                throw PracticeRepositoryError.recordingNotReady
            }
            let now = clock()
            try db.execute(
                sql: """
                UPDATE practice_sessions
                SET status = ?,
                    completed_recording_id = COALESCE(completed_recording_id, ?),
                    completed_at = COALESCE(completed_at, ?),
                    updated_at = ?
                WHERE id = ? AND soft_deleted_at IS NULL
                """,
                arguments: [
                    PracticeSessionStatus.completed.rawValue,
                    recordingID,
                    now.timeIntervalSince1970,
                    now.timeIntervalSince1970,
                    id,
                ]
            )
            guard let row = try session(id: id, db: db) else {
                throw PracticeRepositoryError.sessionNotFound
            }
            return try practiceSession(from: row, db: db)
        }
    }

    public func readyRecordingArtifact(sessionID: String, recordingID: String) async throws -> MediaArtifact? {
        guard StorageText.isBindable(sessionID, recordingID) else { return nil }
        return try await databaseQueue.read { db -> MediaArtifact? in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                SELECT m.* \(Self.readyRecordingScope) AND r.id = ?
                LIMIT 1
                """,
                arguments: [sessionID, recordingID]
            ) else {
                return nil
            }
            return mediaArtifact(from: row)
        }
    }

    public func completedSentenceIDs(
        materialID: String,
        exerciseType: PracticeExerciseType
    ) async throws -> Set<String> {
        try await databaseQueue.read { db in
            try PracticeProgressQuery.completedSentenceIDs(db: db, materialID: materialID, exerciseType: exerciseType)
        }
    }

    public func recordTextAttempt(draft: PracticeTextAttemptDraft) async throws -> PracticeTextAttempt {
        guard StorageText.isBindable(draft.sessionID, draft.languageSpaceID) else {
            throw PracticeRepositoryError.sessionNotFound
        }
        return try await databaseQueue.write { db in
            guard try Int.fetchOne(
                db,
                sql: """
                SELECT 1 FROM practice_sessions
                JOIN language_spaces space ON space.id = practice_sessions.language_space_id
                  AND space.deleted_at IS NULL
                WHERE practice_sessions.id = ? AND practice_sessions.language_space_id = ?
                  AND practice_sessions.exercise_type = ?
                  AND practice_sessions.exercise_type IN ('dictation', 'backtranslation')
                  AND practice_sessions.soft_deleted_at IS NULL
                """,
                arguments: [draft.sessionID, draft.languageSpaceID, draft.exerciseType.rawValue]
            ) == 1 else {
                throw PracticeRepositoryError.sessionNotFound
            }

            // Repository-level invariant (E5-D3): backtranslation never judges
            // right/wrong (North-Star product boundary), and has no listen step.
            // `recordTextAttempt` is the sole write path for practice_text_attempts,
            // so neutralize diff/listen fields here regardless of caller intent
            // rather than relying on a caller convention.
            let isBacktranslation = draft.exerciseType == .backtranslation
            let diffDifferenceCount = isBacktranslation ? nil : draft.diffDifferenceCount
            let diffSummaryJSON = isBacktranslation ? nil : draft.diffSummaryJSON
            let listenCount = isBacktranslation ? 0 : draft.listenCount
            try StorageText.requireBindable(draft.attemptText, draft.referenceTextSnapshot, diffSummaryJSON)

            let nextAttemptNumber = try (Int.fetchOne(
                db,
                sql: "SELECT MAX(attempt_number) FROM practice_text_attempts WHERE session_id = ?",
                arguments: [draft.sessionID]
            ) ?? 0) + 1
            let id = idGenerator()
            try StorageText.requireBindable(id)
            let now = clock()

            try db.execute(
                sql: """
                INSERT INTO practice_text_attempts (
                    id, session_id, language_space_id, exercise_type, attempt_number,
                    attempt_text, reference_text_snapshot, diff_difference_count,
                    diff_summary_json, listen_count, created_at, soft_deleted_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
                """,
                arguments: [
                    id,
                    draft.sessionID,
                    draft.languageSpaceID,
                    draft.exerciseType.rawValue,
                    nextAttemptNumber,
                    draft.attemptText,
                    draft.referenceTextSnapshot,
                    diffDifferenceCount,
                    diffSummaryJSON,
                    listenCount,
                    now.timeIntervalSince1970,
                ]
            )
            guard let row = try textAttempt(id: id, db: db) else {
                throw PracticeRepositoryError.sessionNotFound
            }
            return textAttempt(from: row)
        }
    }

    public func latestTextAttempt(sessionID: String) async throws -> PracticeTextAttempt? {
        guard StorageText.isBindable(sessionID) else { return nil }
        return try await databaseQueue.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                SELECT practice_text_attempts.* FROM practice_text_attempts
                JOIN practice_sessions session ON session.id = practice_text_attempts.session_id
                  AND session.language_space_id = practice_text_attempts.language_space_id
                  AND session.soft_deleted_at IS NULL
                JOIN language_spaces space ON space.id = session.language_space_id
                  AND space.deleted_at IS NULL
                WHERE practice_text_attempts.session_id = ?
                  AND practice_text_attempts.soft_deleted_at IS NULL
                ORDER BY attempt_number DESC
                LIMIT 1
                """,
                arguments: [sessionID]
            ) else {
                return nil
            }
            return textAttempt(from: row)
        }
    }
}

public enum PracticeRepositoryError: Error, Equatable, Sendable {
    case sessionNotFound
    case recordingNotReady
}

private extension GRDBPracticeRepository {
    func validateSessionInput(languageSpaceID: String, snapshot: PracticeSentenceSnapshot) throws {
        guard StorageText.isBindable(
            languageSpaceID, snapshot.entryID, snapshot.learningMaterialID, snapshot.sentenceID
        ) else { throw PracticeRepositoryError.sessionNotFound }
        try StorageText.requireBindable(
            snapshot.targetTextSnapshot, snapshot.targetTextHash, snapshot.targetLanguageCode,
            snapshot.translationSnapshot, snapshot.noteSnapshot, snapshot.sourceEntryBodyHash,
            snapshot.materialAnalysisSourceHash
        )
    }

    func session(id: String, db: Database) throws -> Row? {
        try Row.fetchOne(
            db,
            sql: """
            SELECT session.*
            FROM practice_sessions session
            JOIN language_spaces space ON space.id = session.language_space_id
              AND space.deleted_at IS NULL
            WHERE session.id = ? AND session.soft_deleted_at IS NULL
            """,
            arguments: [id]
        )
    }

    func currentSentenceID(for snapshot: PracticeSentenceSnapshot, spaceID: String, db: Database) throws -> String {
        guard let id = try String.fetchOne(
            db,
            sql: """
            SELECT sentence.id
            FROM learning_material_sentences sentence
            JOIN learning_materials lm ON lm.id = sentence.material_id
            JOIN entries e ON e.id = lm.entry_id AND e.space_id = lm.space_id
            JOIN language_spaces space ON space.id = e.space_id
            WHERE space.id = ? AND e.id = ? AND lm.id = ?
              AND space.deleted_at IS NULL AND e.deleted_at IS NULL
              AND lm.deleted_at IS NULL AND lm.is_current = 1
              AND sentence.position = ? AND sentence.target_sentence = ?
            """,
            arguments: [
                spaceID, snapshot.entryID, snapshot.learningMaterialID,
                snapshot.sentenceIndex, snapshot.targetTextSnapshot,
            ]
        ), snapshot.sentenceID == nil || snapshot.sentenceID == id else {
            throw PracticeRepositoryError.sessionNotFound
        }
        return id
    }

    func restoreSession(
        for snapshot: PracticeSentenceSnapshot, spaceID: String, sentenceID: String, db: Database
    ) throws -> Row? {
        // Reanalysis sets the sentence FK to NULL. Only reconnect a matching
        // snapshot, preserving attempts, recording ownership and capture time.
        guard let row = try Row.fetchOne(
            db,
            sql: """
            SELECT * FROM practice_sessions
            WHERE language_space_id = ? AND entry_id = ? AND learning_material_id = ?
              AND sentence_index = ? AND exercise_type = ? AND soft_deleted_at IS NULL
              AND (sentence_id = ? OR (sentence_id IS NULL AND target_text_snapshot = ?))
            ORDER BY sentence_id IS NOT NULL DESC, updated_at DESC, id DESC
            LIMIT 1
            """,
            arguments: [
                spaceID, snapshot.entryID, snapshot.learningMaterialID, snapshot.sentenceIndex,
                snapshot.exerciseType.rawValue, sentenceID, snapshot.targetTextSnapshot,
            ]
        ) else { return nil }
        if (row["sentence_id"] as String?) == nil {
            let id: String = row["id"]
            try db.execute(sql: "UPDATE practice_sessions SET sentence_id = ? WHERE id = ?", arguments: [sentenceID, id])
            return try session(id: id, db: db)
        }
        return row
    }

    func textAttempt(id: String, db: Database) throws -> Row? {
        try Row.fetchOne(
            db,
            sql: "SELECT * FROM practice_text_attempts WHERE id = ?",
            arguments: [id]
        )
    }

    func textAttempt(from row: Row) -> PracticeTextAttempt {
        let exerciseType = StoredEnumDecoding.decode(
            PracticeExerciseType.self,
            from: row["exercise_type"] as String,
            fallback: .dictation,
            context: "practice_text_attempts.exercise_type",
            diagnosticLogger: diagnosticLogger,
            clock: clock
        )
        return PracticeTextAttempt(
            id: row["id"],
            sessionID: row["session_id"],
            languageSpaceID: row["language_space_id"],
            exerciseType: exerciseType,
            attemptNumber: row["attempt_number"],
            attemptText: row["attempt_text"],
            referenceTextSnapshot: row["reference_text_snapshot"],
            diffDifferenceCount: row["diff_difference_count"],
            diffSummaryJSON: row["diff_summary_json"],
            listenCount: row["listen_count"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            softDeletedAt: (row["soft_deleted_at"] as Double?).map(Date.init(timeIntervalSince1970:))
        )
    }

    func practiceSession(from row: Row, db: Database) throws -> PracticeSession {
        let exerciseType = StoredEnumDecoding.decode(
            PracticeExerciseType.self,
            from: row["exercise_type"] as String,
            fallback: .shadowing,
            context: "practice_sessions.exercise_type",
            diagnosticLogger: diagnosticLogger,
            clock: clock
        )
        let snapshot = PracticeSentenceSnapshot(
            entryID: row["entry_id"],
            learningMaterialID: row["learning_material_id"],
            sentenceID: row["sentence_id"],
            sentenceIndex: row["sentence_index"],
            targetTextSnapshot: row["target_text_snapshot"],
            targetTextHash: row["target_text_hash"],
            targetLanguageCode: row["target_language_code"],
            translationSnapshot: row["translation_snapshot"],
            noteSnapshot: row["note_snapshot"],
            sourceEntryBodyHash: row["source_entry_body_hash"],
            materialAnalysisSourceHash: row["material_analysis_source_hash"],
            exerciseType: exerciseType,
            capturedAt: Date(timeIntervalSince1970: row["created_at"])
        )
        var session = PracticeSession(
            id: row["id"],
            languageSpaceID: row["language_space_id"],
            snapshot: snapshot,
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"])
        )
        session.status = StoredEnumDecoding.decode(
            PracticeSessionStatus.self,
            from: row["status"] as String,
            fallback: .inProgress,
            context: "practice_sessions.status",
            diagnosticLogger: diagnosticLogger,
            clock: clock
        )
        session.problemMarked = (row["problem_marked"] as Int) == 1
        session.completedRecordingID = row["completed_recording_id"]
        session.completedAt = (row["completed_at"] as Double?).map(Date.init(timeIntervalSince1970:))
        session.readyRecordings = try readyRecordings(sessionID: session.id, db: db)
        if session.status == .completed {
            session.currentStep = .completion
        } else if !session.readyRecordings.isEmpty {
            session.currentStep = .completion
        }
        return session
    }

    static var readyRecordingScope: String {
        """
        FROM practice_recordings r
        JOIN media_artifacts m ON m.id = r.media_artifact_id AND m.language_space_id = r.language_space_id
        JOIN language_spaces space ON space.id = r.language_space_id AND space.deleted_at IS NULL
        WHERE r.session_id = ? AND r.status = 'ready' AND r.invalidated_at IS NULL
          AND m.file_state = 'ready' AND m.invalidated_at IS NULL
          AND m.artifact_type = 'shadowingRecording' AND m.derivation_kind = 'practiceRecording'
          AND m.owner_type = 'practiceSession' AND m.owner_id = r.session_id
        """
    }

    func readyRecordings(sessionID: String, db: Database) throws -> [PracticeRecordingAttempt] {
        try Row.fetchAll(
            db,
            sql: """
            SELECT r.id, r.duration_seconds \(Self.readyRecordingScope)
            ORDER BY r.attempt_number ASC
            """,
            arguments: [sessionID]
        ).map { row in
            PracticeRecordingAttempt(
                id: row["id"],
                durationSeconds: row["duration_seconds"] ?? 0
            )
        }
    }

    func readyRecordingExists(sessionID: String, recordingID: String, db: Database) throws -> Bool {
        try Int.fetchOne(
            db,
            sql: "SELECT 1 \(Self.readyRecordingScope) AND r.id = ?",
            arguments: [sessionID, recordingID]
        ) == 1
    }

    func mediaArtifact(from row: Row) -> MediaArtifact {
        let policy = MediaArtifactPolicy(
            backupPolicy: MediaArtifactBackupPolicy(rawValue: row["backup_policy"] as String)
                ?? .excludedFromSystemBackup,
            syncPolicy: StoredEnumDecoding.decode(
                MediaArtifactSyncPolicy.self,
                from: row["sync_policy"] as String,
                fallback: .localOnly,
                context: "media_artifacts.sync_policy",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            exportPolicy: StoredEnumDecoding.decode(
                MediaArtifactExportPolicy.self,
                from: row["export_policy"] as String,
                fallback: .excludedByDefault,
                context: "media_artifacts.export_policy",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            )
        )
        return MediaArtifact(
            id: row["id"],
            languageSpaceID: row["language_space_id"],
            owner: owner(
                type: row["owner_type"],
                id: row["owner_id"],
                subID: row["owner_sub_id"]
            ),
            type: StoredEnumDecoding.decode(
                MediaArtifactType.self,
                from: row["artifact_type"] as String,
                fallback: .shadowingRecording,
                context: "media_artifacts.artifact_type",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            derivationKind: StoredEnumDecoding.decode(
                MediaArtifactDerivationKind.self,
                from: row["derivation_kind"] as String,
                fallback: .practiceRecording,
                context: "media_artifacts.derivation_kind",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            derivationKeyHash: row["derivation_key_hash"],
            relativeFilePath: row["relative_file_path"],
            mimeType: row["mime_type"],
            byteSize: row["byte_size"],
            durationSeconds: row["duration_seconds"],
            contentHash: row["content_hash"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            lastAccessedAt: Date(timeIntervalSince1970: row["last_accessed_at"]),
            invalidatedAt: (row["invalidated_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            deleteAfter: (row["delete_after"] as Double?).map(Date.init(timeIntervalSince1970:)),
            policy: policy
        )
    }

    func owner(type: String, id: String, subID: String?) -> MediaArtifactOwner {
        switch type {
        case "entry":
            .entry(id: id)
        case "learningMaterial":
            .learningMaterial(id: id)
        case "learningMaterialSentence":
            .learningMaterialSentence(materialID: id, sentenceIndex: Int(subID ?? "") ?? 0)
        case "practiceSession":
            .practiceSession(id: id)
        default:
            .temporaryOperation(id: id)
        }
    }
}
