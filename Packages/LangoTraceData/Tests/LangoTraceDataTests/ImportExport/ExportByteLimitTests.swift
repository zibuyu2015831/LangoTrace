import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
import Testing

@Suite("Portable export byte limits")
struct ExportByteLimitTests {
    @Test("Reject an oversized selected field before the first output byte",
          arguments: ["entries", "memory", "reading"])
    func preflight(_ source: String) async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: database)
        try await database.databaseQueue.write { db in
            let large = String(repeating: "語", count: 4000)
            switch source {
            case "entries":
                try db.execute(sql: "UPDATE entries SET body = ?", arguments: [large])
            case "memory":
                try db.execute(sql: "UPDATE memory_items SET note = ?", arguments: [large])
            default:
                try insertReading(in: db, body: large)
            }
        }
        let collector = ChunkCollector()
        let service = GRDBLocalExportService(database: database)
        await #expect(throws: ExportStreamError.byteLimitExceeded) {
            try await service.writeExportPackage(spaceID: "space-1", chunkSize: 32, byteLimit: 8192) {
                collector.append($0)
            }
        }
        if Database.sqliteLibVersionNumber >= 3_043_000 {
            #expect(collector.values().isEmpty)
        }
        let retry = try await service.writeExportPackage(spaceID: "space-1") { _ in }
        #expect(retry.byteCount > 8192)
    }

    @Test("An escaped UTF-8 file fits exactly, and one byte less fails without overrunning the sink",
          arguments: [PortableTransferMode.sameSpace, .deviceMigration, .migrationWithReviews])
    func exactBudget(mode: PortableTransferMode) async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: database)
        try await database.databaseQueue.write { db in
            try insertReading(in: db, body: String(repeating: "\n\"🌏", count: 100))
            try fixture.seedEntry(db, id: "gone")
            try db.execute(sql: "UPDATE entries SET body = ?, deleted_at = 2 WHERE id = 'gone'",
                           arguments: [String(repeating: "private", count: 2000)])
        }
        let service = GRDBLocalExportService(database: database)
        let baseline = ChunkCollector()
        let result = try await service.writeExportPackage(spaceID: "space-1", mode: mode) { baseline.append($0) }
        let rejected = ChunkCollector()
        await #expect(throws: ExportStreamError.byteLimitExceeded) {
            try await service.writeExportPackage(
                spaceID: "space-1", mode: mode, chunkSize: 67, byteLimit: result.byteCount - 1
            ) { rejected.append($0) }
        }
        #expect(rejected.values().reduce(0) { $0 + $1.count } < result.byteCount)
        let exact = ChunkCollector()
        let bounded = try await service.writeExportPackage(
            spaceID: "space-1", mode: mode, chunkSize: 67, byteLimit: result.byteCount
        ) { exact.append($0) }
        #expect(bounded == result)
        #expect(exact.values().reduce(Data(), +) == baseline.values().reduce(Data(), +))
    }

    @Test("Nonpositive budgets reject an empty export without emitting bytes", arguments: [Int.min, 0])
    func invalidLimit(_ limit: Int) async throws {
        let service = try GRDBLocalExportService(database: LocalExportServiceTests().makeDatabase())
        let sink = ChunkCollector()
        await #expect(throws: ExportStreamError.byteLimitExceeded) {
            try await service.writeExportPackage(spaceID: "space-1", byteLimit: limit) { sink.append($0) }
        }
        #expect(sink.values().isEmpty)
    }

    @Test("The budget ignores other spaces, deleted rows and unsupported formats")
    func ignoredContent() async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: database)
        try await database.databaseQueue.write { db in
            let large = String(repeating: "private", count: 5000)
            try db.execute(sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level, display_name,
             display_name_normalized, created_at, updated_at)
            VALUES ('other', 'zh-Hans', 'en', 'b1', 'other', 'other', 0, 0)
            """)
            try fixture.seedEntry(db, id: "elsewhere", space: "other")
            try db.execute(sql: "UPDATE entries SET body = ? WHERE space_id = 'other'", arguments: [large])
            try db.execute(sql: "UPDATE memory_items SET note = ?, soft_deleted_at = 2", arguments: [large])
            try insertReading(in: db, body: large)
            try db.execute(sql: "UPDATE reading_documents SET source_format = 'pdf'")
        }
        let service = GRDBLocalExportService(database: database)
        let baseline = try await service.writeExportPackage(spaceID: "space-1") { _ in }
        let eligible = try await service.writeExportPackage(
            spaceID: "space-1", chunkSize: Int.max, byteLimit: baseline.byteCount
        ) { _ in }
        #expect(eligible == baseline)
        #expect(eligible.entryCount == 1 && eligible.memoryCount == 0 && eligible.readingDocumentCount == 0)
    }

    @Test("Measure 36 MiB of reading text against the 32 MiB file budget",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_BUDGET_BENCHMARK"] == "1"))
    func oversizedFile() async throws {
        let database = try LocalExportServiceTests().makeDatabase()
        try await database.databaseQueue.write { db in
            let body = String(repeating: "z", count: 256 * 1024)
            for index in 0 ..< 144 { try insertReading(in: db, body: body, id: "doc-\(index)") }
        }
        let service = GRDBLocalExportService(database: database)
        let limit = 32 * 1024 * 1024
        for preflight in [false, true] {
            var samples: [Duration] = []
            for _ in 0 ..< 6 {
                let bytes = Mutex(0)
                let clock = ContinuousClock()
                let start = clock.now
                do {
                    _ = try await service.writeExportPackage(
                        spaceID: "space-1", byteLimit: preflight ? limit : nil
                    ) { chunk in
                        try bytes.withLock { total in
                            guard chunk.count <= limit - total else { throw ExportStreamError.byteLimitExceeded }
                            total += chunk.count
                        }
                    }
                    Issue.record("Oversized output must fail")
                } catch ExportStreamError.byteLimitExceeded {
                    samples.append(start.duration(to: clock.now))
                }
                if !preflight {
                    #expect(bytes.withLock { $0 } == limit)
                } else if Database.sqliteLibVersionNumber >= 3_043_000 {
                    #expect(bytes.withLock { $0 } == 0)
                }
            }
            print("BUDGET preflight=\(preflight) median=\(samples.dropFirst().sorted()[2])")
        }
    }

    private func insertReading(in db: Database, body: String, id: String = "story") throws {
        try db.execute(sql: """
        INSERT INTO reading_documents (
            id, space_id, title, source_kind, source_format, adapter_id, adapter_version,
            body_storage_kind, body, body_hash, content_revision, structure_version,
            target_language_code, import_status, library_status, created_at, updated_at
        ) VALUES (?, 'space-1', 'Story', 'fileImport', 'plainText', 'plain', 1,
                  'inline', ?, 'hash', 1, 1, 'en', 'ready', 'active', 1, 1)
        """, arguments: [id, body])
    }
}
