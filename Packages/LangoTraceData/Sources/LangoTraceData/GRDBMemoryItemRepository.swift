import Foundation
import GRDB
import LangoTraceCore

/// GRDB-backed deposited memory store (E7). Deposits are idempotent per source
/// candidate (the partial unique index plus an existence check), so a double-tap
/// "加入记忆" returns the existing item rather than duplicating.
public struct GRDBMemoryItemRepository: MemoryItemRepository, @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    private let clock: @Sendable () -> Date
    private let makeID: @Sendable () -> String

    public init(
        database: AppDatabase,
        clock: @escaping @Sendable () -> Date = Date.init,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString }
    ) {
        databaseQueue = database.databaseQueue
        self.clock = clock
        self.makeID = makeID
    }

    public func deposit(_ input: MemoryDepositInput) async throws -> DepositedMemoryItem {
        try StorageText.requireBindable(
            input.spaceID, input.entryID, input.sourceCandidateID, input.text, input.note,
            input.exampleTarget, input.exampleNative
        )
        let id = makeID()
        let now = clock()
        return try await databaseQueue.write { db in
            guard try db.hasActiveLanguageSpace(input.spaceID) else { throw LanguageSpaceError.notFound }
            if let entryID = input.entryID {
                let live = try Bool.fetchOne(
                    db.cachedStatement(sql: "SELECT 1 FROM entries WHERE id = ? AND space_id = ? AND deleted_at IS NULL"),
                    arguments: [entryID, input.spaceID]
                )
                guard live == true else { throw LearningContentRepositoryError.entryNotFound }
            }
            if let existing = try Self.fetchByCandidate(
                db, spaceID: input.spaceID, candidateID: input.sourceCandidateID
            ) {
                return existing
            }
            return try Self.insert(input, id: id, now: now, using: Self.makeInsertStatement(db))
        }
    }

    public func listMemoryItems(spaceID: String) async throws -> [DepositedMemoryItem] {
        try await databaseQueue.read { db in
            guard try db.hasActiveLanguageSpace(spaceID) else { return [] }
            return try Row.fetchAll(
                db,
                sql: """
                SELECT * FROM memory_items
                WHERE space_id = ? AND soft_deleted_at IS NULL
                ORDER BY created_at DESC, id DESC
                """,
                arguments: [spaceID]
            ).compactMap(Self.item(from:))
        }
    }

    public func depositedEntryCandidateIDs(spaceID: String) async throws -> Set<String> {
        try Task.checkCancellation()
        guard StorageText.isBindable(spaceID) else { return [] }
        return try await databaseQueue.read { db in
            let statement = try db.cachedStatement(sql: ActiveMemoryCandidateQuery.depositedIDs)
            let rows = try String.fetchCursor(statement, arguments: [spaceID])
            var result: Set<String> = []
            while let id = try rows.next() {
                try Task.checkCancellation()
                result.insert(id)
            }
            return result
        }
    }

    public func depositedCandidateIDs(spaceID: String) async throws -> Set<String> {
        try await databaseQueue.read { db in
            guard try db.hasActiveLanguageSpace(spaceID) else { return [] }
            let ids = try String.fetchAll(
                db,
                sql: """
                SELECT source_candidate_id FROM memory_items
                WHERE space_id = ? AND soft_deleted_at IS NULL AND source_candidate_id IS NOT NULL
                """,
                arguments: [spaceID]
            )
            return Set(ids)
        }
    }

    public func depositedEntryIDs(spaceID: String) async throws -> Set<String> {
        try await databaseQueue.read { db in
            guard try db.hasActiveLanguageSpace(spaceID) else { return [] }
            let ids = try String.fetchAll(
                db,
                sql: """
                SELECT DISTINCT entry_id FROM memory_items
                WHERE space_id = ? AND soft_deleted_at IS NULL AND entry_id IS NOT NULL
                """,
                arguments: [spaceID]
            )
            return Set(ids)
        }
    }

    public func depositCandidate(candidateID: String, spaceID: String) async throws -> DepositedMemoryItem? {
        guard StorageText.isBindable(spaceID, candidateID) else { throw StorageTextError.embeddedNUL }
        let id = makeID()
        let now = clock()
        return try await databaseQueue.write { db in
            guard let candidate = try Row.fetchOne(
                      db, sql: ActiveMemoryCandidateQuery.forDeposit, arguments: [spaceID, candidateID]
                  ),
                  let candidateKind = LearningMemoryCandidate.Kind(rawValue: candidate["kind"] as String),
                  let difficulty = LearningMemoryCandidate.Difficulty(rawValue: candidate["difficulty"] as String)
            else {
                return nil
            }
            let savedID: String? = candidate["saved_id"]
            if savedID != nil {
                return try Self.fetchByCandidate(db, spaceID: spaceID, candidateID: candidateID)
            }
            let item = DepositedMemoryItem(
                id: id,
                spaceID: spaceID,
                entryID: candidate["entry_id"],
                sourceKind: .candidate,
                sourceCandidateID: candidateID,
                kind: MemoryItemKind(candidateKind),
                text: candidate["text"],
                note: candidate["explanation_native"],
                exampleTarget: candidate["example_target"],
                exampleNative: candidate["example_native"],
                difficulty: difficulty,
                createdAt: now
            )
            try Self.insert(item, using: Self.makeInsertStatement(db))
            return item
        }
    }

    public func softDelete(id: String) async throws {
        guard StorageText.isBindable(id) else { throw StorageTextError.embeddedNUL }
        let now = clock().timeIntervalSince1970
        try await databaseQueue.write { db in
            try db.execute(
                sql: """
                UPDATE memory_items SET soft_deleted_at = ?
                WHERE id = ? AND soft_deleted_at IS NULL
                  AND EXISTS (SELECT 1 FROM language_spaces WHERE id = memory_items.space_id AND deleted_at IS NULL)
                """,
                arguments: [now, id]
            )
        }
    }

    /// Each arm has an equality prefix and one due-date range in the v34
    /// review index. SQLite merges ordered streams and stops at the page limit.
    /// NULL ranks before dates in ascending order. The last two keys break ties.
    /// Only fetch the selected rows' text after limiting the covering index scan.
    /// Rowids are local to this statement and never used as persistent IDs.
    private static let duePageSQL: String = {
        let ranges = ["IS NULL", "<= :now"]
        let pages = ["new", "scheduled"].flatMap { state in
            ranges.map { range in
                """
                SELECT rowid AS ordinal, review_due_at, created_at, review_state FROM memory_items
                WHERE space_id = :space AND soft_deleted_at IS NULL
                  AND review_state = '\(state)' AND review_due_at \(range)
                """
            }
        }
        return """
        WITH page AS MATERIALIZED (
            \(pages.joined(separator: "\nUNION ALL\n"))
            ORDER BY review_due_at, created_at, review_state, ordinal LIMIT :limit
        )
        SELECT m.* FROM page CROSS JOIN memory_items m ON m.rowid = page.ordinal
        ORDER BY page.review_due_at, page.created_at, page.review_state, page.ordinal
        """
    }()

    public func dueItems(spaceID: String, limit: Int, now: Date) async throws -> [DepositedMemoryItem] {
        guard limit > 0 else { return [] }
        return try await databaseQueue.read { db in
            guard try db.hasActiveLanguageSpace(spaceID) else { return [] }
            return try Row.fetchAll(
                db.cachedStatement(sql: Self.duePageSQL),
                arguments: ["space": spaceID, "now": now.timeIntervalSince1970, "limit": limit]
            ).compactMap(Self.item(from:))
        }
    }

    public func recordReviewOutcome(
        item: DepositedMemoryItem, outcome: MemoryReviewOutcome, now: Date
    ) async throws -> DepositedMemoryItem {
        let schedule = MemoryReviewScheduler.schedule(
            state: item.reviewState, rung: item.reviewRung, outcome: outcome, now: now
        )
        return try await applySchedule(schedule, to: item, now: now, incrementReviewCount: true)
    }

    public func markMastered(item: DepositedMemoryItem, now: Date) async throws {
        _ = try await applySchedule(MemoryReviewScheduler.markMastered(now: now), to: item, now: now)
    }

    public func resumeReview(item: DepositedMemoryItem, now: Date) async throws -> DepositedMemoryItem {
        guard item.reviewState == .mastered else { throw MemoryReviewError.changed }
        return try await applySchedule(MemoryReviewScheduler.resumeReview(now: now), to: item, now: nil)
    }

    public func memoryStatistics(spaceID: String, now: Date) async throws -> MemoryStatistics {
        guard StorageText.isBindable(spaceID) else { return .zero }
        let weekStart = Self.startOfWeek(for: now)
        return try await databaseQueue.read { db in
            let statement = try db.cachedStatement(sql: """
            SELECT
                (SELECT count(*) FROM memory_items
                 WHERE space_id = :space AND soft_deleted_at IS NULL
                   AND created_at BETWEEN :week AND :now) AS deposited,
                (SELECT count(*) FROM memory_items
                 WHERE space_id = :space AND soft_deleted_at IS NULL
                   AND review_state IN ('new', 'scheduled') AND review_due_at IS NULL)
              + (SELECT count(*) FROM memory_items
                 WHERE space_id = :space AND soft_deleted_at IS NULL
                   AND review_state IN ('new', 'scheduled') AND review_due_at <= :now) AS due,
                (SELECT count(*) FROM memory_items
                 WHERE space_id = :space AND soft_deleted_at IS NULL AND review_state = 'mastered') AS completed
            FROM language_spaces WHERE id = :space AND deleted_at IS NULL
            """)
            guard let counts = try Row.fetchOne(
                statement,
                arguments: ["space": spaceID, "week": weekStart.timeIntervalSince1970, "now": now.timeIntervalSince1970]
            ) else { return .zero }
            return MemoryStatistics(
                depositedThisWeek: counts["deposited"], dueCount: counts["due"], masteredCount: counts["completed"]
            )
        }
    }
}

