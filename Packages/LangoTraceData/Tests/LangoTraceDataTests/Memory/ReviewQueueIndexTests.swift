import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Indexed review queue")
struct ReviewQueueIndexTests {
    private let now = Date(timeIntervalSince1970: 100)

    private func database(count: Int, mode: String) throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level, display_name,
             display_name_normalized, created_at, updated_at)
            VALUES ('s', 'zh', 'en', 'b1', 'English', 'english', 0, 0),
                   ('t', 'zh', 'ja', 'a1', 'Japanese', 'japanese', 0, 0)
            """)
            try db.execute(
                sql: """
                WITH RECURSIVE r(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM r WHERE x < :count)
                INSERT INTO memory_items
                (id, space_id, source_kind, kind, text, note, example_target, example_native, difficulty,
                 review_state, review_due_at, created_at, soft_deleted_at)
                SELECT 'm'||x,
                       CASE WHEN :mode = 'mixed' AND x % 7 = 0 THEN 't' ELSE 's' END,
                       'candidate', 'sentence', 'text', '', '', '', 'easy',
                       CASE WHEN :mode = 'new' THEN 'new'
                            WHEN :mode = 'mixed' AND x % 5 = 0 THEN 'mastered'
                            WHEN :mode = 'mixed' AND x % 2 = 0 THEN 'new' ELSE 'scheduled' END,
                       CASE WHEN :mode = 'new' THEN NULL
                            WHEN :mode = 'future' OR (:mode = 'sparse' AND x > 3) THEN 101
                            WHEN :mode = 'mixed' AND x % 3 = 0 THEN NULL
                            ELSE 99 + x % 3 END,
                       x,
                       CASE WHEN :mode = 'mixed' AND x % 11 = 0 THEN 1 END
                FROM r
                """,
                arguments: ["count": count, "mode": mode]
            )
        }
        return database
    }

    @Test("The first page matches a simple reference sort across both states and both date ranges")
    func mixedQueue() async throws {
        let database = try database(count: 101, mode: "mixed")
        let repository = GRDBMemoryItemRepository(database: database)
        let expected = try await database.databaseQueue.read { db in
            try String.fetchAll(db, sql: """
            SELECT id FROM memory_items
            WHERE space_id = 's' AND soft_deleted_at IS NULL AND review_state IN ('new','scheduled')
              AND (review_due_at IS NULL OR review_due_at <= 100)
            ORDER BY (review_due_at IS NULL) DESC, review_due_at, created_at
            """)
        }
        for limit in [0, 1, 5, 10, 31, 200] {
            let result = try await repository.dueItems(spaceID: "s", limit: limit, now: now)
            #expect(result.map(\.id) == Array(expected.prefix(limit)))
        }
        let stats = try await repository.memoryStatistics(spaceID: "s", now: now)
        #expect(stats.dueCount == expected.count)
        #expect(stats.masteredCount > 0)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 's'")
        }
        #expect(try await repository.memoryStatistics(spaceID: "s", now: now) == .zero)
        #expect(try await repository.dueItems(spaceID: "s", limit: 10, now: now).isEmpty)
    }

    @Test("Identical dates have stable prefixes and requests rebind space, time and limit")
    func equalDates() async throws {
        let database = try database(count: 12, mode: "new")
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            UPDATE memory_items SET created_at = 5, review_due_at = 100,
                review_state = CASE WHEN rowid % 2 = 1 THEN 'scheduled' ELSE 'new' END
            """)
            try db.execute(sql: "UPDATE memory_items SET space_id = 't' WHERE id = 'm2'")
        }
        let repository = GRDBMemoryItemRepository(database: database)
        let before = now.addingTimeInterval(-1)
        #expect(try await repository.dueItems(spaceID: "s", limit: 10, now: before).isEmpty)
        let first = try await repository.dueItems(spaceID: "s", limit: 6, now: now)
        #expect(first.map(\.id) == ["m4", "m6", "m8", "m10", "m12", "m1"])
        let other = try await repository.dueItems(spaceID: "t", limit: 2, now: now)
        #expect(other.map(\.id) == ["m2"])
        try await repository.softDelete(id: "m4")
        let next = try await repository.dueItems(spaceID: "s", limit: 2, now: now)
        #expect(next.map(\.id) == ["m6", "m8"])
        #expect(try await repository.memoryStatistics(spaceID: "s", now: now).dueCount == 10)
        #expect(try await repository.memoryStatistics(spaceID: "t", now: before).dueCount == 0)
    }

    @Test("Opt-in local measurement for the same ten-card request")
    func measureQueue() async throws {
        guard ProcessInfo.processInfo.environment["LANGOTRACE_REVIEW_BENCHMARK"] == "1" else { return }
        for (count, mode) in [(10, "new"), (50000, "new"), (50000, "mixed"), (50000, "sparse"), (50000, "future")] {
            let database = try database(count: count, mode: mode)
            let repository = GRDBMemoryItemRepository(database: database)
            var page: [Duration] = []
            var stats: [Duration] = []
            let clock = ContinuousClock()
            for _ in 0 ..< 7 {
                let start = clock.now
                let cards = try await repository.dueItems(spaceID: "s", limit: 10, now: now)
                let middle = clock.now
                let values = try await repository.memoryStatistics(spaceID: "s", now: now)
                let end = clock.now
                #expect(cards.count == min(values.dueCount, 10))
                page.append(start.duration(to: middle))
                stats.append(middle.duration(to: end))
            }
            print("benchmark: first call \(page[0]) / \(stats[0])")
            print("benchmark: \(count) \(mode) page \(page.sorted()[3]) stats \(stats.sorted()[3])")
        }
    }
}
