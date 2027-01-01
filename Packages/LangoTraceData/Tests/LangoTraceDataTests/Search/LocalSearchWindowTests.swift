import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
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

    /// Mirror the row map produced by the repository. Fixtures also include
    /// rows outside the active language space.
    private func mapRows(_ db: Database) throws {
        try db.execute(sql: """
        INSERT INTO search_index_objects(space_id, object_kind, object_id, fts_rowid)
        SELECT space_id, object_kind, object_id, rowid FROM search_index
        WHERE space_id IN (SELECT id FROM language_spaces)
        """)
    }

    @Test("Stable group order and literal matching with interleaved hits")
    func groupedSearch() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "active")
        try await prepare(database, spaceID: "other")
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
            try mapRows(db)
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

    @Test("A full group stops before the next candidate even if another group is empty", arguments: [true, false])
    func stopsAtLimit(includeOtherGroups: Bool) async throws {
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
            for kind in SearchObjectKind.allCases where includeOtherGroups || kind == .entry {
                try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                    kind: kind, objectID: kind.rawValue, spaceID: "s", title: "a", body: "a"
                ), in: db)
            }
            try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                kind: .entry, objectID: "extra", spaceID: "s", title: "after", body: "after"
            ), in: db)
            try mapRows(db)
        }
        let repository = GRDBLocalSearchRepository(database: database)
        let result = try await repository.search(query: "a", spaceID: "s", perGroupLimit: 1)
        #expect(result.groups.map(\.kind) == (includeOtherGroups ? SearchObjectKind.allCases : [.entry]))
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
            try mapRows(db)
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
            try mapRows(db)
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

    @Test(
        "Short queries in a large library with only entries",
        .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_SEARCH_BENCHMARK"] == "1")
    )
    func entriesOnlyCosts() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        let repository = GRDBLocalSearchRepository(database: database)
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM series WHERE n < 19999)
            INSERT INTO search_index (object_kind, object_id, space_id, title, body)
            SELECT 'entry', 'id' || n, 's', 'title', '日常 ' || printf('%0600d', n) FROM series
            """)
            try mapRows(db)
        }
        for term in ["日常", "空"] {
            var samples: [Duration] = []
            for _ in 0 ..< 7 {
                let elapsed = try await ContinuousClock().measure {
                    let result = try await repository.search(query: term, spaceID: "s", perGroupLimit: 5)
                    #expect(result.groups.first?.hits.count ?? 0 == (term == "空" ? 0 : 5))
                }
                samples.append(elapsed)
            }
            print("benchmark: entries only \(term) median \(samples.sorted()[3])")
        }
    }
}

extension LocalSearchTests {
    @Test("v39 orders an existing current v38 map without rebuilding its FTS content")
    func shortSearchUpgrade() async throws {
        let queue = try DatabaseQueue()
        try AppDatabase.makeMigrator().migrate(queue, upTo: "v38_add_search_index_objects")
        try await queue.write { db in
            try insertSpace(db, id: "s")
            try insertEntry(db, id: "first", spaceID: "s", title: "", body: "入口")
            try db.execute(sql: """
            INSERT INTO search_index(rowid, space_id, object_kind, object_id, title, body)
            VALUES (81, 's', 'entry', 'first', '', '入口');
            INSERT INTO search_index_objects(space_id, object_kind, object_id, fts_rowid)
            VALUES ('s', 'entry', 'first', 81);
            UPDATE search_index_space_state SET index_schema_version = ?, indexed_source_revision = source_revision
            WHERE space_id = 's';
            CREATE INDEX idx_short_search_order ON search_index_objects(pending);
            CREATE TRIGGER prevent_rebuild BEFORE DELETE ON search_index_objects
            BEGIN SELECT RAISE(ABORT, 'unexpected rebuild'); END;
            """, arguments: [AppDatabase.localSearchIndexSchemaVersion])
        }
        // A name collision must abort the migration. After removing the
        // obstacle, upgrading the same store must build the correct index.
        #expect(throws: DatabaseError.self) { _ = try AppDatabase(databaseQueue: queue) }
        try await queue.write { db in
            #expect(try Int.fetchOne(db, sql: "SELECT count(*) FROM entries") == 1)
            try db.execute(sql: "DROP INDEX idx_short_search_order")
        }
        let database = try AppDatabase(databaseQueue: queue)
        let search = GRDBLocalSearchRepository(database: database)
        let result = try await search.search(query: "入口", spaceID: "s", perGroupLimit: 1)
        #expect(result.groups.first?.hits.map(\.objectID) == ["first"])
        try await queue.read { db throws in
            #expect(try Int.fetchOne(db, sql: "SELECT rowid FROM search_index") == 81)
            let names = try db.indexes(on: "search_index_objects").map(\.name)
            #expect(names.contains("idx_short_search_order"))
        }
    }

    @Test("A stale mapping cannot redirect a short search to another object or space")
    func shortSearchReferences() async throws {
        let database = try makeDatabase()
        let search = GRDBLocalSearchRepository(database: database)
        try await database.writer.write { db in
            try insertEntry(db, id: "one", spaceID: "space-en", title: "", body: "一")
            try insertEntry(db, id: "two", spaceID: "space-en", title: "", body: "二")
            try insertEntry(db, id: "other", spaceID: "space-ja", title: "", body: "三")
        }
        for id in ["space-en", "space-ja"] { try await search.ensureSearchIndex(spaceID: id) }
        try await database.writer.write { db in
            try db.execute(sql: """
            UPDATE search_index_objects SET fts_rowid =
                (SELECT rowid FROM search_index WHERE object_id = 'two') WHERE object_id = 'one';
            UPDATE search_index_objects SET fts_rowid =
                (SELECT rowid FROM search_index WHERE object_id = 'other') WHERE object_id = 'two';
            """)
        }
        for term in ["二", "三"] {
            #expect(try await search.search(query: term, spaceID: "space-en", perGroupLimit: 5).isEmpty)
        }
        try await search.rebuildSearchIndex(spaceID: "space-en")
        #expect(try await !search.search(query: "二", spaceID: "space-en", perGroupLimit: 5).isEmpty)
    }
}

extension LocalSearchWindowTests {
    @Test("Contiguous, sparse and final partial windows preserve order, literal matching and remaining quota")
    func crossesWindows() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        try await prepare(database, spaceID: "other")
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM series WHERE n < 2052)
            INSERT INTO search_index (rowid, object_kind, object_id, space_id, title, body)
            SELECT n, 'entry', 'e' || n, CASE n WHEN 1026 THEN 'other' ELSE 's' END,
                   CASE n WHEN 1025 THEN '颗%' ELSE '' END,
                   CASE WHEN n IN (1024, 1026, 2049, 2050, 2052) THEN '颗%' ELSE '颗粒' END
            FROM series;
            """)
            try mapRows(db)
        }
        let search = GRDBLocalSearchRepository(database: database)
        let expected = ["e1024", "e1025", "e2049", "e2050", "e2052"]
        for limit in [1, 2, 3, 4, 5, Int.max] {
            let result = try await search.search(query: "颗%", spaceID: "s", perGroupLimit: limit)
            #expect(result.groups.first?.hits.map(\.objectID) == Array(expected.prefix(limit)))
        }
        let other = try await search.search(query: "颗%", spaceID: "other", perGroupLimit: 1)
        #expect(other.groups.first?.hits.map(\.objectID) == ["e1026"])
    }

    @Test("Ordered bounds and sparse reads use the mapping index without sorting candidates")
    func shortSearchPlan() async throws {
        let database = try AppDatabase.inMemory()
        try await database.writer.read { db throws in
            let queries: [(String, StatementArguments)] = [
                (GRDBLocalSearchRepository.shortWindowSQL, ["s", "entry", 1, 0]),
                (ShortSearchSQL.folded.sparse, [1, 500, "%a%", "s", "entry", 5]),
                (ShortSearchSQL.folded.contiguous, [1, 500, "%a%", "s", "entry", 5]),
                (ShortSearchSQL.literal.sparse, [1, 500, "猫", "s", "entry", 5]),
                (ShortSearchSQL.literal.contiguous, [1, 500, "猫", "s", "entry", 5]),
            ]
            for (query, arguments) in queries {
                let plan = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + query, arguments: arguments)
                let steps = plan.map { $0["detail"] as String }
                // The contiguous path checks identity by the exact primary key.
                // Some SQLite releases prefer the equivalent covering index.
                let byID = [ShortSearchSQL.literal.contiguous, ShortSearchSQL.folded.contiguous].contains(query)
                #expect(steps.contains {
                    $0.contains("idx_short_search_order") || (byID && $0.contains("USING PRIMARY KEY"))
                })
                #expect(!steps.contains { $0.contains("TEMP B-TREE") })
            }
        }
    }
}

