import LangoTraceAI
import LangoTraceCore
import Testing

@Suite("Prompt preset runtime")
struct PromptPresetRuntimeTests {
    @Test("generation runtime resolves the registered built-in preset")
    func generationRuntimeResolvesBuiltIn() throws {
        let prompt = try PromptPresetRuntime.generationPrompt(
            id: LearningMaterialPromptRegistry.generationPromptID,
            input: sampleGenerationInput(sourceText: "今天下雨。"),
            lengthBucket: .short
        )

        #expect(prompt.id == LearningMaterialPromptRegistry.generationPromptID)
        #expect(prompt.user.contains("今天下雨。"))
    }

    @Test("generation runtime resolves the simple beginner preset")
    func generationRuntimeResolvesSimpleBeginnerPreset() throws {
        let prompt = try PromptPresetRuntime.generationPrompt(
            id: LearningMaterialPromptRegistry.simpleGenerationPromptID,
            input: sampleGenerationInput(sourceText: "今天下雨。"),
            lengthBucket: .short
        )

        #expect(prompt.id == LearningMaterialPromptRegistry.simpleGenerationPromptID)
        #expect(prompt.system.localizedCaseInsensitiveContains("shorter sentences"))
        #expect(prompt.user.contains("今天下雨。"))
    }

    @Test("runtime rejects a preset registered for another task")
    func runtimeRejectsMismatchedTask() {
        #expect(throws: PromptPresetRuntimeError.invalidSelection) {
            try PromptPresetRuntime.analysisPrompt(
                id: LearningMaterialPromptRegistry.generationPromptID,
                input: LearningMaterialAnalysisInput(
                    materialID: "material-1",
                    learningText: "I went home.",
                    nativeLanguageCode: "zh-Hans",
                    targetLanguageCode: "en",
                    proficiencyLevelCode: "b1"
                ),
                lengthBucket: .short
            )
        }
    }
}
