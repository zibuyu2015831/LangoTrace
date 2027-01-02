import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Companion batch deposit")
struct CompanionBatchDepositTests {
    private struct Fixture {
        let database: AppDatabase
        let companion: GRDBCompanionRepository
        let memory: GRDBMemoryItemRepository
        let ids: [String]

        init(count: Int = 3) throws {
            let database = try AppDatabase.inMemory()
            try database.writer.write { db in
                try db.execute(sql: """
                INSERT INTO language_spaces
                (id, native_language_code, target_language_code, level,
                 display_name, display_name_normalized, created_at, updated_at)
                VALUES ('s', 'zh-Hans', 'en', 'b1', 's', 's', 0, 0),
                       ('other', 'zh-Hans', 'ja', 'b1', 'j', 'j', 0, 0)
                """)
            }
            self.database = database
            memory = GRDBMemoryItemRepository(database: database)
            companion = GRDBCompanionRepository(writer: database.writer)
            let thread = try companion.loadOrCreateThread(spaceID: "s", id: "thread")
            let candidates = (0 ..< count).map { index in
                CompanionMemoryCandidate(
                    id: "c\(index)", kind: index.isMultiple(of: 2) ? .phrase : .grammarPoint,
                    text: "word \(index)", explanationNative: "meaning",
                    exampleTarget: "target", exampleNative: "native",
                    createdAt: Date(timeIntervalSince1970: 0)
                )
            }
            ids = candidates.map(\.id)
            try companion.appendCompanionCandidates(threadID: thread.id, messageID: nil, candidates: candidates)
        }

        func deposit(_ selection: [String]? = nil, space: String = "s") async throws -> Int {
            try await companion.depositCandidates(spaceID: space, candidateIDs: selection ?? ids)
        }

        func insertFailure() throws {
            try database.writer.write { db in
                try db.execute(sql: """
                CREATE TRIGGER fail_batch BEFORE INSERT ON memory_items
                WHEN (SELECT COUNT(*) FROM memory_items) >= 1000
                BEGIN SELECT RAISE(ABORT, 'injected failure'); END
                """)
            }
        }
    }

