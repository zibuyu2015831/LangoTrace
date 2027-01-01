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
            spaceID: "s", sourceEntryID: nil, actions: actions,
            consents: CompanionConsentSettings(memory: memory, topic: topic)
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

    @Test("Settings can revoke each grant and request another preview, never enable directly")
    func controls() {
        defer { memory.reset(); topic.reset() }
        memory.consent = .enabled
        topic.consent = .enabled
        let settings = CompanionConsentSettings(memory: memory, topic: topic)
        let stale = settings.control(.memory)
        #expect(stale.status == .allowed)
        settings.apply(stale)
        #expect(memory.consent == .disabled)
        #expect(topic.consent == .enabled)
        settings.apply(stale)
        #expect(memory.consent == .disabled)
        #expect(settings.control(.memory).status == .off)
        settings.apply(settings.control(.memory))
        #expect(memory.consent == .notDecided)
        #expect(settings.control(.memory).status == .pending)
        settings.apply(settings.control(.topic))
        #expect(topic.consent == .disabled)
        settings.apply(settings.control(.topic))
        #expect(topic.consent == .notDecided)
        #expect(memory.consent == .notDecided)
    }

    @Test("Disabling then asking again cannot revive a preview open in another window")
    func rearmedPreview() async throws {
        defer { memory.reset(); topic.reset() }
        let settings = CompanionConsentSettings(memory: memory, topic: topic)
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions, consents: settings)
        for kind in [CompanionConsentPreview.Kind.memory, .topic] {
            await store.load()
            let stale = try #require(await store.consentPreview())
            #expect(stale.kind == kind)
            settings.apply(settings.control(kind))
            #expect(settings.control(kind).status == .off)
            settings.apply(settings.control(kind))
            store.decide(stale, enabled: true)
            #expect(settings.control(kind).status == .pending)
            #expect(await store.consentPreview() == nil)
            await store.load()
            let fresh = try #require(await store.consentPreview())
            #expect(fresh.kind == kind)
            store.decide(fresh, enabled: true)
            #expect(settings.control(kind).status == .allowed)
        }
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

    @Test("A topic preview also requires the same profile choice when another client edits the underlying preference")
    func changedProfileDuringTopic() async throws {
        defer { memory.reset(); topic.reset() }
        memory.consent = .enabled
        let store = makeStore(actions)
        await store.load()
        let stale = try #require(await store.consentPreview())
        #expect(stale.kind == .topic)
        memory.consent = .disabled
        store.decide(stale, enabled: true)
        #expect(topic.consent == .notDecided)
    }

    @Test("A stale settings action cannot rearm consent after a new refusal")
    func staleRearm() async throws {
        defer { memory.reset(); topic.reset() }
        memory.consent = .disabled
        let settings = CompanionConsentSettings(memory: memory, topic: topic)
        let stale = settings.control(.memory)
        settings.apply(stale)
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions, consents: settings)
        await store.load()
        let preview = try #require(await store.consentPreview())
        store.decide(preview, enabled: false)
        settings.apply(stale)
        #expect(memory.consent == .disabled)
        #expect(topic.consent == .notDecided)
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
            #expect(preview.model.includedLabels == extra.map { RequestPreviewCardModel.label(for: $0) })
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
            "settings.companion.privacy", "settings.companion.memory", "settings.companion.topic",
            "settings.companion.pending", "settings.companion.off", "settings.companion.allowed",
            "settings.companion.disable", "settings.companion.ask", "settings.companion.nextRequirement",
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

extension CompanionConsentPreviewTests {
    @Test("An open disclosure can relocalize without changing its scope or destination")
    func consentLocale() throws {
        let preview = try #require(CompanionConsentPreview(
            kind: .topic, generation: 7, projection: Self.projection([.broughtInRecords])
        ))
        let en = preview.model(in: Locale(identifier: "en"))
        let zh = preview.model(in: Locale(identifier: "zh-Hans"))
        #expect(zh.includedLabels != en.includedLabels)
        #expect(zh.contextLabels != en.contextLabels)
        #expect(zh.excludedLabels != en.excludedLabels)
        #expect(zh.provider == en.provider)
        #expect(zh.model == en.model)
        #expect(zh.includedLabels.count == 1)
        #expect(zh.contextLabels.count == 4)
        #expect(zh.excludedLabels.count == 3)
        #expect(preview.generation == 7)
    }
}
