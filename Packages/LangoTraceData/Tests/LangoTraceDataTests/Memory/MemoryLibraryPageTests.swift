import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Memory library pages")
struct MemoryLibraryPageTests {
    private func database(count: Int) throws -> AppDatabase {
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
                WITH RECURSIVE r(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM r WHERE x < ?)
                INSERT INTO memory_items
                (id, space_id, source_kind, kind, text, note, example_target, example_native, difficulty,
                 review_state, created_at)
                SELECT printf('m%06d', x), 's', 'candidate', 'sentence', 'text', 'note', '', '', 'easy',
                       CASE WHEN x % 2 = 0 THEN 'mastered' ELSE 'new' END,
                       (x / 4) + 0.000000001 FROM r
                """,
                arguments: [count]
            )
        }
        return database
    }

    @Test("Pinned hits outside the first page appear once, even with identical dates")
    func allPages() async throws {
        let repository = try GRDBMemoryItemRepository(database: database(count: 123))
        let expected = try await repository.listMemoryItems(spaceID: "s")
        for filter in [MemoryPageRequest.Filter.all, .mastered] {
            var request = MemoryPageRequest(spaceID: "s", filter: filter, focusedItemID: "m000002", limit: 7)
            var cards: [DepositedMemoryItem] = []
            for _ in 0 ..< 20 {
                let page = try await repository.memoryPage(request)
                #expect(page.items.count <= 7)
                #expect(page.focused?.id == (cards.isEmpty ? "m000002" : nil))
                cards += page.items
                guard let next = page.next else { break }
                request = next
            }
            #expect(cards == expected.filter {
                $0.id != "m000002" && (filter == .all || $0.reviewState == .mastered)
            })
        }
    }

    @Test("An anchor can disappear and a newer record can arrive without shifting the next page")
    func changesBetweenReads() async throws {
        let database = try database(count: 8)
        let repository = GRDBMemoryItemRepository(database: database)
        let page = try await repository.memoryPage(.init(spaceID: "s", limit: 3))
        let next = try #require(page.next)
        try await repository.softDelete(id: "m000006")
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE memory_items SET created_at = 99 WHERE id = 'm000001'")
        }
        let more = try await repository.memoryPage(next)
        #expect(more.items.map(\.id) == ["m000005", "m000004", "m000003"])
    }

    @Test("Pins, rows and continuations stay inside the active space and selected scope")
    func boundaries() async throws {
        let database = try database(count: 4)
        let repository = GRDBMemoryItemRepository(database: database)
        let request = MemoryPageRequest(spaceID: "s", filter: .mastered, focusedItemID: "m000003")
        let page = try await repository.memoryPage(request)
        #expect(page.focused == nil)
        #expect(page.items.map(\.id) == ["m000004", "m000002"])
        #expect(page.next == nil)
        let empty = try await repository.memoryPage(.init(spaceID: "t", focusedItemID: "m000004"))
        #expect(empty == .empty)
        try await repository.softDelete(id: "m000004")
        let removed = try await repository.memoryPage(.init(spaceID: "s", focusedItemID: "m000004"))
        #expect(removed.focused == nil)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 's'")
        }
        #expect(try await repository.memoryPage(request) == .empty)
    }

    @Test("A pinned first row never consumes a page slot or creates a spurious continuation")
    func exactPage() async throws {
        let repository = try GRDBMemoryItemRepository(database: database(count: 51))
        let request = MemoryPageRequest(spaceID: "s", focusedItemID: "m000051", limit: .max)
        let first = try await repository.memoryPage(request)
        #expect(first.focused?.id == "m000051")
        #expect(first.items.count == 50)
        #expect(first.items.first?.id == "m000050")
        #expect(first.next == nil)
        let zero = try await repository.memoryPage(.init(spaceID: "s", focusedItemID: "m000051", limit: 0))
        #expect(zero == .empty)
    }

    @Test("Removing a space between pages blocks the existing continuation")
    func invalidatedContinuation() async throws {
        let database = try database(count: 51)
        let repository = GRDBMemoryItemRepository(database: database)
        let page = try await repository.memoryPage(.init(spaceID: "s"))
        let next = try #require(page.next)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 2 WHERE id = 's'")
        }
        #expect(try await repository.memoryPage(next) == .empty)
    }

    @Test("Opt-in median of a full read and a 50-card first page")
    func measure() async throws {
        guard ProcessInfo.processInfo.environment["LANGOTRACE_MEMORY_PAGE_BENCHMARK"] == "1" else { return }
        for count in [10, 10000] {
            let repository = try GRDBMemoryItemRepository(database: database(count: count))
            let clock = ContinuousClock()
            var full: [Duration] = []
            var first: [Duration] = []
            for _ in 0 ..< 7 {
                let start = clock.now
                let rows = try await repository.listMemoryItems(spaceID: "s")
                let middle = clock.now
                let page = try await repository.memoryPage(.init(spaceID: "s"))
                let finish = clock.now
                #expect(page.items == Array(rows.prefix(50)))
                full.append(start.duration(to: middle))
                first.append(middle.duration(to: finish))
            }
            print("benchmark: \(count) rows full \(full.sorted()[3]) page \(first.sorted()[3])")
        }
    }
}
