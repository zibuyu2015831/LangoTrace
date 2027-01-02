import Foundation
import GRDB
import LangoTraceCore

public extension GRDBCompanionRepository {
    /// Read the candidate list and its badges from the same SQLite snapshot.
    /// A cleared transcript keeps its candidates with a nil source message.
    func companionCandidateSnapshot(
        spaceID: String
    ) throws -> (candidates: [CompanionMemoryCandidate], depositedIDs: Set<String>) {
        try writer.read { db in
            try Self.requireActiveSpace(spaceID, in: db)
            let cursor = try Row.fetchCursor(
                db,
                sql: """
                SELECT c.id, c.message_id, c.kind, c.text, c.explanation_native,
                       c.example_target, c.example_native, c.created_at, m.id IS NOT NULL AS deposited
                FROM companion_memory_candidates c
                LEFT JOIN memory_items m ON m.space_id = c.space_id AND m.source_candidate_id = c.id
                    AND m.soft_deleted_at IS NULL
                WHERE c.space_id = ?
                ORDER BY c.created_at DESC, c.id DESC
                """,
                arguments: [spaceID]
            )
            var candidates: [CompanionMemoryCandidate] = []
            var deposited: Set<String> = []
            while let row = try cursor.next() {
                try Task.checkCancellation()
                guard let candidate = Self.candidate(from: row) else { throw CompanionLoadFailure.other }
                candidates.append(candidate)
                if row["deposited"] as Bool { deposited.insert(candidate.id) }
            }
            return (candidates, deposited)
        }
    }

    /// Refresh badges after a write without loading candidate bodies or unrelated
    /// memory items. Start from chat candidates and probe the E7 uniqueness index.
    func depositedCompanionCandidateIDs(spaceID: String) async throws -> Set<String> {
        try await writer.read { db in
            try Self.requireActiveSpace(spaceID, in: db)
            return try Set(String.fetchAll(
                db,
                sql: """
                SELECT c.id FROM companion_memory_candidates c
                WHERE c.space_id = ? AND EXISTS (
                    SELECT 1 FROM memory_items m
                    WHERE m.space_id = c.space_id AND m.source_candidate_id = c.id
                        AND m.soft_deleted_at IS NULL
                )
                """,
                arguments: [spaceID]
            ))
        }
    }

    private static func requireActiveSpace(_ spaceID: String, in db: Database) throws {
        guard StorageText.isBindable(spaceID), try String.fetchOne(
            db, sql: "SELECT id FROM language_spaces WHERE id = ? AND deleted_at IS NULL", arguments: [spaceID]
        ) != nil else { throw CompanionLoadFailure.unavailable }
    }
}
