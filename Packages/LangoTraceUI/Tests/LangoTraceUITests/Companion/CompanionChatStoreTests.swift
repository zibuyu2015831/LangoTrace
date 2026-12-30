import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Companion chat store")
struct CompanionChatStoreTests {
    private final class Box: @unchecked Sendable {
        var sendCalled = false
    }

    private func message(_ id: String, _ role: CompanionMessageRole, _ text: String) -> CompanionMessage {
        CompanionMessage(
            id: id, threadID: "t1", sequence: 0, role: role, content: text,
            targetLanguageCode: "en", createdAt: .init(timeIntervalSince1970: 0)
        )
    }

    @Test("coldStartGreetingIsLocalNoOutbound — empty thread shows greeting without sending")
    func coldStartGreetingIsLocalNoOutbound() async {
        let box = Box()
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: []) },
            send: { _, _, _ in box.sendCalled = true; return .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        #expect(store.phase == .ready)
        #expect(store.showsColdStartGreeting)
        #expect(store.messages.isEmpty)
        #expect(box.sendCalled == false) // loading never triggers an outbound request
    }

    @Test("Sending appends the user then assistant turn and clears the draft")
    func sendAppendsUserAndAssistant() async {
        let user = message("u1", .user, "hi")
        let assistant = message("a1", .assistant, "hello")
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: []) },
            send: { _, _, _ in .appended(user: user, assistant: assistant) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "hi"
        await store.send()
        #expect(store.messages.map(\.id) == ["u1", "a1"])
        #expect(store.messages.map(\.isUser) == [true, false])
        #expect(store.draftText.isEmpty)
        #expect(store.showsColdStartGreeting == false)
        #expect(store.failure == nil)
    }

    @Test("failureStatePreservesUserInputAndDoesNotFake — draft kept, no assistant appended")
    func failureStatePreservesUserInputAndDoesNotFake() async {
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: []) },
            send: { _, _, _ in .failed(.providerUnavailable) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "important text"
        await store.send()
        #expect(store.failure == .providerUnavailable)
        #expect(store.draftText == "important text") // never lost
        #expect(store.messages.isEmpty) // no faked reply, no dangling turn
    }

    @Test("Unavailable when the App has no database")
    func unavailableWithoutDatabase() async {
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: .disabled)
        await store.load()
        #expect(store.phase == .unavailable)
    }

    @Test("canSend requires non-blank draft and not mid-send")
    func canSendGating() {
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: .disabled)
        #expect(store.canSend == false)
        store.draftText = "   "
        #expect(store.canSend == false)
        store.draftText = "hi"
        #expect(store.canSend)
    }

    @Test("staleLoadResultCannotOverwriteLatestLoad")
    func staleLoadResultCannotOverwriteLatestLoad() async {
        let loadGate = LoadGate()
        let old = CompanionLoadedThread(threadID: "old", messages: [message("old-message", .assistant, "old")])
        let latest = CompanionLoadedThread(threadID: "latest", messages: [message("latest-message", .assistant, "latest")])
        let actions = CompanionChatActions(
            loadThread: { _, _ in await loadGate.suspend() },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        let firstLoad = Task { await store.load() }
        await loadGate.waitForCallCount(1)
        let secondLoad = Task { await store.load() }
        await loadGate.waitForCallCount(2)

        await loadGate.resume(call: 1, with: latest)
        await secondLoad.value
        await loadGate.resume(call: 0, with: old)
        await firstLoad.value

        #expect(store.phase == .ready)
        #expect(store.messages.map(\.id) == ["latest-message"])
    }

    @Test("staleDepositedIDsCannotOverwriteLatestLoad")
    func staleDepositedIDsCannotOverwriteLatestLoad() async {
        let loadGate = LoadGate()
        let depositedGate = DepositedIDsGate()
        let old = CompanionLoadedThread(threadID: "old", messages: [])
        let latest = CompanionLoadedThread(threadID: "latest", messages: [])
        let actions = CompanionChatActions(
            loadThread: { _, _ in await loadGate.suspend() },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) },
            depositedCandidateIDs: { _ in await depositedGate.suspend() }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        let firstLoad = Task { await store.load() }
        await loadGate.waitForCallCount(1)
        await loadGate.resume(call: 0, with: old)
        await depositedGate.waitForCallCount(1)

        let secondLoad = Task { await store.load() }
        await loadGate.waitForCallCount(2)
        await loadGate.resume(call: 1, with: latest)
        await depositedGate.waitForCallCount(2)

        await depositedGate.resume(call: 1, with: ["latest-candidate"])
        await secondLoad.value
        await depositedGate.resume(call: 0, with: ["old-candidate"])
        await firstLoad.value

        #expect(store.phase == .ready)
        #expect(store.depositedCandidateIDs == ["latest-candidate"])
    }
}

private actor LoadGate {
    private var callCount = 0
    private var waiters: [Int: CheckedContinuation<CompanionLoadedThread?, Never>] = [:]

    func suspend() async -> CompanionLoadedThread? {
        let call = callCount
        callCount += 1
        return await withCheckedContinuation { continuation in
            waiters[call] = continuation
        }
    }

    func waitForCallCount(_ expected: Int) async {
        while callCount < expected {
            await Task.yield()
        }
    }

    func resume(call: Int, with result: CompanionLoadedThread?) {
        waiters.removeValue(forKey: call)?.resume(returning: result)
    }
}

private actor DepositedIDsGate {
    private var callCount = 0
    private var waiters: [Int: CheckedContinuation<Set<String>, Never>] = [:]

    func suspend() async -> Set<String> {
        let call = callCount
        callCount += 1
        return await withCheckedContinuation { continuation in
            waiters[call] = continuation
        }
    }

    func waitForCallCount(_ expected: Int) async {
        while callCount < expected {
            await Task.yield()
        }
    }

    func resume(call: Int, with result: Set<String>) {
        waiters.removeValue(forKey: call)?.resume(returning: result)
    }
}
