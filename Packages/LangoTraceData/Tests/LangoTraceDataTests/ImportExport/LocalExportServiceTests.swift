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
