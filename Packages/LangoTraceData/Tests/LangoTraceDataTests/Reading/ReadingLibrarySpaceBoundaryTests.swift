import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Reading library space boundaries")
struct ReadingLibrarySpaceBoundaryTests {
    private func database() throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try database.writer.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces (
                id, native_language_code, target_language_code, level,
                display_name, display_name_normalized, created_at, updated_at
            ) VALUES ('s', 'zh', 'en', 'b1', 'English', 'english', 0, 0),
                     ('other', 'zh', 'ja', 'a1', 'Japanese', 'japanese', 0, 0)
            """)
        }
        return database
    }

    private func input(spaceID: String = "s") -> ReadingInlineDocumentImportInput {
        ReadingInlineDocumentImportInput(
            spaceID: spaceID,
            title: "Story",
            body: "A short story.",
            sourceFormat: .markdown,
            adapterID: "markdown-file.v1",
            adapterVersion: 1,
            targetLanguageCode: "en",
            originalFilename: "story.md",
            originalFileExtension: "md",
            originalMimeType: "text/markdown",
            originalUTI: "net.daringfireball.markdown",
            originalByteSize: 15
        )
    }

    @Test("Foreign or deleted labels do not leak into summaries or filter choices", arguments: [true, false])
    func rejectsForeignLabels(foreign: Bool) throws {
        let database = try database()
        let repository = GRDBReadingLibraryRepository(database: database)
        let document = try repository.importInlineDocument(input())
        try repository.assignCollection(documentID: document.id, spaceID: "s", title: "Private")
        try repository.tagDocument(documentID: document.id, spaceID: "s", name: "private")
        try database.writer.write { db in
            if foreign {
                try db.execute(sql: "UPDATE reading_tags SET space_id = 'other'")
                try db.execute(sql: "UPDATE reading_collections SET space_id = 'other'")
            } else {
                try db.execute(sql: "UPDATE reading_tags SET deleted_at = 2")
                try db.execute(sql: "UPDATE reading_collections SET deleted_at = 2")
            }
        }
        let page = try repository.listDocumentsPage(spaceID: "s", request: .init())
        let summary = try #require(page.documents.first)
        #expect(summary.tagNames.isEmpty)
        #expect(summary.collectionTitles.isEmpty)
        let other = try repository.listDocumentsPage(spaceID: "other", request: .init())
        #expect(other.availableTagFilters.isEmpty)
        #expect(other.availableCollectionFilters.isEmpty)
    }

    @Test("Every read path rejects an invalid or deleted space")
    func readsRequireActiveSpace() throws {
        let database = try database()
        let repository = GRDBReadingLibraryRepository(database: database)
        let document = try repository.importInlineDocument(input())
        let malformed = "s\0suffix"

        #expect(try repository.listDocuments(spaceID: malformed).isEmpty)
        #expect(try repository.listDeletedDocuments(spaceID: malformed).isEmpty)
        #expect(try repository.listDocumentsPage(spaceID: malformed, request: .init()).documents.isEmpty)
        #expect(try repository.listDeletedDocumentsPage(spaceID: malformed, request: .init()).documents.isEmpty)
        #expect(try repository.documentContent(id: document.id, spaceID: malformed) == nil)

        try database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 's'")
        }
        #expect(try repository.listDocuments(spaceID: "s").isEmpty)
        #expect(try repository.listDocuments(spaceID: "s", includeDeleted: true).isEmpty)
        #expect(try repository.listDeletedDocuments(spaceID: "s").isEmpty)
        #expect(try repository.listDocumentsPage(spaceID: "s", request: .init()).documents.isEmpty)
        #expect(try repository.documentContent(id: document.id, spaceID: "s") == nil)
    }

    @Test("Import and mutation cannot use a deleted or foreign space")
    func writesRequireActiveSpace() throws {
        let database = try database()
        let repository = GRDBReadingLibraryRepository(database: database)
        let document = try repository.importInlineDocument(input())
        let original = try #require(try repository.documentContent(id: document.id, spaceID: "s"))
        let deletedSpaceBatch = try repository.createImportBatch(
            .init(spaceID: "s", adapterID: "markdown-file.v1", adapterVersion: 1, itemCount: 1)
        )

        try database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 's'")
        }
        #expect(throws: LanguageSpaceError.notFound) {
            try repository.importInlineDocument(input())
        }
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.importInlineDocument(input(spaceID: "s\0suffix"))
        }
        #expect(throws: LanguageSpaceError.notFound) {
            try repository.createImportBatch(
                .init(spaceID: "s", adapterID: "markdown-file.v1", adapterVersion: 1, itemCount: 1)
            )
        }
        #expect(try repository.importBatch(id: "missing", spaceID: "s") == nil)
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try repository.recordImportItem(
                ReadingImportItemRecordInput(
                    batchID: deletedSpaceBatch.id, spaceID: "other", documentID: nil,
                    sourceFormat: .markdown, adapterID: "markdown-file.v1", adapterVersion: 1,
                    originalFilename: nil, originalFileExtension: nil, originalMimeType: nil,
                    originalUTI: nil, originalByteSize: nil, byteSizeBucket: nil,
                    status: .failed, failureCategory: "wrongSpace"
                )
            )
        }
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try repository.completeImportBatch(id: deletedSpaceBatch.id, spaceID: "other")
        }
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try repository.setFavorite(documentID: document.id, spaceID: "s", isFavorite: true)
        }
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try repository.softDeleteDocument(id: document.id, spaceID: "s")
        }
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try repository.restoreDocument(id: document.id, spaceID: "s")
        }
        #expect(try repository.documentContent(id: document.id, spaceID: "s") == nil)
        #expect(try repository.documentContent(id: document.id, spaceID: "other") == nil)
        _ = original
    }
}
