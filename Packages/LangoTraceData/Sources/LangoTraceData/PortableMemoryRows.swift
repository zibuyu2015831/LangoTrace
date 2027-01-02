import Foundation
import GRDB
import LangoTraceCore

/// Both streaming passes use the same allowlist. Legacy queries never select progress.
struct PortableMemoryRows {
    static let filter = "m.space_id = ? AND m.soft_deleted_at IS NULL"
    let mode: PortableTransferMode

    func select(orderByID: Bool) -> String {
        let columns = mode.includesReviewProgress
            ? ", m.review_state, m.review_rung, m.review_due_at, m.last_reviewed_at, m.review_count, m.mastered_at"
            : ""
        return """
        SELECT m.id, m.space_id, e.id AS entry_id, m.kind, m.text, m.note, m.example_target, m.example_native,
               m.difficulty, m.created_at\(columns)
        FROM memory_items m
        LEFT JOIN entries e ON e.id = m.entry_id AND e.space_id = m.space_id AND e.deleted_at IS NULL
        WHERE \(Self.filter)
        ORDER BY \(orderByID ? "m.id COLLATE swiftCompare ASC" : "m.created_at ASC, m.id ASC")
        """
    }

    func snapshot(_ row: Row) throws -> PortableMemorySnapshot {
        try PortableMemorySnapshot(
            id: row["id"], spaceID: row["space_id"], entryID: row["entry_id"], kind: row["kind"],
            text: row["text"], note: row["note"], exampleTarget: row["example_target"],
            exampleNative: row["example_native"], difficulty: row["difficulty"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            review: mode.includesReviewProgress ? progress(row) : nil
        )
    }

    private func progress(_ row: Row) throws -> PortableReviewProgress {
        guard let state = MemoryReviewState(rawValue: row["review_state"]) else {
            throw ImportError(reason: .malformed)
        }
        let value = PortableReviewProgress(
            state: state, rung: row["review_rung"],
            dueAt: (row["review_due_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            lastReviewedAt: (row["last_reviewed_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            count: row["review_count"],
            masteredAt: (row["mastered_at"] as Double?).map(Date.init(timeIntervalSince1970:))
        )
        guard value.isValid else { throw ImportError(reason: .malformed) }
        return value
    }

    static let insertSQL = """
    INSERT INTO memory_items
    (id, space_id, entry_id, source_kind, source_candidate_id, kind, text, note,
     example_target, example_native, difficulty, review_state, review_rung,
     review_due_at, last_reviewed_at, review_count, mastered_at, created_at)
    VALUES (?, ?, (SELECT id FROM entries WHERE id = ? AND space_id = ? AND deleted_at IS NULL),
            'candidate', NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO NOTHING
    """

    static func insert(
        _ memory: PortableMemorySnapshot, into spaceID: String, using statement: Statement
    ) throws {
        let review = memory.review ?? .fresh
        try statement.execute(
            arguments: [
                memory.id, spaceID, memory.entryID, spaceID, memory.kind, memory.text, memory.note,
                memory.exampleTarget, memory.exampleNative, memory.difficulty,
                review.state.rawValue, review.rung, review.dueAt?.timeIntervalSince1970,
                review.lastReviewedAt?.timeIntervalSince1970, review.count, review.masteredAt?.timeIntervalSince1970,
                memory.createdAt.timeIntervalSince1970,
            ]
        )
    }
}
