import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@MainActor
struct PracticeListRefreshTests {
    @Test("Refreshing practice alone keeps the projected content and selection")
    func practiceRefreshKeepsProjection() async {
        let projection = testLearningContentProjection(
            entryID: "entry", targetText: "Text", practiceProgress: PracticeProgress(completedCount: 1)
        )
        let counter = ProjectionLoadCallCounter()
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: projection.entries),
            spaceID: "en",
            loadProjection: { _ in
                await counter.increment()
                return projection
            }
        )
        #expect(await waitForLearningContent { store.loadState == .ready })
        #expect(store.practiceProgress(for: "entry").completedCount == 1)
        await store.refreshPracticeProgress()
        #expect(await counter.value() == 1)
        #expect(store.practiceProgress(for: "entry") == .zero)
        #expect(store.selectedEntry == projection.selectedEntry)
        #expect(store.rendering(for: "entry")?.targetText == "Text")
    }

    @Test("A progress read failure keeps the last snapshot and exposes retry state")
    func practiceProgressFailureKeepsSnapshotAndRetries() async {
        let projection = testLearningContentProjection(
            entryID: "entry", targetText: "Text", practiceProgress: PracticeProgress(completedCount: 2, problemCount: 1)
        )
        let probe = PracticeProgressRefreshProbe()
        await probe.setShouldFail(true)
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: projection.entries),
            spaceID: "en",
            loadProjection: { _ in projection },
            refreshPracticeProgressAction: { spaceID in try await probe.load(spaceID) }
        )
        #expect(await waitForLearningContent { store.loadState == .ready })
        #expect(store.practiceProgress(for: "entry") == PracticeProgress(completedCount: 2, problemCount: 1))

        await store.refreshPracticeProgress()

        #expect(store.practiceProgressLoadState == .failed)
        #expect(store.practiceProgress(for: "entry") == PracticeProgress(completedCount: 2, problemCount: 1))
        #expect(store.selectedEntry?.id == "entry")

        await probe.setShouldFail(false)
        await store.refreshPracticeProgress()

        #expect(store.practiceProgressLoadState == .ready)
        #expect(store.practiceProgress(for: "entry") == .zero)
    }

    @Test("Practice list caches eligible entries until mutation")
    func practiceListCachesEligibleEntries() throws {
        let first = testLearningContentProjection(entryID: "ready", targetText: "First")
        let second = testLearningContentProjection(entryID: "pending", targetText: "Second")
        let repository = InMemoryLearningContentRepository(
            seedEntries: first.entries + second.entries, renderings: Array(first.renderingsByEntryID.values)
        )
        let store = LearningContentStore(repository: repository, spaceID: "en")
        #expect(store.practiceEntries.map(\.id) == ["ready"])
        let reads = repository.renderingReadCount
        #expect(store.practiceEntries == first.entries)
        #expect(repository.renderingReadCount == reads)
        try store.deleteEntry(id: "ready")
        #expect(store.practiceEntries.isEmpty)
    }
}

private actor PracticeProgressRefreshProbe {
    private var shouldFail = false

    func setShouldFail(_ value: Bool) {
        shouldFail = value
    }

    func load(_: String) throws -> [String: PracticeProgress] {
        if shouldFail { throw PracticeProgressRefreshError.failed }
        return [:]
    }
}

private enum PracticeProgressRefreshError: Error {
    case failed
}
