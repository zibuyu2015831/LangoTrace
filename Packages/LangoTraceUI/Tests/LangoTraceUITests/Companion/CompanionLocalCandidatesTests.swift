import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
struct CompanionLocalCandidatesTests {
    private nonisolated static func item(_ id: String) -> CompanionMemoryCandidate {
        CompanionMemoryCandidate(
            id: id, kind: .phrase, text: id, explanationNative: "meaning",
            exampleTarget: "example", exampleNative: "translation", createdAt: .distantPast
        )
    }

    private var local: CompanionChatActions {
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t", messages: []) }
        actions.extract = { _ in
            Issue.record("Local browsing must not run extraction")
            return .failed(.other)
        }
        actions.send = { _, _, _ in
            Issue.record("Local browsing must not send a turn")
            return .failed(.other)
        }
        return actions
    }

    @Test("An empty chat can reopen local expressions and deposit exactly that selection")
    func cleared() async {
        var actions = local
        actions.loadCandidates = { space in
            #expect(space == "s")
            return (candidates: [Self.item("saved"), Self.item("pending")], depositedIDs: ["saved"])
        }
        actions.depositAllCandidates = { request in
            #expect(request.candidateIDs == ["saved", "pending"])
            return 1
        }
        actions.depositedCandidateIDs = { _ in ["saved", "pending"] }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        #expect(!store.canBrowseCandidates)
        await store.load()
        #expect(store.canBrowseCandidates && !store.canExtract)
        await store.browseCandidates()
        #expect(store.candidatePanel == .ready)
        #expect(store.candidates.first?.isSourceMessageDeleted == true)
        #expect(store.depositedCandidateIDs == ["saved"])
        #expect(store.lastExtractionCount == nil)
        await store.depositDisplayedCandidates()
        #expect(store.isCandidateDeposited("pending"))
        store.dismissCandidates()
        #expect(store.candidatePanel == nil)
        #expect(store.depositRequest() == nil)
    }

    @Test("Failure, retry and a genuinely empty list have distinct states")
    func retry() async {
        let counter = CandidateLoadCount()
        var actions = local
        actions.loadCandidates = { _ in
            guard await counter.next() > 1 else { throw CompanionLoadFailure.unavailable }
            return ([], [])
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        #expect(await counter.count == 0)
        await store.browseCandidates()
        #expect(store.candidatePanel == .failed)
        #expect(store.depositRequest() == nil)
        await store.browseCandidates()
        #expect(store.candidatePanel == .ready)
        #expect(store.candidates.isEmpty)
        #expect(store.lastExtractionCount == nil)
    }

    @Test("A dismissed or reloaded read never replaces newer candidates or badges",
          arguments: [true, false], [true, false])
    func stale(reload: Bool, fails: Bool) async {
        let gate = CompanionMutationTestGate()
        let counter = CandidateLoadCount()
        var actions = local
        actions.loadCandidates = { _ in
            if await counter.next() == 1 {
                await gate.wait()
                if fails { throw CompanionLoadFailure.other }
                return ([Self.item("old")], ["old"])
            }
            return ([Self.item("new")], ["new"])
        }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        let read = Task { await store.browseCandidates() }
        await gate.waitForCall()
        await store.browseCandidates()
        #expect(await counter.count == 1)
        if reload {
            await store.load()
        } else {
            store.dismissCandidates()
        }
        await store.browseCandidates()
        await gate.resume()
        await read.value
        #expect(store.candidatePanel == .ready)
        #expect(store.depositRequest()?.candidateIDs == ["new"])
        #expect(store.depositedCandidateIDs == ["new"])
    }

    @Test("A badge failure stays in the local panel and does not report a chat mutation")
    func badgeFailure() async {
        var actions = local
        actions.loadCandidates = { _ in ([Self.item("one")], []) }
        actions.depositAllCandidates = { _ in 1 }
        actions.depositedCandidateIDs = { _ in throw CompanionMutationFailure.other }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.browseCandidates()
        await store.depositDisplayedCandidates()
        #expect(store.mutationFailure == .other)
        store.dismissCandidates()
        #expect(store.mutationFailure == nil)
    }

    @Test("Local actions and empty and failure states are translated")
    func catalog() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let keys = [
            "companion.saved.open", "companion.saved.empty", "companion.saved.failed", "companion.saved.loading",
            "companion.saved.depositFailed", "learningContent.retry",
            CompanionChatCopy.depositAllKey, CompanionChatCopy.depositedBadgeKey,
            CompanionChatCopy.extractSourceDeletedKey, CompanionChatCopy.extractSuccessCountKey,
            CompanionChatCopy.extractLoadingKey, "companion.extraction.failure",
        ]
        for key in keys {
            let languages = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                let unit = try #require(languages[code]?["stringUnit"] as? [String: String])
                #expect(unit["value"]?.isEmpty == false)
            }
        }
    }
}

private actor CandidateLoadCount {
    private(set) var count = 0

    func next() -> Int {
        count += 1
        return count
    }
}
