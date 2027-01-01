import LangoTraceCore
@testable import LangoTraceUI
import Testing

/// LM03-S3b-2: the session-summary batch deposit — candidates flow into the memory
/// review system and surface a per-candidate "已加入" state.
@MainActor
@Suite("Companion deposit store")
struct CompanionDepositStoreTests {
    /// Mutable deposited set shared between the deposit + read closures, so the stub
    /// models real idempotent deposit (deposit marks ids; read returns them).
    private final class Box: @unchecked Sendable {
        var deposited: Set<String> = []
        var depositCalls = 0
    }

    private func candidate(_ id: String) -> CompanionMemoryCandidate {
        CompanionMemoryCandidate(
            id: id, kind: .word, text: id, explanationNative: "n",
            exampleTarget: "t", exampleNative: "v", createdAt: .init(timeIntervalSince1970: 0)
        )
    }

    private nonisolated static func transcript() -> CompanionLoadedThread {
        let message = CompanionMessage(
            id: "m1", threadID: "t1", sequence: 0, role: .user, content: "hello",
            targetLanguageCode: "en", createdAt: .init(timeIntervalSince1970: 0)
        )
        return CompanionLoadedThread(threadID: "t1", messages: [message])
    }

    private func makeStore(_ box: Box, preDeposited: Set<String> = []) -> CompanionChatStore {
        box.deposited = preDeposited
        let extracted = [candidate("c1"), candidate("c2")]
        let actions = CompanionChatActions(
            loadThread: { _, _ in Self.transcript() },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted(extracted, depositedIDs: preDeposited) },
            depositAllCandidates: { request in
                #expect(request.spaceID == "s1")
                #expect(request.candidateIDs == ["c1", "c2"])
                box.depositCalls += 1
                box.deposited.formUnion(["c1", "c2"])
                return 2
            },
            depositedCandidateIDs: { _ in box.deposited }
        )
        return CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
    }

    @Test("depositAllCandidates marks every candidate deposited; isCandidateDeposited reflects it")
    func depositAllMarksDeposited() async {
        let box = Box()
        let store = makeStore(box)
        await store.load()
        await store.extractCandidates()
        #expect(store.isCandidateDeposited("c1") == false) // none deposited yet
        #expect(store.canDeposit)

        await store.depositDisplayedCandidates()
        #expect(store.depositedCandidateIDs == ["c1", "c2"])
        #expect(store.isCandidateDeposited("c1"))
        #expect(store.isCandidateDeposited("c2"))
    }

    @Test("depositAllCandidates is idempotent — re-running does not error and the set is stable")
    func depositIdempotent() async {
        let box = Box()
        let store = makeStore(box)
        await store.load()
        await store.extractCandidates()
        await store.depositDisplayedCandidates()
        await store.depositDisplayedCandidates()
        #expect(box.depositCalls == 2) // both invoked
        #expect(store.depositedCandidateIDs == ["c1", "c2"]) // stable, no duplicates
    }

    @Test("Badges arrive with extracted candidates, never on launch")
    func extractionHydratesDepositedSet() async {
        let box = Box()
        let store = makeStore(box, preDeposited: ["c1"])
        await store.load()
        #expect(store.depositedCandidateIDs.isEmpty)
        await store.extractCandidates()
        #expect(store.depositedCandidateIDs == ["c1"])
        #expect(store.isCandidateDeposited("c1"))
        #expect(store.isCandidateDeposited("c2") == false)
    }

    @Test("deposit failure is visible and deposited read-back still refreshes")
    func depositFailureIsVisible() async {
        let extractedCandidate = CompanionMemoryCandidate(
            id: "c1", kind: .word, text: "c1", explanationNative: "n",
            exampleTarget: "t", exampleNative: "v", createdAt: .init(timeIntervalSince1970: 0)
        )
        let actions = CompanionChatActions(
            loadThread: { _, _ in Self.transcript() },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in }, clear: { _ in }, extract: { _ in .extracted([extractedCandidate]) },
            depositAllCandidates: { _ in throw CompanionMutationFailure.other },
            depositedCandidateIDs: { _ in [] }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.extractCandidates()
        #expect(store.canDeposit)

        await store.depositDisplayedCandidates()
        #expect(store.mutationFailure == .other)
        #expect(!store.isDepositing)
        #expect(store.depositedCandidateIDs.isEmpty)
    }

    @Test("Queued taps cannot save candidates that are no longer shown")
    func invisibleCandidates() async {
        let box = Box()
        let store = makeStore(box)
        await store.load()
        await store.depositDisplayedCandidates()
        await store.extractCandidates()
        await store.load()
        await store.depositDisplayedCandidates()
        #expect(box.depositCalls == 0)
        #expect(!store.canDeposit)
    }

    @Test("A tap queued before a second extraction cannot deposit the newer results")
    func staleTap() async throws {
        let old = candidate("old")
        let new = candidate("new")
        let runs = ReadCount()
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in Self.transcript() }
        actions.extract = { _ in
            let first = await runs.next() == 1
            return .extracted(first ? [old] : [new, old])
        }
        actions.depositAllCandidates = { _ in
            Issue.record("A stale tap was accepted")
            return 0
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.extractCandidates()
        let pending = try #require(store.depositRequest())
        await store.extractCandidates()
        await store.depositAllCandidates(pending)
        #expect(store.canDeposit)
        #expect(store.depositedCandidateIDs.isEmpty)
    }

    @Test("A late deposit write or read cannot replace the next load", arguments: [false, true])
    func lateDeposit(read: Bool) async {
        let gate = CompanionMutationTestGate()
        let item = candidate("old")
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in Self.transcript() }
        actions.extract = { _ in .extracted([item]) }
        actions.depositAllCandidates = { _ in
            if read { return 1 }
            await gate.wait()
            throw CompanionMutationFailure.other
        }
        let reads = ReadCount()
        actions.depositedCandidateIDs = { _ in
            _ = await reads.next()
            if read { await gate.wait() }
            return ["old"]
        }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.extractCandidates()
        let write = Task { await store.depositDisplayedCandidates() }
        await gate.waitForCall()
        #expect(!store.canDeposit)
        actions.setGentleRecast = { _, _ in throw CompanionMutationFailure.unavailable }
        store.reconnect(actions)
        await store.load()
        #expect(!store.isDepositing)
        await store.setGentleRecast(true)
        await gate.resume()
        await write.value
        #expect(store.mutationFailure == .unavailable)
        #expect(store.depositedCandidateIDs.isEmpty)
        #expect(await reads.count == (read ? 1 : 0))
    }

    @Test("Only newly committed companion items invalidate this space's memory views")
    func workspaceInvalidation() async throws {
        let workspace = MemoryWorkspace(spaceID: "current")
        var actions = CompanionChatActions.disabled
        actions.depositAllCandidates = { request in
            if request.candidateIDs == ["failed"] { throw CompanionMutationFailure.other }
            return request.candidateIDs == ["existing"] ? 0 : 1
        }
        let bound = actions.refreshingMemory(in: workspace)
        let failed = CompanionDepositRequest(spaceID: "current", candidateIDs: ["failed"])
        await #expect(throws: CompanionMutationFailure.other) { try await bound.depositAllCandidates(failed) }
        _ = try await bound.depositAllCandidates(.init(spaceID: "other", candidateIDs: ["new"]))
        _ = try await bound.depositAllCandidates(.init(spaceID: "current", candidateIDs: ["existing"]))
        #expect(workspace.items.revision == 0)
        #expect(workspace.statistics.revision == 0)
        #expect(workspace.candidates.revision == 0)
        let count = try await bound.depositAllCandidates(.init(spaceID: "current", candidateIDs: ["new"]))
        #expect(count == 1)
        #expect(workspace.items.revision == 1)
        #expect(workspace.statistics.revision == 1)
        #expect(workspace.candidates.revision == 1)
        #expect(workspace.entries.revision == 0)
    }

    @Test("Badge reads are deferred until a deposit and report failures there")
    func depositedReadFailureIsVisible() async {
        let item = candidate("saved")
        let actions = CompanionChatActions(
            loadThread: { _, _ in Self.transcript() },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in }, clear: { _ in }, extract: { _ in .extracted([item]) },
            depositedCandidateIDs: { _ in throw CompanionMutationFailure.unavailable }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()
        #expect(store.phase == .ready)
        #expect(store.mutationFailure == nil)
        await store.extractCandidates()
        await store.depositDisplayedCandidates()
        #expect(store.mutationFailure == .unavailable)
        #expect(store.depositedCandidateIDs.isEmpty)
    }
}

private actor ReadCount {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}

extension CompanionChatStore {
    func depositDisplayedCandidates() async {
        guard let request = depositRequest() else { return }
        await depositAllCandidates(request)
    }
}
