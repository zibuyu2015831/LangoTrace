import Foundation
import LangoTraceCore

/// Resolves a catalog entry to an existing feature registry without duplicating
/// prompt text. Only registered built-ins can execute in this first runtime slice.
public enum PromptPresetRuntime {
    public static func generationPrompt(
        id: String,
        input: LearningMaterialGenerationInput,
        lengthBucket: LearningMaterialEstimatedTokenBucket
    ) throws -> LearningMaterialRenderedPrompt {
        guard let style = LearningMaterialGenerationStyle(rawValue: id) else {
            throw PromptPresetRuntimeError.invalidSelection
        }
        return LearningMaterialPromptRegistry.generatePrompt(
            style: style,
            input: input,
            lengthBucket: lengthBucket
        )
    }

    public static func analysisPrompt(
        id: String,
        input: LearningMaterialAnalysisInput,
        lengthBucket: LearningMaterialEstimatedTokenBucket
    ) throws -> LearningMaterialRenderedPrompt {
        try validate(id: id, expectedTask: .learningMaterialAnalysis)
        return LearningMaterialPromptRegistry.analyzePrompt(input: input, lengthBucket: lengthBucket)
    }

    private static func validate(id: String, expectedTask: PromptPresetTask) throws {
        guard let descriptor = PromptPresetCatalog.descriptor(id: id),
              descriptor.source == .builtIn,
              descriptor.task == expectedTask
        else {
            throw PromptPresetRuntimeError.invalidSelection
        }
    }
}

public enum PromptPresetRuntimeError: Error, Equatable, Sendable {
    case invalidSelection
}
