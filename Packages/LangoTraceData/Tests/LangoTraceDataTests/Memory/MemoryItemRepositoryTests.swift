import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import SQLite3
import Testing

/// Covers the E7 memory deposit infrastructure: the v26 schema, idempotent
/// candidate deposit, soft delete, and the deposited-candidate / deposited-entry
/// projections that drive the "已加入" state and the `settled` timeline filter.
@Suite("Memory item repository")
struct MemoryItemRepositoryTests {
    private func makeDatabase() throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO language_spaces
                (id, native_language_code, target_language_code, level, display_name,
                 display_name_normalized, created_at, updated_at)
                VALUES ('space-1', 'zh-Hans', 'en', 'b1', 's', 's', 0, 0)
                """
            )
            try db.execute(
                sql: """
                INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
                VALUES ('entry-1', 'space-1', 'T', 'B', 'typedText', '生活', 0, 0)
                """
            )
        }
        return database
    }

    private func input(candidateID: String = "cand-1", entryID: String = "entry-1") -> MemoryDepositInput {
        MemoryDepositInput(
            spaceID: "space-1",
            entryID: entryID,
            sourceCandidateID: candidateID,
            kind: .wordPhrase,
            text: "croissant",
            note: "a pastry",
            exampleTarget: "I ate a croissant.",
            exampleNative: "我吃了可颂。",
            difficulty: .medium
        )
    }

    @Test("v26 migration creates the memory_items table with the review columns")
    func migrationCreatesMemoryItemsTable() async throws {
        let database = try makeDatabase()
        let columns = try await database.databaseQueue.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(memory_items)").map { $0["name"] as String }
        }
        for required in [
            "review_state", "review_rung", "review_due_at", "last_reviewed_at", "review_count", "mastered_at",
        ] {
            #expect(columns.contains(required))
        }
    }

    @Test("a candidate deposit persists and lists with new review state")
    func depositPersists() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let deposited = try await repository.deposit(input())
        #expect(deposited.reviewState == .new)
        #expect(deposited.kind == .wordPhrase)
        let listed = try await repository.listMemoryItems(spaceID: "space-1")
        #expect(listed.map(\.id) == [deposited.id])
    }

    @Test("depositing the same candidate twice is idempotent")
    func depositIsIdempotent() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let first = try await repository.deposit(input())
        let second = try await repository.deposit(input())
        #expect(first.id == second.id)
        #expect(try await repository.listMemoryItems(spaceID: "space-1").count == 1)
    }

    @Test("deposited candidate ids and entry ids reflect deposits")
    func depositedProjections() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        _ = try await repository.deposit(input(candidateID: "cand-1"))
        #expect(try await repository.depositedCandidateIDs(spaceID: "space-1") == ["cand-1"])
        #expect(try await repository.depositedEntryIDs(spaceID: "space-1") == ["entry-1"])
    }

    // MARK: - Companion conversation candidate deposit (LM03-S3b-2)

    private func companionCandidate(
        id: String = "ccand-1", kind: LearningMemoryCandidate.Kind = .word
    ) -> CompanionMemoryCandidate {
        CompanionMemoryCandidate(
            id: id, kind: kind, text: " via the chat", explanationNative: "来自聊天",
            exampleTarget: "We chatted.", exampleNative: "我们聊了天。", createdAt: .init(timeIntervalSince1970: 0)
        )
    }

    @Test("a companion candidate deposits with NULL entry_id and source_kind candidate")
    func companionCandidateDepositsWithNullEntry() async throws {
        let database = try makeDatabase()
        let repository = try GRDBMemoryItemRepository(database: database)
        let deposited = try await repository.deposit(
            MemoryDepositInput(companionCandidate: companionCandidate(), spaceID: "space-1")
        )
        #expect(deposited.entryID == nil) // conversation candidate has no owning entry
        #expect(deposited.sourceKind == .candidate)
        #expect(deposited.kind == .wordPhrase)
        #expect(deposited.reviewState == .new)
        // entry_id is persisted as NULL.
        let entryIDIsNull = try await database.databaseQueue.read { db in
            try Bool.fetchOne(
                db,
                sql: "SELECT entry_id IS NULL FROM memory_items WHERE id = ?",
                arguments: [deposited.id]
            )
        }
        #expect(entryIDIsNull == true)
    }

    @Test("companion candidate deposit is idempotent on the same candidate id")
    func companionCandidateDepositIdempotent() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let first = try await repository.deposit(
            MemoryDepositInput(companionCandidate: companionCandidate(), spaceID: "space-1")
        )
        let second = try await repository.deposit(
            MemoryDepositInput(companionCandidate: companionCandidate(), spaceID: "space-1")
        )
        #expect(first.id == second.id)
        #expect(try await repository.listMemoryItems(spaceID: "space-1").count == 1)
        #expect(try await repository.depositedCandidateIDs(spaceID: "space-1") == ["ccand-1"])
    }

    @Test("soft delete removes an item from the list and projections")
    func softDeleteHides() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let deposited = try await repository.deposit(input())
        try await repository.softDelete(id: deposited.id)
        #expect(try await repository.listMemoryItems(spaceID: "space-1").isEmpty)
        #expect(try await repository.depositedEntryIDs(spaceID: "space-1").isEmpty)
    }

    @Test("a freshly deposited item is immediately due for review")
    func freshDepositIsDue() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let deposited = try await repository.deposit(input())
        let due = try await repository.dueItems(spaceID: "space-1", limit: 10, now: now)
        #expect(due.map(\.id) == [deposited.id])
    }

    @Test("recording 'remembered' advances state out of the immediate due window and bumps the count")
    func recordRememberedAdvances() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let deposited = try await repository.deposit(input())
        let updated = try await repository.recordReviewOutcome(item: deposited, outcome: .remembered, now: now)
        #expect(updated.reviewState == .scheduled)
        #expect(updated.reviewCount == 1)
        #expect(try await repository.dueItems(spaceID: "space-1", limit: 10, now: now).isEmpty)
    }

    @Test("The same card cannot be reviewed twice or mastered after another window scheduled it")
    func staleCard() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let item = try await repository.deposit(input())
        let saved = try await repository.recordReviewOutcome(item: item, outcome: .remembered, now: now)
        let later = now.addingTimeInterval(2 * 86400)
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.recordReviewOutcome(item: item, outcome: .needsAnotherLook, now: later)
        }
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.markMastered(item: item, now: later)
        }
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.recordReviewOutcome(item: saved, outcome: .remembered, now: now)
        }
        #expect(try await repository.listMemoryItems(spaceID: "space-1") == [saved])
        let next = try await repository.recordReviewOutcome(item: saved, outcome: .remembered, now: later)
        #expect(next.reviewCount == 2)
        #expect(next.reviewRung == 1)
    }

    @Test("Two simultaneous answers commit once even when both use the same timestamp")
    func concurrentAnswers() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let item = try await repository.deposit(input())
        let now = Date()
        let saves = try await withThrowingTaskGroup(of: Int.self) { group in
            for outcome in MemoryReviewOutcome.allCases {
                group.addTask {
                    do {
                        _ = try await repository.recordReviewOutcome(item: item, outcome: outcome, now: now)
                        return 1
                    } catch MemoryReviewError.changed {
                        return 0
                    }
                }
            }
            var total = 0
            for try await count in group { total += count }
            return total
        }
        #expect(saves == 1)
        let current = try #require(try await repository.listMemoryItems(spaceID: item.spaceID).first)
        #expect(current.reviewCount == 1)
        #expect(current.reviewRung == 0)
    }

    @Test("Deleted items, inactive spaces and edited cards cannot be counted as reviewed")
    func invalidatedReview() async throws {
        let database = try makeDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        let now = Date()
        let item = try await repository.deposit(input())
        var edited = item
        edited.note = "changed"
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.markMastered(item: edited, now: now)
        }
        let removed = try await repository.deposit(input(candidateID: "gone"))
        try await repository.softDelete(id: removed.id)
        try await Self.rejectReview(removed, in: repository, at: now)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 42 WHERE id = 'space-1'")
        }
        try await Self.rejectReview(item, in: repository, at: now)
        #expect(try await repository.dueItems(spaceID: item.spaceID, limit: 10, now: now).isEmpty)
    }

    private static func rejectReview(
        _ item: DepositedMemoryItem, in repository: GRDBMemoryItemRepository, at now: Date
    ) async throws {
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.recordReviewOutcome(item: item, outcome: .remembered, now: now)
        }
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.markMastered(item: item, now: now)
        }
    }

    @Test("This week includes local Monday and now but excludes later imported timestamps")
    func weekBoundary() async throws {
        let database = try makeDatabase()
        let calendar = Calendar(identifier: .gregorian)
        let monday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        let now = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let times = [
            monday.addingTimeInterval(-1), monday, now, now.addingTimeInterval(1), now.addingTimeInterval(864_000),
        ]
        for (index, date) in times.enumerated() {
            let repository = GRDBMemoryItemRepository(database: database, clock: { date })
            _ = try await repository.deposit(input(candidateID: String(index)))
        }
        let repository = GRDBMemoryItemRepository(database: database)
        let stats = try await repository.memoryStatistics(spaceID: "space-1", now: now)
        #expect(stats.depositedThisWeek == 2)
        #expect(stats.dueCount == times.count)
    }

    @Test("statistics report deposited-this-week, due and mastered counts")
    func statistics() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let repository = try GRDBMemoryItemRepository(database: makeDatabase(), clock: { now })
        let first = try await repository.deposit(input(candidateID: "c-a"))
        _ = try await repository.deposit(input(candidateID: "c-b"))
        try await repository.markMastered(item: first, now: now)

        let stats = try await repository.memoryStatistics(spaceID: "space-1", now: now)
        #expect(stats.depositedThisWeek == 2)
        #expect(stats.masteredCount == 1)
        #expect(stats.dueCount == 1)
    }

    @Test("resume review brings a mastered item back into the due queue")
    func resumeReviewRequeues() async throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let deposited = try await repository.deposit(input())
        let earlier = try await repository.recordReviewOutcome(
            item: deposited, outcome: .remembered, now: now.addingTimeInterval(-2 * 86400)
        )
        let completionTime = now.addingTimeInterval(-3600)
        try await repository.markMastered(item: earlier, now: completionTime)
        #expect(try await repository.dueItems(spaceID: "space-1", limit: 10, now: now).isEmpty)
        let completed = try #require(try await repository.listMemoryItems(spaceID: "space-1").first)
        let resumed = try await repository.resumeReview(item: completed, now: now)
        #expect(resumed.reviewState == .scheduled)
        #expect(resumed.reviewDueAt == now.addingTimeInterval(86400))
        #expect(resumed.masteredAt == nil)
        #expect(resumed.reviewCount == 1)
        #expect(resumed.lastReviewedAt == completionTime)
        #expect(try await repository.listMemoryItems(spaceID: "space-1") == [resumed])
        #expect(try await repository.dueItems(spaceID: "space-1", limit: 10, now: now).isEmpty)
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.resumeReview(item: completed, now: now)
        }
        let later = now.addingTimeInterval(2 * 86400)
        #expect(try await repository.dueItems(spaceID: "space-1", limit: 10, now: later).map(\.id) == [deposited.id])
    }

    @Test("candidate kinds map onto the two deposit kinds")
    func candidateKindMapping() {
        #expect(MemoryItemKind(.word) == .wordPhrase)
        #expect(MemoryItemKind(.phrase) == .wordPhrase)
        #expect(MemoryItemKind(.sentencePattern) == .sentence)
        #expect(MemoryItemKind(.grammarPoint) == .sentence)
        #expect(MemoryItemKind(.errorPattern) == .sentence)
    }
}

extension MemoryItemRepositoryTests {
    private func makeCandidateDatabase() async throws -> AppDatabase {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO learning_materials (
                id, entry_id, space_id, input_kind, prompt_mode, learning_text, original_generated_text,
                analysis_source_hash, analysis_status, prompt_id, prompt_version, provider_preset_id,
                model_name, is_current, created_at, updated_at
            ) VALUES ('mat-1','entry-1','space-1','nativeRecord','automaticLearningMaterial','text','text',
                'h','fresh','p','1','openai','m',1,0,0)
            """)
            try db.execute(sql: """
            INSERT INTO memory_candidates (
                id, space_id, entry_id, material_id, kind, text, explanation_native,
                example_target, example_native, difficulty, status, created_at, updated_at
            ) VALUES ('cand-x','space-1','entry-1','mat-1','grammarPoint','present perfect','recent past',
                'I have eaten','我吃过了','medium','candidate',0,0)
            """)
        }
        return database
    }

    @Test("Badges only include saved current entry candidates in a live space")
    func entryBadges() async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1").isEmpty)
        _ = try await repository.deposit(input(candidateID: "unrelated"))
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1").isEmpty)
        let item = try #require(try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1"))
        #expect(try await repository.depositedCandidateIDs(spaceID: "space-1") == ["cand-x", "unrelated"])
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1") == ["cand-x"])
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "other").isEmpty)
        try await repository.softDelete(id: item.id)
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1").isEmpty)
    }

    @Test("Removing the space hides even a matching live badge")
    func deletedSpaceBadges() async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        _ = try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1")
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1")
        }
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1").isEmpty)
    }

    @Test("Cancelling a badge read cannot return partial results")
    func cancelledBadges() async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        await #expect(throws: CancellationError.self) {
            try await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                _ = try await repository.depositedEntryCandidateIDs(spaceID: "space-1")
            }.value
        }
    }

    @Test("An imported-only or removed library skips candidate traversal", arguments: [true, false])
    func badgeFastExit(imported: Bool) async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        _ = try await repository.deposit(input(candidateID: "cand-x"))
        try await database.databaseQueue.write { db in
            try db.execute(sql: imported
                ? "UPDATE memory_items SET source_candidate_id = NULL"
                : "UPDATE memory_items SET soft_deleted_at = 1")
            let query = try db.makeStatement(sql: ActiveMemoryCandidateQuery.depositedIDs)
            func steps() throws -> Int32 {
                let ids = try String.fetchAll(query, arguments: ["space-1"])
                #expect(ids.isEmpty)
                return sqlite3_stmt_status(query.sqliteStatement, SQLITE_STMTSTATUS_VM_STEP, 1)
            }
            let baseline = try steps()
            try db.execute(sql: """
            WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i + 1 FROM seq WHERE i < 64)
            INSERT INTO memory_candidates (
                id, space_id, entry_id, material_id, kind, text, explanation_native,
                example_target, example_native, difficulty, status, created_at, updated_at
            )
            SELECT 'extra-' || i, 'space-1', 'entry-1', 'mat-1', 'phrase', 'text', '', '', '',
                   'easy', 'candidate', 0, 0 FROM seq
            """)
            let afterGrowth = try steps()
            #expect(afterGrowth == baseline)
        }

        _ = try await repository.depositCandidate(candidateID: "extra-64", spaceID: "space-1")
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1") == ["extra-64"])
    }

    @Test("Badge reads discard unsaved candidates before checking their entry and material")
    func sparseBadgePlan() async throws {
        let database = try await makeCandidateDatabase()
        try await database.databaseQueue.read { db in
            let plan = try Row.fetchAll(
                db, sql: "EXPLAIN QUERY PLAN " + ActiveMemoryCandidateQuery.depositedIDs, arguments: ["space-1"]
            ).map { $0["detail"] as String }
            let badge = try #require(plan.firstIndex { $0.contains("SEARCH saved ") })
            let owner = try #require(plan.firstIndex { $0.contains("SEARCH e ") })
            let material = try #require(plan.firstIndex { $0.contains("idx_learning_materials_current_per_entry") })
            #expect(badge < owner)
            #expect(badge < material)
            #expect(plan[badge].contains("idx_memory_items_candidate_dedupe"))
        }
    }

    @Test("Candidate joins do not rescan the full material history for every row")
    func boundedCandidateJoins() async throws {
        let database = try await makeCandidateDatabase()
        try await database.databaseQueue.read { db in
            for (query, arguments) in [
                (ActiveMemoryCandidateQuery.list, ["space-1"]),
                (ActiveMemoryCandidateQuery.depositedIDs, ["space-1"]),
                (ActiveMemoryCandidateQuery.forDeposit, ["space-1", "cand-x"]),
            ] {
                let plan = try Row.fetchAll(
                    db, sql: "EXPLAIN QUERY PLAN " + query, arguments: StatementArguments(arguments)
                ).map { $0["detail"] as String }
                #expect(plan.contains { $0.contains("idx_learning_materials_current_per_entry") })
                #expect(!plan.contains { $0.contains("USE TEMP B-TREE") })
                #expect(plan.contains { $0.contains("idx_memory_items_candidate_dedupe") })
            }
        }
    }

    @Test("Candidate lists and new deposits require the same current source", arguments: [
        "UPDATE entries SET deleted_at = 1",
        "UPDATE learning_materials SET deleted_at = 1",
        "UPDATE learning_materials SET is_current = 0",
        "UPDATE language_spaces SET deleted_at = 1",
        "UPDATE entries SET space_id = 'space-2'",
        "UPDATE learning_materials SET space_id = 'space-2'",
        "UPDATE memory_candidates SET entry_id = 'entry-2'",
    ])
    func inactiveCandidate(_ change: String) async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        let bridge = GRDBLearningContentRepository(database: database)
        let reader = LearningContentProjectionReader(database: database)
        #expect(try bridge.memoryItems(for: "space-1").map(\.id) == ["cand-x"])
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level, display_name,
             display_name_normalized, created_at, updated_at)
            VALUES ('space-2', 'zh-Hans', 'ja', 'b1', 't', 't', 0, 0)
            """)
            try db.execute(sql: """
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
            VALUES ('entry-2', 'space-1', 'T', 'B', 'typedText', 'test', 0, 0)
            """)
            try db.execute(sql: change)
        }
        #expect(try bridge.memoryItems(for: "space-1").isEmpty)
        let projection = try await reader.load(spaceID: "space-1")
        #expect(projection.memoryItems.isEmpty)
        #expect(try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1") == nil)
        #expect(try await repository.listMemoryItems(spaceID: "space-1").isEmpty)
    }

    @Test("depositCandidate resolves the full candidate from storage and deposits")
    func depositCandidateResolvesAndDeposits() async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        let deposited = try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1")
        #expect(deposited?.kind == .sentence)
        #expect(deposited?.text == "present perfect")
        #expect(deposited?.entryID == "entry-1")
        // Idempotent: a second deposit returns the same row.
        let again = try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1")
        #expect(again?.id == deposited?.id)
        #expect(try await repository.listMemoryItems(spaceID: "space-1").count == 1)
    }

    @Test("A removed card cannot be silently recreated from a stale candidate")
    func removedCandidate() async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        let item = try #require(try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1"))
        try await repository.softDelete(id: item.id)
        let reader = LearningContentProjectionReader(database: database)
        #expect(try await reader.load(spaceID: "space-1").memoryItems.isEmpty)
        #expect(try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1") == nil)
        #expect(try await repository.listMemoryItems(spaceID: "space-1").isEmpty)
    }

    @Test("Dropping the source leaves an existing card intact but prevents a new save")
    func supersededCandidate() async throws {
        let database = try await makeCandidateDatabase()
        let repository = GRDBMemoryItemRepository(database: database)
        let item = try #require(try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1"))
        let before = try await repository.listMemoryItems(spaceID: "space-1")
        #expect(before.map(\.id) == [item.id])
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE learning_materials SET is_current = 0")
        }
        #expect(try await repository.depositCandidate(candidateID: "cand-x", spaceID: "space-1") == nil)
        #expect(try await repository.depositedEntryCandidateIDs(spaceID: "space-1").isEmpty)
        #expect(try await repository.listMemoryItems(spaceID: "space-1") == before)
    }

    @Test("depositCandidate returns nil for an unknown candidate")
    func depositCandidateUnknownReturnsNil() async throws {
        let repository = try GRDBMemoryItemRepository(database: makeDatabase())
        let result = try await repository.depositCandidate(candidateID: "missing", spaceID: "space-1")
        #expect(result == nil)
    }
}