    @Test("Only selected candidates enter memory and repeating a request preserves snapshots")
    func selectedOnly() async throws {
        let fixture = try Fixture()
        #expect(try await fixture.deposit([]) == 0)
        #expect(try await fixture.deposit(["c0", "c1"]) == 2)
        let items = try await fixture.memory.listMemoryItems(spaceID: "s")
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.entryID == nil && $0.difficulty == .medium && $0.reviewState == .new })
        #expect(items.first { $0.text == "word 0" }?.kind == .wordPhrase)
        #expect(items.first { $0.text == "word 1" }?.kind == .sentence)
        #expect(try await fixture.deposit(["c1", "c0"]) == 0)
        #expect(try await fixture.memory.listMemoryItems(spaceID: "s") == items)
        try await fixture.memory.softDelete(id: items[0].id)
        #expect(try await fixture.deposit() == 1)
        let visible = try await fixture.memory.listMemoryItems(spaceID: "s")
        #expect(visible.count == 2)
        #expect(!visible.contains { $0.id == items[0].id })
    }

    @Test("Reject missing, duplicate, foreign and deleted-space sources without partial writes")
    func invalidSelection() async throws {
        let fixture = try Fixture()
        for ids in [["c1", "missing"], ["c1", "c1"], ["c0", "c1\0suffix"]] {
            await #expect(throws: CompanionMutationFailure.unavailable) { try await fixture.deposit(ids) }
        }
        await #expect(throws: CompanionMutationFailure.unavailable) { try await fixture.deposit(space: "other") }
        await #expect(throws: CompanionMutationFailure.unavailable) { try await fixture.deposit(space: "s\0other") }
        #expect(try await fixture.memory.listMemoryItems(spaceID: "s").isEmpty)
        try await fixture.database.writer.write { try $0.execute(sql: "UPDATE language_spaces SET deleted_at = 1") }
        await #expect(throws: CompanionMutationFailure.unavailable) { try await fixture.deposit() }
        #expect(try await fixture.memory.listMemoryItems(spaceID: "s").isEmpty)
        #expect(try await fixture.memory.listMemoryItems(spaceID: "other").isEmpty)
    }

    @Test("A late constraint error rolls back earlier chunks and the entire batch can be retried")
    func rollback() async throws {
        let fixture = try Fixture(count: 1001)
        try fixture.insertFailure()
        await #expect(throws: DatabaseError.self) { try await fixture.deposit() }
        #expect(try await fixture.memory.listMemoryItems(spaceID: "s").isEmpty)
        try await fixture.database.writer.write { try $0.execute(sql: "DROP TRIGGER fail_batch") }
        #expect(try await fixture.deposit() == 1001)
        #expect(try await fixture.memory.depositedCandidateIDs(spaceID: "s") == Set(fixture.ids))
    }

    @Test("A pre-cancelled batch cannot deposit anything")
    func cancellation() async throws {
        let fixture = try Fixture()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await fixture.deposit()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await fixture.memory.listMemoryItems(spaceID: "s").isEmpty)
    }

    @Test("Two windows depositing the same candidates create one snapshot per source")
    func concurrentDeposits() async throws {
        let fixture = try Fixture(count: 420)
        async let first = fixture.deposit()
        async let second = fixture.deposit()
        let counts = try await [first, second]
        #expect(counts.sorted() == [0, 420])
        #expect(try await fixture.memory.listMemoryItems(spaceID: "s").count == 420)
    }

    @Test("Opt-in comparison of 500 local candidate deposits")
    func depositSample() async throws {
        guard ProcessInfo.processInfo.environment["LANGOTRACE_DEPOSIT_BENCHMARK"] == "1" else { return }
        var old: [Double] = []
        var batch: [Double] = []
        var oldRepeat: [Double] = []
        var batchRepeat: [Double] = []
        for _ in 0 ..< 5 {
            let single = try Fixture(count: 500)
            let grouped = try Fixture(count: 500)
            for pass in 0 ..< 2 {
                let start = Date()
                let candidates = try single.companion.companionCandidates(spaceID: "s")
                for candidate in candidates {
                    _ = try await single.memory.deposit(MemoryDepositInput(companionCandidate: candidate, spaceID: "s"))
                }
                let middle = Date()
                let inserted = try await grouped.deposit()
                let end = Date()
                #expect(inserted == (pass == 0 ? 500 : 0))
                let before = middle.timeIntervalSince(start) * 1000
                let after = end.timeIntervalSince(middle) * 1000
                if pass == 0 {
                    old.append(before)
                    batch.append(after)
                } else {
                    oldRepeat.append(before)
                    batchRepeat.append(after)
                }
            }
        }
        print("benchmark: initial ms \(old.sorted()[2]) -> \(batch.sorted()[2])")
        print("benchmark: repeat ms \(oldRepeat.sorted()[2]) -> \(batchRepeat.sorted()[2])")
    }

    @Test("Opt-in comparison of memory badge queries")
    func measureBadgeScope() async throws {
        guard ProcessInfo.processInfo.environment["LANGOTRACE_BADGE_BENCHMARK"] == "1" else { return }
        for (count, unrelated, joined) in [(10, true, true), (1000, false, false), (1000, false, true)] {
            let fixture = try Fixture(count: count)
            if joined { _ = try await fixture.deposit() }
            if unrelated {
                try await fixture.database.writer.write { db in
                    try db.execute(sql: """
                    WITH RECURSIVE r(x) AS (SELECT 1 UNION ALL SELECT x+1 FROM r WHERE x < 20000)
                    INSERT INTO memory_items
                    (id, space_id, source_kind, source_candidate_id, kind, text, note, example_target,
                     example_native, difficulty, created_at)
                    SELECT 'm'||x,'s','candidate','entry'||x,'sentence','t','','','','easy',1 FROM r
                    """)
                }
            }
            let clock = ContinuousClock()
            var broad: [Duration] = []
            var scoped: [Duration] = []
            for _ in 0 ..< 7 {
                let start = clock.now
                let old = try await fixture.memory.depositedCandidateIDs(spaceID: "s")
                let middle = clock.now
                let new = try await fixture.companion.depositedCompanionCandidateIDs(spaceID: "s")
                let end = clock.now
                #expect(old.intersection(fixture.ids) == new)
                broad.append(start.duration(to: middle))
                scoped.append(middle.duration(to: end))
            }
            print("benchmark: count=\(count) joined=\(joined) median \(broad.sorted()[3]) -> \(scoped.sorted()[3])")
        }
    }
}
