import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

/// Covers the E10 Slice 1 export/import engine: roundtrip restore, same-id skip
/// merge, verify-before-write (checksum + format version), and the secret
/// exclusion guarantee.
@Suite("Local export/import service")
struct LocalExportServiceTests {
    private func makeDatabase(space: String = "space-1") throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO language_spaces
                (id, native_language_code, target_language_code, level, display_name,
                 display_name_normalized, created_at, updated_at)
                VALUES (?, 'zh-Hans', 'en', 'b1', 's', 's', 0, 0)
                """,
                arguments: [space]
            )
        }
        return database
    }

    private func seedEntry(_ db: Database, id: String, space: String = "space-1") throws {
        try db.execute(
            sql: """
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
            VALUES (?, ?, ?, 'body', 'typedText', '生活', 1, 1)
            """,
            arguments: [id, space, "Title \(id)"]
        )
    }

    @Test("export then import into a fresh space restores entries and memory")
    func roundTripRestores() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in
            try seedEntry(db, id: "e1")
            try seedEntry(db, id: "e2")
        }
        let memoryRepo = GRDBMemoryItemRepository(database: source)
        _ = try await memoryRepo.deposit(MemoryDepositInput(
            spaceID: "space-1", entryID: "e1", sourceCandidateID: "c1", kind: .wordPhrase,
            text: "croissant", note: "pastry", exampleTarget: "t", exampleNative: "n", difficulty: .easy
        ))

        let exporter = GRDBLocalExportService(database: source)
        let data = try await exporter.exportPackageData(spaceID: "space-1")

        // Fresh DB with the same space → import.
        let target = try makeDatabase()
        let importer = GRDBLocalExportService(database: target)
        let preview = try importer.preview(packageData: data)
        #expect(preview.entryCount == 2)
        #expect(preview.memoryCount == 1)

        let result = try await importer.importPackage(packageData: data)
        #expect(result.importedEntries == 2)
        #expect(result.importedMemories == 1)

        let restoredEntries = try await target.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM entries WHERE space_id = 'space-1'") ?? 0
        }
        #expect(restoredEntries == 2)
        #expect(try await GRDBMemoryItemRepository(database: target).listMemoryItems(spaceID: "space-1").count == 1)
    }

    @Test("export manifest schema version follows the database migration head")
    func manifestSchemaVersionFollowsDatabaseHead() async throws {
        let database = try makeDatabase()
        let data = try await GRDBLocalExportService(database: database).exportPackageData(spaceID: "space-1")
        let decoder = JSONDecoder()
        let package = try decoder.decode(PortableExportPackage.self, from: data)

        #expect(package.manifest.schemaVersion == AppDatabase.currentSchemaVersion)
        #expect(GRDBLocalExportService.schemaVersion == AppDatabase.currentSchemaVersion)
    }

    @Test("re-importing the same package skips existing rows (same-id merge)")
    func reimportSkips() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in try seedEntry(db, id: "e1") }
        let exporter = GRDBLocalExportService(database: source)
        let data = try await exporter.exportPackageData(spaceID: "space-1")

        _ = try await exporter.importPackage(packageData: data)
        let second = try await exporter.importPackage(packageData: data)
        #expect(second.importedEntries == 0)
        #expect(second.skippedEntries == 1)
    }

    @Test("a tampered package fails the checksum check before writing")
    func tamperedRejected() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in try seedEntry(db, id: "e1") }
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        // Tamper the entry title in the JSON payload, leaving the manifest checksum stale.
        var text = String(bytes: data, encoding: .utf8) ?? ""
        text = text.replacingOccurrences(of: "Title e1", with: "Tampered")
        let tampered = Data(text.utf8)

        let target = try makeDatabase()
        let importer = GRDBLocalExportService(database: target)
        do {
            _ = try await importer.importPackage(packageData: tampered)
            Issue.record("expected checksum rejection")
        } catch let error as ImportError {
            #expect(error.reason == .checksumMismatch)
        }
    }

    @Test("a higher format version is rejected")
    func higherFormatVersionRejected() throws {
        let entries = [PortableEntrySnapshot(
            id: "e1", spaceID: "s", title: "t", body: "b", source: "typedText", scene: "x",
            createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0)
        )]
        let manifest = ExportManifest(
            formatVersion: LangoTraceExportFormat.currentFormatVersion + 1,
            schemaVersion: "v999", spaceID: "s", entryCount: 1, memoryCount: 0,
            payloadChecksum: LangoTraceExportFormat.payloadChecksum(entries: entries, memories: [])
        )
        let package = PortableExportPackage(manifest: manifest, entries: entries, memories: [])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(package)

        let importer = try GRDBLocalExportService(database: makeDatabase())
        do {
            _ = try importer.preview(packageData: data)
            Issue.record("expected format-version rejection")
        } catch let error as ImportError {
            #expect(error.reason == .unsupportedFormatVersion)
        }
    }

    enum InvalidComponent: CaseIterable, Sendable {
        case count, mixedSpace, wrongSource, emptyBody, duplicateEntry, duplicateMemory, wrongMemorySpace
        case invalidDifficulty, invalidKind, blankSpace, zeroVersion
        case blankEntry, blankMemory, nulEntry, nulMemory, nulSpace
    }

    @Test("Preview and merge reject inconsistent packages before any writes", arguments: InvalidComponent.allCases)
    func rejectsInconsistentPackage(component: InvalidComponent) async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        var package = try await GRDBLocalExportService(database: source).exportPackage(spaceID: "space-1")
        switch component {
        case .count: package.manifest.memoryCount = 0
        case .mixedSpace: package.entries[0].spaceID = "other"
        case .wrongSource: package.entries[0].source = "unknown"
        case .emptyBody: package.entries[0].body = " "
        case .duplicateEntry:
            package.entries.append(package.entries[0])
            package.manifest.entryCount += 1
        case .duplicateMemory:
            package.memories.append(package.memories[0])
            package.manifest.memoryCount += 1
        case .wrongMemorySpace: package.memories[0].spaceID = "other"
        case .invalidDifficulty: package.memories[0].difficulty = "unknown"
        case .invalidKind: package.memories[0].kind = "unknown"
        case .blankSpace: package.manifest.spaceID = " "
        case .blankEntry: package.entries[0].id = " "
        case .blankMemory: package.memories[0].id = "\t"
        case .nulEntry: package.entries[0].id = "e1\0x"
        case .nulMemory: package.memories[0].id = "m\0x"
        case .nulSpace:
            package.manifest.spaceID = "space-1\0x"
            package.entries[0].spaceID = package.manifest.spaceID
            package.memories[0].spaceID = package.manifest.spaceID
        case .zeroVersion: package.manifest.formatVersion = 0
        }
        let data = try encodePackage(package)
        let target = try makeDatabase()
        let service = GRDBLocalExportService(database: target)
        let reason: ImportRejectionReason = component == .zeroVersion ? .unsupportedFormatVersion : .malformed
        #expect(throws: ImportError(reason: reason)) { try service.preview(packageData: data) }
        await #expect(throws: ImportError(reason: reason)) { try await service.importPackage(packageData: data) }
        let count = try await target.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT (SELECT COUNT(*) FROM entries) + (SELECT COUNT(*) FROM memory_items)")
        }
        #expect(count == 0)
    }

    @Test("Deposits outlive a deleted source in both export paths and older packages")
    func detachedMemoryRoundTrip() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        try await source.databaseQueue.write { db in
            try db.execute(sql: "UPDATE entries SET deleted_at = 2")
        }
        let service = GRDBLocalExportService(database: source)
        var package = try await service.exportPackage(spaceID: "space-1")
        #expect(package.entries.isEmpty)
        #expect(package.memories.first?.entryID == nil)
        let collector = ChunkCollector()
        _ = try await service.writeExportPackage(spaceID: "space-1") { collector.append($0) }
        let streamed = collector.values().reduce(into: Data()) { $0.append($1) }
        let exported = try JSONDecoder().decode(PortableExportPackage.self, from: streamed)
        #expect(exported.memories.first?.entryID == nil)

        package.memories[0].entryID = "e1"
        let importer = try GRDBLocalExportService(database: makeDatabase())
        let result = try await importer.importPackage(packageData: encodePackage(package))
        #expect(result.importedMemories == 1)
        #expect(try await importer.exportPackage(spaceID: "space-1").memories.first?.entryID == nil)
    }

    @Test("A space deleted after preview rejects the entire import")
    func deletedDestination() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let target = try makeDatabase()
        let importer = GRDBLocalExportService(database: target)
        #expect(try importer.preview(packageData: data).entryCount == 1)
        try await target.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 2")
        }
        await #expect(throws: ImportError(reason: .destinationUnavailable)) {
            try await importer.importPackage(packageData: data)
        }
        let count = try await target.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM entries")
        }
        #expect(count == 0)
    }

    @Test("Import binds only to the confirmed space and never links to an ID owned by another space")
    func preventsCrossSpaceLinks() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let target = try makeDatabase()
        try await target.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces (id, native_language_code, target_language_code, level,
                display_name, display_name_normalized, created_at, updated_at)
            VALUES ('other', 'zh-Hans', 'ja', 'b1', 'j', 'j', 0, 0)
            """)
            try seedEntry(db, id: "e1", space: "other")
        }
        let importer = GRDBLocalExportService(database: target)
        await #expect(throws: ImportError(reason: .malformed)) {
            try await importer.importPackage(packageData: data, expectedSpaceID: "other")
        }
        let foreign = try await importer.preview(packageData: data, expectedSpaceID: "other")
        #expect(foreign.estimate == nil)
        let local = try await importer.preview(packageData: data, expectedSpaceID: "space-1")
        let result = try await importer.importPackage(packageData: data, expectedSpaceID: "space-1")
        #expect(local.estimate == result)
        #expect(result.skippedEntries == 1)
        #expect(result.importedMemories == 1)
        let references = try await target.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(entry_id) FROM memory_items")
        }
        #expect(references == 0)
    }

    @Test("Canonical Unicode equivalence cannot change the confirmed space or a row's owner")
    func exactSpaceIdentity() async throws {
        let service = try GRDBLocalExportService(database: makeDatabase(space: "café"))
        var package = try await makeBatch(count: 1)
        let alias = "cafe\u{301}"
        package.manifest.spaceID = "café"
        package.entries[0].spaceID = "café"
        package.memories[0].spaceID = "café"
        let data = try encodePackage(package)
        await #expect(throws: ImportError(reason: .malformed)) {
            try await service.importPackage(packageData: data, expectedSpaceID: alias)
        }
        package.entries[0].spaceID = alias
        let wrongEntry = try encodePackage(package)
        #expect(throws: ImportError(reason: .malformed)) { try service.preview(packageData: wrongEntry) }
        package.entries[0].spaceID = "café"
        package.memories[0].spaceID = alias
        let wrongMemory = try encodePackage(package)
        #expect(throws: ImportError(reason: .malformed)) { try service.preview(packageData: wrongMemory) }
        #expect(try await service.exportPackage(spaceID: "café").entries.isEmpty)
    }

    @Test("A local entry absent from the package cannot acquire a memory via a Unicode alias")
    func exactSourceIdentity() async throws {
        let database = try makeDatabase()
        let alias = "cafe\u{301}"
        try await database.databaseQueue.write { try seedEntry($0, id: alias) }
        var package = try await makeBatch(count: 1)
        package.entries[0].id = "café"
        package.memories[0].entryID = alias
        let service = GRDBLocalExportService(database: database)
        let result = try await service.importPackage(packageData: encodePackage(package))
        #expect(result.importedMemories == 1)
        #expect(try await service.exportPackage(spaceID: "space-1").memories.first?.entryID == nil)
    }

    @Test("Failure halfway through a merge rolls back entries and memories")
    func failedMergeIsAtomic() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let target = try makeDatabase()
        try await target.databaseQueue.write { db in
            try db.execute(sql: """
            CREATE TRIGGER fail_import BEFORE INSERT ON memory_items
            BEGIN SELECT RAISE(ABORT, 'test failure'); END
            """)
        }
        let importer = GRDBLocalExportService(database: target)
        await #expect(throws: DatabaseError.self) { try await importer.importPackage(packageData: data) }
        let package = try await importer.exportPackage(spaceID: "space-1")
        #expect(package.entries.isEmpty)
        #expect(package.memories.isEmpty)
    }

    private func seedDeposit(in database: AppDatabase) async throws {
        try await database.databaseQueue.write { db in try seedEntry(db, id: "e1") }
        _ = try await GRDBMemoryItemRepository(database: database).deposit(MemoryDepositInput(
            spaceID: "space-1", entryID: "e1", sourceCandidateID: "c1", kind: .wordPhrase,
            text: "word", note: "note", exampleTarget: "example", exampleNative: "example", difficulty: .easy
        ))
    }

    private func encodePackage(_ input: PortableExportPackage) throws -> Data {
        var package = input
        package.manifest.payloadChecksum = LangoTraceExportFormat.payloadChecksum(
            entries: package.entries, memories: package.memories
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(package)
    }

    @Test("the export package contains no credential / keychain material")
    func noSecretsInExport() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in try seedEntry(db, id: "e1") }
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let text = (String(bytes: data, encoding: .utf8) ?? "").lowercased()
        #expect(!text.contains("keychain"))
        #expect(!text.contains("secret"))
        #expect(!text.contains("api_key"))
    }
}

