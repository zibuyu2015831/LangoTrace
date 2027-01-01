import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Local search windows")
struct LocalSearchWindowTests {
    /// These fixtures write index rows directly, so first mark the empty source space current.
    private func prepare(_ database: AppDatabase, spaceID: String) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO language_spaces
                (id, native_language_code, target_language_code, level,
                 display_name, display_name_normalized, created_at, updated_at)
                VALUES (?, 'zh-Hans', 'en', 'b1', ?, ?, 0, 0)
                """,
                arguments: [spaceID, spaceID, spaceID]
            )
        }
        try await GRDBLocalSearchRepository(database: database).ensureSearchIndex(spaceID: spaceID)
    }

    @Test("Stable group order and literal matching with interleaved hits")
    func groupedSearch() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "active")
        try await database.writer.write { db in
            for index in 0 ..< 8 {
                for kind in SearchObjectKind.allCases.reversed() {
                    try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                        kind: kind, objectID: "item-\(index)", spaceID: index == 0 ? "other" : "active",
                        title: "abc", body: index == 1 ? "abc" : "abc%_\\猫",
                        readingBlockIndex: kind == .readingDocument ? index : nil
                    ), in: db)
                }
            }
        }
        let repository = GRDBLocalSearchRepository(database: database)
        for term in ["猫", "%", "_", "\\", "%_", "bc%"] {
            let result = try await repository.search(query: term, spaceID: "active", perGroupLimit: 2)
            #expect(result.groups.map(\.kind) == SearchObjectKind.allCases)
            for group in result.groups {
                #expect(group.hits.map(\.objectID) == ["item-2", "item-3"])
                #expect(group.hits.allSatisfy { $0.spaceID == "active" })
                if group.kind == .readingDocument {
                    #expect(group.hits.compactMap(\.readingBlockIndex) == [2, 3])
                }
            }
        }
    }

    @Test("A short search stops evaluating rows after every group fills")
    func stopsAtLimit() async throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            // Private in-memory fixture only. LIKE(pattern, value, escape)
            // fails deterministically if the database evaluates the extra row.
            db.add(function: DatabaseFunction("like", argumentCount: 3) { values in
                if String.fromDatabaseValue(values[1]) == "after" { throw ExcessScan() }
                return String.fromDatabaseValue(values[1]) == "a"
            })
        }
        let database = try AppDatabase(databaseQueue: DatabaseQueue(configuration: configuration))
        try await prepare(database, spaceID: "s")
        try await database.writer.write { db in
            for kind in SearchObjectKind.allCases {
                try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                    kind: kind, objectID: kind.rawValue, spaceID: "s", title: "a", body: "a"
                ), in: db)
            }
            try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                kind: .entry, objectID: "extra", spaceID: "s", title: "after", body: "after"
            ), in: db)
        }
        let repository = GRDBLocalSearchRepository(database: database)
        let result = try await repository.search(query: "a", spaceID: "s", perGroupLimit: 1)
        #expect(result.groups.map(\.kind) == SearchObjectKind.allCases)
    }

    @Test("FTS returns the best rank even when the strongest match is last")
    func ranksBeforeLimiting() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        try await database.writer.write { db in
            for kind in SearchObjectKind.allCases {
                for index in 0 ..< 12 {
                    let text = index == 11 ? "coffee coffee coffee" : "coffee and tea with friends"
                    try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                        kind: kind, objectID: "rank-\(index)", spaceID: "s", title: "", body: text
                    ), in: db)
                }
            }
        }
        let repository = GRDBLocalSearchRepository(database: database)
        let result = try await repository.search(query: "coffee", spaceID: "s", perGroupLimit: 2)
        #expect(result.groups.count == 3)
        for group in result.groups {
            #expect(group.hits.map(\.objectID) == ["rank-11", "rank-0"])
        }
    }

    private struct ExcessScan: Error {}

    @Test(
        "Dense, sparse and missing-group costs",
        .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_SEARCH_BENCHMARK"] == "1")
    )
    func costs() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        let repository = GRDBLocalSearchRepository(database: database)
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM series WHERE n < 5999)
            INSERT INTO search_index (object_kind, object_id, space_id, title, body)
            SELECT CASE n % 3 WHEN 0 THEN 'entry' WHEN 1 THEN 'readingDocument' ELSE 'memoryItem' END,
                   'id' || n, 's', 'title', '猫 common ' || printf('%0600d', n)
                      || CASE WHEN n % 3 = 0 THEN '狗' ELSE '' END FROM series
            """)
        }
        let clock = ContinuousClock()
        for term in ["猫", "狗", "空", "common"] {
            var samples: [Duration] = []
            for _ in 0 ..< 7 {
                let elapsed = try await clock.measure {
                    let result = try await repository.search(query: term, spaceID: "s", perGroupLimit: 5)
                    #expect(result.groups.count == (term == "空" ? 0 : term == "狗" ? 1 : 3))
                }
                samples.append(elapsed)
            }
            print("benchmark: \(term) median \(samples.sorted()[3])")
        }
    }
}