extension LocalSearchWindowTests {
    @Test("Literal punctuation, CJK and emoji do not use the wildcard matcher in dense or sparse windows")
    func literalShortTerms() async throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            db.add(function: DatabaseFunction("like", argumentCount: 3) { _ in throw ExcessScan() })
        }
        let database = try AppDatabase(databaseQueue: DatabaseQueue(configuration: configuration))
        try await prepare(database, spaceID: "s")
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM series WHERE n < 1026)
            INSERT INTO search_index (rowid, object_kind, object_id, space_id, title, body)
            SELECT n, 'entry', 'e' || n, 's',
                   CASE WHEN n=1024 THEN '猫%_\\👩‍💻' ELSE '猫' END,
                   CASE WHEN n=1026 THEN '猫%_\\👩‍💻' ELSE '👩' END
            FROM series
            """)
            try mapRows(db)
        }
        let search = GRDBLocalSearchRepository(database: database)
        for term in ["猫%", "%_", "\\", "👩‍💻", "\\👩‍💻", "空"] {
            let found = try await search.search(query: term, spaceID: "s", perGroupLimit: 5)
            #expect(found.groups.flatMap(\.hits).map(\.objectID) == (term == "空" ? [] : ["e1024", "e1026"]))
        }
    }

    @Test("Mixed ASCII terms retain case folding and escaping, embedded NUL never broadens a search")
    func shortTermBoundaries() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        try await database.writer.write { db in
            for (id, body) in ["match": "A%猫BÈ", "noise": "a猫È", "extra": "abab"] {
                try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                    kind: .entry, objectID: id, spaceID: "s", title: "C", body: body
                ), in: db)
            }
            try mapRows(db)
        }
        let search = GRDBLocalSearchRepository(database: database)
        for term in ["a%", "猫b"] {
            let result = try await search.search(query: term, spaceID: "s", perGroupLimit: 4)
            #expect(result.groups.first?.hits.map(\.objectID) == ["match"])
        }
        for term in ["è", "\0", "a\0", "aba\0b", "cA"] {
            #expect(try await search.search(query: term, spaceID: "s", perGroupLimit: 4).isEmpty)
        }
    }

    @Test("UTF-16 databases never match bytes spanning two code units")
    func shortTermTextEncoding() async throws {
        let queue = try DatabaseQueue()
        try await queue.writeWithoutTransaction { db in
            try db.execute(sql: "PRAGMA encoding = 'UTF-16le'")
        }
        let database = try AppDatabase(databaseQueue: queue)
        try await prepare(database, spaceID: "s")
        try await database.writer.write { db in
            #expect(try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-16le")
            // 41 00 01 01 contains the bytes 00 01 of Ā, but no such character.
            for (id, body) in ["noise": "Aā", "target": "Ā"] {
                try SearchIndexWriter.insertForRebuild(SearchIndexRecord(
                    kind: .entry, objectID: id, spaceID: "s", title: "", body: body
                ), in: db)
            }
            try mapRows(db)
        }
        let search = GRDBLocalSearchRepository(database: database)
        let result = try await search.search(query: "Ā", spaceID: "s", perGroupLimit: 5)
        #expect(result.groups.first?.hits.map(\.objectID) == ["target"])
    }

    @Test("A late match in a dense run does not issue a query per thousand records")
    func denseWindowCount() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        let scans = Mutex(0)
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM series WHERE n < 32768)
            INSERT INTO search_index(rowid, object_kind, object_id, space_id, title, body)
            SELECT n, 'entry', 'e' || n, 's', '', CASE WHEN n = 32768 THEN 'ZZ' ELSE '' END FROM series
            """)
            try mapRows(db)
            db.trace { event in
                if case let .statement(statement) = event, statement.sql.contains("FROM search_index AS s") {
                    scans.withLock { $0 += 1 }
                }
            }
        }
        let search = GRDBLocalSearchRepository(database: database)
        let result = try await search.search(query: "zz", spaceID: "s", perGroupLimit: 1)
        try await database.writer.writeWithoutTransaction { db in db.trace(options: []) }
        #expect(result.groups.first?.hits.map(\.objectID) == ["e32768"])
        let count = scans.withLock { $0 }
        #expect((1 ... 10).contains(count))
    }

    @Test("A gap after the first dense window never skips a match or advances past the last SQLite rowid")
    func denseGapAtMaximumRowID() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        try await prepare(database, spaceID: "other")
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM series WHERE n < 4097)
            INSERT INTO search_index(rowid, object_kind, object_id, space_id, title, body)
            SELECT 9223372036854775807 - 4097 + n, 'entry', 'e' || n,
                   CASE WHEN n = 1700 THEN 'other' ELSE 's' END, '',
                   CASE WHEN n IN (1024, 1699, 1700, 1701, 3073, 4097) THEN '末' ELSE '' END FROM series
            """)
            try mapRows(db)
        }
        let search = GRDBLocalSearchRepository(database: database)
        let result = try await search.search(query: "末", spaceID: "s", perGroupLimit: 8)
        #expect(result.groups.first?.hits.map(\.objectID) == ["e1024", "e1699", "e1701", "e3073", "e4097"])
    }

    @Test("Cancelling an expanding scan discards partial matches and leaves the database usable")
    func cancelDenseScan() async throws {
        let database = try AppDatabase.inMemory()
        try await prepare(database, spaceID: "s")
        let pending = Mutex<Task<SearchResults, Error>?>(nil)
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n+1 FROM series WHERE n < 3072)
            INSERT INTO search_index(rowid, object_kind, object_id, space_id, title, body)
            SELECT n, 'entry', 'e' || n, 's', '', CASE n WHEN 1 THEN 'hit' WHEN 1025 THEN 'cancel' ELSE '' END
            FROM series
            """)
            try mapRows(db)
            db.add(function: DatabaseFunction("like", argumentCount: 3) { values in
                let text = String.fromDatabaseValue(values[1])
                if text == "cancel" {
                    let task = pending.withLock { $0 }
                    task?.cancel()
                }
                return text == "hit"
            })
        }
        let search = GRDBLocalSearchRepository(database: database)
        let start = AsyncStream<Void>.makeStream()
        let task = Task {
            for await _ in start.stream {}
            return try await search.search(query: "hi", spaceID: "s", perGroupLimit: 5)
        }
        pending.withLock { $0 = task }
        start.continuation.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
        pending.withLock { $0 = nil }
        let result = try await search.search(query: "hi", spaceID: "s", perGroupLimit: 5)
        #expect(result.groups.first?.hits.map(\.objectID) == ["e1"])
    }
}
