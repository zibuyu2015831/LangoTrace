import Foundation
import LangoTraceCore

/// Distinguish the optional disclosure being approved from the normal chat
/// context. The general conversation descriptor also represents extraction in
/// other previews, so use the conversation-specific wording here.
struct CompanionMemoryPreviewModel: Equatable {
    static let context: [AIRequestContentDescriptor] = [
        .companionConversation, .nativeLanguageProfile, .targetLanguageProfile, .proficiencyLevel,
    ]

    let contextLabels: [String]
    let includedLabels: [String]
    /// Localized reassurances for notable categories that will NOT be sent.
    let excludedLabels: [String]
    let provider: String
    let model: String

    init(projection: AIRequestPreviewProjection, locale: Locale = RequestPreviewCardModel.defaultLocale) {
        contextLabels = Self.context.filter(projection.includedContent.contains).map { descriptor in
            descriptor == .companionConversation
                ? localizedString("companion.preview.context", locale: locale)
                : RequestPreviewCardModel.label(for: descriptor, locale: locale)
        }
        includedLabels = projection.includedContent
            .filter { !Self.context.contains($0) }
            .map { RequestPreviewCardModel.label(for: $0, locale: locale) }
            .filter { !$0.isEmpty }
        // Disclose the headline reassurances (full memory store, photos, audio).
        excludedLabels = [
            AIRequestContentDescriptor.longTermMemory,
            .photoAttachments,
            .audioRecordings,
        ]
        .filter { projection.excludedContent.contains($0) }
        .map { RequestPreviewCardModel.excludedDisclosureLabel(for: $0, locale: locale) }
        .filter { !$0.isEmpty }
        provider = projection.providerPresetID ?? localizedString("requestPreview.field.provider", locale: locale)
        model = projection.modelName ?? "—"
    }
}

/// A sticky decision requires a complete disclosure for the specific feature.
struct CompanionConsentPreview: Identifiable, Equatable {
    enum Kind { case memory, topic }

    let kind: Kind
    let generation: Int
    private let projection: AIRequestPreviewProjection

    var model: CompanionMemoryPreviewModel { CompanionMemoryPreviewModel(projection: projection) }

    func model(in locale: Locale) -> CompanionMemoryPreviewModel {
        CompanionMemoryPreviewModel(projection: projection, locale: locale)
    }

    var id: Kind { kind }

    private static func identifiesRecipient(_ value: String?) -> Bool {
        guard let name = value?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !name.isEmpty && name != "—"
    }

    init?(kind: Kind, generation: Int, projection: AIRequestPreviewProjection) {
        let required: [AIRequestContentDescriptor] = kind == .memory
            ? [.curatedLearnerMemory, .curatedLearnerStyle] : [.broughtInRecords]
        let excluded: [AIRequestContentDescriptor] = [.longTermMemory, .photoAttachments, .audioRecordings]
        let allowed = CompanionMemoryPreviewModel.context + required
        guard projection.capability == .companionConversation,
              Self.identifiesRecipient(projection.providerPresetID), Self.identifiesRecipient(projection.modelName),
              Set(projection.excludedContent).count == projection.excludedContent.count,
              projection.includedContent.count == allowed.count,
              allowed.allSatisfy(projection.includedContent.contains),
              excluded.allSatisfy(projection.excludedContent.contains),
              !projection.includedContent.contains(where: projection.excludedContent.contains)
        else { return nil }
        let model = CompanionMemoryPreviewModel(projection: projection)
        guard model.includedLabels.count == required.count,
              model.contextLabels.allSatisfy({ !$0.isEmpty }),
              model.excludedLabels.count == excluded.count
        else { return nil }
        self.kind = kind
        self.generation = generation
        self.projection = projection
    }
}
