import Foundation
import LangoTraceCore
import LangoTraceLearnerModel
@testable import LangoTraceUI
import Testing

/// Covers the LM02 Slice 1 learner-profile store: snapshot load → presentation,
/// the explicit-remember add flow (blank rejected), single delete, and the
/// system reset — all reloading from the actions seam.
@MainActor
@Suite("Learner profile store")
struct LearnerProfileStoreTests {
    /// In-memory backing for the actions seam.
    private final class Backing: @unchecked Sendable {
        var facts: [MemoryFact] = []
        var coverageCount = 0
        func snapshot() -> LearnerProfileSnapshot {
            let entries = (0 ..< coverageCount).map { index in
                AbilityCoverageEntry(text: "w\(index)", kind: .wordPhrase, occurrenceCount: 1, evidence: [])
            }
            return LearnerProfileSnapshot(
                abilityCoverage: AbilityCoverage(
                    languageCode: "ja",
                    entries: entries,
                    generatedAt: Date(timeIntervalSince1970: 0)
                ),
                memoryFacts: facts,
                reviewStatistics: .zero,
                trend: LearnerProfileTrend(depositedThisWeek: 0, coverageEntryCount: entries.count)
            )
        }
    }

    private func makeStore(_ backing: Backing) -> LearnerProfileStore {
        let actions = LearnerProfileActions(
            loadSnapshot: { _, _, _ in backing.snapshot() },
            addFact: { kind, text in
                backing.facts.append(MemoryFact(id: "f\(backing.facts.count)", kind: kind, text: text))
            },
            deleteFact: { id in backing.facts.removeAll { $0.id == id } },
            resetAllFacts: { backing.facts.removeAll() }
        )
        return LearnerProfileStore(spaceID: "s", languageCode: "ja", level: .b1, actions: actions)
    }

    @Test("load maps snapshot into a ready presentation")
    func loadMapsSnapshot() async {
        let backing = Backing()
        backing.coverageCount = 2
        let store = makeStore(backing)
        await store.load()
        #expect(store.phase == .ready)
        #expect(store.presentation?.levelDisplay.level == .b1)
        #expect(store.presentation?.coverageEntryCount == 2)
    }

    @Test("add fact rejects blank draft, accepts trimmed text, and reloads")
    func addFactFlow() async {
        let backing = Backing()
        let store = makeStore(backing)
        await store.load()

        store.draftText = "   "
        #expect(!store.canSubmitDraft)
        await store.addDraftFact()
        #expect(backing.facts.isEmpty)

        store.draftKind = .goal
        store.draftText = "  考过 N2  "
        #expect(store.canSubmitDraft)
        await store.addDraftFact()
        #expect(backing.facts.map(\.text) == ["考过 N2"]) // trimmed
        #expect(store.draftText.isEmpty) // draft cleared
        #expect(store.presentation?.memoryFacts.count == 1)
    }

    @Test("delete removes a single fact and reloads")
    func deleteFact() async {
        let backing = Backing()
        backing.facts = [MemoryFact(id: "f1", kind: .lifeFact, text: "a")]
        let store = makeStore(backing)
        await store.load()
        await store.deleteFact(id: "f1")
        #expect(store.presentation?.memoryFacts.isEmpty == true)
    }

    @Test("system reset clears all facts and reloads to an empty presentation")
    func systemReset() async {
        let backing = Backing()
        backing.facts = [
            MemoryFact(id: "f1", kind: .lifeFact, text: "a"),
            MemoryFact(id: "f2", kind: .goal, text: "b"),
        ]
        let store = makeStore(backing)
        await store.load()
        await store.resetAllFacts()
        #expect(backing.facts.isEmpty)
        #expect(store.presentation?.memoryFacts.isEmpty == true)
        #expect(store.presentation?.isEmpty == true)
    }

    @Test("nil snapshot drives the unavailable phase")
    func unavailableWhenNoDatabase() async {
        let actions = LearnerProfileActions(
            loadSnapshot: { _, _, _ in nil },
            addFact: { _, _ in },
            deleteFact: { _ in },
            resetAllFacts: {}
        )
        let store = LearnerProfileStore(spaceID: "s", languageCode: "ja", level: .a1, actions: actions)
        await store.load()
        #expect(store.phase == .unavailable)
        #expect(store.presentation == nil)
    }

    @Test("add failure keeps the draft and exposes failure")
    func addFailureKeepsDraftAndExposesFailure() async {
        let actions = LearnerProfileActions(
            loadSnapshot: { _, _, _ in Backing().snapshot() },
            addFact: { _, _ in throw TestFailure.persistence },
            deleteFact: { _ in throw TestFailure.persistence },
            resetAllFacts: { throw TestFailure.persistence }
        )
        let store = LearnerProfileStore(spaceID: "s", languageCode: "ja", level: .b1, actions: actions)
        await store.load()
        store.draftText = "Keep this draft"

        await store.addDraftFact()

        #expect(store.draftText == "Keep this draft")
        #expect(store.failure == .save)
        #expect(!store.isMutating)
    }

    @Test("retry replays a failed add without losing the draft")
    func retryReplaysFailedAdd() async {
        let backing = Backing()
        let toggle = FailureToggle()
        let actions = LearnerProfileActions(
            loadSnapshot: { _, _, _ in backing.snapshot() },
            addFact: { kind, text in
                try await toggle.add()
                backing.facts.append(MemoryFact(id: "f0", kind: kind, text: text))
            },
            deleteFact: { _ in },
            resetAllFacts: {}
        )
        let store = LearnerProfileStore(spaceID: "s", languageCode: "ja", level: .b1, actions: actions)
        await store.load()
        store.draftText = "Retry this"
        await store.addDraftFact()
        #expect(store.failure == .save)

        await toggle.allow()
        await store.retryLastMutation()

        #expect(backing.facts.map(\.text) == ["Retry this"])
        #expect(store.draftText.isEmpty)
        #expect(store.failure == nil)
    }

    @Test("context update reloads with latest language and level")
    func contextUpdateReloadsWithLatestLanguageAndLevel() async {
        let calls = CallRecorder()
        let actions = LearnerProfileActions(
            loadSnapshot: { spaceID, languageCode, level in
                await calls.record(spaceID: spaceID, languageCode: languageCode, level: level)
                return Backing().snapshot()
            },
            addFact: { _, _ in },
            deleteFact: { _ in },
            resetAllFacts: {}
        )
        let store = LearnerProfileStore(spaceID: "s", languageCode: "ja", level: .b1, actions: actions)
        await store.load()
        store.updateContext(spaceID: "s", languageCode: "ko", level: .c1)
        await store.load()

        #expect(await calls.values == ["s:ja:B1", "s:ko:C1"])
    }
}

private enum TestFailure: Error {
    case persistence
}

private actor CallRecorder {
    private(set) var values: [String] = []

    func record(spaceID: String, languageCode: String, level: LanguageLevel) {
        values.append("\(spaceID):\(languageCode):\(level.rawValue)")
    }
}

private actor FailureToggle {
    private var shouldFail = true

    func add() throws {
        if shouldFail {
            throw TestFailure.persistence
        }
    }

    func allow() {
        shouldFail = false
    }
}
