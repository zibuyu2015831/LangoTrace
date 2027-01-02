import GRDB
import LangoTraceCore

/// Match the current sentence. Reanalysis can null out a session's foreign key,
/// so only reuse a positional snapshot if the target is unchanged.
enum PracticeProgressQuery {
    private static let currentSentenceJoin = """
    JOIN learning_material_sentences sentence
      ON sentence.material_id = lm.id AND sentence.position = ps.sentence_index
     AND (sentence.id = ps.sentence_id
          OR (ps.sentence_id IS NULL AND sentence.target_sentence = ps.target_text_snapshot))
    """

    private static let hasPracticeEvidence = """
    ps.status = 'completed'
      OR EXISTS (
          SELECT 1 FROM practice_recordings pr
          WHERE pr.session_id = ps.id AND pr.language_space_id = ps.language_space_id
            AND pr.status = 'ready'
            AND pr.invalidated_at IS NULL
      )
      OR EXISTS (
          SELECT 1 FROM practice_text_attempts pta
          WHERE pta.session_id = ps.id AND pta.language_space_id = ps.language_space_id
            AND pta.soft_deleted_at IS NULL
      )
    """

    static func completedSentenceIDs(
        db: Database, materialID: String, exerciseType: PracticeExerciseType
    ) throws -> Set<String> {
        guard StorageText.isBindable(materialID) else { return [] }
        let cursor = try String.fetchCursor(
            db,
            sql: """
            SELECT DISTINCT sentence.id
            FROM practice_sessions ps
            JOIN learning_materials lm ON lm.id = ps.learning_material_id
              AND lm.entry_id = ps.entry_id AND lm.space_id = ps.language_space_id
            JOIN entries e ON e.id = lm.entry_id AND e.space_id = lm.space_id
            JOIN language_spaces space ON space.id = e.space_id
            \(currentSentenceJoin)
            WHERE ps.learning_material_id = ? AND ps.exercise_type = ?
              AND ps.soft_deleted_at IS NULL
              AND lm.is_current = 1 AND lm.deleted_at IS NULL
              AND e.deleted_at IS NULL AND space.deleted_at IS NULL
              AND (\(hasPracticeEvidence))
            """,
            arguments: [materialID, exerciseType.rawValue]
        )
        var ids = Set<String>()
        while let id = try cursor.next() {
            try Task.checkCancellation()
            ids.insert(id)
        }
        return ids
    }

    /// The timeline tracks a completed shadowing session even if playback later fails.
    static func readiness(db: Database, spaceID: String) throws -> [String: Bool] {
        guard StorageText.isBindable(spaceID) else { return [:] }
        let cursor = try Row.fetchCursor(
            db,
            sql: """
            SELECT e.id AS entry_id,
                   EXISTS(
                       SELECT 1 FROM practice_sessions ps
                       \(currentSentenceJoin)
                       WHERE ps.entry_id = e.id
                         AND ps.language_space_id = e.space_id
                         AND ps.learning_material_id = lm.id
                         AND ps.soft_deleted_at IS NULL
                         AND ps.exercise_type = 'shadowing'
                         AND ps.completed_recording_id IS NOT NULL
                   ) AS has_completed_recording
            FROM entries e
            JOIN language_spaces space ON space.id = e.space_id AND space.deleted_at IS NULL
            JOIN learning_materials lm ON lm.entry_id = e.id
                AND lm.space_id = e.space_id
                AND lm.deleted_at IS NULL
                AND lm.is_current = 1
            WHERE e.space_id = ? AND e.deleted_at IS NULL
            """,
            arguments: [spaceID]
        )
        var result: [String: Bool] = [:]
        while let row = try cursor.next() {
            try Task.checkCancellation()
            let entryID: String = row["entry_id"]
            result[entryID] = row["has_completed_recording"]
        }
        return result
    }

    /// Check the mode on the session. Filtering the inner attempts by space and
    /// mode can cause SQLite to scan every dictation in that space per session.
    static func fetch(db: Database, spaceID: String) throws -> [String: PracticeProgress] {
        guard StorageText.isBindable(spaceID) else { return [:] }
        let cursor = try Row.fetchCursor(
            db,
            sql: """
            SELECT ps.entry_id,
                   COUNT(DISTINCT CASE
                       WHEN \(hasPracticeEvidence)
                       THEN ps.sentence_index
                   END) AS completed_count,
                   COUNT(DISTINCT CASE
                       WHEN ps.problem_marked = 1
                         OR (ps.exercise_type = 'dictation' AND EXISTS (
                             SELECT 1 FROM practice_text_attempts pta
                             WHERE pta.session_id = ps.id AND pta.language_space_id = ps.language_space_id
                               AND pta.soft_deleted_at IS NULL
                               AND pta.diff_difference_count > 0
                         ))
                       THEN ps.sentence_index
                   END) AS problem_count
            FROM practice_sessions ps
            JOIN entries e ON e.id = ps.entry_id
            JOIN language_spaces space ON space.id = e.space_id AND space.deleted_at IS NULL
            JOIN learning_materials lm ON lm.id = ps.learning_material_id
                AND lm.entry_id = ps.entry_id
                AND lm.space_id = ?
                AND lm.is_current = 1
                AND lm.deleted_at IS NULL
            \(currentSentenceJoin)
            WHERE ps.language_space_id = ?
              AND e.space_id = ?
              AND e.deleted_at IS NULL
              AND ps.soft_deleted_at IS NULL
            GROUP BY ps.entry_id
            """,
            arguments: [spaceID, spaceID, spaceID]
        )
        var result: [String: PracticeProgress] = [:]
        while let row = try cursor.next() {
            try Task.checkCancellation()
            let entryID: String = row["entry_id"]
            result[entryID] = PracticeProgress(
                completedCount: row["completed_count"],
                problemCount: row["problem_count"]
            )
        }
        return result
    }
}
