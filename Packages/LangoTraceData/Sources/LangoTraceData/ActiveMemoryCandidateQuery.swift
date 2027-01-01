import GRDB

/// The synchronous bridge, asynchronous projection and explicit save must
/// resolve exactly the same candidates. Recheck inside the save transaction.
enum ActiveMemoryCandidateQuery {
    /// A removed snapshot still owns the unique (space, source) key.
    /// Constraining status also lets the list use idx_memory_candidates_space_status in order.
    /// Use the unique current material per entry. SQLite may otherwise walk
    /// all historical versions for each candidate of the same entry.
    private static let source = """
    FROM memory_candidates
    JOIN language_spaces AS s ON s.id = memory_candidates.space_id AND s.deleted_at IS NULL
    JOIN entries AS e ON e.id = memory_candidates.entry_id
        AND e.space_id = memory_candidates.space_id AND e.deleted_at IS NULL
    JOIN learning_materials AS m INDEXED BY idx_learning_materials_current_per_entry
        ON m.id = memory_candidates.material_id AND m.space_id = memory_candidates.space_id
        AND m.entry_id = e.id AND m.is_current = 1 AND m.deleted_at IS NULL
    LEFT JOIN memory_items AS saved ON saved.space_id = memory_candidates.space_id
        AND saved.source_candidate_id = memory_candidates.id
    WHERE memory_candidates.space_id = ? AND memory_candidates.status = 'candidate' AND saved.soft_deleted_at IS NULL
    """

    static let list = """
    SELECT memory_candidates.id, memory_candidates.space_id, memory_candidates.entry_id,
           memory_candidates.text, memory_candidates.explanation_native
    \(source)
    ORDER BY memory_candidates.created_at DESC
    """

    /// Skip candidate traversal for an empty library. ?1 reuses the space ID.
    static let depositedIDs = """
    SELECT memory_candidates.id
    \(source) AND saved.id IS NOT NULL
      AND EXISTS (SELECT 1 FROM memory_items WHERE space_id = ?1 AND soft_deleted_at IS NULL)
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
