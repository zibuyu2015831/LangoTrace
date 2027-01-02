import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Learning material storage integrity")
struct LearningStorageIntegrityTests {
    private let database: AppDatabase
    private let repository: GRDBLearningContentRepository
    private let entry: LearningEntry
    private let result: LearningMaterialGenerationResult
    private let original: LearningMaterial

    init() throws {
        let db = try AppDatabase.inMemory()
        database = db
        let space = try GRDBLanguageSpaceRepository(database: db).createLanguageSpace(
            input: .init(nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .a2, displayName: "English")
        )
        let content = GRDBLearningContentRepository(database: db)
        repository = content
        let source = try content.createEntry(
            .init(title: "Title", body: "Original", source: .typedText, scene: ""), in: space.id
        )
        entry = source
        var generated = sampleGenerationResult(entryID: source.id, spaceID: space.id)
        generated.revisionSummary = [
            LearningRevision(
                id: "note-1", originalText: "go", revisedText: "went", reasonNative: "过去式",
                category: .grammar, position: 0
            ),
        ]
        result = generated
        original = try content.saveGeneratedMaterial(generated, for: source.id)
    }

    @Test("Reanalysis leaves the original revision rows untouched")
    func stableRevisionNotes() throws {
        let replacement = LearningMaterialAnalysisResult(materialID: original.id, analysis: result.analysis)
        let first = try repository.replaceAnalysis(replacement, materialID: original.id)
        #expect(first.revisionSummary == original.revisionSummary)
        try database.databaseQueue.write { db in
            for operation in ["INSERT", "DELETE", "UPDATE"] {
                try db.execute(sql: """
                CREATE TRIGGER forbid_revision_\(operation) BEFORE \(operation) ON learning_material_revision_notes
                BEGIN SELECT RAISE(ABORT, 'revision rewritten'); END
                """)
            }
        }
        for _ in 0 ..< 3 {
            let next = try repository.replaceAnalysis(replacement, materialID: original.id)
            #expect(next.revisionSummary == original.revisionSummary)
            #expect(next.analysis.memoryCandidates.first?.id != original.analysis.memoryCandidates.first?.id)
        }
    }

    @Test("Invalid generated values cannot replace the previous material")
    func rejectTruncatedGeneration() throws {
        let corruptions: [(inout LearningMaterialGenerationResult) -> Void] = [
            { $0.learningText += "\0suffix" },
            { $0.metadata.modelName += "\0suffix" },
            { $0.revisionSummary[0].reasonNative += "\0suffix" },
            { $0.revisionSummary[0].id += "\0suffix" },
            { $0.analysis.sentences[0].targetSentence += "\0suffix" },
            { $0.analysis.sentences[0].grammarNotes.append("note\0suffix") },
            { $0.analysis.memoryCandidates[0].exampleNative += "\0suffix" },
            { $0.analysis.practiceCandidates[0].answerText += "\0suffix" },
            { $0.analysis.practiceCandidates[0].sentenceID = "sentence-1\0suffix" },
        ]
        for corrupt in corruptions {
            var invalid = result
            corrupt(&invalid)
            #expect(throws: StorageTextError.embeddedNUL) {
                try repository.saveGeneratedMaterial(invalid, for: entry.id)
            }
        }
        #expect(try repository.currentMaterial(for: entry.id) == original)
        let count = try database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM learning_materials")
        }
        #expect(count == 1)
    }

    @Test("Bad edits and reanalysis preserve text, hash, candidate IDs and revisions")
    func invalidReplacements() throws {
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.updateLearningText(materialID: original.id, learningText: "partial\0tail")
        }
        var changed = result.analysis
        changed.memoryCandidates[0].text = "prefix\0tail"
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.replaceAnalysis(
                .init(materialID: original.id, analysis: changed), materialID: original.id
            )
        }
        #expect(try repository.currentMaterial(for: entry.id) == original)
        let text = "Cafe\u{301} 🌱\\0\r\nLine 2"
        let edited = try repository.updateLearningText(materialID: original.id, learningText: text)
        #expect(edited.learningText.utf8.elementsEqual(text.utf8))
    }

    @Test("Invalid identifiers do not match a prefix or create a truncated object")
    func invalidIdentifiers() throws {
        let event = LearningMaterialOperationSummary.started(
            operationID: .init(rawValue: "operation"), entryID: entry.id, kind: .generate,
            bucket: .short, createdAt: Date()
        )
        try repository.recordOperation(event)
        #expect(try repository.currentMaterial(for: entry.id + "\0tail") == nil)
        #expect(try repository.sentenceAnalysis(materialID: original.id + "\0tail", sentenceIndex: 0) == nil)
        #expect(try repository.operations(for: entry.id + "\0tail").isEmpty)
        #expect(try repository.practiceItems(for: entry.id + "\0tail").isEmpty)
        let invalid = GRDBLearningContentRepository(database: database, idGenerator: { "generated\0suffix" })
        #expect(throws: StorageTextError.embeddedNUL) {
            try invalid.createEntry(.init(title: "", body: "test", source: .typedText, scene: ""), in: entry.spaceID)
        }
        #expect(throws: StorageTextError.embeddedNUL) {
            try invalid.saveGeneratedMaterial(result, for: entry.id)
        }
        #expect(throws: StorageTextError.embeddedNUL) { try invalid.recordOperation(event) }
        #expect(throws: StorageTextError.embeddedNUL) {
            try invalid.replaceAnalysis(
                .init(materialID: original.id, analysis: result.analysis), materialID: original.id
            )
        }
        #expect(try repository.entries(for: entry.spaceID).count == 1)
        #expect(try repository.currentMaterial(for: entry.id) == original)
    }
}

extension LearningStorageIntegrityTests {
    @Test("A candidate cannot reference another material through a composite ID collision", arguments: [true, false])
    func foreignSentenceReference(useMemory: Bool) throws {
        let other = GRDBLearningContentRepository(database: database, idGenerator: { "material-part" })
        let previous = try other.saveGeneratedMaterial(result, for: entry.id)
        #expect(previous.analysis.sentences.first?.id == "material-part-sentence-1")
        let next = GRDBLearningContentRepository(database: database, idGenerator: { "material" })
        var changed = result
        if useMemory {
            changed.analysis.memoryCandidates[0].sentenceID = "part-sentence-1"
        } else {
            changed.analysis.practiceCandidates[0].sentenceID = "part-sentence-1"
        }
        #expect(throws: LearningContentRepositoryError.invalidSentenceReference) {
            try next.saveGeneratedMaterial(changed, for: entry.id)
        }
        #expect(try repository.currentMaterial(for: entry.id) == previous)
    }
}
