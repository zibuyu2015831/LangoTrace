import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

/// Exercise the UI models against one migrated in-memory store. No file, AI or platform permission required.
@MainActor
@Suite("Saved expressions across the UI and GRDB")
struct MemoryWorkflowTests {
    @Test("A replaced candidate must be refreshed before saving, and its card outlives the source")
    func replaceAndSave() async throws {
        let fixture = try Fixture()
        let store = fixture.makeStore()
        let workspace = store.memoryWorkspace
        let old = try #require(store.memoryItems.first)
        await workspace.candidates.refresh(fixture.badges)
        _ = try fixture.content.replaceAnalysis(
            LearningMaterialAnalysisResult(materialID: fixture.material.id, analysis: Self.analysis("take a break")),
            materialID: fixture.material.id
        )
        await store.depositCandidate(old, using: fixture.save)
        #expect(workspace.staleCandidates == [old.id])
        #expect(try await fixture.cards.listMemoryItems(spaceID: fixture.space).isEmpty)

        store.refreshCandidateSources()
        let current = try #require(store.memoryItems.first)
        #expect(current.id != old.id)
        #expect(current.text == "take a break")
        await workspace.candidates.refresh(fixture.badges)
        await store.depositCandidate(current, using: fixture.save)
        await workspace.candidates.refresh(fixture.badges)
        #expect(workspace.candidates.ids == [current.id])
        await workspace.items.refresh(fixture.page)
        let card = try #require(workspace.items.value?.first)
        #expect(card.text == current.text)
        let source = try #require(MemorySourceRequest(card: card, spaceID: fixture.space))
        #expect(source.resolve(in: store.entries, spaceID: fixture.space)?.body == fixture.entry.body)

        try store.deleteEntry(id: fixture.entry.id)
        #expect(source.resolve(in: store.entries, spaceID: fixture.space) == nil)
        #expect(store.memoryItems.isEmpty)
        #expect(try await fixture.badges(fixture.space).isEmpty)
        #expect(try await fixture.cards.listMemoryItems(spaceID: fixture.space).map(\.id) == [card.id])
    }

    @Test("A search hit outside the first page stays unique through tied timestamps and a scope change")
    func searchHitAndPagination() async throws {
        let fixture = try Fixture()
        let store = fixture.makeStore()
        let workspace = store.memoryWorkspace
        let library = workspace.items
        for index in 0 ..< 53 {
            let input = MemoryDepositInput(
                spaceID: fixture.space, entryID: fixture.entry.id, sourceCandidateID: "sample-\(index)",
                kind: .sentence, text: "Line \(index)", note: "", exampleTarget: "", exampleNative: "",
                difficulty: .easy
            )
            _ = try await fixture.cards.deposit(input)
        }
        let all = try await fixture.cards.listMemoryItems(spaceID: fixture.space)
        let hit = try #require(all.last)
        workspace.focusedItemID = hit.id
        await library.refresh(fixture.page)
        #expect(library.value?.first?.id == hit.id)
        #expect(library.value?.count == 51)
        let more = try #require(library.more)
        let request = try #require(MemorySourceRequest(card: hit, spaceID: fixture.space))
        #expect(request.resolve(in: store.entries, spaceID: fixture.space)?.id == fixture.entry.id)
        await library.loadMore(more, using: fixture.page)
        #expect(library.value?.map(\.id) == [hit.id] + all.dropLast().map(\.id))
        #expect(library.more == nil)

        try await fixture.review.markMastered(hit)
        library.setFilter(.mastered)
        await library.refresh(fixture.page)
        #expect(workspace.focusedItemID == nil)
        #expect(library.value?.map(\.id) == [hit.id])
    }

