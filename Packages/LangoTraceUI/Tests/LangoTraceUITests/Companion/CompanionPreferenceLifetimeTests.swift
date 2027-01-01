import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Companion preference lifetime")
struct CompanionPreferenceLifetimeTests {
    @Test("A preference save blocks sending and a late result cannot overwrite a new session",
          arguments: ["profile", "recast"], [false, true])
    func preferenceLifetime(_ preference: String, fails: Bool) async {
        let gate = CompanionMutationTestGate()
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t1", messages: []) }
        let write: @Sendable (String, Bool) async throws -> Void = { _, _ in
            await gate.wait()
            if fails { throw CompanionMutationFailure.other }
        }
        actions.setUsesLearnerProfile = write
        actions.setGentleRecast = write
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        store.draftText = "pending"
        let save = Task {
            if preference == "profile" {
                await store.setUsesLearnerProfile(false)
            } else {
                await store.setGentleRecast(true)
            }
        }
        await gate.waitForCall()
        #expect(!store.canSend)
        await store.send()
        #expect(store.failure == nil)
        #expect(store.draftText == "pending")
        actions.setGentleRecast = { _, _ in throw CompanionMutationFailure.unavailable }
        store.reconnect(actions)
        await store.load()
        await store.setGentleRecast(true)
        await gate.resume()
        await save.value
        #expect(store.usesLearnerProfile)
        #expect(!store.gentleRecastEnabled)
        #expect(store.mutationFailure == .unavailable)
        #expect(store.canSend)
    }

    @Test("Unavailable sessions cannot modify preferences")
    func unavailablePreferences() async {
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in nil }
        actions.setGentleRecast = { _, _ in Issue.record("Unexpected write") }
        actions.setUsesLearnerProfile = { _, _ in Issue.record("Unexpected write") }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        await store.setGentleRecast(true)
        await store.setUsesLearnerProfile(false)
        #expect(!store.gentleRecastEnabled)
    }

    @Test("A late save cannot unlock the next session's write")
    func overlappingSaves() async {
        let old = CompanionMutationTestGate()
        let new = CompanionMutationTestGate()
        var actions = CompanionChatActions.disabled
        actions.loadThread = { _, _ in CompanionLoadedThread(threadID: "t1", messages: []) }
        actions.setUsesLearnerProfile = { _, _ in await old.wait() }
        actions.setGentleRecast = { _, _ in Issue.record("Unexpected overlapping write") }
        let store = CompanionChatStore(spaceID: "s1", sourceEntryID: nil, actions: actions)
        await store.load()
        let first = Task { await store.setUsesLearnerProfile(false) }
        await old.waitForCall()
        await store.setGentleRecast(true)
        actions.setGentleRecast = { _, _ in await new.wait() }
        store.reconnect(actions)
        await store.load()
        let second = Task { await store.setGentleRecast(true) }
        await new.waitForCall()
        await old.resume()
        await first.value
        #expect(!store.canChangePreferences)
        #expect(store.usesLearnerProfile)
        #expect(!store.gentleRecastEnabled)
        await new.resume()
        await second.value
        #expect(store.gentleRecastEnabled)
        #expect(store.canChangePreferences)
    }
}
