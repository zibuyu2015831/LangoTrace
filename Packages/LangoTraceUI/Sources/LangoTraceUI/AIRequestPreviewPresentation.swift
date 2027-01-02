import LangoTraceCore
import LangoTraceData
import SwiftUI

/// Synchronous seam that supplies the real "will-send" projection for an entry's
/// learning-material generation. App Shell backs it with the loaded default
/// provider profile; when no provider is configured it returns `nil` and the
/// preview falls back to an unavailable state. A cache miss is not proof of offline operation.
public struct AIRequestPreviewActions: Sendable {
    private let resolve: @MainActor @Sendable (LearningEntry, String?) -> AIRequestPreviewProjection?

    public init(projection: @escaping @MainActor @Sendable (LearningEntry, String?) -> AIRequestPreviewProjection?) {
        resolve = projection
    }

    @MainActor
    public func projection(_ entry: LearningEntry, presetID: String? = nil) -> AIRequestPreviewProjection? {
        resolve(entry, presetID)
    }

    public static let disabled = AIRequestPreviewActions(projection: { _, _ in nil })
}

public extension EnvironmentValues {
    @Entry var aiRequestPreviewActions = AIRequestPreviewActions.disabled
}

/// Presentation model for `RequestPreviewCard`.
///
/// Built from the real `AIRequestPreviewProjection` when generation is
/// configured, so what the card shows is what is sent. Renders only
/// non-sensitive descriptors — service, model, a size bucket, and the
/// included content *categories* — never any content. Excluded categories and
/// the privacy footer reuse the existing `requestPreview.notSent` copy.
struct RequestPreviewCardModel: Equatable {
    enum State: Equatable {
        /// A real outbound projection (online generation configured).
        case projected(provider: String, model: String, lengthLabel: String, includedLabels: [String])
        /// The preview cannot establish a reliable disclosure.
        case unavailable
        /// Local draft (mock rendering) — keeps the existing Local Mock copy.
        case localDraft(body: String)
    }

    let state: State

    static var defaultLocale: Locale {
        Locale(identifier: LocalizedChromeLanguageResolver.preferredLanguageCodes.first ?? "en")
    }

    var showsLocalDraft: Bool {
        if case .localDraft = state { return true }
        return false
    }

    init(
        projection: AIRequestPreviewProjection?,
        entry: LearningEntry,
        rendering: LearningRendering?,
        locale: Locale = RequestPreviewCardModel.defaultLocale
    ) {
        if rendering?.isMock == true {
            let copy = RequestPreviewCopy.localMock(
                entryTitle: entry.title, promptLabel: rendering?.promptLabel, locale: locale
            )
            state = .localDraft(body: copy.body)
            return
        }
        // The shared footer makes specific promises about the material request.
        // Do not show it for a missing, contradictory or unrelated projection.
        guard let projection, projection.capability == .learningMaterialGeneration,
              let provider = Self.recipient(projection.providerPresetID),
              let model = Self.recipient(projection.modelName),
              projection.includedContent == [.currentEntryBody] || projection.includedContent == [.currentLearningText],
              projection.excludedContent.count == Self.materialExclusions.count,
              Set(projection.excludedContent) == Self.materialExclusions
        else {
            state = .unavailable
            return
        }
        state = .projected(
            provider: provider, model: model,
            lengthLabel: Self.lengthLabel(projection.lengthBucket, locale: locale),
            includedLabels: projection.includedContent.map { Self.label(for: $0, locale: locale) }
        )
    }

    private static let materialExclusions: Set<AIRequestContentDescriptor> = [
        .historicalEntries, .photoAttachments, .audioRecordings, .longTermMemory, .apiCredential, .otherLanguageSpaces,
    ]

    private static func recipient(_ name: String?) -> String? {
        guard let value = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty, value != "—" else { return nil }
        return value
    }

    private static func lengthLabel(_ bucket: AIRequestLengthBucket, locale: Locale) -> String {
        switch bucket {
        case .short: localizedString("requestPreview.length.short", locale: locale)
        case .medium: localizedString("requestPreview.length.medium", locale: locale)
        case .long: localizedString("requestPreview.length.long", locale: locale)
        }
    }

    /// Localized label for an *included* content descriptor. Excluded categories
    /// are surfaced via the shared `requestPreview.notSent` copy, not here.
    static func label(for descriptor: AIRequestContentDescriptor, locale: Locale = defaultLocale) -> String {
        switch descriptor {
        case .currentEntryBody, .currentLearningText, .selectedReadingPassage, .readingContextWindow,
             .practiceAttempt, .backtranslationReferenceSentence, .nativeLanguageProfile, .targetLanguageProfile,
             .proficiencyLevel, .companionConversation, .curatedLearnerMemory, .curatedLearnerStyle, .broughtInRecords:
            localizedString("requestPreview.content.\(descriptor.rawValue)", locale: locale)
        case .historicalEntries, .photoAttachments, .audioRecordings,
             .longTermMemory, .apiCredential, .otherLanguageSpaces:
            // Excluded categories are never rendered as "included"; surfaced via
            // the shared not-sent copy instead.
            ""
        }
    }

    /// Localized label for an *excluded* descriptor when a preview wants to
    /// explicitly reassure the user a category is NOT sent (LM03-S2b-1 companion
    /// preview). Distinct from `label(for:)`'s included path, which keeps
    /// `.longTermMemory` empty: here the raw full memory store is disclosed as
    /// not-sent alongside the curated subset that is.
    static func excludedDisclosureLabel(
        for descriptor: AIRequestContentDescriptor, locale: Locale = defaultLocale
    ) -> String {
        switch descriptor {
        case .longTermMemory: localizedString("requestPreview.notSent.longTermMemory", locale: locale)
        case .photoAttachments: localizedString("requestPreview.notSent.photoAttachments", locale: locale)
        case .audioRecordings: localizedString("requestPreview.notSent.audioRecordings", locale: locale)
        default: ""
        }
    }
}
