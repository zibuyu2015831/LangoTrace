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

    @Test("load failure preserves unavailable state")
    func loadFailurePreservesUnavailableState() async {
        let actions = CompanionChatActions(
            loadThread: { _, _ in throw CompanionLoadFailure.other },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()

        #expect(store.phase == .unavailable)
        #expect(store.loadFailure == .other)
    }

    @Test("canSend requires non-blank draft and not mid-send")
    func canSendGating() async {
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: []) },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        #expect(store.canSend == false)
        await store.load()
        store.draftText = "   "
        #expect(store.canSend == false)
        store.draftText = "hi"
        #expect(store.canSend)
    }

    @Test("staleLoadResultCannotOverwriteLatestLoad")
    func staleLoadResultCannotOverwriteLatestLoad() async {
        let loadGate = LoadGate()
        let old = CompanionLoadedThread(threadID: "old", messages: [message("old-message", .assistant, "old")])
        let latest = CompanionLoadedThread(
            threadID: "latest", messages: [message("latest-message", .assistant, "latest")]
        )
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

    @Test("stale deposited-ID failure cannot overwrite the latest mutation state")
    func staleDepositedIDFailureCannotOverwriteLatestMutationState() async {
        let loadGate = LoadGate()
        let depositedGate = ThrowingDepositedIDsGate()
        let old = CompanionLoadedThread(threadID: "old", messages: [])
        let latest = CompanionLoadedThread(threadID: "latest", messages: [])
        let actions = CompanionChatActions(
            loadThread: { _, _ in await loadGate.suspend() },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) },
            depositedCandidateIDs: { _ in try await depositedGate.suspend() }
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
        await depositedGate.resume(call: 1, with: .failure(.unavailable))
        await secondLoad.value

        #expect(store.mutationFailure == .unavailable)

        await depositedGate.resume(call: 0, with: .failure(.other))
        await firstLoad.value

        #expect(store.mutationFailure == .unavailable)
    }

    @Test("lateSendResultIsIgnoredAfterClear")
    func lateSendResultIsIgnoredAfterClear() async {
        let gate = SendGate()
        let user = message("u1", .user, "old")
        let assistant = message("a1", .assistant, "late")
        let initial = message("m1", .user, "visible")
        let box = MutationBox()
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                box.loadCount += 1
                return CompanionLoadedThread(threadID: "t1", messages: box.loadCount == 1 ? [initial] : [])
            },
            send: { _, _, _ in await gate.waitForOutcome() ?? .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "old"
        let sending = Task { await store.send() }
        await gate.waitForCall()
        await store.confirmVisibleDeletion(.clear)
        await gate.resume(.appended(user: user, assistant: assistant))
        await sending.value
        #expect(store.messages.isEmpty)
    }

    @Test("lateSendResultIsIgnoredAfterDelete")
    func lateSendResultIsIgnoredAfterDelete() async {
        let gate = SendGate()
        let user = message("u1", .user, "old")
        let assistant = message("a1", .assistant, "late")
        let initial = message("m1", .user, "visible")
        let box = MutationBox()
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                box.loadCount += 1
                return CompanionLoadedThread(threadID: "t1", messages: box.loadCount == 1 ? [initial] : [])
            },
            send: { _, _, _ in await gate.waitForOutcome() ?? .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "old"
        let sending = Task { await store.send() }
        await gate.waitForCall()
        await store.confirmVisibleDeletion(.from("m1"))
        await gate.resume(.appended(user: user, assistant: assistant))
        await sending.value
        #expect(store.messages.isEmpty)
    }
}

extension CompanionChatStoreTests {
    @Test("delete failure preserves transcript and offers retry")
    func deleteFailurePreservesTranscriptAndOffersRetry() async {
        let original = message("m1", .assistant, "keep me")
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: [original]) },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in throw MutationTestError.failed },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()
        await store.confirmVisibleDeletion(.from("m1"))

        #expect(store.messages.map(\.id) == ["m1"])
        #expect(store.mutationFailure == .other)
        #expect(store.canRetryMutation)
    }

    @Test("clear failure preserves transcript and offers retry")
    func clearFailurePreservesTranscriptAndOffersRetry() async {
        let original = message("m1", .assistant, "keep me")
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: [original]) },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in throw MutationTestError.failed },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()
        await store.confirmVisibleDeletion(.clear)

        #expect(store.messages.map(\.id) == ["m1"])
        #expect(store.mutationFailure == .other)
        #expect(store.canRetryMutation)
    }

    @Test("retry mutation succeeds and reloads")
    func retryMutationSucceedsAndReloads() async {
        let oldMessage = message("old", .assistant, "old")
        let newMessage = message("new", .assistant, "new")
        let box = MutationBox()
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                box.loadCount += 1
                return CompanionLoadedThread(
                    threadID: "t1",
                    messages: box.loadCount == 1 ? [oldMessage] : [newMessage]
                )
            },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in
                box.deleteCount += 1
                if box.deleteCount == 1 { throw MutationTestError.failed }
            },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()
        await store.confirmVisibleDeletion(.from("old"))
        #expect(store.mutationFailure == .other)

        if let retry = store.retryDeletion { await store.confirmDeletion(retry) }

        #expect(store.messages.map(\.id) == ["new"])
        #expect(store.mutationFailure == nil)
        #expect(store.canRetryMutation == false)
        #expect(box.loadCount == 2)
        #expect(box.deleteCount == 2)
    }

    @Test("repeated mutation while busy is ignored")
    func repeatedMutationWhileBusyIsIgnored() async {
        let box = MutationBox()
        let gate = CompanionMutationTestGate()
        let initial = message("m1", .assistant, "hi")
        let actions = CompanionChatActions(
            loadThread: { _, _ in CompanionLoadedThread(threadID: "t1", messages: [initial]) },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in
                box.deleteCount += 1
                await gate.wait()
            },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()

        let first = Task { await store.confirmVisibleDeletion(.from("m1")) }
        await gate.waitForCall()
        let second = Task { await store.confirmVisibleDeletion(.from("m1")) }
        await Task.yield()

        #expect(store.isMutating)
        #expect(box.deleteCount == 1)

        await gate.resume()
        await first.value
        await second.value
        #expect(box.deleteCount == 1)
    }
}

