import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Only the current companion operation can update the composer")
struct CompanionOperationOwnershipTests {
    private nonisolated static func message(_ id: String) -> CompanionMessage {
        CompanionMessage(
            id: id, threadID: "t", sequence: 0, role: .user, content: id,
            targetLanguageCode: "en", createdAt: .init(timeIntervalSince1970: 0)
        )
    }

    private var actions: CompanionChatActions {
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t", messages: [Self.message("m")]) }
        return actions
    }

    @Test("A successful reply cannot erase edits, including retyping the same words", arguments: ["other", "first"])
    func preserveEdits(newText: String) async {
        let gate = OperationGate()
        var actions = actions
        actions.send = { _, text, _ in
            await gate.pause()
            return .appended(user: Self.message(text), assistant: Self.message("answer"))
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "first"
        let sending = Task { await store.send() }
        await gate.started()
        store.draftText = ""
        store.draftText = newText
        await gate.finish()
        await sending.value
        #expect(store.draftText == newText)
        #expect(store.messages.last?.text == "answer")
    }

    @Test("A late reply cannot clear the next stream")
    func protectStream() async {
        let old = OperationGate()
        let latest = OperationGate()
        var actions = actions
        actions.send = { _, text, partial in
            if text == "old" {
                await old.pause()
            } else {
                partial("new reply")
                await latest.pause()
            }
            return .failed(.other)
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "old"
        let first = Task { await store.send() }
        await old.started()
        await store.load()
        store.draftText = "new"
        let second = Task { await store.send() }
        await latest.started()
        let deadline = ContinuousClock.now + .seconds(3)
        while store.inFlightReply.isEmpty, ContinuousClock.now < deadline { await Task.yield() }
        await old.finish()
        await first.value
        #expect(store.inFlightReply == "new reply")
        #expect(store.isSending)
        await latest.finish()
        await second.value
    }

    @Test("A superseded extraction cannot unlock the newer request")
    func protectExtraction() async {
        let old = OperationGate()
        let latest = OperationGate()
        var actions = actions
        actions.extractWithCancellation = { _, _ in
            await old.pause()
            return .extracted([])
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        let first = Task { await store.extractCandidates() }
        await old.started()
        actions.extractWithCancellation = { _, _ in
            await latest.pause()
            return .extracted([])
        }
        store.reconnect(actions)
        await store.load()
        let second = Task { await store.extractCandidates() }
        await latest.started()
        await old.finish()
        await first.value
        #expect(store.isExtracting)
        #expect(!store.canExtract)
        await latest.finish()
        await second.value
        #expect(store.canExtract)
    }

    @Test("An empty transcript cannot trigger extraction even via a queued command")
    func noEmptyExtraction() async {
        var actions = actions
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t", messages: []) }
        actions.extractWithCancellation = { _, _ in
            Issue.record("Empty conversation should never reach the action")
            return .extracted([])
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.extractCandidates()
        #expect(store.lastExtractionCount == nil)
    }
}

private actor OperationGate {
    private var waiter: CheckedContinuation<Void, Never>?

    func pause() async {
        await withCheckedContinuation { waiter = $0 }
    }

    func started() async {
        let deadline = ContinuousClock.now + .seconds(3)
        while waiter == nil, ContinuousClock.now < deadline { await Task.yield() }
        if waiter == nil { Issue.record("Timed out waiting for the suspended operation") }
    }

    func finish() {
        waiter?.resume()
        waiter = nil
    }
}
