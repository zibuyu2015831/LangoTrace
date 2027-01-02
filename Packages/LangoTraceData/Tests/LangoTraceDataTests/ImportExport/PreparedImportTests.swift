import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
import Testing

extension LocalExportServiceTests {
    @Test("Measure review migration from preview through confirmed write",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_PREPARED_BENCHMARK"] == "1"))
    func benchmarkPreparedImport() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in
            try db.execute(sql: """
            WITH RECURSIVE seq(n) AS (VALUES (0) UNION ALL SELECT n+1 FROM seq WHERE n < 1999)
            INSERT INTO entries(id,space_id,title,body,source,scene,created_at,updated_at)
            SELECT 'entry-'||n,'space-1','Title','Reading on the train. 今天在车上读书。',
                   'typedText','Daily',1700000000+n,1700000000+n FROM seq
            """)
            try db.execute(sql: """
            INSERT INTO memory_items(id,space_id,entry_id,source_kind,kind,text,note,example_target,example_native,
                difficulty,created_at,review_state,review_rung,review_due_at,last_reviewed_at,review_count)
            SELECT 'card-'||id,space_id,id,'candidate','wordPhrase','train','note','example','example',
                'easy',created_at,'scheduled',1,created_at+259200,created_at,2 FROM entries
            """)
        }
        let sink = ChunkCollector()
        let mode = PortableTransferMode.migrationWithReviews
        _ = try await GRDBLocalExportService(database: source).writeExportPackage(
            spaceID: "space-1", mode: mode
        ) { sink.append($0) }
        let data = sink.values().reduce(into: Data()) { $0.append($1) }
        let clock = ContinuousClock()
        var samples = [Bool: [(Duration, Duration, Duration)]]()
        for iteration in 0 ... 7 {
            let order = iteration.isMultiple(of: 2) ? [false, true] : [true, false]
            for reuse in order {
                let service = try GRDBLocalExportService(database: makeDatabase(space: "new"))
                let start = clock.now
                let commit: @Sendable () async throws -> ImportResult
                if reuse {
                    let plan = try await service.prepareImport(packageData: data, expectedSpaceID: "new", mode: mode)
                    commit = { try await plan.confirm() }
                } else {
                    let preview = try await service.preview(packageData: data, expectedSpaceID: "new", mode: mode)
                    commit = {
                        try await service.importPackage(
                            packageData: data, expectedSpaceID: "new", expectedResult: preview.estimate, mode: mode
                        )
                    }
                }
                let middle = clock.now
                let result = try await commit()
                let end = clock.now
                #expect(result.importedEntries == 2000 && result.importedMemories == 2000)
                if iteration > 0 {
                    samples[reuse, default: []].append((
                        start.duration(to: middle), middle.duration(to: end), start.duration(to: end)
                    ))
                }
            }
        }
        for (reuse, times) in samples {
            print("benchmark: bytes=\(data.count) reuse=\(reuse) preview=\(times.map(\.0).sorted()[3]) " +
                "commit=\(times.map(\.1).sorted()[3]) total=\(times.map(\.2).sorted()[3])")
        }
    }
}