extension GRDBMemoryItemRepository {
    @discardableResult
    static func insert(
        _ input: MemoryDepositInput, id: String, now: Date, using statement: Statement
    ) throws -> DepositedMemoryItem {
        let item = DepositedMemoryItem(
            id: id,
            spaceID: input.spaceID,
            entryID: input.entryID,
            sourceKind: .candidate,
            sourceCandidateID: input.sourceCandidateID,
            kind: input.kind,
            text: input.text,
            note: input.note,
            exampleTarget: input.exampleTarget,
            exampleNative: input.exampleNative,
            difficulty: input.difficulty,
            createdAt: now
        )
        try insert(item, using: statement)
        return item
    }

    static func makeInsertStatement(_ db: Database) throws -> Statement {
        try db.makeStatement(
            sql: """
            INSERT INTO memory_items (
                id, space_id, entry_id, source_kind, source_candidate_id, kind, text, note,
                example_target, example_native, difficulty, review_state, review_rung,
                review_due_at, last_reviewed_at, review_count, mastered_at, created_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'new', 0, NULL, NULL, 0, NULL, ?)
            """
        )
    }
}

private extension GRDBMemoryItemRepository {
    static func insert(_ item: DepositedMemoryItem, using statement: Statement) throws {
        guard StorageText.isBindable(
            item.id, item.spaceID, item.entryID, item.sourceCandidateID,
            item.text, item.note, item.exampleTarget, item.exampleNative
        ) else { throw StorageTextError.embeddedNUL }
        try statement.execute(
            arguments: [
                item.id, item.spaceID, item.entryID, item.sourceKind.rawValue, item.sourceCandidateID,
                item.kind.rawValue, item.text, item.note, item.exampleTarget, item.exampleNative,
                item.difficulty.rawValue, item.createdAt.timeIntervalSince1970,
            ]
        )
    }

