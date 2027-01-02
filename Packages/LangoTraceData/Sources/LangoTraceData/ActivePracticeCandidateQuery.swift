import Foundation
import GRDB
import LangoTraceCore

/// Both the synchronous detail and the full projection must agree about the
/// owner. Individual foreign keys do not guarantee that these rows belong together.
enum ActivePracticeCandidateQuery {
    private static let source = """
    SELECT practice_candidates.id, practice_candidates.entry_id, practice_candidates.kind,
           practice_candidates.title, practice_candidates.prompt_text
    FROM practice_candidates
    JOIN entries e ON e.id = practice_candidates.entry_id
        AND e.space_id = practice_candidates.space_id AND e.deleted_at IS NULL
    JOIN language_spaces s ON s.id = e.space_id AND s.deleted_at IS NULL
    JOIN learning_materials m ON m.id = practice_candidates.material_id
        AND m.entry_id = e.id AND m.space_id = e.space_id
        AND m.deleted_at IS NULL AND m.is_current = 1
        AND (practice_candidates.sentence_id IS NULL OR EXISTS (
            SELECT 1 FROM learning_material_sentences sentence
            WHERE sentence.id = practice_candidates.sentence_id AND sentence.material_id = m.id
        ))
    """

    static let bySpace = """
    \(source)
    WHERE practice_candidates.space_id = ?
    ORDER BY practice_candidates.entry_id ASC, practice_candidates.created_at DESC, practice_candidates.id ASC
    """

    static let byEntry = """
    \(source)
    WHERE practice_candidates.entry_id = ?
    ORDER BY practice_candidates.created_at DESC, practice_candidates.id ASC
    """

    static func item(
        from row: Row,
        diagnosticLogger: any DiagnosticLogging,
        clock: @escaping @Sendable () -> Date
    ) -> PracticeItem {
        PracticeItem(
            id: row["id"],
            entryID: row["entry_id"],
            title: row["title"],
            kind: StoredEnumDecoding.decode(
                PracticeItem.Kind.self,
                from: row["kind"],
                fallback: .backTranslation,
                context: "practice_candidates.kind",
                diagnosticLogger: diagnosticLogger,
                clock: clock
            ),
            summary: row["prompt_text"]
        )
    }
}
