import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
import Testing

struct ImportPartitionTests {
    @Test("A fresh database needs at most one conflict query per populated family")
    func emptyDestination() async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let data = try await fixture.encodePackage(fixture.makeBatch(count: 1201))
        let queries = Mutex(0)
        try await database.writer.writeWithoutTransaction { db in
            db.trace { event in
                guard case let .statement(statement) = event else { return }
                if statement.sql.contains("FROM entries") || statement.sql.contains("FROM memory_items") {
                    queries.withLock { $0 += 1 }
                }
            }
        }
        let plan = try await service.prepareImport(packageData: data, expectedSpaceID: "space-1")
        try await database.writer.writeWithoutTransaction { db in db.trace(options: []) }
        #expect((1 ... 2).contains(queries.withLock { $0 }))
        #expect(plan.preview.estimate?.importedEntries == 1201)
        #expect(plan.preview.estimate?.importedMemories == 1201)
        // An empty destination is only an observation in the preview snapshot.
        try await database.writer.write { db in try fixture.seedEntry(db, id: "entry-1200") }
        await #expect(throws: ImportError(reason: .previewChanged)) { try await plan.confirm() }
        let remaining = try await service.exportPackage(spaceID: "space-1")
        #expect(remaining.entries.map(\.id) == ["entry-1200"])
        #expect(remaining.memories.isEmpty)
    }
}

extension ImportPartitionTests {
    @Test("Soft-deleted keys in a different space still block import across complete and partial batches")
    func otherSpace() async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let data = try await fixture.encodePackage(fixture.makeBatch(count: 801))
        try await database.writer.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level, display_name,
             display_name_normalized, created_at, updated_at)
            VALUES ('other', 'zh-Hans', 'ja', 'b1', 'j', 'j', 0, 0)
            """)
            for index in [1, 401, 800] { try fixture.seedEntry(db, id: "entry-\(index)", space: "other") }
            try db.execute(sql: "UPDATE entries SET deleted_at = 1")
        }
        let plan = try await service.prepareImport(packageData: data, expectedSpaceID: "space-1")
        #expect(plan.preview.estimate?.skippedEntries == 3)
        #expect(plan.preview.estimate?.importedEntries == 798)
        #expect(plan.preview.estimate?.importedMemories == 801)
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM entries WHERE id = 'entry-401'")
        }
        await #expect(throws: ImportError(reason: .previewChanged)) { try await plan.confirm() }
        let remaining = try await service.exportPackage(spaceID: "space-1")
        #expect(remaining.entries.isEmpty && remaining.memories.isEmpty)
    }
}

extension ImportPartitionTests {
    @Test("Imported text must use Foundation whitespace semantics and preserve the original bytes")
    func content() async throws {
        let whitespace = CharacterSet.whitespacesAndNewlines
        let padding = String(repeating: "\u{3000}\r\n\u{00A0}", count: 4096)
        let mixed = ["", padding, padding + "a", "a" + padding, "\u{0301}", " \u{0301}", "🦊", "英語"]
        let scalars = (0 ... 127).compactMap(Unicode.Scalar.init).map { String($0) }
        for value in mixed + scalars + ["\u{0085}", "\u{200B}", "\u{2028}", "\u{2029}", "\u{FEFF}"] {
            let expected = !value.trimmingCharacters(in: whitespace).isEmpty
            #expect(StorageText.hasContent(value) == expected)
        }
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        let service = GRDBLocalExportService(database: database)
        var package = try await fixture.makeBatch(count: 1)
        package.entries[0].body = padding
        let malformed = ImportError(reason: .malformed)
        #expect(throws: malformed) { try service.preview(packageData: fixture.encodePackage(package)) }
        let exact = "a\u{0301} " + padding
        package.entries[0].body = exact
        package.entries[0].id = padding
        #expect(throws: malformed) { try service.preview(packageData: fixture.encodePackage(package)) }
        package.entries[0].id = "entry-0"
        _ = try await service.importPackage(packageData: fixture.encodePackage(package))
        let restored = try await service.exportPackage(spaceID: "space-1")
        #expect(restored.entries.first?.body.utf8.elementsEqual(exact.utf8) == true)
    }
}

extension ImportPartitionTests {
    @Test("Each reused conflict query binds its own IDs, including consecutive batches and the tail")
    func rebound() async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let batch = try await fixture.makeBatch(count: 1601)
        let bytes = try fixture.encodePackage(batch)
        let occupied = Set(Array(0 ..< 800) + [801, 1199, 1203, 1599, 1600])
        try await database.writer.write { db in
            for index in occupied { try fixture.seedEntry(db, id: "entry-\(index)") }
        }
        let plan = try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        let result = try await plan.confirm()
        #expect(result.skippedEntries == occupied.count)
        #expect(result.importedEntries == 1601 - occupied.count)
        #expect(result.importedMemories == 1601)
        let restored = try await service.exportPackage(spaceID: "space-1")
        let titles = Dictionary(uniqueKeysWithValues: restored.entries.map { ($0.id, $0.title) })
        #expect(titles.count == batch.entries.count)
        let preserved = batch.entries.enumerated().allSatisfy { index, entry in
            titles[entry.id] == (occupied.contains(index) ? "Title " + entry.id : entry.title)
        }
        #expect(preserved)
    }
}
