import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Local export/import reading documents")
struct LocalExportServiceReadingTests {
    @Test("same-space export and import restores inline reading document and progress")
    func roundTripReadingDocument() async throws {
        let source = try makeDatabase()
        let repository = GRDBReadingLibraryRepository(database: source)
        let document = try repository.importInlineDocument(
            ReadingInlineDocumentImportInput(
                spaceID: "space-1", title: "A story", body: "First paragraph.\n\nSecond paragraph.",
                sourceFormat: .markdown, adapterID: "markdown", adapterVersion: 1,
                targetLanguageCode: "en", originalFilename: "story.md", originalFileExtension: "md",
                originalMimeType: "text/markdown", originalUTI: "public.markdown", originalByteSize: 32
            )
        )
        try repository.updateReadingProgress(
            documentID: document.id, spaceID: "space-1", percent: 42,
            blockIndex: 1, characterOffset: 8,
            structureVersion: 1, contentRevision: 1, completedAt: nil
        )

        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let package = try JSONDecoder().decode(PortableExportPackage.self, from: data)
        #expect(package.readingDocuments.count == 1)
        #expect(package.manifest.readingDocumentCount == 1)

        let collector = ChunkCollector()
        let streamedResult = try await GRDBLocalExportService(database: source).writeExportPackage(
            spaceID: "space-1", chunkSize: 17
        ) { collector.append($0) }
        let streamedData = collector.values().reduce(into: Data()) { $0.append($1) }
        let streamedPackage = try JSONDecoder().decode(PortableExportPackage.self, from: streamedData)
        #expect(streamedPackage == package)
        #expect(streamedResult.readingDocumentCount == 1)

        let target = try makeDatabase()
        let result = try await GRDBLocalExportService(database: target).importPackage(packageData: data)
        #expect(result.importedReadingDocuments == 1)

        let restored = try GRDBReadingLibraryRepository(database: target).documentContent(
            id: document.id, spaceID: "space-1"
        )
        #expect(restored?.body == "First paragraph.\n\nSecond paragraph.")
        #expect(restored?.readingPosition?.percent == 42)
        let summary = try GRDBReadingLibraryRepository(database: target).listDocuments(spaceID: "space-1").first
        #expect(summary?.bodyWordCount == 4)

        let repeated = try await GRDBLocalExportService(database: target).importPackage(packageData: data)
        #expect(repeated.importedReadingDocuments == 0)
        #expect(repeated.skippedReadingDocuments == 1)
    }

