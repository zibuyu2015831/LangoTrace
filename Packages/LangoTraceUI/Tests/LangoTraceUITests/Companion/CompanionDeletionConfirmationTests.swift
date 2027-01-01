import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Companion deletion confirmation")
struct CompanionDeletionConfirmationTests {
    private func actions(_ probe: DeletionProbe) -> CompanionChatActions {
        let messages = ["first", "last"].enumerated().map { index, id in
            CompanionMessage(
                id: id, threadID: "thread", sequence: index, role: .user, content: id,
                targetLanguageCode: "en", createdAt: Date(timeIntervalSince1970: 0)
            )
        }
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "thread", messages: messages) }
        actions.deleteFrom = { try await probe.remove($0.snapshot, from: $0.messageID) }
        actions.clear = { try await probe.remove($0, from: nil) }
        return actions
    }

    @Test("Browsing expressions retires old destructive actions and keeps the current draft local")
    func localBrowseDisarmsDeletion() async throws {
        let probe = DeletionProbe()
        var actions = actions(probe)
        actions.loadCandidates = { _ in ([], []) }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "keep"
        let old = try #require(store.confirmation(for: .clear))
        await store.browseCandidates()
        #expect(store.confirmation(for: .clear) == nil)
        #expect(!store.canChangePreferences)
        #expect(!store.canSend)
        #expect(!store.canExtract)
        store.dismissCandidates()
        await store.confirmDeletion(old)
        #expect(await probe.count == 0)
        #expect(store.draftText == "keep")
        #expect(store.canSend && store.canExtract && store.canChangePreferences)
    }

    @Test("An old dialog cannot change a reloaded conversation", arguments: [false, true])
    func oldConfirmation(clear: Bool) async throws {
        let probe = DeletionProbe()
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions(probe))
        await store.load()
        #expect(store.confirmation(for: .from("unknown")) == nil)
        let target: CompanionChatStore.DeletionTarget = clear ? .clear : .from("first")
        let old = try #require(store.confirmation(for: target))
        await store.load()
        await store.confirmDeletion(old)
        #expect(await probe.count == 0)
        let fresh = try #require(store.confirmation(for: target))
        await store.confirmDeletion(fresh)
        await store.confirmDeletion(fresh)
        #expect(await probe.count == 1)
        #expect(await probe.anchor == (clear ? nil : "first"))
    }

    @Test("A changed transcript refreshes without replay or loss of the draft")
    func changedHistory() async throws {
        let probe = DeletionProbe(conflict: true)
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions(probe))
        await store.load()
        store.draftText = "keep"
        let request = try #require(store.confirmation(for: .from("first")))
        await store.confirmDeletion(request)
        #expect(store.changeNotice == .deletion)
        #expect(!store.canRetryMutation)
        #expect(store.draftText == "keep")
        #expect(!store.isMutating)
        await store.confirmDeletion(request)
        #expect(await probe.count == 1)
    }

    @Test("Empty transcripts and unknown IDs cannot be deleted")
    func empty() async {
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "thread", messages: []) }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        #expect(store.confirmation(for: .clear) == nil)
        #expect(store.confirmation(for: .from("first")) == nil)
    }

    @Test("Deletion discards old extraction status only on success", arguments: [true, false])
    func extractionAfterDeletion(fail: Bool) async throws {
        var actions = actions(DeletionProbe(fail: fail))
        actions.extract = { _ in .extracted([], addedCount: 0) }
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions)
        await store.load()
        let previous = try #require(store.confirmation(for: .clear))
        await store.extractCandidates()
        await store.confirmDeletion(previous)
        #expect(store.lastExtractionCount == 0)
        let current = try #require(store.confirmation(for: .clear))
        await store.confirmDeletion(current)
        #expect(store.lastExtractionCount == (fail ? 0 : nil))
    }

    @Test("Deletion actions, consequences and conflict status cover all interface languages")
    func deletionLanguages() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let keys = [
            CompanionChatStore.DeletionTarget.clear.actionKey,
            CompanionChatStore.DeletionTarget.from("last").actionKey,
            "companion.deletion.consequence",
            CompanionChatStore.ChangeNotice.deletion.key,
            CompanionChatStore.ChangeNotice.send.key,
        ]
        for key in keys {
            let languages = try #require(strings[key]?["localizations"] as? [String: Any])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                #expect(languages[code] != nil, "Missing \(key) for \(code)")
            }
        }
    }

    @Test("Retry is bound to the exact failed suffix and needs a fresh confirmation")
    func failedSuffix() async throws {
        let probe = DeletionProbe(fail: true)
        let store = CompanionChatStore(spaceID: "s", sourceEntryID: nil, actions: actions(probe))
        await store.load()
        let first = try #require(store.confirmation(for: .from("last")))
        await store.confirmDeletion(first)
        let retry = try #require(store.retryDeletion)
        #expect(retry.target == .from("last"))
        await store.confirmDeletion(first)
        #expect(await probe.count == 1)
        await store.confirmDeletion(retry)
        await store.confirmDeletion(retry)
        #expect(await probe.count == 2)
        #expect(await probe.anchor == "last")
    }
}

private actor DeletionProbe {
    let conflict: Bool
    let fail: Bool
    private(set) var count = 0
    private(set) var anchor: String?

    init(conflict: Bool = false, fail: Bool = false) {
        self.conflict = conflict
        self.fail = fail
    }

    func remove(_ snapshot: CompanionTranscriptSnapshot, from messageID: String?) throws {
        count += 1
        anchor = messageID
        #expect(snapshot.threadID == "thread")
        #expect(snapshot.spaceID == "s")
        #expect(snapshot.lastMessageID == "last")
        if conflict { throw CompanionTranscriptChanged() }
        if fail { throw CompanionMutationFailure.other }
    }
}

extension CompanionChatStore {
    func confirmVisibleDeletion(_ target: DeletionTarget) async {
        guard let request = confirmation(for: target) else { return }
        await confirmDeletion(request)
    }
}