    /// Compare and write in one statement. A nil review time is reserved for
    /// resuming a mastered card, which preserves the last actual review time.
    func applySchedule(
        _ schedule: MemoryReviewSchedule,
        to card: DepositedMemoryItem,
        now: Date?,
        incrementReviewCount: Bool = false
    ) async throws -> DepositedMemoryItem {
        guard StorageText.isBindable(
            card.id, card.spaceID, card.entryID, card.sourceCandidateID,
            card.text, card.note, card.exampleTarget, card.exampleNative
        ) else { throw MemoryReviewError.changed }
        if let now {
            guard card.reviewState != .mastered, card.reviewDueAt.map({ $0 <= now }) ?? true else {
                throw MemoryReviewError.changed
            }
        }
        return try await databaseQueue.write { db in
            let row = try Row.fetchOne(
                db,
                sql: """
                UPDATE memory_items
                SET review_state = ?, review_rung = ?, review_due_at = ?, mastered_at = ?,
                    last_reviewed_at = COALESCE(?, last_reviewed_at), review_count = review_count + ?
                WHERE id = ? AND space_id = ? AND soft_deleted_at IS NULL
                  AND EXISTS (SELECT 1 FROM language_spaces WHERE id = memory_items.space_id AND deleted_at IS NULL)
                  AND entry_id IS ? AND source_kind = ? AND source_candidate_id IS ?
                  AND kind = ? AND difficulty = ?
                  AND review_state = ? AND review_rung = ? AND review_count = ?
                  AND review_due_at IS ? AND last_reviewed_at IS ? AND mastered_at IS ?
                  AND created_at = ? AND text = ? AND note = ? AND example_target = ? AND example_native = ?
                RETURNING *
                """,
                arguments: [
                    schedule.state.rawValue, schedule.rung, schedule.dueAt?.timeIntervalSince1970,
                    schedule.masteredAt?.timeIntervalSince1970, now?.timeIntervalSince1970,
                    incrementReviewCount ? 1 : 0,
                    card.id, card.spaceID, card.entryID, card.sourceKind.rawValue, card.sourceCandidateID,
                    card.kind.rawValue, card.difficulty.rawValue,
                    card.reviewState.rawValue, card.reviewRung, card.reviewCount,
                    card.reviewDueAt?.timeIntervalSince1970, card.lastReviewedAt?.timeIntervalSince1970,
                    card.masteredAt?.timeIntervalSince1970, card.createdAt.timeIntervalSince1970,
                    card.text, card.note, card.exampleTarget, card.exampleNative,
                ]
            )
            guard let saved = row.flatMap(Self.item(from:)) else { throw MemoryReviewError.changed }
            return saved
        }
    }

