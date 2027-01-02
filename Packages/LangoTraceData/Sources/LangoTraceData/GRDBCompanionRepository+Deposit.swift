import Foundation
import GRDB
import LangoTraceCore

public extension GRDBCompanionRepository {
    /// Snapshots only the candidates selected in the calling window. A later
    /// extraction in another window must not expand this user's selection.
    /// Returns the number of new items, excluding prior deposits and tombstones.
    func depositCandidates(spaceID: String, candidateIDs: [String]) async throws -> Int {
        try Task.checkCancellation()
        guard !candidateIDs.isEmpty else { return 0 }
        guard StorageText.isBindable(spaceID), candidateIDs.allSatisfy({ StorageText.isBindable($0) }),
              Set(candidateIDs.map { Data($0.utf8) }).count == candidateIDs.count
        else {
            throw CompanionMutationFailure.unavailable
        }

        return try await writer.write { db in
            let insert = try GRDBMemoryItemRepository.makeInsertStatement(db)
            let now = Date()
            var count = 0
            // Keep the statement below SQLite's parameter limit. All chunks
            // share the same transaction, including the final cancellation check.
            let size = 400
            for start in stride(from: 0, to: candidateIDs.count, by: size) {
                try Task.checkCancellation()
                let ids = candidateIDs[start...].prefix(size)
                let rows = try Self.depositRows(db, spaceID: spaceID, ids: ids)
                guard rows.count == ids.count else { throw CompanionMutationFailure.unavailable }
                for row in rows {
                    guard row["already_deposited"] as Bool == false else { continue }
                    guard let candidate = Self.candidate(from: row) else { throw CompanionMutationFailure.other }
                    let input = MemoryDepositInput(companionCandidate: candidate, spaceID: spaceID)
                    try GRDBMemoryItemRepository.insert(input, id: UUID().uuidString, now: now, using: insert)
                    count += 1
                }
            }
            try Task.checkCancellation()
            return count
        }
    }

    private static func depositRows(_ db: Database, spaceID: String, ids: ArraySlice<String>) throws -> [Row] {
        // The uniqueness index includes soft-deleted items. Never resurrect a
        // removed memory just because another expression was added in bulk.
        let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
        return try Row.fetchAll(
            db,
            sql: """
            SELECT c.id, c.message_id, c.kind, c.text, c.explanation_native,
                   c.example_target, c.example_native, c.created_at,
                   m.id IS NOT NULL AS already_deposited
            FROM companion_memory_candidates c
            JOIN language_spaces s ON s.id = c.space_id AND s.deleted_at IS NULL
            LEFT JOIN memory_items m ON m.space_id = c.space_id AND m.source_candidate_id = c.id
            WHERE c.space_id = ? AND c.id IN (\(placeholders))
            """,
            arguments: StatementArguments([spaceID] + ids)
        )
    }
}
