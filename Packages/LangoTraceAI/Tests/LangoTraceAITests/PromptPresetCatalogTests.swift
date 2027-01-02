@testable import LangoTraceAI
import Testing

@Suite("Prompt preset catalog")
struct PromptPresetCatalogTests {
    @Test("catalog has unique stable built-in identifiers")
    func uniqueStableIdentifiers() {
        let presets = PromptPresetCatalog.builtIns
        #expect(!presets.isEmpty)
        #expect(Set(presets.map(\.id)).count == presets.count)
        #expect(presets.allSatisfy { $0.source == .builtIn })
        #expect(presets.allSatisfy { $0.id.hasPrefix("builtin.") })
    }

    @Test("every catalog item can be found by identifier")
    func lookupByIdentifier() {
        for preset in PromptPresetCatalog.builtIns {
            #expect(PromptPresetCatalog.descriptor(id: preset.id) == preset)
        }
        #expect(PromptPresetCatalog.descriptor(id: "custom.unknown") == nil)
    }

    @Test("task filtering returns only matching presets")
    func taskFiltering() {
        let learningMaterial = PromptPresetCatalog.builtIns(for: .learningMaterialGeneration)
        #expect(learningMaterial.map(\.id) == [
            LearningMaterialPromptRegistry.generationPromptID,
            LearningMaterialPromptRegistry.simpleGenerationPromptID,
            "builtin.learning_material.generate_spoken.v1",
            "builtin.learning_material.generate_formal.v1",
        ])
        #expect(PromptPresetCatalog.builtIns(for: .photoWritingAssist).map(\.id) == [
            PhotoWritingAssistPromptRegistry.promptID,
        ])
    }

    @Test("catalog versions stay coupled to existing registries")
    func versionsStayCoupled() throws {
        let generation = try #require(
            PromptPresetCatalog.descriptor(id: LearningMaterialPromptRegistry.generationPromptID)
        )
        #expect(generation.version == LearningMaterialPromptRegistry.promptVersion)
        #expect(generation.schemaVersion == LearningMaterialPromptRegistry.schemaVersion)

        let reading = try #require(
            PromptPresetCatalog.descriptor(id: ReadingSelectionExplanationPromptRegistry.promptID)
        )
        #expect(reading.version == ReadingSelectionExplanationPromptRegistry.promptVersion)
        #expect(reading.schemaVersion == ReadingSelectionExplanationPromptRegistry.schemaVersion)

        let review = try #require(
            PromptPresetCatalog.descriptor(id: PracticeBacktranslationReviewPromptRegistry.promptID)
        )
        #expect(review.version == PracticeBacktranslationReviewPromptRegistry.promptVersion)
        #expect(review.schemaVersion == PracticeBacktranslationReviewPromptRegistry.schemaVersion)
    }

    @Test("privacy metadata records attachment and learner-memory capability")
    func privacyMetadata() throws {
        let photo = try #require(PromptPresetCatalog.descriptor(id: PhotoWritingAssistPromptRegistry.promptID))
        #expect(photo.allowsAttachmentSummary)
        #expect(!photo.allowsLearnerMemory)

        let companion = try #require(PromptPresetCatalog.descriptor(id: CompanionPromptRegistry.systemPromptID))
        #expect(companion.allowsLearnerMemory)
        #expect(!companion.allowsAttachmentSummary)

        let extraction = try #require(PromptPresetCatalog.descriptor(id: CompanionExtractionPromptRegistry.promptID))
        #expect(!extraction.allowsLearnerMemory)
        #expect(!extraction.allowsAttachmentSummary)
    }
}
