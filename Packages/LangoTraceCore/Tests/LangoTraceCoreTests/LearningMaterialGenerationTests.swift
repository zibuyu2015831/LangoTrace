import Foundation
import LangoTraceCore
import Testing

@Test("Learning material enum raw values match prompt and database contract")
func learningMaterialEnumRawValuesMatchContract() {
    #expect(LearningMaterialInputKind.nativeRecord.rawValue == "nativeRecord")
    #expect(LearningMaterialInputKind.targetWriting.rawValue == "targetWriting")
    #expect(LearningMaterialInputKind.mixed.rawValue == "mixed")
    #expect(LearningMaterialInputKind.uncertain.rawValue == "uncertain")

    #expect(LearningMaterialPromptMode.automaticLearningMaterial.rawValue == "automaticLearningMaterial")
    #expect(LearningMaterialPromptMode.analyzeCurrentLearningText.rawValue == "analyzeCurrentLearningText")

    #expect(LearningMaterialAnalysisStatus.fresh.rawValue == "fresh")
    #expect(LearningMaterialAnalysisStatus.stale.rawValue == "stale")
    #expect(LearningMaterialAnalysisStatus.missing.rawValue == "missing")
    #expect(LearningMaterialAnalysisStatus.failed.rawValue == "failed")
}

@Test("Learning material failure categories cover recoverable provider and persistence outcomes")
func learningMaterialFailureCategoriesCoverContract() {
    let categories = Set(LearningMaterialGenerationFailureCategory.allCases.map(\.rawValue))

    #expect(categories == [
        "providerNotConfigured",
        "credentialMissing",
        "authenticationFailed",
        "networkUnavailable",
        "timeout",
        "rateLimited",
        "providerRejected",
        "unsupportedProvider",
        "unsupportedModel",
        "contentEmpty",
        "contentTooLong",
        "operationInProgress",
        "invalidStructuredResponse",
        "invalidPromptPreset",
        "cancelled",
        "persistenceFailed",
        "unknown",
    ])
}

@Test("Learning material length estimator buckets CJK latin and mixed input")
func learningMaterialLengthEstimatorBucketsInput() {
    #expect(LearningMaterialLengthEstimator.bucket(for: "今天下班后去买咖啡。") == .short)
    #expect(LearningMaterialLengthEstimator.bucket(for: String(repeating: "hello ", count: 700)) == .medium)
    #expect(LearningMaterialLengthEstimator.bucket(for: String(repeating: "语", count: 3001)) == .tooLong)
    #expect(LearningMaterialLengthEstimator.estimateTokens(for: "hello 语迹!") == 4)
}

@Test("Learning material length estimator counts kana and hangul per character like Han text")
func learningMaterialLengthEstimatorCountsKanaAndHangulPerCharacter() {
    #expect(LearningMaterialLengthEstimator.estimateTokens(for: "こんにちはせかい") == 8)
    #expect(LearningMaterialLengthEstimator.estimateTokens(for: "カタカナデス") == 6)
    #expect(LearningMaterialLengthEstimator.estimateTokens(for: "ｶﾀｶﾅ") == 4)
    #expect(LearningMaterialLengthEstimator.estimateTokens(for: "안녕하세요") == 5)
    #expect(
        LearningMaterialLengthEstimator.estimateTokens(for: "안녕하세요")
            == LearningMaterialLengthEstimator.estimateTokens(for: "你好你好你")
    )
    #expect(
        LearningMaterialLengthEstimator.estimateTokens(for: "こんにちはせかい")
            == LearningMaterialLengthEstimator.estimateTokens(for: String(repeating: "语", count: 8))
    )
}