    @Test("Two windows cannot both master the same card and a resumed card returns only after 24 hours")
    func twoReviewWindows() async throws {
        let fixture = try Fixture()
        let store = fixture.makeStore()
        let workspace = store.memoryWorkspace
        let candidate = try #require(store.memoryItems.first)
        await workspace.candidates.refresh(fixture.badges)
        await store.depositCandidate(candidate, using: fixture.save)
        let actions = fixture.review
        let first = MemoryReviewSessionViewModel(spaceID: fixture.space, actions: actions)
        let second = MemoryReviewSessionViewModel(spaceID: fixture.space, actions: actions)
        await first.load()
        await second.load()
        let card = try #require(first.currentItem)
        let stale = try #require(second.currentItem)
        first.reveal()
        second.reveal()
        await first.master(card)
        await second.master(stale)
        #expect(first.phase == .finished)
        #expect(second.failure == .changed)
        #expect(second.reviewedCount == 0)
        await second.retry()
        #expect(second.phase == .empty)

        workspace.didReview()
        workspace.items.setFilter(.mastered)
        await workspace.items.refresh(fixture.page)
        let completed = try #require(workspace.items.value?.first)
        await workspace.resume(completed, using: actions.resumeReview)
        #expect(workspace.items.value == [])
        await workspace.statistics.refresh(actions.statistics)
        #expect(workspace.statistics.value?.masteredCount == 0)
        #expect(workspace.statistics.value?.dueCount == 0)
        let due = Fixture.now.addingTimeInterval(86400)
        let early = try await fixture.cards.dueItems(spaceID: fixture.space, limit: 10, now: due.addingTimeInterval(-1))
        let onTime = try await fixture.cards.dueItems(spaceID: fixture.space, limit: 10, now: due)
        #expect(early.isEmpty)
        #expect(onTime.map(\.id) == [card.id])
    }
}

private extension MemoryWorkflowTests {
    static func analysis(_ text: String) -> LearningMaterialAnalysis {
        let candidate = LearningMemoryCandidate(
            id: "memory-0", sentenceID: nil, kind: .phrase, text: text, explanationNative: "note",
            exampleTarget: "", exampleNative: "", difficulty: .easy
        )
        return LearningMaterialAnalysis(
            status: .fresh, sourceTextHash: "", sentences: [], memoryCandidates: [candidate], practiceCandidates: []
        )
    }

    struct Fixture {
        static let now = Date(timeIntervalSince1970: 1_800_000_000)
        let cards: GRDBMemoryItemRepository
        let content: GRDBLearningContentRepository
        let space: String
        let entry: LearningEntry
        let material: LearningMaterial

        @MainActor
        init() throws {
            let database = try AppDatabase.inMemory()
            space = try GRDBLanguageSpaceRepository(database: database).createLanguageSpace(
                input: CreateLanguageSpaceInput(
                    nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "Test"
                )
            ).id
            content = GRDBLearningContentRepository(database: database, clock: { Self.now })
            cards = GRDBMemoryItemRepository(database: database, clock: { Self.now })
            entry = try content.createEntry(
                NewLearningEntryDraft(title: "Lunch", body: "A quiet afternoon", source: .typedText, scene: "Life"),
                in: space
            )
            let result = LearningMaterialGenerationResult(
                entryID: entry.id, spaceID: space, inputKind: .nativeRecord, promptMode: .automaticLearningMaterial,
                learningText: "Take a break.", revisionSummary: [], analysis: MemoryWorkflowTests.analysis("rest"),
                metadata: LearningMaterialGenerationMetadata(
                    promptID: "local", promptVersion: "1", providerProfileID: nil, providerEndpointID: nil,
                    providerPresetID: "openai", modelName: "fixture", generatedAt: Self.now
                )
            )
            material = try content.saveGeneratedMaterial(result, for: entry.id)
        }

        @MainActor
        func makeStore() -> LearningContentStore {
            LearningContentStore(repository: GRDBLearningContentRepositoryBridge(repository: content), spaceID: space)
        }

        func badges(_ spaceID: String) async throws -> Set<String> {
            try await cards.depositedEntryCandidateIDs(spaceID: spaceID)
        }

        func save(_ candidateID: String, _ spaceID: String) async throws -> Bool {
            try await cards.depositCandidate(candidateID: candidateID, spaceID: spaceID) != nil
        }

        func page(_ request: MemoryPageRequest) async throws -> DepositedMemoryPage {
            try await cards.memoryPage(request)
        }

        var review: MemoryReviewActions {
            MemoryReviewActions(
                loadDueBatch: { try await cards.dueItems(spaceID: $0, limit: $1, now: Self.now) },
                recordOutcome: { _ = try await cards.recordReviewOutcome(item: $0, outcome: $1, now: Self.now) },
                markMastered: { try await cards.markMastered(item: $0, now: Self.now) },
                resumeReview: { try await cards.resumeReview(item: $0, now: Self.now) },
                statistics: { try await cards.memoryStatistics(spaceID: $0, now: Self.now) }
            )
        }
    }
}
