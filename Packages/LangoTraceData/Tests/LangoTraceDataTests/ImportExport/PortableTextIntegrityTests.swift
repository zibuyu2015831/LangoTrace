import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Portable text integrity")
struct PortableTextIntegrityTests {
    enum Field: CaseIterable, Sendable {
        case entryTitle, entryBody, scene, reference, text, note, target, native, readingTitle, readingBody
    }

    private let invalid = "before\0after"
    private let valid = "語迹 👩🏽‍💻\r\nCafe\u{301}\t\\0"

    @Test("Correct checksums cannot authorize a partial text import", arguments: Field.allCases)
    func rejectsTruncation(_ field: Field) async throws {
        let fixture = LocalExportServiceTests()
        let source = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: source)
        _ = try GRDBReadingLibraryRepository(database: source).importInlineDocument(reading(body: valid))
        var package = try await GRDBLocalExportService(database: source).exportPackage(spaceID: "space-1")
        switch field {
        case .entryTitle: package.entries[0].title = invalid
        case .entryBody: package.entries[0].body = invalid
        case .scene: package.entries[0].scene = invalid
        case .reference: package.memories[0].entryID = "e1\0other"
        case .text: package.memories[0].text = invalid
        case .note: package.memories[0].note = invalid
        case .target: package.memories[0].exampleTarget = invalid
        case .native: package.memories[0].exampleNative = invalid
        case .readingTitle: package.readingDocuments[0].title = invalid
        case .readingBody: package.readingDocuments[0].body = invalid
        }
        package.manifest.payloadChecksum = LangoTraceExportFormat.payloadChecksum(
            entries: package.entries, memories: package.memories, readingDocuments: package.readingDocuments
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let bytes = try encoder.encode(package)
        let destination = try fixture.makeDatabase()
        let service = GRDBLocalExportService(database: destination)
        let malformed = ImportError(reason: .malformed)
        #expect(throws: malformed) { try service.preview(packageData: bytes) }
        await #expect(throws: malformed) {
            try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
        }
        await #expect(throws: malformed) { try await service.importPackage(packageData: bytes) }
        let exported = try await service.exportPackage(spaceID: "space-1")
        #expect(exported.entries.isEmpty && exported.memories.isEmpty && exported.readingDocuments.isEmpty)
    }

    @Test("New or edited local entries and deposits cannot silently lose their suffix")
    func entryWrites() async throws {
        let db = try LocalExportServiceTests().makeDatabase()
        let repo = GRDBLearningContentRepository(database: db)
        var draft = NewLearningEntryDraft(title: "title", body: valid, source: .typedText, scene: "daily")
        let original = try repo.createEntry(draft, in: "space-1")
        draft.body = invalid
        #expect(throws: StorageTextError.embeddedNUL) { try repo.createEntry(draft, in: "space-1") }
        #expect(throws: StorageTextError.embeddedNUL) {
            try repo.updateEntryBody(entryID: original.id, spaceID: original.spaceID, body: invalid)
        }
        #expect(throws: EntrySceneEditError.invalid) { try repo.updateEntryScene(original, to: invalid) }
        let entries = try repo.entries(for: "space-1")
        #expect(entries.count == 1)
        let saved = try #require(try repo.entry(id: original.id))
        #expect(saved.body.utf8.elementsEqual(valid.utf8))
        #expect(saved.scene == original.scene)
        let memory = GRDBMemoryItemRepository(database: db)
        let input = MemoryDepositInput(
            spaceID: "space-1", entryID: original.id, sourceCandidateID: "candidate", kind: .wordPhrase,
            text: valid, note: invalid, exampleTarget: "example", exampleNative: "例", difficulty: .easy
        )
        await #expect(throws: StorageTextError.embeddedNUL) { try await memory.deposit(input) }
        #expect(try await memory.listMemoryItems(spaceID: "space-1").isEmpty)
    }

    @Test("A failed reading write cannot diverge from the stored text or advance its revision")
    func readingWrites() throws {
        let database = try LocalExportServiceTests().makeDatabase()
        let repo = GRDBReadingLibraryRepository(database: database)
        #expect(throws: StorageTextError.embeddedNUL) { try repo.importInlineDocument(reading(body: invalid)) }
        let document = try repo.importInlineDocument(reading(body: valid))
        let original = try #require(try repo.documentContent(id: document.id, spaceID: document.spaceID))
        #expect(original.body.utf8.elementsEqual(valid.utf8))
        let change = try ReadingDocumentUpdateInput(original: original, title: "Edited", body: invalid)
        #expect(throws: StorageTextError.embeddedNUL) { try repo.updateDocument(change) }
        #expect(try repo.documentContent(id: document.id, spaceID: document.spaceID) == original)
    }

    @Test("Literal backslash-zero, CRLF, combined accents and emoji survive all transfer modes",
          arguments: [PortableTransferMode.sameSpace, .deviceMigration, .migrationWithReviews])
    func validTransfer(mode: PortableTransferMode) async throws {
        let fixture = LocalExportServiceTests()
        let source = try fixture.makeDatabase()
        let entry = try GRDBLearningContentRepository(database: source).createEntry(
            NewLearningEntryDraft(title: "entry", body: valid, source: .typedText, scene: "daily"),
            in: "space-1"
        )
        _ = try await GRDBMemoryItemRepository(database: source).deposit(MemoryDepositInput(
            spaceID: "space-1", entryID: entry.id, sourceCandidateID: "candidate", kind: .wordPhrase,
            text: valid, note: valid, exampleTarget: valid, exampleNative: valid, difficulty: .easy
        ))
        _ = try GRDBReadingLibraryRepository(database: source).importInlineDocument(reading(body: valid))
        let sink = ChunkCollector()
        _ = try await GRDBLocalExportService(database: source).writeExportPackage(
            spaceID: "space-1", mode: mode, chunkSize: 13
        ) { sink.append($0) }
        let space = mode.isMigration ? "target" : "space-1"
        let destination = try GRDBLocalExportService(database: fixture.makeDatabase(space: space))
        let plan = try await destination.prepareImport(
            packageData: sink.values().reduce(Data(), +), expectedSpaceID: space, mode: mode
        )
        let result = try await plan.confirm()
        #expect(result.importedEntries == 1 && result.importedMemories == 1 && result.importedReadingDocuments == 1)
        let restored = try await destination.exportPackage(spaceID: space)
        let card = try #require(restored.memories.first)
        let story = try #require(restored.readingDocuments.first)
        let journal = try #require(restored.entries.first)
        for text in [journal.body, card.text, card.note, card.exampleTarget, card.exampleNative, story.body] {
            #expect(text.utf8.elementsEqual(valid.utf8))
        }
    }

    @Test("A malformed identifier cannot delete the object with its prefix")
    func rejectDeletionAliases() async throws {
        let fixture = LocalExportServiceTests()
        let database = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: database)
        let entries = GRDBLearningContentRepository(database: database)
        let memory = GRDBMemoryItemRepository(database: database)
        let library = GRDBReadingLibraryRepository(database: database)
        let spaces = GRDBLanguageSpaceRepository(database: database)
        let doc = try library.importInlineDocument(reading(body: valid))
        let card = try #require(try await memory.listMemoryItems(spaceID: "space-1").first)
        let service = GRDBLocalExportService(database: database)
        let original = try await service.exportPackage(spaceID: "space-1")
        let suffix = "\0other"
        #expect(throws: StorageTextError.embeddedNUL) { try entries.deleteEntry(id: "e1" + suffix) }
        await #expect(throws: StorageTextError.embeddedNUL) { try await memory.softDelete(id: card.id + suffix) }
        #expect(throws: ReadingLibraryRepositoryError.documentNotFound) {
            try library.softDeleteDocument(id: doc.id + suffix, spaceID: doc.spaceID)
        }
        #expect(throws: LanguageSpaceError.notFound) { try spaces.deleteLanguageSpace(id: doc.spaceID + suffix) }
        #expect(try await service.exportPackage(spaceID: "space-1") == original)
    }

    private func reading(body: String) -> ReadingInlineDocumentImportInput {
        ReadingInlineDocumentImportInput(
            spaceID: "space-1", title: "Story", body: body, sourceFormat: .markdown,
            adapterID: "markdown", adapterVersion: 1, targetLanguageCode: "en",
            originalFilename: nil, originalFileExtension: nil, originalMimeType: nil,
            originalUTI: nil, originalByteSize: nil
        )
    }
}