extension LocalExportServiceTests {
    @Test("streamed export preserves the v1 package and bounds chunk size")
    func streamedExportPreservesPackageAndBoundsChunkSize() async throws {
        let source = try makeDatabase()
        try await source.databaseQueue.write { db in
            for index in 0 ..< 12 {
                try seedEntry(db, id: "e\(index)")
            }
        }
        let exporter = GRDBLocalExportService(database: source)
        let collector = ChunkCollector()
        let result = try await exporter.writeExportPackage(spaceID: "space-1", chunkSize: 32) { chunk in
            collector.append(chunk)
        }
        let chunks = collector.values()
        let streamedData = chunks.reduce(into: Data()) { $0.append($1) }
        let streamed = try JSONDecoder().decode(PortableExportPackage.self, from: streamedData)
        let regularData = try await exporter.exportPackageData(spaceID: "space-1")
        let regular = try JSONDecoder().decode(PortableExportPackage.self, from: regularData)

        #expect(streamed == regular)
        #expect(result.entryCount == 12)
        #expect(result.memoryCount == 0)
        #expect(result.byteCount == streamedData.count)
        #expect(chunks.allSatisfy { $0.count <= 32 })
    }

    @Test("Streamed files with decomposed Unicode identifiers can be previewed again")
    func unicodeIdentifierRoundTrip() async throws {
        let service = try GRDBLocalExportService(database: makeDatabase())
        var batch = try await makeBatch(count: 2)
        for (index, id) in ["e\u{301}", "f"].enumerated() {
            batch.entries[index].id = id
            batch.memories[index].id = id
            batch.memories[index].entryID = id
        }
        _ = try await service.importPackage(packageData: encodePackage(batch))
        let regular = try await service.exportPackageData(spaceID: "space-1")
        let collector = ChunkCollector()
        _ = try await service.writeExportPackage(spaceID: "space-1") { collector.append($0) }
        let data = collector.values().reduce(into: Data()) { $0.append($1) }
        let expected = try service.preview(packageData: regular)
        #expect(try service.preview(packageData: data) == expected)
    }