extension CompanionChatStoreTests {
    @Test("An old confirmation cannot apply a newer clear")
    func outdatedConfirmation() async throws {
        let box = MutationBox()
        var actions = CompanionChatActions.disabled
        let initial = message("m1", .user, "visible")
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t1", messages: [initial]) }
        actions.clear = { _ in
            box.deleteCount += 1
            if box.deleteCount < 3 { throw CompanionMutationFailure.other }
        }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.confirmVisibleDeletion(.clear)
        let first = try #require(store.retryDeletion)
        await store.confirmDeletion(first)
        let second = try #require(store.retryDeletion)
        #expect(first != second)
        await store.confirmDeletion(first)
        #expect(box.deleteCount == 2)
        await store.confirmDeletion(second)
        #expect(box.deleteCount == 3)
        #expect(store.mutationFailure == nil)
    }

    @Test("A newer intent blocks a stale clear", arguments: ["profile", "recast", "reload", "send", "deposit"])
    func retryIsScoped(_ next: String) async {
        let box = MutationBox()
        var actions = CompanionChatActions.disabled
        let initial = message("m1", .user, "visible")
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t1", messages: [initial]) }
        actions.clear = { _ in
            box.deleteCount += 1
            throw CompanionMutationFailure.other
        }
        actions.setUsesLearnerProfile = { _, _ in throw CompanionMutationFailure.unavailable }
        actions.setGentleRecast = { _, _ in throw CompanionMutationFailure.unavailable }
        let candidate = CompanionMemoryCandidate(
            id: "c", kind: .word, text: "word", explanationNative: "n",
            exampleTarget: "t", exampleNative: "v", createdAt: .init(timeIntervalSince1970: 0)
        )
        actions.extract = { _ in .extracted([candidate]) }
        actions.depositAllCandidates = { _ in throw CompanionMutationFailure.unavailable }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        if next == "deposit" { await store.extractCandidates() }
        await store.confirmVisibleDeletion(.clear)
        #expect(store.canRetryMutation)
        switch next {
        case "profile": await store.setUsesLearnerProfile(false)
        case "recast": await store.setGentleRecast(true)
        case "reload": await store.load()
        case "deposit": await store.depositDisplayedCandidates()
        default:
            store.draftText = "new"
            await store.send()
        }
        #expect(!store.canRetryMutation)
        if let retry = store.retryDeletion { await store.confirmDeletion(retry) }
        #expect(box.deleteCount == 1)
    }

    @Test("A clear failure arriving after reload cannot restore destructive retry")
    func staleClear() async {
        var actions = CompanionChatActions.disabled
        let gate = CompanionMutationTestGate()
        let initial = message("m1", .user, "visible")
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t1", messages: [initial]) }
        actions.clear = { _ in
            await gate.wait()
            throw CompanionMutationFailure.other
        }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        let clear = Task { await store.confirmVisibleDeletion(.clear) }
        await gate.waitForCall()
        await store.load()
        await gate.resume()
        await clear.value
        #expect(!store.isMutating)
        #expect(store.mutationFailure == nil)
        #expect(!store.canRetryMutation)
    }
}

private enum MutationTestError: Error {
    case failed
}

private final class MutationBox: @unchecked Sendable {
    var deleteCount = 0
    var loadCount = 0
}

actor CompanionMutationTestGate {
    private var callCount = 0
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        callCount += 1
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitForCall() async {
        while callCount == 0 {
            await Task.yield()
        }
    }

    func resume() {
        continuation?.resume()
        continuation = nil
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

private actor ThrowingDepositedIDsGate {
    private var callCount = 0
    private var waiters: [Int: CheckedContinuation<Result<Set<String>, CompanionMutationFailure>, Never>] = [:]

    func suspend() async throws -> Set<String> {
        let call = callCount
        callCount += 1
        let result = await withCheckedContinuation { continuation in
            waiters[call] = continuation
        }
        return try result.get()
    }

    func waitForCallCount(_ expected: Int) async {
        while callCount < expected {
            await Task.yield()
        }
    }

    func resume(call: Int, with result: Result<Set<String>, CompanionMutationFailure>) {
        waiters.removeValue(forKey: call)?.resume(returning: result)
    }
}

private actor SendGate {
    private var called = false
    private var continuation: CheckedContinuation<CompanionSendOutcome?, Never>?

    func waitForCall() async {
        while !called {
            await Task.yield()
        }
    }

    func waitForOutcome() async -> CompanionSendOutcome? {
        called = true
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func resume(_ outcome: CompanionSendOutcome) {
        continuation?.resume(returning: outcome)
        continuation = nil
    }
}
