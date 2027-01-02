import Foundation
import LangoTraceCore

/// The repository also receives locally constructed results. Validate the
/// original values before composing IDs, encoding arrays or hashing the text.
extension StorageText {
    static func validateGeneration(_ result: LearningMaterialGenerationResult) throws {
        let metadata = result.metadata
        try requireBindable(
            result.learningText, metadata.promptID, metadata.promptVersion, metadata.providerProfileID,
            metadata.providerEndpointID, metadata.providerPresetID, metadata.modelName
        )
        for note in result.revisionSummary {
            try requireBindable(note.id, note.originalText, note.revisedText, note.reasonNative)
        }
        try validateAnalysis(result.analysis)
    }

    static func validateAnalysis(_ analysis: LearningMaterialAnalysis) throws {
        // SQLite compares IDs byte for byte. A foreign key alone does not prove
        // that the referenced sentence belongs to this analysis.
        var sentenceIDs = Set<Data>()
        for sentence in analysis.sentences {
            try requireBindable(
                sentence.id, sentence.nativeSentence, sentence.targetSentence,
                sentence.literalTranslation, sentence.naturalTranslation
            )
            sentenceIDs.insert(Data(sentence.id.utf8))
            guard sentence.grammarNotes.allSatisfy(isBindable), sentence.keyPoints.allSatisfy(isBindable) else {
                throw StorageTextError.embeddedNUL
            }
        }
        func checkReference(_ id: String?) throws {
            if let id, !sentenceIDs.contains(Data(id.utf8)) {
                throw LearningContentRepositoryError.invalidSentenceReference
            }
        }
        for memory in analysis.memoryCandidates {
            try requireBindable(
                memory.id, memory.sentenceID, memory.text, memory.explanationNative,
                memory.exampleTarget, memory.exampleNative
            )
            try checkReference(memory.sentenceID)
        }
        for practice in analysis.practiceCandidates {
            try requireBindable(
                practice.id, practice.sentenceID, practice.title, practice.promptText, practice.answerText
            )
            try checkReference(practice.sentenceID)
        }
    }
}
