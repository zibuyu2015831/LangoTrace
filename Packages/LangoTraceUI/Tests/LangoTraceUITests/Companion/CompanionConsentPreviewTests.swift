import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Companion consent requires the current disclosure")
struct CompanionConsentPreviewTests {
    private let memory: UserDefaultsCompanionMemoryConsentStore
    private let topic: UserDefaultsCompanionTopicSourcingConsentStore

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        memory = UserDefaultsCompanionMemoryConsentStore(defaults: defaults)
        topic = UserDefaultsCompanionTopicSourcingConsentStore(defaults: defaults)
    }

    private func makeStore(_ actions: CompanionChatActions) -> CompanionChatStore {
        CompanionChatStore(
            spaceID: "s", sourceEntryID: nil, actions: actions, consentStore: memory, topicConsentStore: topic
        )
    }

    private nonisolated static func projection(_ extra: [AIRequestContentDescriptor]) -> AIRequestPreviewProjection {
        AIRequestPreviewProjection(
            capability: .companionConversation, providerPresetID: "provider", modelName: "test",
            promptID: nil, promptVersion: nil, lengthBucket: .medium,
            includedContent: [
                .companionConversation, .nativeLanguageProfile, .targetLanguageProfile, .proficiencyLevel,
            ] + extra,
            excludedContent: [.longTermMemory, .photoAttachments, .audioRecordings]
        )
    }

    private var actions: CompanionChatActions {
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t", messages: []) }
        actions.memoryPreviewProjection = { _ in Self.projection([.curatedLearnerMemory, .curatedLearnerStyle]) }
        actions.recordTopicPreviewProjection = { _ in Self.projection([.broughtInRecords]) }
        return actions
    }

    @Test("Missing or incomplete profile disclosure cannot be replaced with the topic sheet")
    func missingDisclosure() async {
        var actions = actions
        actions.memoryPreviewProjection = { _ in nil }
        let store = makeStore(actions)
        await store.load()
        #expect(await store.consentPreview() == nil)
        actions.memoryPreviewProjection = { _ in Self.projection([.curatedLearnerMemory]) }
        store.reconnect(actions)
        await store.load()
        #expect(await store.consentPreview() == nil)
        #expect(memory.consent == .notDecided)
        #expect(topic.consent == .notDecided)
    }

    @Test("Failed loads and disabled conversations do not ask for global consent")
    func unavailableConversation() async {
        var actions = actions
        actions.loadThread = { _, _ in throw CompanionLoadFailure.unavailable }
        let store = makeStore(actions)
        await store.load()
        #expect(await store.consentPreview() == nil)
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t", messages: [], usesLearnerProfile: false) }
        store.reconnect(actions)
        await store.load()
        #expect(await store.consentPreview() == nil)
    }

    @Test("A new load and another window's decision each invalidate earlier previews")
    func currentDecision() async throws {
        defer { memory.reset(); topic.reset() }
        let store = makeStore(actions)
        await store.load()
        let old = try #require(await store.consentPreview())
        #expect(old.kind == .memory)
        await store.load()
        store.decide(old, enabled: true)
        #expect(memory.consent == .notDecided)
        let current = try #require(await store.consentPreview())
        memory.consent = .disabled
        store.decide(current, enabled: true)
        #expect(memory.consent == .disabled)
        await store.load()
        let next = try #require(await store.consentPreview())
        #expect(next.kind == .topic)
        store.decide(next, enabled: true)
        #expect(topic.consent == .enabled)
        #expect(await store.consentPreview() == nil)
    }

    @Test("The topic preview must disclose that a record can be sent")
    func wrongTopicProjection() async {
        defer { memory.reset() }
        memory.consent = .disabled
        var actions = actions
        actions.recordTopicPreviewProjection = actions.memoryPreviewProjection
        let store = makeStore(actions)
        await store.load()
        #expect(await store.consentPreview() == nil)
    }

    @Test("A cancelled task and conflicting disclosures cannot present consent")
    func cancelledOrContradictory() async {
        let store = makeStore(actions)
        await store.load()
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await store.consentPreview()
        }
        #expect(await cancelled.value == nil)
        var actions = actions
        actions.memoryPreviewProjection = { _ in
            var value = Self.projection([.curatedLearnerMemory, .curatedLearnerStyle])
            value.excludedContent.append(.curatedLearnerStyle)
            return value
        }
        store.reconnect(actions)
        await store.load()
        #expect(await store.consentPreview() == nil)
    }

    @Test("Each decision separates optional content from the normal conversation context")
    func scopedContent() throws {
        for kind in [CompanionConsentPreview.Kind.memory, .topic] {
            let extra: [AIRequestContentDescriptor] = kind == .memory
                ? [.curatedLearnerMemory, .curatedLearnerStyle] : [.broughtInRecords]
            let preview = try #require(CompanionConsentPreview(
                kind: kind, generation: 0, projection: Self.projection(extra)
            ))
            #expect(preview.model.includedLabels == extra.map(RequestPreviewCardModel.label(for:)))
            #expect(preview.model.contextLabels.count == 4)
            #expect(preview.model.contextLabels.contains(localizedString("companion.preview.context")))
            #expect(!preview.model.contextLabels.contains(RequestPreviewCardModel.label(for: .companionConversation)))
        }
    }

    @Test("Reject missing recipients, duplicate categories and mixed scopes before recording consent")
    func malformed() {
        let valid = Self.projection([.curatedLearnerMemory, .curatedLearnerStyle])
        let edits: [(inout AIRequestPreviewProjection) -> Void] = [
            { $0.providerPresetID = nil }, { $0.modelName = "  " },
            { $0.includedContent.removeAll { $0 == .proficiencyLevel } },
            { $0.includedContent.append(.curatedLearnerMemory) },
            { $0.includedContent.append(.broughtInRecords) },
            { $0.includedContent.append(.currentEntryBody) },
            { $0.excludedContent.append(.longTermMemory) },
            { $0.modelName = "—" }, { $0.providerPresetID = "\n  " },
        ]
        for edit in edits {
            var invalid = valid
            edit(&invalid)
            #expect(CompanionConsentPreview(kind: .memory, generation: 0, projection: invalid) == nil)
        }
    }

    @Test("Every consent category, scope and choice is translated in each interface language")
    func consentLanguages() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let keys = [
            CompanionChatCopy.memoryPreviewTitleKey, CompanionChatCopy.topicPreviewTitleKey,
            CompanionChatCopy.memoryPreviewSendsKey, CompanionChatCopy.memoryPreviewNotSendsKey,
            CompanionChatCopy.memoryDeclineKey, CompanionChatCopy.topicDeclineKey,
            CompanionChatCopy.memoryUseKey, CompanionChatCopy.memoryToggleKey,
            "companion.preview.context", "companion.preview.base", "companion.preview.scope",
            "requestPreview.content.nativeLanguageProfile", "requestPreview.content.targetLanguageProfile",
            "requestPreview.content.proficiencyLevel", "requestPreview.content.curatedLearnerMemory",
            "requestPreview.content.curatedLearnerStyle", "requestPreview.content.broughtInRecords",
            "requestPreview.notSent.longTermMemory", "requestPreview.notSent.photoAttachments",
            "requestPreview.notSent.audioRecordings",
        ]
        for key in keys {
            let localized = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                let unit = try #require(localized[code]?["stringUnit"] as? [String: String], "\(key) \(code)")
                #expect(unit["value"]?.isEmpty == false)
            }
        }
    }
}
