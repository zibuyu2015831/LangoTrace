import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Companion explicit record scope")
struct CompanionEntryScopeTests {
    @Test("Only the current route seeds the first successful turn, including on an existing transcript")
    func seedLifetime() async {
        let probe = TurnProbe()
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t1", messages: [Self.message("old")]) }
        actions.send = { context, text, _ in
            #expect(context.spaceID == "s1")
            #expect(context.threadID == "t1")
            await probe.record(context.sourceEntryID)
            if text == "fail" { return .failed(.other) }
            return .appended(user: Self.message(text), assistant: Self.message(text + "-reply"))
        }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: "chosen", actions: actions)
        await store.load()
        for text in ["fail", "retry", "next"] {
            store.draftText = text
            await store.send()
        }
        let reopened = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await reopened.load()
        reopened.draftText = "ordinary"
        await reopened.send()
        #expect(await probe.sources == ["chosen", "chosen", nil, nil])
    }

    @Test("Clearing a conversation also revokes an unused record")
    func clearRevokesSeed() async {
        let probe = TurnProbe()
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, source in
            await probe.record(source)
            return CompanionLoadedThread(threadID: "t1", messages: [Self.message("existing")])
        }
        actions.send = { context, _, _ in
            await probe.record(context.sourceEntryID)
            return .failed(.other)
        }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: "chosen", actions: actions)
        await store.load()
        await store.confirmVisibleDeletion(.clear)
        store.draftText = "new start"
        await store.send()
        #expect(await probe.sources == ["chosen", nil, nil])
    }

    private nonisolated static func message(_ id: String) -> CompanionMessage {
        CompanionMessage(
            id: id, threadID: "t1", sequence: 0, role: .user, content: id,
            targetLanguageCode: "en", createdAt: .init(timeIntervalSince1970: 0)
        )
    }
}

private actor TurnProbe {
    private(set) var sources: [String?] = []

    func record(_ source: String?) {
        sources.append(source)
    }
}
