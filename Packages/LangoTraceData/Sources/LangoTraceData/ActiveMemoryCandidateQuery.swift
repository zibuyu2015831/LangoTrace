import GRDB

/// The synchronous bridge, asynchronous projection and explicit save must
/// resolve exactly the same candidates. Recheck inside the save transaction.
enum ActiveMemoryCandidateQuery {
    private static let scope = """
    FROM memory_candidates
    JOIN language_spaces AS s ON s.id = memory_candidates.space_id AND s.deleted_at IS NULL
    """

    private static let entry = """
    entries AS e ON e.id = memory_candidates.entry_id
        AND e.space_id = memory_candidates.space_id AND e.deleted_at IS NULL
    """

    /// Avoid walking every historical material for each candidate.
    private static let material = """
    learning_materials AS m INDEXED BY idx_learning_materials_current_per_entry
        ON m.id = memory_candidates.material_id AND m.space_id = memory_candidates.space_id
        AND m.entry_id = e.id AND m.is_current = 1 AND m.deleted_at IS NULL
        AND (memory_candidates.sentence_id IS NULL OR EXISTS (
            SELECT 1 FROM learning_material_sentences sentence
            WHERE sentence.id = memory_candidates.sentence_id AND sentence.material_id = m.id
        ))
    """

    private static let snapshot = """
    memory_items AS saved ON saved.space_id = memory_candidates.space_id
        AND saved.source_candidate_id = memory_candidates.id
    """

    /// A removed snapshot still owns the unique (space, source) key.
    private static let filter = """
    WHERE memory_candidates.space_id = ? AND memory_candidates.status = 'candidate' AND saved.soft_deleted_at IS NULL
    """

    private static let source = """
    \(scope)
    JOIN \(entry)
    JOIN \(material)
    LEFT JOIN \(snapshot)
    \(filter)
    """

    static let list = """
    SELECT memory_candidates.id, memory_candidates.space_id, memory_candidates.entry_id,
           memory_candidates.text, memory_candidates.explanation_native
    \(source)
    ORDER BY memory_candidates.created_at DESC
    """

    /// SQLite preserves CROSS JOIN order. Probe the unique source key before
    /// reading entry and material rows, which most unsaved candidates never need.
    /// Two independent index probes skip candidate traversal for removed
    /// and import-only libraries. Neither probe walks the other index's rows.
    static let depositedIDs = """
    SELECT memory_candidates.id
    \(scope)
    CROSS JOIN \(snapshot)
    CROSS JOIN \(entry)
    CROSS JOIN \(material)
    \(filter)
      AND saved.id IS NOT NULL
      AND (SELECT 1 FROM memory_items WHERE space_id = ?1 AND soft_deleted_at IS NULL LIMIT 1) IS NOT NULL
      AND (SELECT 1 FROM memory_items INDEXED BY idx_memory_items_candidate_dedupe
           WHERE space_id = ?1 AND source_candidate_id IS NOT NULL LIMIT 1) IS NOT NULL
    """

    static let forDeposit = """
    SELECT memory_candidates.entry_id, memory_candidates.kind, memory_candidates.text,
           memory_candidates.explanation_native, memory_candidates.example_target,
           memory_candidates.example_native, memory_candidates.difficulty, saved.id AS saved_id
    \(source) AND memory_candidates.id = ?
    """

    static func item(from row: Row) -> MemoryItem {
        MemoryItem(
            id: row["id"],
            spaceID: row["space_id"],
            entryID: row["entry_id"],
            text: row["text"],
            note: row["explanation_native"]
        )
    }
}