    @Test("streamed export propagates sink failures")
    func streamedExportPropagatesSinkFailure() async throws {
        struct SinkFailure: Error {}
        let exporter = try GRDBLocalExportService(database: makeDatabase())

        await #expect(throws: SinkFailure.self) {
            try await exporter.writeExportPackage(spaceID: "space-1", chunkSize: 16) { _ in
                throw SinkFailure()
            }
        }
    }

    @Test("streamed export rejects a non-positive chunk size")
    func streamedExportRejectsInvalidChunkSize() async throws {
        let exporter = try GRDBLocalExportService(database: makeDatabase())

        await #expect(throws: ExportStreamError.invalidChunkSize) {
            try await exporter.writeExportPackage(spaceID: "space-1", chunkSize: 0) { _ in }
        }
    }
}

extension LocalExportServiceTests {
    @Test("An empty export is a successful no-op")
    func emptyBatch() async throws {
        let service = try GRDBLocalExportService(database: makeDatabase())
        let data = try await service.exportPackageData(spaceID: "space-1")
        let result = try await service.importPackage(packageData: data)
        #expect(result == ImportResult(importedEntries: 0, skippedEntries: 0, importedMemories: 0, skippedMemories: 0))
    }

    @Test("An already cancelled task does not decode even malformed input")
    func cancelledBeforeDecoding() async throws {
        let service = try GRDBLocalExportService(database: makeDatabase())
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            #expect(throws: CancellationError.self) { try service.preview(packageData: Data()) }
            await #expect(throws: CancellationError.self) { try await service.importPackage(packageData: Data()) }
        }.value
    }

    @Test("Mixed conflicts and nullable source IDs are rebound for each row")
    func mixedBatch() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        var batch = try await makeBatch(count: 5)
        var partial = batch
        partial.entries = [batch.entries[1], batch.entries[3]]
        partial.memories = [batch.memories[1], batch.memories[3]]
        partial.manifest.entryCount = 2
        partial.manifest.memoryCount = 2
        _ = try await service.importPackage(packageData: encodePackage(partial))
        batch.entries[1].body = "do not overwrite"
        batch.memories[3].text = "do not overwrite"
        let result = try await service.importPackage(packageData: encodePackage(batch))
        #expect(result == ImportResult(importedEntries: 3, skippedEntries: 2, importedMemories: 3, skippedMemories: 2))
        let restored = try await service.exportPackage(spaceID: "space-1")
        #expect(restored.entries[1].body == partial.entries[0].body)
        #expect(restored.memories[3].text == partial.memories[1].text)
        #expect(restored.memories.map(\.entryID) == batch.memories.map(\.entryID))
        #expect(restored.entries.map(\.createdAt) == batch.entries.map(\.createdAt))
    }

    private func makeBatch(count: Int) async throws -> PortableExportPackage {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        var batch = try await GRDBLocalExportService(database: source).exportPackage(spaceID: "space-1")
        let entry = batch.entries[0]
        let memory = batch.memories[0]
        batch.entries = (0 ..< count).map { index in
            var row = entry
            row.id = "entry-\(index)"
            row.createdAt = Date(timeIntervalSince1970: 1_789_000_000.125 + Double(index))
            row.updatedAt = row.createdAt
            return row
        }
        batch.memories = (0 ..< count).map { index in
            var row = memory
            row.id = "memory-\(index)"
            row.entryID = index.isMultiple(of: 2) ? batch.entries[index].id : nil
            row.createdAt = batch.entries[index].createdAt
            return row
        }
        batch.manifest.entryCount = count
        batch.manifest.memoryCount = count
        return batch
    }

    @Test("Measure verified imports on fresh and populated databases",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_IMPORT_BENCHMARK"] == "1"))
    func benchmarkImport() async throws {
        let count = 2000
        let data = try await encodePackage(makeBatch(count: count))
        let clock = ContinuousClock()
        var fresh = [Duration]()
        var duplicate = [Duration]()
        for _ in 0 ..< 7 {
            let service = try GRDBLocalExportService(database: makeDatabase())
            let start = clock.now
            let inserted = try await service.importPackage(packageData: data)
            let middle = clock.now
            let skipped = try await service.importPackage(packageData: data)
            fresh.append(start.duration(to: middle))
            duplicate.append(middle.duration(to: clock.now))
            #expect(inserted.importedEntries == count && inserted.importedMemories == count)
            #expect(skipped.skippedEntries == count && skipped.skippedMemories == count)
        }
        print("import median fresh=\(fresh.sorted()[3]) duplicate=\(duplicate.sorted()[3])")
    }
}

