import Foundation

/// Stable task identity for a built-in Prompt Preset. The catalog describes
/// existing Prompt Registries without copying their prompt text or accepting
/// user content. It is metadata for future pickers, previews and import/export.
public enum PromptPresetTask: String, Codable, CaseIterable, Sendable {
    case learningMaterialGeneration
    case learningMaterialAnalysis
    case readingSelectionExplanation
    case photoWritingAssist
    case companionConversation
    case companionExtraction
    case companionSummarization
    case practiceBacktranslationReview
}

public enum PromptPresetSource: String, Codable, Sendable {
    case builtIn
    case userDefined
}

/// Non-sensitive metadata for one Prompt Preset. Prompt bodies and rendered
/// user content stay in their feature-specific registry and never enter this
/// descriptor or request metadata.
public struct PromptPresetDescriptor: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public let version: String
    public let schemaVersion: String?
    public let task: PromptPresetTask
    public let source: PromptPresetSource
    public let requiresRequestPreview: Bool
    public let allowsAttachmentSummary: Bool
    public let allowsLearnerMemory: Bool

    public init(
        id: String,
        version: String,
        schemaVersion: String?,
        task: PromptPresetTask,
        source: PromptPresetSource = .builtIn,
        requiresRequestPreview: Bool,
        allowsAttachmentSummary: Bool,
        allowsLearnerMemory: Bool
    ) {
        self.id = id
        self.version = version
        self.schemaVersion = schemaVersion
        self.task = task
        self.source = source
        self.requiresRequestPreview = requiresRequestPreview
        self.allowsAttachmentSummary = allowsAttachmentSummary
        self.allowsLearnerMemory = allowsLearnerMemory
    }
}

/// The single metadata catalog for Prompt Presets that already exist in the
/// product. Each version and schema value is read from its feature registry,
/// so adding a future editable preset cannot silently fork a built-in contract.
public enum PromptPresetCatalog {
    public static let builtIns: [PromptPresetDescriptor] = [
        PromptPresetDescriptor(
            id: LearningMaterialPromptRegistry.generationPromptID,
            version: LearningMaterialPromptRegistry.promptVersion,
            schemaVersion: LearningMaterialPromptRegistry.schemaVersion,
            task: .learningMaterialGeneration,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: LearningMaterialPromptRegistry.simpleGenerationPromptID,
            version: LearningMaterialPromptRegistry.promptVersion,
            schemaVersion: LearningMaterialPromptRegistry.schemaVersion,
            task: .learningMaterialGeneration,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: LearningMaterialPromptRegistry.analysisPromptID,
            version: LearningMaterialPromptRegistry.promptVersion,
            schemaVersion: LearningMaterialPromptRegistry.schemaVersion,
            task: .learningMaterialAnalysis,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: ReadingSelectionExplanationPromptRegistry.promptID,
            version: ReadingSelectionExplanationPromptRegistry.promptVersion,
            schemaVersion: ReadingSelectionExplanationPromptRegistry.schemaVersion,
            task: .readingSelectionExplanation,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: PhotoWritingAssistPromptRegistry.promptID,
            version: PhotoWritingAssistPromptRegistry.promptVersion,
            schemaVersion: PhotoWritingAssistPromptRegistry.schemaVersion,
            task: .photoWritingAssist,
            requiresRequestPreview: true,
            allowsAttachmentSummary: true,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: CompanionPromptRegistry.systemPromptID,
            version: CompanionPromptRegistry.promptVersion,
            schemaVersion: nil,
            task: .companionConversation,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: true
        ),
        PromptPresetDescriptor(
            id: CompanionExtractionPromptRegistry.promptID,
            version: CompanionExtractionPromptRegistry.promptVersion,
            schemaVersion: CompanionExtractionPromptRegistry.schemaVersion,
            task: .companionExtraction,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: CompanionSummarizationPromptRegistry.summarizationPromptID,
            version: CompanionSummarizationPromptRegistry.promptVersion,
            schemaVersion: nil,
            task: .companionSummarization,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
        PromptPresetDescriptor(
            id: PracticeBacktranslationReviewPromptRegistry.promptID,
            version: PracticeBacktranslationReviewPromptRegistry.promptVersion,
            schemaVersion: PracticeBacktranslationReviewPromptRegistry.schemaVersion,
            task: .practiceBacktranslationReview,
            requiresRequestPreview: true,
            allowsAttachmentSummary: false,
            allowsLearnerMemory: false
        ),
    ]

    public static func descriptor(id: String) -> PromptPresetDescriptor? {
        builtIns.first { $0.id == id }
    }

    public static func builtIns(for task: PromptPresetTask) -> [PromptPresetDescriptor] {
        builtIns.filter { $0.task == task }
    }
}
