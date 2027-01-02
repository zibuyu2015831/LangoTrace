import Foundation
import GRDB
import LangoTraceCore

enum PracticeRecordingPublication {
    static func validate(_ input: PracticeRecordingArtifactCommitInput, in db: Database) throws {
        let key = input.key
        guard key.recordingID.utf8.elementsEqual(input.recordingID.utf8),
              key.sessionID.utf8.elementsEqual(input.sessionID.utf8),
              key.attemptNumber == input.attemptNumber,
              StorageText.isBindable(
                  input.languageSpaceID, input.sessionID, input.recordingID, input.mimeType,
                  input.stagedFile.contentHash, input.stagedFile.relativeStagingPath,
                  key.targetLanguageCode, key.targetTextHash, key.createdAtBucket
              ),
              try Int.fetchOne(
                  db,
                  sql: """
                  SELECT 1 FROM practice_sessions s
                  JOIN language_spaces l ON l.id = s.language_space_id
                  WHERE s.id = ? AND s.language_space_id = ? AND s.exercise_type = 'shadowing'
                    AND s.target_text_hash = ? AND s.target_language_code = ?
                    AND s.soft_deleted_at IS NULL AND l.deleted_at IS NULL
                  """,
                  arguments: [input.sessionID, input.languageSpaceID, key.targetTextHash, key.targetLanguageCode]
              ) == 1
        else { throw MediaArtifactRepositoryError.commitFailed }
    }

    /// Use the reserved artifact ID, never a fresh derivation-key lookup.
    /// The file state update and this transition share one writer transaction.
    static func publish(artifactID: String, at date: Date, in db: Database) throws {
        try db.execute(
            sql: """
            UPDATE practice_recordings
            SET status = 'ready', ready_at = COALESCE(ready_at, ?)
            WHERE media_artifact_id = ? AND invalidated_at IS NULL AND status IN ('pending', 'ready')
              AND (id, session_id, attempt_number, language_space_id) = (
                SELECT p.recording_id, p.session_id, p.attempt_number, s.language_space_id
                FROM practice_recording_artifacts p
                JOIN media_artifacts m ON m.id = p.artifact_id
                JOIN practice_sessions s ON s.id = p.session_id
                JOIN language_spaces l ON l.id = s.language_space_id
                WHERE p.artifact_id = ? AND m.derivation_kind = 'practiceRecording'
                  AND m.language_space_id = s.language_space_id
                  AND m.owner_type = 'practiceSession' AND m.owner_id = s.id
                  AND s.target_text_hash = p.target_text_hash AND s.target_language_code = p.target_language_code
                  AND s.exercise_type = 'shadowing' AND s.soft_deleted_at IS NULL AND l.deleted_at IS NULL
              )
            """,
            arguments: [date.timeIntervalSince1970, artifactID, artifactID]
        )
        guard db.changesCount == 1 else { throw MediaArtifactRepositoryError.fileReadyUpdateFailed }
    }
}
