import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

extension LocalExportServiceTests {
    @Test("Swapping which entry is occupied invalidates confirmation even when totals match")
    func changedEntryIdentity() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let bytes = try await encodePackage(makeBatch(count: 2))
        try await database.databaseQueue.write { db in try seedEntry(db, id: "entry-0") }
        let pending = try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        try await database.databaseQueue.write { db in
            try db.execute(sql: "DELETE FROM entries WHERE id = 'entry-0'")
            try seedEntry(db, id: "entry-1")
        }
        let current = try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        #expect(current.preview.estimate == pending.preview.estimate)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await pending.confirm() }
        let remaining = try await service.exportPackage(spaceID: "space-1")
        #expect(remaining.entries.map(\.id) == ["entry-1"] && remaining.memories.isEmpty)
        #expect(try await current.confirm() == current.preview.estimate)
    }

    @Test("Replaced memory conflicts cannot commit the entry changes from a stale preview")
    func changedMemoryIdentity() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let batch = try await makeBatch(count: 2)
        var partial = batch
        partial.entries = []
        partial.manifest.entryCount = 0
        partial.memories = [batch.memories[1]]
        partial.manifest.memoryCount = 1
        _ = try await service.importPackage(packageData: encodePackage(partial))
        let pending = try await service.prepareImport(packageData: encodePackage(batch), expectedSpaceID: "space-1")
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE memory_items SET id = 'memory-0' WHERE id = 'memory-1'")
        }
        await #expect(throws: ImportError(reason: .previewChanged)) { try await pending.confirm() }
        let remaining = try await service.exportPackage(spaceID: "space-1")
        #expect(remaining.entries.isEmpty && remaining.memories.map(\.id) == ["memory-0"])
    }

    @Test("Measure a delta across multiple full batches of occupied keys",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_PREPARED_BENCHMARK"] == "1"))
    func benchmarkIncrementalImport() async throws {
        var batch = try await makeBatch(count: 2001)
        let bytes = try encodePackage(batch)
        batch.entries.removeLast()
        batch.memories.removeLast()
        batch.manifest.entryCount -= 1
        batch.manifest.memoryCount -= 1
        let existing = try encodePackage(batch)
        let clock = ContinuousClock()
        var reads = [Duration]()
        var writes = [Duration]()
        var totals = [Duration]()
        for iteration in 0 ... 7 {
            let service = try GRDBLocalExportService(database: makeDatabase())
            _ = try await service.importPackage(packageData: existing)
            let start = clock.now
            let pending = try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
            let middle = clock.now
            let result = try await pending.confirm()
            let end = clock.now
            #expect(result == ImportResult(
                importedEntries: 1, skippedEntries: 2000, importedMemories: 1, skippedMemories: 2000
            ))
            if iteration > 0 {
                reads.append(start.duration(to: middle))
                writes.append(middle.duration(to: end))
                totals.append(start.duration(to: end))
            }
        }
        print("benchmark: delta bytes=\(bytes.count) preview=\(reads.sorted()[3]) " +
            "commit=\(writes.sorted()[3]) total=\(totals.sorted()[3])")
    }
}

extension LocalExportServiceTests {
    @Test("Prepared writes skip occupied keys across batches, retaining binary and table identity")
    func occupiedImportKeys() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        var batch = try await makeBatch(count: 402)
        batch.entries[401].id = "café"
        batch.memories[401].id = "entry-400"
        try await database.databaseQueue.write { db in
            try seedEntry(db, id: "cafe\u{301}")
            try seedEntry(db, id: "entry-400")
            try seedEntry(db, id: "entry-0")
            try db.execute(sql: "UPDATE entries SET deleted_at = 1 WHERE id = 'entry-0'")
            try db.execute(sql: """
            CREATE TRIGGER reject_reinsertion BEFORE INSERT ON entries
            WHEN EXISTS(SELECT 1 FROM entries WHERE id = NEW.id)
            BEGIN SELECT RAISE(ABORT, 'duplicate insert'); END
            """)
        }
        let pending = try await service.prepareImport(packageData: encodePackage(batch), expectedSpaceID: "space-1")
        #expect(try await pending.confirm() == ImportResult(
            importedEntries: 400, skippedEntries: 2, importedMemories: 402, skippedMemories: 0
        ))
        let result = try await service.exportPackage(spaceID: "space-1")
        #expect(result.memories.first { $0.id == "memory-0" }?.entryID == nil)
        #expect(result.memories.first { $0.id == "memory-400" }?.entryID == "entry-400")
        #expect(result.entries.filter { $0.id == "café" }.count == 2)
    }

    @Test("A new conflict with an originally unoccupied card rolls back all new entries")
    func addedMemoryConflict() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let batch = try await makeBatch(count: 2)
        try await database.databaseQueue.write { db in try seedEntry(db, id: "entry-0") }
        let pending = try await service.prepareImport(packageData: encodePackage(batch), expectedSpaceID: "space-1")
        var partial = batch
        partial.entries = []
        partial.manifest.entryCount = 0
        partial.memories = [batch.memories[1]]
        partial.manifest.memoryCount = 1
        _ = try await service.importPackage(packageData: encodePackage(partial))
        await #expect(throws: ImportError(reason: .previewChanged)) { try await pending.confirm() }
        let remaining = try await service.exportPackage(spaceID: "space-1")
        #expect(remaining.entries.map(\.id) == ["entry-0"])
        #expect(remaining.memories.map(\.id) == ["memory-1"])
    }
}
