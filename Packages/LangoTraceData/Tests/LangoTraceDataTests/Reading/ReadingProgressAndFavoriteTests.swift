import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Reading progress and favorite — R1 Phase 2")
struct ReadingProgressAndFavoriteTests {
    // MARK: - Schema: new columns exist

    @Test("migration adds progress and favorite columns to reading_documents")
    func migrationAddsProgressAndFavoriteColumns() throws {
        let database = try AppDatabase.inMemory()
        try database.databaseQueue.read { db in
            let columns = try Row.fetchAll(db, sql: "PRAGMA table_info(reading_documents)")
                .map { $0["name"] as String }
            #expect(columns.contains("is_favorite"))
            #expect(columns.contains("reading_progress_percent"))
            #expect(columns.contains("last_read_block_index"))
            #expect(columns.contains("last_read_character_offset"))
            #expect(columns.contains("last_read_structure_version"))
            #expect(columns.contains("last_read_content_revision"))
            #expect(columns.contains("read_completed_at"))
            #expect(columns.contains("body_word_count"))
        }
    }

    // MARK: - Favorite

    @Test("set favorite toggles flag and appears in summary")
    func setFavoriteTogglesFlagAndAppearsInSummary() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 100) })

        let document = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Favorites"))
        #expect(try repository.listDocuments(spaceID: "space-1").first?.isFavorite == false)

        try repository.setFavorite(documentID: document.id, spaceID: "space-1", isFavorite: true)
        #expect(try repository.listDocuments(spaceID: "space-1").first?.isFavorite == true)

        try repository.setFavorite(documentID: document.id, spaceID: "space-1", isFavorite: false)
        #expect(try repository.listDocuments(spaceID: "space-1").first?.isFavorite == false)
    }

    @Test("list documents with favorites filter returns only favorite documents")
    func listDocumentsWithFavoritesFilterReturnsOnlyFavorites() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 100) })

        let doc1 = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Doc One"))
        _ = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Doc Two"))

        try repository.setFavorite(documentID: doc1.id, spaceID: "space-1", isFavorite: true)

        let all = try repository.listDocuments(spaceID: "space-1", filter: .all)
        let favorites = try repository.listDocuments(spaceID: "space-1", filter: .favoritesOnly)

        #expect(all.count == 2)
        #expect(favorites.count == 1)
        #expect(favorites.first?.title == "Doc One")
    }

    // MARK: - Reading progress

    @Test("imported document has unstarted reading progress state")
    func importedDocumentHasUnstartedProgressState() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 100) })

        _ = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Unstarted"))
        let summary = try #require(try repository.listDocuments(spaceID: "space-1").first)

        #expect(summary.readingProgressState == .unstarted)
    }

    @Test("update reading progress stores percent and anchor")
    func updateReadingProgressStoresPercentAndAnchor() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 100) })

        let document = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Progress"))
        try repository.updateReadingProgress(
            documentID: document.id,
            spaceID: "space-1",
            percent: 42,
            blockIndex: 2,
            characterOffset: 100,
            structureVersion: 1,
            contentRevision: 1,
            completedAt: nil
        )

        let summary = try #require(try repository.listDocuments(spaceID: "space-1").first)
        #expect(summary.readingProgressState == .reading(percent: 42))
    }

    @Test("update reading progress with completed sets completed state")
    func updateReadingProgressWithCompletedSetsCompletedState() throws {
        let database = try seededDatabase()
        let now = Date(timeIntervalSince1970: 1_000_000)
        let repository = GRDBReadingLibraryRepository(database: database, clock: { now })

        let document = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Completed"))
        try repository.updateReadingProgress(
            documentID: document.id,
            spaceID: "space-1",
            percent: 100,
            blockIndex: 5,
            characterOffset: 0,
            structureVersion: 1,
            contentRevision: 1,
            completedAt: now
        )

        let summary = try #require(try repository.listDocuments(spaceID: "space-1").first)
        if case let .completed(at) = summary.readingProgressState {
            #expect(at.timeIntervalSince1970 == now.timeIntervalSince1970)
        } else {
            #expect(Bool(false), "Expected .completed, got \(summary.readingProgressState)")
        }
    }

    @Test("update reading progress is idempotent (last write wins)")
    func updateReadingProgressIsIdempotent() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 100) })

        let document = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Idempotent"))
        try repository.updateReadingProgress(
            documentID: document.id, spaceID: "space-1",
            percent: 30, blockIndex: 1, characterOffset: 0, structureVersion: 1, contentRevision: 1, completedAt: nil
        )
        try repository.updateReadingProgress(
            documentID: document.id, spaceID: "space-1",
            percent: 70, blockIndex: 3, characterOffset: 50, structureVersion: 1, contentRevision: 1, completedAt: nil
        )

        let summary = try #require(try repository.listDocuments(spaceID: "space-1").first)
        #expect(summary.readingProgressState == .reading(percent: 70))
    }

    @Test("Rereading preserves the first completion date and does not reorder the library")
    func preservesCompletion() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 10) })
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Repeat"))
        let writer = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 50) })
        let first = Date(timeIntervalSince1970: 20)
        for completion in [first, Date(timeIntervalSince1970: 30), nil] {
            try writer.updateReadingProgress(
                documentID: doc.id, spaceID: doc.spaceID, percent: completion == nil ? 10 : 100,
                blockIndex: 0, characterOffset: 0, structureVersion: 1, contentRevision: 1, completedAt: completion
            )
            let summary = try #require(try repository.listDocuments(spaceID: doc.spaceID).first)
            #expect(summary.readingProgressState == .completed(at: first))
            let updated = try database.databaseQueue.read { db in
                try Double.fetchOne(
                    db, sql: "SELECT updated_at FROM reading_documents WHERE id = ?", arguments: [doc.id]
                )
            }
            #expect(updated == 10)
        }
    }

    @Test("Stale versions, invalid locations and deleted documents cannot overwrite progress")
    func guardsProgress() throws {
        let repository = try GRDBReadingLibraryRepository(database: seededDatabase())
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Guarded"))
        func save(
            space: String = "space-1", version: Int = 1, revision: Int = 1, percent: Int = 20, block: Int = 0
        ) throws {
            try repository.updateReadingProgress(
                documentID: doc.id, spaceID: space, percent: percent, blockIndex: block, characterOffset: 0,
                structureVersion: version, contentRevision: revision, completedAt: nil
            )
        }
        #expect(throws: ReadingLibraryRepositoryError.staleReadingPosition) { try save(space: "other") }
        #expect(throws: ReadingLibraryRepositoryError.staleReadingPosition) { try save(version: 2) }
        #expect(throws: ReadingLibraryRepositoryError.staleReadingPosition) { try save(revision: 2) }
        #expect(throws: ReadingLibraryRepositoryError.invalidReadingPosition) { try save(percent: 101) }
        #expect(throws: ReadingLibraryRepositoryError.invalidReadingPosition) { try save(block: -1) }
        try repository.softDeleteDocument(id: doc.id, spaceID: doc.spaceID)
        #expect(throws: ReadingLibraryRepositoryError.staleReadingPosition) { try save() }
        try repository.restoreDocument(id: doc.id, spaceID: doc.spaceID)
        let restored = try #require(try repository.listDocuments(spaceID: doc.spaceID).first)
        #expect(restored.readingProgressState == .unstarted)
    }

    @Test("Editing recomputes the row word count and rejects a previous reader's delayed write")
    func progressAfterEdit() throws {
        let repository = try GRDBReadingLibraryRepository(database: seededDatabase())
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Edited"))
        let edit = try ReadingDocumentUpdateInput(
            original: #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID)),
            title: doc.title, body: "Two words"
        )
        _ = try repository.updateDocument(edit)
        #expect(throws: ReadingLibraryRepositoryError.staleReadingPosition) {
            try repository.updateReadingProgress(
                documentID: doc.id, spaceID: doc.spaceID, percent: 30, blockIndex: 0, characterOffset: 1,
                structureVersion: 1, contentRevision: 1, completedAt: nil
            )
        }
        let summary = try #require(try repository.listDocuments(spaceID: doc.spaceID).first)
        #expect(summary.bodyWordCount == 2)
        #expect(summary.readingProgressState == .unstarted)
    }

    @Test("Content and edit results carry the saved position with its original version")
    func loadPosition() throws {
        let repository = try GRDBReadingLibraryRepository(database: seededDatabase())
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Resume", body: "A👩🏽‍💻B"))
        let initial = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        #expect(initial.readingPosition == nil)
        try repository.updateReadingProgress(
            documentID: doc.id, spaceID: doc.spaceID, percent: 65, blockIndex: 0, characterOffset: 2,
            structureVersion: 1, contentRevision: 1, completedAt: nil
        )
        let loaded = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        let position = try #require(loaded.readingPosition)
        #expect(position.percent == 65)
        let anchor = try #require(position.anchor)
        #expect(anchor.characterOffset == 2)
        #expect(anchor.blockIndex == 0)
        #expect(anchor.contentRevision == 1)
        #expect(anchor.structureVersion == 1)
        #expect(position.completedAt == nil)
        let edited = try repository.updateDocument(ReadingDocumentUpdateInput(
            original: loaded,
            title: doc.title, body: "Updated text"
        ))
        #expect(edited.readingPosition == position)
        #expect(edited.contentRevision != anchor.contentRevision)
        #expect(edited.structureVersion != anchor.structureVersion)
    }

    @Test("Incomplete legacy anchors retain the percentage without inventing a first-block bookmark")
    func incompleteAnchor() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Partial"))
        try database.databaseQueue.write { db in
            try db.execute(sql: """
            UPDATE reading_documents SET reading_progress_percent = 70,
            last_read_content_revision = 1, last_read_structure_version = 1
            """)
        }
        let loaded = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        let position = try #require(loaded.readingPosition)
        #expect(position.percent == 70)
        #expect(position.anchor == nil)
    }

    // MARK: - Word count

    @Test("summary includes word count from body")
    func summaryIncludesWordCountFromBody() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database, clock: { Date(timeIntervalSince1970: 100) })

        let body = "One two three four five"
        _ = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Words", body: body))
        let summary = try #require(try repository.listDocuments(spaceID: "space-1").first)

        #expect(summary.bodyWordCount == 5)
    }
}