private final class ChunkCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [Data] = []

    func append(_ chunk: Data) {
        lock.lock()
        chunks.append(chunk)
        lock.unlock()
    }

    func values() -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        return chunks
    }
}

extension LocalExportServiceTests {
    @Test("Read-only preview includes soft-deleted IDs and conflicts across batch boundaries")
    func mergePreviewBatches() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let batch = try await makeBatch(count: 1001)
        var partial = batch
        partial.entries = [batch.entries[0], batch.entries[400], batch.entries[1000]]
        partial.memories = [batch.memories[400]]
        partial.manifest.entryCount = 3
        partial.manifest.memoryCount = 1
        _ = try await service.importPackage(packageData: encodePackage(partial))
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE entries SET deleted_at = 1 WHERE id = 'entry-400'")
            try db.execute(sql: "UPDATE memory_items SET soft_deleted_at = 1")
        }
        let data = try encodePackage(batch)
        let summary = try await service.preview(packageData: data, expectedSpaceID: "space-1")
        let estimate = try #require(summary.estimate)
        #expect(estimate == ImportResult(
            importedEntries: 998, skippedEntries: 3, importedMemories: 1000, skippedMemories: 1
        ))
        let untouched = try await service.exportPackage(spaceID: "space-1")
        #expect(untouched.entries.count == 2 && untouched.memories.isEmpty)
        let applied = try await service.importPackage(
            packageData: data, expectedSpaceID: "space-1", expectedResult: estimate
        )
        #expect(applied == estimate)
        let repeated = try await service.preview(packageData: data, expectedSpaceID: "space-1")
        #expect(repeated.estimate?.skippedEntries == 1001)
        #expect(repeated.estimate?.skippedMemories == 1001)
    }

    @Test("A conflict after preview rolls back all additions and allows a fresh preview")
    func mergePreviewDrift() async throws {
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let data = try await encodePackage(makeBatch(count: 2))
        let summary = try await service.preview(packageData: data, expectedSpaceID: "space-1")
        let estimate = try #require(summary.estimate)
        try await database.databaseQueue.write { try seedEntry($0, id: "entry-0") }
        await #expect(throws: ImportError(reason: .previewChanged)) {
            try await service.importPackage(packageData: data, expectedSpaceID: "space-1", expectedResult: estimate)
        }
        let current = try await service.exportPackage(spaceID: "space-1")
        #expect(current.entries.count == 1 && current.memories.isEmpty)
        let fresh = try await service.preview(packageData: data, expectedSpaceID: "space-1")
        #expect(fresh.estimate?.importedEntries == 1)
        try await database.databaseQueue.write { try $0.execute(sql: "UPDATE language_spaces SET deleted_at = 1") }
        await #expect(throws: ImportError(reason: .destinationUnavailable)) {
            try await service.preview(packageData: data, expectedSpaceID: "space-1")
        }
    }
}
