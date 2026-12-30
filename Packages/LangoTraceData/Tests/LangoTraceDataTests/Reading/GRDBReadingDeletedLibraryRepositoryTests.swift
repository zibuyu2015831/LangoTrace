import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("GRDB deleted reading library pages")
struct GRDBReadingDeletedLibraryRepositoryTests {
    @Test("deleted page uses deleted-at ordering and language-space scope")
    func listDeletedDocumentsPageUsesDeletedAtOrderingAndSpaceScope() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let newest = try repository.importInlineDocument(.sample(spaceID: "space-1", title: "Newest"))
        let older = try repository.importInlineDocument(.sample(spaceID: "space-1", title: "Older"))
        let otherSpace = try repository.importInlineDocument(.sample(spaceID: "space-2", title: "Other space"))
        try repository.softDeleteDocument(id: newest.id, spaceID: "space-1")
        try repository.softDeleteDocument(id: older.id, spaceID: "space-1")
        try repository.softDeleteDocument(id: otherSpace.id, spaceID: "space-2")
        try database.databaseQueue.write { db in
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET deleted_at = CASE id WHEN ? THEN 300 WHEN ? THEN 200 ELSE deleted_at END
                WHERE id IN (?, ?, ?)
                """,
                arguments: [newest.id, older.id, newest.id, older.id, otherSpace.id]
            )
        }

        let firstPage = try repository.listDeletedDocumentsPage(
            spaceID: "space-1",
            request: ReadingDeletedLibraryPageRequest(limit: 1)
        )
        let secondPage = try repository.listDeletedDocumentsPage(
            spaceID: "space-1",
            request: ReadingDeletedLibraryPageRequest(
                cursor: #require(firstPage.nextCursor),
                limit: 1
            )
        )

        #expect(firstPage.documents.map(\.title) == ["Newest"])
        #expect(secondPage.documents.map(\.title) == ["Older"])
        #expect(secondPage.nextCursor == nil)
        #expect(firstPage.documents.allSatisfy { $0.libraryStatus == .softDeleted })
    }

    @Test("deleted page handles nullable deleted-at cursor and reads page relations")
    func listDeletedDocumentsPageHandlesNullableDeletedAtBoundary() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let dated = try repository.importInlineDocument(.sample(spaceID: "space-1", title: "Dated"))
        let undated = try repository.importInlineDocument(.sample(spaceID: "space-1", title: "Undated"))
        try repository.softDeleteDocument(id: dated.id, spaceID: "space-1")
        try repository.softDeleteDocument(id: undated.id, spaceID: "space-1")
        try repository.assignCollection(documentID: dated.id, spaceID: "space-1", title: "Deleted essays")
        try repository.tagDocument(documentID: dated.id, spaceID: "space-1", name: "archived")
        try database.databaseQueue.write { db in
            try db.execute(
                sql: """
                UPDATE reading_documents
                SET deleted_at = CASE id WHEN ? THEN 200 ELSE NULL END
                WHERE id IN (?, ?)
                """,
                arguments: [dated.id, dated.id, undated.id]
            )
        }

        let firstPage = try repository.listDeletedDocumentsPage(
            spaceID: "space-1",
            request: ReadingDeletedLibraryPageRequest(limit: 1)
        )
        let secondPage = try repository.listDeletedDocumentsPage(
            spaceID: "space-1",
            request: ReadingDeletedLibraryPageRequest(
                cursor: #require(firstPage.nextCursor),
                limit: 1
            )
        )

        #expect(firstPage.documents.map(\.title) == ["Dated"])
        #expect(firstPage.documents.first?.collectionTitles == ["Deleted essays"])
        #expect(firstPage.documents.first?.tagNames == ["archived"])
        #expect(secondPage.documents.map(\.title) == ["Undated"])
        #expect(secondPage.nextCursor == nil)
    }

    @Test("deleted page returns a bounded first page for a large deleted library")
    func listDeletedDocumentsPageDoesNotMaterializeAllDeletedRows() throws {
        let database = try seededDatabase()
        try database.databaseQueue.write { db in
            for index in 0 ..< 1200 {
                try db.execute(
                    sql: """
                    INSERT INTO reading_documents (
                        id, space_id, title, source_kind, source_format, adapter_id,
                        adapter_version, body_storage_kind, body_hash, content_revision,
                        structure_version, target_language_code, import_status, library_status,
                        created_at, updated_at, deleted_at
                    ) VALUES (?, 'space-1', ?, 'fileImport', 'plainText', 'plain-text.v1',
                              1, 'inline', ?, 1, 1, 'en', 'ready', 'softDeleted', ?, ?, ?)
                    """,
                    arguments: [
                        "deleted-document-\(index)",
                        "Deleted document \(index)",
                        "hash-deleted-\(index)",
                        Double(index),
                        Double(index),
                        Double(index),
                    ]
                )
            }
        }
        let repository = GRDBReadingLibraryRepository(database: database)

        let page = try repository.listDeletedDocumentsPage(
            spaceID: "space-1",
            request: ReadingDeletedLibraryPageRequest(limit: 50)
        )

        #expect(page.documents.count == 50)
        #expect(page.nextCursor != nil)
    }
}

private extension ReadingInlineDocumentImportInput {
    static func sample(
        spaceID: String,
        title: String,
        body: String = "A short reading document."
    ) -> ReadingInlineDocumentImportInput {
        ReadingInlineDocumentImportInput(
            spaceID: spaceID,
            title: title,
            body: body,
            sourceFormat: .markdown,
            adapterID: "markdown-file.v1",
            adapterVersion: 1,
            targetLanguageCode: "en",
            originalFilename: "\(title).md",
            originalFileExtension: "md",
            originalMimeType: "text/markdown",
            originalUTI: "net.daringfireball.markdown",
            originalByteSize: body.utf8.count
        )
    }
}

private func seededDatabase() throws -> AppDatabase {
    let database = try AppDatabase.inMemory()
    try database.databaseQueue.write { db in
        try db.execute(
            sql: """
            INSERT INTO language_spaces (
                id, native_language_code, target_language_code, level,
                display_name, display_name_normalized, created_at, updated_at,
                last_opened_at, deleted_at
            ) VALUES
              ('space-1', 'zh-Hans', 'en', 'b1', 'English', 'english', 1, 1, 1, NULL),
              ('space-2', 'zh-Hans', 'ja', 'a2', 'Japanese', 'japanese', 1, 1, 1, NULL)
            """
        )
    }
    return database
}