// MARK: - Helpers

private extension ReadingInlineDocumentImportInput {
    static func progressSample(
        spaceID: String,
        title: String,
        body: String = "First sentence. Second sentence. Third sentence."
    ) -> ReadingInlineDocumentImportInput {
        ReadingInlineDocumentImportInput(
            spaceID: spaceID,
            title: title,
            body: body,
            sourceFormat: .plainText,
            adapterID: "plain-text.v1",
            adapterVersion: 1,
            targetLanguageCode: "en",
            originalFilename: "\(title).txt",
            originalFileExtension: "txt",
            originalMimeType: "text/plain",
            originalUTI: "public.plain-text",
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
              ('space-1', 'zh-Hans', 'en', 'b1', 'English', 'english', 1, 1, 1, NULL)
            """
        )
    }
    return database
}

extension ReadingProgressAndFavoriteTests {
    @Test("Rename keeps exact resume, sentence IDs and current explanations usable")
    func renameKeepsReadingPosition() async throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Before"))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        let search = GRDBLocalSearchRepository(database: database)
        try await search.ensureSearchIndex(spaceID: doc.spaceID)
        try repository.updateReadingProgress(
            documentID: doc.id, spaceID: doc.spaceID, percent: 62, blockIndex: 0, characterOffset: 8,
            structureVersion: 1, contentRevision: 1, completedAt: nil
        )
        try await database.writer.write { db in
            try db.execute(sql: """
            CREATE TRIGGER keep_sentences BEFORE DELETE ON reading_sentences
            BEGIN SELECT RAISE(ABORT, 'unexpected structure rebuild'); END
            """)
        }
        let updated = try repository.updateDocument(.init(original: original, title: "After", body: original.body))
        #expect(updated.title == "After")
        #expect(updated.contentRevision == original.contentRevision)
        #expect(updated.structureVersion == original.structureVersion)
        #expect(updated.readingPosition?.anchor?.characterOffset == 8)
        for (fresh, old) in [("Af", "Be"), ("After", "Before")] {
            let results = try await search.search(query: fresh, spaceID: doc.spaceID, perGroupLimit: 1)
            #expect(results.groups.first?.hits.first?.objectID == doc.id)
            #expect(try await search.search(query: old, spaceID: doc.spaceID, perGroupLimit: 1).isEmpty)
        }
        let matches = try repository.listDocuments(spaceID: doc.spaceID, search: .init(rawValue: "After"))
        #expect(matches.map(\.id) == [doc.id])
        try repository.updateReadingProgress(
            documentID: doc.id, spaceID: doc.spaceID, percent: 65, blockIndex: 0, characterOffset: 9,
            structureVersion: 1, contentRevision: 1, completedAt: nil
        )
    }

    @Test("Stale drafts cannot undo another window's rename or body edit", arguments: [true, false])
    func competingEdits(rename: Bool) throws {
        let repository = try GRDBReadingLibraryRepository(database: seededDatabase())
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Before"))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        let saved = try repository.updateDocument(.init(
            original: original, title: rename ? "Renamed" : "Before", body: rename ? original.body : "Other body"
        ))
        #expect(throws: ReadingDocumentUpdateError.conflict) {
            try repository.updateDocument(.init(original: original, title: "My edit", body: "My text"))
        }
        #expect(try repository.documentContent(id: doc.id, spaceID: doc.spaceID) == saved)
    }

    @Test("Unchanged saves do not write. Canonically equivalent text with different offsets does rebuild")
    func exactBodyChange() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.progressSample(
            spaceID: "space-1", title: "Original", body: "Café"
        ))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        func changes() throws -> Int? {
            try database.databaseQueue.write { try Int.fetchOne($0, sql: "SELECT total_changes()") }
        }
        let before = try changes()
        let same = try repository.updateDocument(.init(original: original, title: doc.title, body: original.body))
        #expect(same == original)
        #expect(try changes() == before)
        let edited = try repository.updateDocument(.init(original: same, title: doc.title, body: "Cafe\u{301}"))
        #expect(edited.contentRevision == original.contentRevision + 1)
        #expect(edited.structureVersion == original.structureVersion + 1)
        #expect(edited.body.utf16.count == 5)
    }
}

extension ReadingProgressAndFavoriteTests {
    @Test("An editor cannot save a document after its space was deleted")
    func deletedSpaceWhileEditing() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Original"))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        try database.databaseQueue.write { try $0.execute(sql: "UPDATE language_spaces SET deleted_at = 42") }
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try repository.updateDocument(.init(original: original, title: "New title", body: original.body))
        }
    }
}

extension ReadingProgressAndFavoriteTests {
    @Test("A late lifecycle write failure rolls back title, library search and content index changes")
    func renameRollback() async throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.progressSample(spaceID: "space-1", title: "Before"))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        let search = GRDBLocalSearchRepository(database: database)
        try await search.ensureSearchIndex(spaceID: doc.spaceID)
        try await database.writer.write { db in
            try db.execute(sql: """
            CREATE TRIGGER block_lifecycle BEFORE INSERT ON reading_document_lifecycle_events
            BEGIN SELECT RAISE(ABORT, 'unexpected lifecycle write'); END
            """)
        }
        #expect(throws: DatabaseError.self) {
            try repository.updateDocument(.init(original: original, title: "After", body: original.body))
        }
        #expect(try repository.documentContent(id: doc.id, spaceID: doc.spaceID) == original)
        let matches = try repository.listDocuments(spaceID: doc.spaceID, search: .init(rawValue: "Before"))
        #expect(matches.map(\.id) == [doc.id])
        #expect(try await search.search(query: "After", spaceID: doc.spaceID, perGroupLimit: 1).isEmpty)
        #expect(try await !search.search(query: "Before", spaceID: doc.spaceID, perGroupLimit: 1).isEmpty)
    }
}

extension ReadingProgressAndFavoriteTests {
    @Test("Equal version numbers cannot conceal a byte-level change to the stored source")
    func changedWithoutRevision() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.progressSample(
            spaceID: "space-1", title: "Original", body: "Café"
        ))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        try database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE reading_documents SET body = ?", arguments: ["Cafe\u{301}"])
        }
        #expect(throws: ReadingDocumentUpdateError.conflict) {
            try repository.updateDocument(.init(original: original, title: "Renamed", body: original.body))
        }
    }
}
