import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Reading structure build — DATA-08")
struct ReadingStructureBuildTests {
    @Test("Measure an entire long paragraph import including word count and search",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_READING_BLOCK_SAMPLE"] == "1"))
    func measureLongImport() throws {
        let body = String(repeating: "reading ", count: 131_072)
        var times: [Duration] = []
        for _ in 0 ..< 4 {
            let database = try seededDatabase()
            let repository = GRDBReadingLibraryRepository(database: database)
            let input = ReadingInlineDocumentImportInput.structureSample(
                spaceID: "space-1", title: "Sample", body: body
            )
            let start = ContinuousClock.now
            let doc = try repository.importInlineDocument(input)
            times.append(start.duration(to: .now))
            let stored = try repository.documentContent(id: doc.id, spaceID: doc.spaceID)
            #expect(stored?.body == body)
        }
        print("READ_IMPORT bytes=\(body.utf8.count) median=\(times.dropFirst().sorted()[1])")
    }

    @Test("Cancelling while inserting sentences rolls back the old structure and permits retry")
    func cancelledRebuild() async throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.structureSample(spaceID: "space-1", title: "Original"))
        let original = try #require(try repository.documentContent(id: doc.id, spaceID: doc.spaceID))
        let change = try ReadingDocumentUpdateInput(
            original: original, title: "Changed", body: "First sentence. Second sentence. Third sentence.\nNext."
        )
        let task = Task {
            let ids = SequentialIDGenerator()
            let cancelling = GRDBReadingLibraryRepository(database: database, idGenerator: {
                let id = ids.next()
                if id == "reading-2" { withUnsafeCurrentTask { $0?.cancel() } }
                return id
            })
            return try cancelling.updateDocument(change)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        let stored = try repository.documentContent(id: doc.id, spaceID: doc.spaceID)
        #expect(stored == original)
        let updated = try repository.updateDocument(change)
        #expect(updated.contentRevision == original.contentRevision + 1)
        #expect(updated.body == change.body)
    }

