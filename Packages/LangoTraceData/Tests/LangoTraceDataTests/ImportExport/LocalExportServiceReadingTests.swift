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
        await #expect(throws: ImportError(reason: .languageMismatch)) {
            try await GRDBLocalExportService(database: destination).importPackage(packageData: data)
        }
        let count = try await destination.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM reading_documents")
        }
        #expect(count == 0)
    }

    private func makeDatabase() throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO language_spaces
                (id, native_language_code, target_language_code, level, display_name,
                 display_name_normalized, created_at, updated_at)
                VALUES ('space-1', 'zh-Hans', 'en', 'b1', 's', 's', 0, 0)
                """
            )
        }
        return database
    }
}
