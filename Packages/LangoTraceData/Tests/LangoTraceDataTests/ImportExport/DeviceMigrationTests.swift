import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

extension LocalExportServiceTests {
    private func migrationData() async throws -> Data {
        let database = try makeDatabase()
        try await seedDeposit(in: database)
        let buffer = ChunkCollector()
        let result = try await GRDBLocalExportService(database: database).writeExportPackage(
            spaceID: "space-1", mode: .deviceMigration, chunkSize: 48
        ) { buffer.append($0) }
        let bytes = buffer.values().reduce(into: Data()) { $0.append($1) }
        #expect(bytes.count == result.byteCount)
        #expect(buffer.values().allSatisfy { $0.count <= 48 })
        return bytes
    }

    @Test("Only explicit migration with a checked destination can map a space on a new installation")
    func migrateToNewInstallation() async throws {
        let data = try await migrationData()
        let target = try GRDBLocalExportService(database: makeDatabase(space: "new"))
        await #expect(throws: ImportError(reason: .wrongTransferMode)) {
            try await target.preview(packageData: data, expectedSpaceID: "new")
        }
        let summary = try await target.preview(packageData: data, expectedSpaceID: "new", mode: .deviceMigration)
        #expect(summary.spaceID == "space-1")
        #expect(summary.languages == TransferLanguages(native: "zh-Hans", target: "en"))
        let estimate = try #require(summary.estimate)
        #expect(estimate.importedEntries == 1 && estimate.importedMemories == 1)
        await #expect(throws: ImportError(reason: .malformed)) {
            try await target.importPackage(packageData: data, expectedSpaceID: "new", mode: .deviceMigration)
        }
        await #expect(throws: ImportError(reason: .malformed)) {
            try await target.importPackage(packageData: data, expectedResult: estimate, mode: .deviceMigration)
        }
        let result = try await target.importPackage(
            packageData: data, expectedSpaceID: "new", expectedResult: estimate, mode: .deviceMigration
        )
        #expect(result == estimate)
        let restored = try await target.exportPackage(spaceID: "new")
        #expect(restored.entries.first?.spaceID == "new")
        #expect(restored.memories.first?.spaceID == "new")
        #expect(restored.memories.first?.entryID == "e1")
        #expect(restored.manifest.formatVersion == 1 && restored.manifest.languages == nil)
        let retry = try await target.preview(packageData: data, expectedSpaceID: "new", mode: .deviceMigration)
        #expect(retry.estimate?.skippedEntries == 1 && retry.estimate?.skippedMemories == 1)
        let v1 = try await target.exportPackageData(spaceID: "new")
        await #expect(throws: ImportError(reason: .wrongTransferMode)) {
            try await target.preview(packageData: v1, expectedSpaceID: "new", mode: .deviceMigration)
        }
    }

    @Test("A migration rechecks both destination languages during commit")
    func migrationRechecksLanguages() async throws {
        let data = try await migrationData()
        let database = try makeDatabase(space: "new")
        let service = GRDBLocalExportService(database: database)
        let preview = try await service.preview(packageData: data, expectedSpaceID: "new", mode: .deviceMigration)
        for update in [
            "UPDATE language_spaces SET native_language_code = 'fr'",
            "UPDATE language_spaces SET native_language_code = 'zh-Hans', target_language_code = 'ja'",
        ] {
            try await database.databaseQueue.write { try $0.execute(sql: update) }
            await #expect(throws: ImportError(reason: .languageMismatch)) {
                try await service.preview(packageData: data, expectedSpaceID: "new", mode: .deviceMigration)
            }
            await #expect(throws: ImportError(reason: .languageMismatch)) {
                try await service.importPackage(
                    packageData: data, expectedSpaceID: "new", expectedResult: preview.estimate, mode: .deviceMigration
                )
            }
        }
        #expect(try await service.exportPackage(spaceID: "new").entries.isEmpty)
    }

    @Test("Migration metadata must be present and match the integrity check")
    func migrationRejectsChangedMetadata() async throws {
        let bytes = try await migrationData()
        let text = try #require(String(data: bytes, encoding: .utf8))
        #expect(!text.contains("display_name") && !text.contains("level") && !text.contains("api_key"))
        let target = try GRDBLocalExportService(database: makeDatabase(space: "new"))
        let modified = Data(text.replacingOccurrences(of: "zh-Hans", with: "fr").utf8)
        await #expect(throws: ImportError(reason: .checksumMismatch)) {
            try await target.preview(packageData: modified, expectedSpaceID: "new", mode: .deviceMigration)
        }
        let missing = Data(text.replacingOccurrences(of: "\"languages\"", with: "\"missing\"").utf8)
        await #expect(throws: ImportError(reason: .malformed)) {
            try await target.preview(packageData: missing, expectedSpaceID: "new", mode: .deviceMigration)
        }
    }
}

extension LocalExportServiceTests {
    @Test("Migration never links a new memory to an occupied ID in another local space")
    func migrationRespectsLocalOwners() async throws {
        let database = try makeDatabase(space: "new")
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces (id, native_language_code, target_language_code, level,
                display_name, display_name_normalized, created_at, updated_at)
            VALUES ('another', 'zh-Hans', 'ja', 'b1', 'other', 'other', 0, 0)
            """)
            try seedEntry(db, id: "e1", space: "another")
        }
        let data = try await migrationData()
        let service = GRDBLocalExportService(database: database)
        let preview = try await service.preview(packageData: data, expectedSpaceID: "new", mode: .deviceMigration)
        #expect(preview.estimate?.skippedEntries == 1)
        let result = try await service.importPackage(
            packageData: data, expectedSpaceID: "new", expectedResult: preview.estimate, mode: .deviceMigration
        )
        #expect(result.importedMemories == 1)
        let references = try await database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(entry_id) FROM memory_items")
        }
        #expect(references == 0)
    }
}
