import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
import Testing

@Suite("Portable reading cursor")
struct PortableReadingCursorTests {
    private struct StopWriting: Error {}

    @Test("A failed first chunk never materializes later documents in the write pass")
    func firstChunkFailure() async throws {
        let database = try LocalExportServiceTests().makeDatabase()
        let calls = Mutex(0)
        try await database.databaseQueue.write { db in
            for id in ["d", "b", "c", "a"] {
                try insert(db, id: id, body: String(repeating: "x", count: 262_144))
            }
            // Use a projection probe instead of a wall-time or process-memory threshold.
            db.add(function: DatabaseFunction("observe_date", argumentCount: 1) { values in
                calls.withLock { $0 += 1 }
                return Double.fromDatabaseValue(values[0])
            })
            try db.execute(sql: """
            CREATE TEMP VIEW reading_documents AS
            SELECT rowid AS rowid, observe_date(created_at) AS created_at, *
            FROM main.reading_documents
            """)
        }
        let service = GRDBLocalExportService(database: database)
        await #expect(throws: StopWriting.self) {
            try await service.writeExportPackage(spaceID: "space-1", chunkSize: 4096) { _ in
                throw StopWriting()
            }
        }
        // Four checksum rows, only the first emitted row.
        #expect(calls.withLock { $0 } == 5)
    }

    @Test("Cancelling after the first chunk stops a single large document and allows retry")
    func cancellationAtChunkBoundary() async throws {
        let database = try LocalExportServiceTests().makeDatabase()
        try await database.databaseQueue.write { db in
            try insert(db, id: "large", body: String(repeating: "x", count: 600_000))
        }
        let service = GRDBLocalExportService(database: database)
        let ready = AsyncStream<Void>.makeStream()
        let handle = Mutex<Task<ExportStreamResult, Error>?>(nil)
        let chunks = Mutex(0)
        let export = Task {
            for await _ in ready.stream { break }
            return try await service.writeExportPackage(spaceID: "space-1", chunkSize: 4096) { _ in
                let first = chunks.withLock { $0 += 1; return $0 == 1 }
                if first { handle.withLock { $0 }?.cancel() }
            }
        }
        handle.withLock { $0 = export }
        ready.continuation.finish()
        await #expect(throws: CancellationError.self) { try await export.value }
        #expect(chunks.withLock { $0 } == 1)
        let retry = try await service.writeExportPackage(spaceID: "space-1") { _ in }
        #expect(retry.readingDocumentCount == 1)
    }

    @Test("Swift ID order, per-row values and the export allowlist survive streaming", arguments: [true, false])
    func exportOrder(large: Bool) async throws {
        let database = try LocalExportServiceTests().makeDatabase()
        let prefix = large ? String(repeating: "🔥", count: 25000) : "Body "
        let ids = ["z", "e\u{301}", "中", "apple", "🐈", "f"]
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level, display_name,
             display_name_normalized, created_at, updated_at)
            VALUES ('other', 'zh-Hans', 'en', 'b1', 'other', 'other', 0, 0)
            """)
            for id in ids { try insert(db, id: id, body: prefix + id) }
            try insert(db, id: "deleted", status: "softDeleted")
            try insert(db, id: "foreign", space: "other")
            try insert(db, id: "no-body", body: nil)
            try insert(db, id: "wrong-format", format: "htmlClip")
            try insert(db, id: "file", storage: "managedFile")
        }
        let service = GRDBLocalExportService(database: database)
        let package = try await service.exportPackage(spaceID: "space-1")
        #expect(package.readingDocuments.map(\.id) == ids.sorted())
        #expect(package.readingDocuments.map(\.body) == ids.sorted().map { prefix + $0 })
        let sink = ChunkCollector()
        let result = try await service.writeExportPackage(spaceID: "space-1", chunkSize: large ? 4096 : 23) {
            sink.append($0)
        }
        let data = sink.values().reduce(into: Data()) { $0.append($1) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        #expect(try decoder.decode(PortableExportPackage.self, from: data) == package)
        #expect(result.payloadChecksum == package.manifest.payloadChecksum)
        #expect(result.byteCount == data.count)
    }

    @Test("Opt-in streaming measurement",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_EXPORT_BENCHMARK"] == "1"))
    func benchmark() async throws {
        for (count, bytes) in [(96, 262_144), (2000, 32)] {
            let database = try LocalExportServiceTests().makeDatabase()
            let body = String(repeating: "x", count: bytes)
            try await database.databaseQueue.write { db in
                for index in 0 ..< count { try insert(db, id: "doc-\(count - index)", body: body) }
            }
            let service = GRDBLocalExportService(database: database)
            var samples: [Duration] = []
            for _ in 0 ..< 6 {
                let clock = ContinuousClock()
                let start = clock.now
                let result = try await service.writeExportPackage(spaceID: "space-1") { _ in }
                samples.append(start.duration(to: clock.now))
                #expect(result.readingDocumentCount == count)
            }
            print("READING_STREAM count=\(count) bytes=\(bytes) median=\(samples.dropFirst().sorted()[2])")
        }
    }

    private func insert(
        _ db: Database, id: String, body: String? = "private", status: String = "active",
        space: String = "space-1", format: String = "plainText", storage: String = "inline"
    ) throws {
        try db.execute(sql: """
        INSERT INTO reading_documents (
            id, space_id, title, source_kind, source_format, adapter_id, adapter_version,
            body_storage_kind, body, body_hash, content_revision, structure_version,
            target_language_code, import_status, library_status, created_at, updated_at
        ) VALUES (?, ?, ?, 'fileImport', ?, 'plain', 1, ?, ?, 'hash', 1, 1, 'en', 'ready', ?, 1, 1)
        """, arguments: [id, space, id, format, storage, body, status])
    }
}
