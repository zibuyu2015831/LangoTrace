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
            includedContent: [.companionConversation] + extra,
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
}
