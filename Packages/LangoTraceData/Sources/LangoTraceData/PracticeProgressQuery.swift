import GRDB
import LangoTraceCore

/// Match the current sentence. Reanalysis can null out a session's foreign key,
/// so only reuse a positional snapshot if the target is unchanged.
/// Check the mode on the session. Filtering the inner attempts by space and
/// mode can cause SQLite to scan every dictation in that space per session.
enum PracticeProgressQuery {
    static func fetch(db: Database, spaceID: String) throws -> [String: PracticeProgress] {
        let cursor = try Row.fetchCursor(
            db,
            sql: """
            SELECT ps.entry_id,
                   COUNT(DISTINCT CASE
                       WHEN ps.status = 'completed'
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
            JOIN learning_materials lm ON lm.id = ps.learning_material_id
                AND lm.entry_id = ps.entry_id
                AND lm.space_id = ?
                AND lm.is_current = 1
                AND lm.deleted_at IS NULL
            JOIN learning_material_sentences sentence
              ON sentence.material_id = lm.id AND sentence.position = ps.sentence_index
             AND (sentence.id = ps.sentence_id
                  OR (ps.sentence_id IS NULL AND sentence.target_sentence = ps.target_text_snapshot))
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