@Test("learning material inputs carry an optional prompt preset id")
func learningMaterialInputsCarryOptionalPromptPresetID() {
    let generation = LearningMaterialGenerationInput(
        entryID: "entry-1",
        spaceID: "space-1",
        sourceText: "今天下雨。",
        entrySource: .typedText,
        nativeLanguageCode: "zh-Hans",
        targetLanguageCode: "en",
        proficiencyLevelCode: "b1",
        promptMode: .automaticLearningMaterial,
        promptPresetID: "builtin.learning_material.generate.v1"
    )
    let analysis = LearningMaterialAnalysisInput(
        materialID: "material-1",
        learningText: "It is raining today.",
        nativeLanguageCode: "zh-Hans",
        targetLanguageCode: "en",
        proficiencyLevelCode: "b1",
        promptPresetID: "builtin.learning_material.analyze_current_text.v1"
    )

    #expect(generation.promptPresetID == "builtin.learning_material.generate.v1")
    #expect(analysis.promptPresetID == "builtin.learning_material.analyze_current_text.v1")
}

@Test("Learning material generation state prevents duplicate operations for same entry")
func learningMaterialGenerationStatePreventsDuplicateOperations() {
    let operationID = DiagnosticOperationID(rawValue: "op-generate")
    let state = LearningMaterialGenerationState.generating(operationID: operationID)

    #expect(state.isRunning)
    #expect(!state.canStartGeneration)
    #expect(state.operationID == operationID)
}

@Test("Learning material generation state represents stale editing and analysis")
func learningMaterialGenerationStateRepresentsEditingAndAnalysis() {
    let editing = LearningMaterialGenerationState.editing(materialID: "material-1", analysisIsStale: true)
    let analyzing = LearningMaterialGenerationState.analyzing(
        materialID: "material-1",
        operationID: DiagnosticOperationID(rawValue: "op-analyze")
    )

    #expect(editing.analysisIsStale)
    #expect(!editing.isRunning)
    #expect(analyzing.isRunning)
    #expect(analyzing.materialID == "material-1")
}

@Test("Learning material failure state can preserve editable material retry context")
func learningMaterialFailureStatePreservesMaterialRetryContext() {
    let failed = LearningMaterialGenerationState.failed(
        LearningMaterialGenerationFailureDisplay(
            category: .networkUnavailable,
            operationID: DiagnosticOperationID(rawValue: "op-analyze"),
            materialID: "material-1",
            analysisIsStale: true
        )
    )

    #expect(!failed.isRunning)
    #expect(failed.canStartGeneration)
    #expect(failed.operationID?.rawValue == "op-analyze")
    #expect(failed.materialID == "material-1")
    #expect(failed.analysisIsStale)
}

@Test("Operation summary factories carry caller-provided timestamps instead of epoch defaults")
func operationSummaryFactoriesCarryProvidedTimestamps() {
    let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
    let completedAt = Date(timeIntervalSince1970: 1_700_000_060)
    let operationID = DiagnosticOperationID(rawValue: "op-timestamps")

    let started = LearningMaterialOperationSummary.started(
        operationID: operationID,
        entryID: "entry-1",
        kind: .generate,
        bucket: .short,
        createdAt: createdAt
    )
    #expect(started.createdAt == createdAt)
    #expect(started.completedAt == nil)

    let failed = LearningMaterialOperationSummary.failed(
        operationID: operationID,
        entryID: "entry-1",
        kind: .generate,
        failureCategory: .timeout,
        bucket: .short,
        createdAt: createdAt,
        completedAt: completedAt
    )
    #expect(failed.createdAt == createdAt)
    #expect(failed.createdAt != Date(timeIntervalSince1970: 0))
    #expect(failed.completedAt == completedAt)

    let cancelled = LearningMaterialOperationSummary.cancelled(
        operationID: operationID,
        entryID: "entry-1",
        materialID: "material-1",
        kind: .analyze,
        bucket: .short,
        createdAt: createdAt,
        completedAt: completedAt
    )
    #expect(cancelled.createdAt == createdAt)
    #expect(cancelled.createdAt != Date(timeIntervalSince1970: 0))
    #expect(cancelled.completedAt == completedAt)
}

@Test("Entry source describes capture modality and not AI routing result")
func entrySourceDoesNotImplyLearningMaterialInputKind() {
    #expect(EntrySource.typedText.rawValue == "typedText")
    #expect(EntrySource.photoWriting.rawValue == "photoWriting")
    #expect(EntrySource.targetLanguageWriting.rawValue == "targetLanguageWriting")
}
