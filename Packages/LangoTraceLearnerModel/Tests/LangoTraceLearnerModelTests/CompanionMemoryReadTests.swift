import Foundation
import GRDB
import LangoTraceData
@testable import LangoTraceLearnerModel
import Testing

@Suite("Companion memory read budget")
struct CompanionMemoryReadTests {
    @Test("Quota is identical to full selection even with older rare kinds and hidden recent rows")
    func skewedFacts() throws {
        let database = try AppDatabase.inMemory()
        let provider = GRDBLearnerContextProvider(reader: database.reader)
        let repo = GRDBLearnerMemoryRepository(writer: database.writer)
        #expect(try provider.companionMemoryFacts().isEmpty)
        for number in 0 ..< 90 {
            let kind = number < 15 ? MemoryFactKind.allCases[number % 4] : .lifeFact
            try repo.save(MemoryFact(
                id: "id-\(number)", kind: kind, text: "value-\(number)", salience: 100 - number,
                visibility: number > 80 ? .companionOnly : .global,
                createdAt: Date(timeIntervalSince1970: Double(number / 8))
            ))
            if number.isMultiple(of: 5) { try repo.softDelete(id: "id-\(number)") }
        }
        let actual = try provider.companionMemoryFacts()
        let expected = try CompanionMemorySelection.select(facts: provider.memoryFacts(visibility: .global))
        #expect(actual == expected)
        #expect(actual.count == 5)
        #expect(Set(actual.map(\.kind)) == Set(MemoryFactKind.allCases))
        try repo.resetAll()
        #expect(try provider.companionMemoryFacts().isEmpty)
    }

    @Test("Tied timestamp IDs compare by SQLite UTF-8 order on both sides of the limit")
    func tied() throws {
        let database = try AppDatabase.inMemory()
        let provider = GRDBLearnerContextProvider(reader: database.reader)
        let repo = GRDBLearnerMemoryRepository(writer: database.writer)
        for id in ["a", "b", "e\u{301}", "f", "g", "h", "i", "j", "é"] {
            try repo.save(MemoryFact(id: id, kind: .goal, text: id))
        }
        let full = try CompanionMemorySelection.select(facts: provider.memoryFacts(visibility: .global))
        let expected = ["é", "j", "i", "h", "g"].map { Data($0.utf8) }
        #expect(full.map { Data($0.id.utf8) } == expected)
        #expect(try provider.companionMemoryFacts().map { Data($0.id.utf8) } == expected)
    }

    @Test("The production statement uses one indexed range per kind without a temporary sort")
    func indexedBudget() throws {
        let database = try AppDatabase.inMemory()
        try database.reader.read { db in
            let query = GRDBLearnerContextProvider.companionSelectionSQL
            let arguments = StatementArguments(MemoryFactKind.allCases.map(\.rawValue))
            let details = try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + query, arguments: arguments)
                .map { $0["detail"] as String }
            let searches = details.filter { $0.contains("SEARCH") && $0.contains("idx_companion_memory_recency") }
            #expect(searches.count == MemoryFactKind.allCases.count)
            #expect(!details.contains { $0.contains("TEMP B-TREE") })
        }
    }

    @Test("Opt-in comparison for a small, mixed, or one-kind library")
    func sample() throws {
        guard ProcessInfo.processInfo.environment["LANGOTRACE_MEMORY_READ_BENCHMARK"] == "1" else { return }
        for (count, mixed) in [(5, true), (10000, true), (10000, false)] {
            let database = try AppDatabase.inMemory()
            let provider = GRDBLearnerContextProvider(reader: database.reader)
            try database.writer.write { db in
                try db.execute(sql: """
                WITH RECURSIVE rows(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM rows WHERE n < ?)
                INSERT INTO learner_memory_facts(id,kind,text,created_at)
                SELECT 'f'||n, CASE (n % ?)
                    WHEN 1 THEN 'preference' WHEN 2 THEN 'goal' WHEN 3 THEN 'relationship' ELSE 'lifeFact' END,
                    'item '||n, n
                FROM rows
                """, arguments: [count, mixed ? 4 : 1])
            }
            let clock = ContinuousClock()
            var full: [Duration] = []
            var limited: [Duration] = []
            for _ in 0 ..< 7 {
                let start = clock.now
                let old = try CompanionMemorySelection.select(facts: provider.memoryFacts(visibility: .global))
                let middle = clock.now
                let current = try provider.companionMemoryFacts()
                let end = clock.now
                #expect(current == old)
                full.append(start.duration(to: middle))
                limited.append(middle.duration(to: end))
            }
            print("benchmark: \(count) mixed=\(mixed) median \(full.sorted()[3]) -> \(limited.sorted()[3])")
        }
    }
}