    @Test("managed or unsupported reading documents are omitted from portable export")
    func managedReadingDocumentsAreExcluded() async throws {
        let database = try makeDatabase()
        try await database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO reading_documents (
                    id, space_id, title, source_kind, source_format, adapter_id, adapter_version,
                    body_storage_kind, body, body_hash, content_revision, structure_version,
                    target_language_code, import_status, library_status, created_at, updated_at
                ) VALUES ('managed-1', 'space-1', 'PDF', 'fileImport', 'pdf', 'pdf', 1,
                          'managedFile', NULL, 'hash', 1, 1, 'en', 'ready', 'active', 1, 1)
                """
            )
        }

        let data = try await GRDBLocalExportService(database: database).exportPackageData(spaceID: "space-1")
        let package = try JSONDecoder().decode(PortableExportPackage.self, from: data)
        #expect(package.readingDocuments.isEmpty)
    }

    @Test("reading documents cannot cross a destination language silently")
    func readingDocumentLanguageMismatchFailsBeforeWriting() async throws {
        let source = try makeDatabase()
        let repository = GRDBReadingLibraryRepository(database: source)
        _ = try repository.importInlineDocument(
            ReadingInlineDocumentImportInput(
                spaceID: "space-1", title: "Story", body: "A paragraph.", sourceFormat: .markdown,
                adapterID: "markdown", adapterVersion: 1, targetLanguageCode: "en",
                originalFilename: nil, originalFileExtension: nil, originalMimeType: nil,
                originalUTI: nil, originalByteSize: nil
            )
        )
        var package = try await GRDBLocalExportService(database: source).exportPackage(spaceID: "space-1")
        package.readingDocuments[0].targetLanguageCode = "ja"
        package.manifest.payloadChecksum = LangoTraceExportFormat.payloadChecksum(
            entries: package.entries, memories: package.memories, readingDocuments: package.readingDocuments
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(package)

        let destination = try makeDatabase()
        // Test both a new row and a row that would be skipped as already present.
        for database in [destination, source] {
            await #expect(throws: ImportError(reason: .languageMismatch)) {
                try await GRDBLocalExportService(database: database).prepareImport(
                    packageData: data, expectedSpaceID: "space-1"
                )
            }
        }
        await #expect(throws: ImportError(reason: .languageMismatch)) {
            try await GRDBLocalExportService(database: destination).importPackage(packageData: data)
        }
        let count = try await destination.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading_documents")
        }
        #expect(count == 0)
    }

    @Test("Migration restores derived rows and rechecks document collisions at confirmation",
          arguments: [PortableTransferMode.deviceMigration, .migrationWithReviews])
    func migrateReadingDocument(mode: PortableTransferMode) async throws {
        let source = try makeDatabase()
        try seedStory(in: source)
        let sink = ChunkCollector()
        _ = try await GRDBLocalExportService(database: source).writeExportPackage(
            spaceID: "space-1", mode: mode, chunkSize: 31
        ) { sink.append($0) }
        let data = sink.values().reduce(into: Data()) { $0.append($1) }
        let database = try makeDatabase(space: "other")
        let service = GRDBLocalExportService(database: database)
        let first = try await service.prepareImport(packageData: data, expectedSpaceID: "other", mode: mode)
        let second = try await service.prepareImport(packageData: data, expectedSpaceID: "other", mode: mode)
        #expect(first.preview.estimate?.importedReadingDocuments == 1)
        #expect(try await first.confirm() == first.preview.estimate)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await second.confirm() }
        let duplicate = try await service.prepareImport(packageData: data, expectedSpaceID: "other", mode: mode)
        #expect(duplicate.preview.estimate?.skippedReadingDocuments == 1)
        let restored = try await service.exportPackage(spaceID: "other")
        #expect(restored.readingDocuments.map(\.spaceID) == ["other"])
        let counts = try await database.databaseQueue.read { db in
            try ["reading_structure_blocks", "reading_sentences", "reading_document_search_index"].map { table in
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table) WHERE space_id = 'other'")
            }
        }
        #expect(counts == [2, 2, 1])
    }

    @Test("A failure indexing a reading document rolls back entries, memories and derived content")
    func failedReadingImportRollsBack() async throws {
        let source = try makeDatabase()
        try seedStory(in: source)
        try await LocalExportServiceTests().seedDeposit(in: source)
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let prepared = try await service.prepareImport(packageData: data, expectedSpaceID: "space-1")
        try await database.databaseQueue.write { db in
            try db.execute(sql: """
            CREATE TRIGGER reject_index BEFORE INSERT ON reading_document_search_index
            BEGIN SELECT RAISE(ABORT, 'test index failure'); END
            """)
        }
        await #expect(throws: DatabaseError.self) { try await prepared.confirm() }
        let after = try await service.exportPackage(spaceID: "space-1")
        #expect(after.entries.isEmpty && after.memories.isEmpty && after.readingDocuments.isEmpty)
        let count = try await database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading_structure_blocks")
        }
        #expect(count == 0)
    }

    @Test("Recheck same-space target after preview even without migration metadata")
    func changedTarget() async throws {
        let source = try makeDatabase()
        try seedStory(in: source)
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let database = try makeDatabase()
        let service = GRDBLocalExportService(database: database)
        let pending = try await service.prepareImport(packageData: data, expectedSpaceID: "space-1")
        try await database.databaseQueue.write {
            try $0.execute(sql: "UPDATE language_spaces SET target_language_code = 'ja'")
        }
        await #expect(throws: ImportError(reason: .languageMismatch)) { try await pending.confirm() }
        #expect(try await service.exportPackage(spaceID: "space-1").readingDocuments.isEmpty)
    }

    @Test("A restored revision must stay editable and exportable after a body change")
    func revisionLimit() async throws {
        let database = try makeDatabase()
        try seedStory(in: database)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE reading_documents SET content_revision = ?", arguments: [Int.max - 1])
        }
        let service = GRDBLocalExportService(database: database)
        let package = try await service.exportPackage(spaceID: "space-1")
        let snapshot = try #require(package.readingDocuments.first)
        let repository = GRDBReadingLibraryRepository(database: database)
        let original = try #require(try repository.documentContent(id: snapshot.id, spaceID: "space-1"))
        let change = try ReadingDocumentUpdateInput(original: original, title: "Edited", body: "New text")
        #expect(throws: ReadingDocumentUpdateError.conflict) { try repository.updateDocument(change) }
        #expect(try await service.exportPackage(spaceID: "space-1") == package)
    }

    private func seedStory(in database: AppDatabase) throws {
        _ = try GRDBReadingLibraryRepository(database: database).importInlineDocument(
            ReadingInlineDocumentImportInput(
                spaceID: "space-1", title: "Story", body: "First.\n\nSecond.", sourceFormat: .markdown,
                adapterID: "markdown", adapterVersion: 1, targetLanguageCode: "en",
                originalFilename: nil, originalFileExtension: nil, originalMimeType: nil,
                originalUTI: nil, originalByteSize: nil
            )
        )
    }

    private func makeDatabase(space: String = "space-1") throws -> AppDatabase {
        try LocalExportServiceTests().makeDatabase(space: space)
    }
}
