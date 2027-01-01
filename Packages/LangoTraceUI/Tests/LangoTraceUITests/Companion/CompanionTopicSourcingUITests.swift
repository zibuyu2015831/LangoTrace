import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Companion topic sourcing UI (LM03-S2b-2)")
struct CompanionTopicSourcingUITests {
    private final class FakeTopicConsent: CompanionTopicSourcingConsentStore, @unchecked Sendable {
        var consent: CompanionTopicSourcingConsent = .notDecided
        func reset() {
            consent = .notDecided
        }
    }

    private final class Box: @unchecked Sendable {
        var sendCalled = false
    }

    private func store(
        box: Box = Box(), topic: FakeTopicConsent = FakeTopicConsent(), usesProfile: Bool = true
    ) -> CompanionChatStore {
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                CompanionLoadedThread(threadID: "t1", messages: [], usesLearnerProfile: usesProfile)
            },
            send: { _, _, _ in box.sendCalled = true; return .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        return CompanionChatStore(
            spaceID: "s1", sourceEntryID: nil, actions: actions, consents: CompanionConsentSettings(topic: topic)
        )
    }

    @Test("notDecidedNeedsPreviewBlocksSourcing — one-time preview required, sourcing off")
    func notDecidedNeedsPreviewBlocksSourcing() async {
        let chat = store()
        await chat.load()
        #expect(chat.needsTopicSourcingPreview)
        #expect(chat.canSourceTopic == false)
    }

    @Test("enabledWithToggleSources — sticky decision, sources when enabled + toggle on")
    func enabledWithToggleSources() async {
        let topic = FakeTopicConsent()
        topic.consent = .enabled
        let chat = store(topic: topic)
        await chat.load()
        #expect(chat.needsTopicSourcingPreview == false)
        #expect(chat.canSourceTopic)
        #expect(topic.consent == .enabled)
    }

    @Test("toggleOffBlocksSourcing — per-conversation toggle off blocks even when consented")
    func toggleOffBlocksSourcing() async {
        let topic = FakeTopicConsent()
        topic.consent = .enabled
        let chat = store(topic: topic, usesProfile: false)
        await chat.load()
        #expect(chat.canSourceTopic == false)
    }

    @Test("loadNeverSendsEvenWhenTopicAuthorized — cold-start zero-outbound preserved")
    func loadNeverSendsEvenWhenTopicAuthorized() async {
        let box = Box()
        let topic = FakeTopicConsent()
        topic.consent = .enabled
        let chat = store(box: box, topic: topic)
        await chat.load()
        // Topic finding is a send-turn decision (App side); load must NEVER egress.
        #expect(box.sendCalled == false)
        #expect(chat.showsColdStartGreeting)
    }

    @Test("broughtInRecordsLabelIsNonEmpty — descriptor renders an included label")
    func broughtInRecordsLabelIsNonEmpty() {
        #expect(!RequestPreviewCardModel.label(for: .broughtInRecords).isEmpty)
    }
}
