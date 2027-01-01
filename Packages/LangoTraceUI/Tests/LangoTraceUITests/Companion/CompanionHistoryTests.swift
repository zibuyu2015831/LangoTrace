import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Local companion transcript")
struct CompanionHistoryTests {
    private func message(
        _ id: String, _ role: CompanionMessageRole, _ text: String, sequence: Int = 0, thread: String = "t1"
    ) -> CompanionMessage {
        CompanionMessage(
            id: id, threadID: thread, sequence: sequence, role: role, content: text,
            targetLanguageCode: "en", createdAt: .init(timeIntervalSince1970: 0)
        )
    }

    @Test("initial load keeps the recent page and exposes earlier messages")
    func initialLoadKeepsRecentPageAndExposesEarlierMessages() async {
        let recent = message("recent", .assistant, "recent", sequence: 2)
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                CompanionLoadedThread(threadID: "t1", messages: [recent], hasEarlierMessages: true)
            },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()

        #expect(store.messages.map(\.id) == ["recent"])
        #expect(store.hasEarlierMessages)
        #expect(!store.isLoadingEarlier)
    }

    @Test("loading an earlier page prepends messages and closes the history boundary")
    func loadingEarlierPagePrependsMessages() async {
        let recent = message("recent", .assistant, "recent", sequence: 2)
        let earlier = message("earlier", .user, "earlier")
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                CompanionLoadedThread(threadID: "t1", messages: [recent], hasEarlierMessages: true)
            },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) },
            loadEarlierMessages: { threadID, beforeSequence, limit in
                #expect(threadID == "t1")
                #expect(beforeSequence == recent.sequence)
                #expect(limit > 0)
                return CompanionMessagePage(messages: [earlier], hasEarlierMessages: false)
            }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()
        await store.loadEarlierMessages()

        #expect(store.messages.map(\.id) == ["earlier", "recent"])
        #expect(!store.hasEarlierMessages)
        #expect(store.olderMessagesFailure == nil)
    }

    @Test("earlier-page failure preserves the transcript and can retry")
    func earlierPageFailurePreservesTranscriptAndCanRetry() async {
        let recent = message("recent", .assistant, "recent", sequence: 2)
        let earlier = message("earlier", .user, "earlier")
        let counter = CompanionPageCounter()
        let actions = CompanionChatActions(
            loadThread: { _, _ in
                CompanionLoadedThread(threadID: "t1", messages: [recent], hasEarlierMessages: true)
            },
            send: { _, _, _ in .failed(.other) },
            deleteFrom: { _ in },
            clear: { _ in },
            extract: { _ in .extracted([]) },
            loadEarlierMessages: { _, _, _ in
                if await counter.incrementAndReturn() == 1 {
                    throw CompanionLoadFailure.other
                }
                return CompanionMessagePage(messages: [earlier], hasEarlierMessages: false)
            }
        )
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)

        await store.load()
        await store.loadEarlierMessages()
        #expect(store.messages.map(\.id) == ["recent"])
        #expect(store.olderMessagesFailure == .other)
        #expect(store.canRetryEarlierMessages)

        await store.retryEarlierMessages()
        #expect(await counter.value == 2)
        #expect(store.messages.map(\.id) == ["earlier", "recent"])
        #expect(store.olderMessagesFailure == nil)
        #expect(!store.canRetryEarlierMessages)
    }

    @Test("A cleared transcript never accepts a late page, including on the same thread")
    func clearDuringPage() async {
        let gate = HistoryGate()
        let recent = message("recent", .assistant, "recent", sequence: 2)
        let earlier = message("earlier", .user, "earlier")
        let count = CompanionPageCounter()
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in
            let initial = await count.incrementAndReturn() == 1
            return CompanionLoadedThread(
                threadID: "t1", messages: initial ? [recent] : [], hasEarlierMessages: initial
            )
        }
        actions.loadEarlierMessages = { _, _, _ in
            await gate.wait()
            return CompanionMessagePage(messages: [earlier], hasEarlierMessages: false)
        }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        let operation = Task { await store.loadEarlierMessages() }
        await gate.waitUntilStarted()
        #expect(!store.canLoadEarlierMessages)
        await store.loadEarlierMessages()
        #expect(await gate.calls == 1)
        await store.confirmVisibleDeletion(.clear)
        await gate.finish()
        await operation.value
        #expect(store.messages.isEmpty)
        #expect(store.showsColdStartGreeting)
        #expect(!store.isLoadingEarlier && !store.hasEarlierMessages)
    }

    @Test("Reject foreign or non-advancing history without replacing the valid tail")
    func invalidHistory() async {
        let recent = message("recent", .assistant, "recent", sequence: 2)
        for invalid in [message("foreign", .user, "private", thread: "t2"), recent] {
            var actions = CompanionChatActions.disabled
            actions.loadThread = { _, _ in
                CompanionLoadedThread(threadID: "t1", messages: [recent], hasEarlierMessages: true)
            }
            actions.loadEarlierMessages = { _, _, _ in
                CompanionMessagePage(messages: [invalid], hasEarlierMessages: true)
            }
            let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
            await store.load()
            await store.loadEarlierMessages()
            #expect(store.messages.map(\.id) == ["recent"])
            #expect(store.canRetryEarlierMessages)
        }
    }

    @Test("History controls use the current interface language")
    func localizedControls() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        for key in [CompanionChatCopy.loadEarlierKey, CompanionChatCopy.loadingEarlierKey, "companion.history.failed"] {
            let languages = try #require(strings[key]?["localizations"] as? [String: Any])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                #expect(languages[code] != nil)
            }
        }
    }
}

private actor CompanionPageCounter {
    private(set) var value = 0

    func incrementAndReturn() -> Int {
        value += 1
        return value
    }
}

private actor HistoryGate {
    private(set) var calls = 0
    private var continuation: CheckedContinuation<Void, Never>?

    func wait() async {
        calls += 1
        guard calls == 1 else { return }
        await withCheckedContinuation { continuation = $0 }
    }

    func waitUntilStarted() async {
        while calls == 0 { await Task.yield() }
    }

    func finish() {
        continuation?.resume()
    }
}