    /// Local week start (Monday 00:00 in the current calendar) for the
    /// "deposited this week" stat — computed in Swift, not SQL.
    static func startOfWeek(for now: Date) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2 // Monday
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        return calendar.date(from: components) ?? now
    }

    static func fetchByCandidate(_ db: Database, spaceID: String, candidateID: String) throws -> DepositedMemoryItem? {
        try Row.fetchOne(
            db,
            sql: """
            SELECT * FROM memory_items
            WHERE space_id = ? AND source_candidate_id = ? AND soft_deleted_at IS NULL
            """,
            arguments: [spaceID, candidateID]
        ).flatMap(item(from:))
    }

    static func item(from row: Row) -> DepositedMemoryItem? {
        guard let sourceKind = MemoryItemSourceKind(rawValue: row["source_kind"] as String),
              let kind = MemoryItemKind(rawValue: row["kind"] as String),
              let difficulty = LearningMemoryCandidate.Difficulty(rawValue: row["difficulty"] as String),
              let reviewState = MemoryReviewState(rawValue: row["review_state"] as String)
        else {
            return nil
        }
        return DepositedMemoryItem(
            id: row["id"],
            spaceID: row["space_id"],
            entryID: row["entry_id"],
            sourceKind: sourceKind,
            sourceCandidateID: row["source_candidate_id"],
            kind: kind,
            text: row["text"],
            note: row["note"],
            exampleTarget: row["example_target"],
            exampleNative: row["example_native"],
            difficulty: difficulty,
            reviewState: reviewState,
            reviewRung: row["review_rung"],
            reviewDueAt: (row["review_due_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            lastReviewedAt: (row["last_reviewed_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            reviewCount: row["review_count"],
            masteredAt: (row["mastered_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            createdAt: Date(timeIntervalSince1970: row["created_at"])
        )
    }
}

public extension GRDBMemoryItemRepository {
    func memoryPage(_ request: MemoryPageRequest) async throws -> DepositedMemoryPage {
        guard request.limit > 0, StorageText.isBindable(request.focusedItemID, request.after?.id) else {
            return .empty
        }
        return try await databaseQueue.read { db in
            guard try db.hasActiveLanguageSpace(request.spaceID) else { return .empty }
            var scope = "space_id = ? AND soft_deleted_at IS NULL"
            if request.filter == .mastered { scope += " AND review_state = 'mastered'" }

            // Resolve the search hit in the same snapshot as the first page.
            // Exclude it from all regular pages so it never displaces an anchor.
            var focused: DepositedMemoryItem?
            if request.after == nil, let id = request.focusedItemID {
                focused = try Row.fetchOne(
                    db, sql: "SELECT * FROM memory_items WHERE id = ? AND \(scope)",
                    arguments: [id, request.spaceID]
                ).flatMap(Self.item(from:))
            }
            var arguments: StatementArguments = [request.spaceID, request.focusedItemID]
            scope += " AND id IS NOT ?"
            if let cursor = request.after {
                scope += " AND (created_at, id) < (?, ?)"
                arguments += [cursor.createdAt, cursor.id]
            }
            arguments += [request.limit + 1]
            let rows = try Row.fetchAll(
                db, sql: "SELECT * FROM memory_items WHERE \(scope) ORDER BY created_at DESC, id DESC LIMIT ?",
                arguments: arguments
            )
            let page = rows.prefix(request.limit)
            var next: MemoryPageRequest?
            if rows.count > request.limit, let last = page.last {
                next = request.continuing(after: last["created_at"], id: last["id"])
            }
            return DepositedMemoryPage(items: page.compactMap(Self.item(from:)), focused: focused, next: next)
        }
    }
}