extension LocalExportServiceTests {
    @Test("Prepared content is bound to the reviewed bytes and cannot be consumed twice")
    func immutablePreparation() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let target = try GRDBLocalExportService(database: makeDatabase())
        var data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let prepared = try await target.prepareImport(packageData: data, expectedSpaceID: "space-1")
        data.removeAll()
        #expect(prepared.preview.estimate?.importedEntries == 1)
        #expect(try await target.exportPackage(spaceID: "space-1").entries.isEmpty)
        let result = try await prepared.confirm()
        #expect(result == prepared.preview.estimate)
        #expect(try await target.exportPackage(spaceID: "space-1").entries.first?.id == "e1")
        await #expect(throws: ImportError(reason: .previewChanged)) { try await prepared.confirm() }
    }

    @Test("Destination conflicts are checked again in the transaction and invalidate a stale confirmation")
    func preparedConflict() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let bytes = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let pending = try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        try await database.databaseQueue.write { db in try seedEntry(db, id: "e1") }
        await #expect(throws: ImportError(reason: .previewChanged)) { try await pending.confirm() }
        let after = try await service.exportPackage(spaceID: "space-1")
        #expect(after.memories.isEmpty)
        try await database.databaseQueue.write { db in try db.execute(sql: "DELETE FROM entries") }
        await #expect(throws: ImportError(reason: .previewChanged)) { try await pending.confirm() }
        #expect(try await service.exportPackage(spaceID: "space-1").entries.isEmpty)
    }

    @Test("Cancellation after inserting both rows rolls back the entire import and permits a fresh preview")
    func cancelDuringPreparedWrite() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let bytes = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let database = try makeDatabase()
        let target = GRDBLocalExportService(database: database)
        let plan = try await target.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        let writes = Mutex(0)
        try await database.databaseQueue.write { db in
            db.add(function: DatabaseFunction("cancel_import", argumentCount: 0) { _ in
                let first = writes.withLock { count in
                    count += 1
                    return count == 1
                }
                if first { withUnsafeCurrentTask { $0?.cancel() } }
                return 1
            })
            try db.execute(sql: """
            CREATE TEMP TRIGGER cancel_after_insert AFTER INSERT ON memory_items
            BEGIN SELECT cancel_import(); END
            """)
        }

        let task = Task { try await plan.confirm() }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(writes.withLock { $0 } == 1)
        let after = try await target.exportPackage(spaceID: "space-1")
        #expect(after.entries.isEmpty && after.memories.isEmpty)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await plan.confirm() }
        let next = try await target.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        let result = try await next.confirm()
        #expect(result.importedEntries == 1 && result.importedMemories == 1)
    }

    @Test("Cancellation from the commit callback preserves both the persisted rows and the success result")
    func cancelAfterPreparedCommit() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let bytes = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let database = try makeDatabase()
        let target = GRDBLocalExportService(database: database)
        let plan = try await target.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        try await database.databaseQueue.writeWithoutTransaction { db in
            db.afterNextTransaction(onCommit: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            })
        }
        let task = Task { try await plan.confirm() }
        let result = try await task.value
        #expect(task.isCancelled)
        #expect(result.importedEntries == 1 && result.importedMemories == 1)
        let after = try await target.exportPackage(spaceID: "space-1")
        #expect(after.entries.count == 1 && after.memories.count == 1)
    }

    @Test("A mismatched destination, cancelled confirmation or empty preview cannot write")
    func preparedCancellation() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let origin = GRDBLocalExportService(database: source)
        let bytes = try await origin.exportPackageData(spaceID: "space-1")
        let target = try GRDBLocalExportService(database: makeDatabase())
        let wrong = try await target.prepareImport(packageData: bytes, expectedSpaceID: "different")
        #expect(wrong.preview.estimate == nil)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await wrong.confirm() }
        let duplicate = try await origin.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        #expect(duplicate.preview.estimate?.skippedMemories == 1)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await duplicate.confirm() }
        let ready = try await target.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await ready.confirm()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        await #expect(throws: ImportError(reason: .previewChanged)) { try await ready.confirm() }
        #expect(try await target.exportPackage(spaceID: "space-1").entries.isEmpty)
    }
}

extension LocalExportServiceTests {
    @Test("Only one caller can claim a prepared transaction and another window rechecks conflicts")
    func competingPreparations() async throws {
        let origin = try makeDatabase()
        try await seedDeposit(in: origin)
        let bytes = try await GRDBLocalExportService(database: origin).exportPackageData(spaceID: "space-1")
        let target = try GRDBLocalExportService(database: makeDatabase())
        let first = try await target.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        let second = try await target.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        let writes = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0 ..< 2 {
                group.addTask {
                    do {
                        return try await first.confirm().importedMemories
                    } catch let failure as ImportError where failure.reason == .previewChanged {
                        return 0
                    }
                }
            }
            var total = 0
            for try await count in group { total += count }
            return total
        }
        #expect(writes == 1)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await second.confirm() }
        let after = try await target.exportPackage(spaceID: "space-1")
        #expect(after.entries.count == 1 && after.memories.count == 1)
    }

    @Test("A prepared migration cannot be committed after changing the destination language")
    func preparedLanguageChange() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let sink = ChunkCollector()
        _ = try await GRDBLocalExportService(database: source).writeExportPackage(
            spaceID: "space-1", mode: .migrationWithReviews
        ) { sink.append($0) }
        let data = sink.values().reduce(into: Data()) { $0.append($1) }
        let database = try makeDatabase(space: "new")
        let destination = GRDBLocalExportService(database: database)
        let pending = try await destination.prepareImport(
            packageData: data, expectedSpaceID: "new", mode: .migrationWithReviews
        )
        try await database.databaseQueue.write {
            try $0.execute(sql: "UPDATE language_spaces SET native_language_code = 'fr'")
        }
        await #expect(throws: ImportError(reason: .languageMismatch)) { try await pending.confirm() }
        let after = try await destination.exportPackage(spaceID: "new")
        #expect(after.entries.isEmpty && after.memories.isEmpty)
    }
}