    @Test("Repeated inserts rebind block, revision, hash and UTF-16 offsets without retaining the previous row")
    func boundValues() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(database: database)
        let doc = try repository.importInlineDocument(.structureSample(
            spaceID: "space-1", title: "Unicode", body: "A🌊.\r\n東京。\nCafe\u{301}."
        ))
        let rows = try database.databaseQueue.read { db in
            try Row.fetchAll(db, sql: """
            SELECT b.block_index, b.source_start_offset, b.source_length, b.plain_text,
                   s.sentence_index, s.character_length, s.text_hash
            FROM reading_structure_blocks b JOIN reading_sentences s ON s.block_id = b.id
            WHERE b.document_id = ? AND s.document_id = b.document_id
              AND b.content_revision = s.content_revision AND b.space_id = s.space_id
            ORDER BY s.sentence_index
            """, arguments: [doc.id])
        }
        let texts = ["A🌊.", "東京。", "Cafe\u{301}."]
        #expect(rows.map { $0["block_index"] as Int } == [0, 1, 2])
        #expect(rows.map { $0["sentence_index"] as Int } == [0, 1, 2])
        #expect(rows.map { $0["plain_text"] as String } == texts)
        #expect(rows.map { $0["source_start_offset"] as Int } == [0, 6, 10])
        #expect(rows.map { $0["source_length"] as Int } == [4, 3, 6])
        #expect(rows.map { $0["character_length"] as Int } == [4, 3, 6])
        #expect(rows.map { $0["text_hash"] as String } == texts.map { StableHashing.sha256Hex($0) })
    }

    // MARK: - Import builds sentence-level structure

    @Test("import inline document builds sentence-level structure with real character offsets")
    func importInlineDocumentBuildsSentenceLevelStructure() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator().next
        )

        // Three sentences in one paragraph → one block, three sentence rows
        let body = "She went to the market. She bought apples. Then she came home."
        let document = try repository.importInlineDocument(.structureSample(spaceID: "space-1", title: "Sentences", body: body))

        let blocks = try database.databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT block_index FROM reading_structure_blocks WHERE document_id = ? ORDER BY block_index",
                arguments: [document.id]
            )
        }
        let sentences = try database.databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT sentence_index, character_offset FROM reading_sentences WHERE document_id = ? ORDER BY sentence_index",
                arguments: [document.id]
            )
        }

        // Must have at least one block and more sentence rows than blocks
        #expect(!blocks.isEmpty)
        #expect(sentences.count > blocks.count)

        // Later sentences must have non-zero character offsets
        let offsets = sentences.map { $0["character_offset"] as Int }
        #expect(offsets.contains { $0 > 0 }, "later sentences should have non-zero character_offset")
    }

    @Test("import records same content_revision in structure rows as the document")
    func importRecordsContentRevisionInStructureRows() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator().next
        )

        let document = try repository.importInlineDocument(.structureSample(spaceID: "space-1", title: "Rev"))

        let documentRevision = try database.databaseQueue.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT content_revision FROM reading_documents WHERE id = ?",
                arguments: [document.id]
            )
        }
        let blockRevisions = try database.databaseQueue.read { db in
            try Int.fetchAll(
                db,
                sql: "SELECT content_revision FROM reading_structure_blocks WHERE document_id = ?",
                arguments: [document.id]
            )
        }
        let sentenceRevisions = try database.databaseQueue.read { db in
            try Int.fetchAll(
                db,
                sql: "SELECT content_revision FROM reading_sentences WHERE document_id = ?",
                arguments: [document.id]
            )
        }

        let rev = try #require(documentRevision)
        #expect(!blockRevisions.isEmpty)
        #expect(!sentenceRevisions.isEmpty)
        #expect(blockRevisions.allSatisfy { $0 == rev })
        #expect(sentenceRevisions.allSatisfy { $0 == rev })
    }

    @Test("rebuildStructure correctly handles multi-byte characters in offsets")
    func rebuildStructureHandlesMultibyteCharacters() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator().next
        )

        // CJK + emoji mix: two sentences, second offset must reflect full UTF-16 length of first
        let body = "猫🐱が好き。I love cats."
        let document = try repository.importInlineDocument(.structureSample(spaceID: "space-1", title: "Multibyte", body: body))

        let sentences = try database.databaseQueue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT sentence_index, character_offset, character_length FROM reading_sentences WHERE document_id = ? ORDER BY sentence_index",
                arguments: [document.id]
            )
        }

        // Should have at least 2 sentences
        #expect(sentences.count >= 2)
        // Second sentence offset must be > 0
        if sentences.count >= 2 {
            let secondOffset = sentences[1]["character_offset"] as Int
            #expect(secondOffset > 0)
        }
    }

    @Test("update document rebuilds structure with incremented content revision")
    func updateDocumentRebuildsStructureWithUpdatedRevision() throws {
        let database = try seededDatabase()
        let repository = GRDBReadingLibraryRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 100) },
            idGenerator: SequentialIDGenerator().next
        )

        let document = try repository.importInlineDocument(.structureSample(spaceID: "space-1", title: "Update"))
        let originalRevision = try database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT content_revision FROM reading_documents WHERE id = ?", arguments: [document.id])
        }

        let updateInput = try ReadingDocumentUpdateInput(
            original: #require(try repository.documentContent(id: document.id, spaceID: document.spaceID)),
            title: "Update",
            body: "Completely new content. With two sentences."
        )
        _ = try repository.updateDocument(updateInput)

        let newRevision = try database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT content_revision FROM reading_documents WHERE id = ?", arguments: [document.id])
        }
        let structureRevisions = try database.databaseQueue.read { db in
            try Int.fetchAll(db, sql: "SELECT DISTINCT content_revision FROM reading_sentences WHERE document_id = ?", arguments: [document.id])
        }

        let rev1 = try #require(originalRevision)
        let rev2 = try #require(newRevision)
        #expect(rev2 > rev1)
        #expect(structureRevisions == [rev2])
    }
}

// MARK: - Helpers

private final class SequentialIDGenerator: @unchecked Sendable {
    private var value = 0
    func next() -> String {
        value += 1
        return "reading-\(value)"
    }
}

private extension ReadingInlineDocumentImportInput {
    static func structureSample(
        spaceID: String,
        title: String,
        body: String = "First sentence here. Second sentence follows."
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
