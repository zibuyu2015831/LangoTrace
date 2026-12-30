import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Reading document store cache consistency")
struct ReadingCacheConsistencyTests {
    @Test("cache writes remain ordered across regenerate")
    func cacheWritesRemainOrderedAcrossRegenerate() async {
        let repository = OrderedReadingExplanationCacheRepository()
        let controlled = ControlledCacheExplanationAction()
        let store = ReadingDocumentStore(
            documentID: "doc-1",
            spaceID: "space-1",
            explanationAction: controlled.explain,
            ttsAction: { _ in .cancelled },
            cacheStorage: repository
        )
        store.selectText("ticket", sentenceID: "s1")
        store.explainSelection()
        await controlled.waitForRequestCount(1)
        await controlled.complete(.success(.cacheConsistencySample(selection: "old")))
        while store.explanationState == .loading {
            await Task.yield()
        }
        await repository.waitForFirstInsert()

        store.regenerateExplanation()
        await controlled.waitForRequestCount(2)
        await controlled.complete(.success(.cacheConsistencySample(selection: "new")))
        while store.explanationState == .loading {
            await Task.yield()
        }

        #expect(await repository.operations() == ["insert:old"])
        await repository.releaseFirstInsert()
        await repository.waitForOperationCount(3)
        #expect(await repository.operations() == ["insert:old", "delete", "insert:new"])
    }

    @Test("slow cache load does not erase a fresh explanation")
    func slowCacheLoadDoesNotEraseFreshExplanation() async {
        let repository = GatedReadingExplanationCacheRepository(
            explainedSentenceIDsByDocumentID: ["doc-2": ["database-sentence"]]
        )
        let controlled = ControlledCacheExplanationAction()
        let store = ReadingDocumentStore(
            documentID: "doc-1",
            spaceID: "space-1",
            explanationAction: controlled.explain,
            ttsAction: { _ in .cancelled },
            cacheStorage: repository
        )

        store.replaceDocument(documentID: "doc-2", spaceID: "space-1")
        await repository.waitForLoadCount(1)

        store.selectText("fresh", sentenceID: "fresh-sentence")
        store.explainSelection()
        await controlled.waitForRequestCount(1)
        await controlled.complete(.success(.cacheConsistencySample(selection: "fresh")))
        while store.explanationState == .loading {
            await Task.yield()
        }
        #expect(store.explanationCache.values.contains { $0.result.selection == "fresh" })

        await repository.releaseLoad(documentID: "doc-2")
        for _ in 0 ..< 100 {
            if store.explainedSentenceIDs.contains("database-sentence") { break }
            await Task.yield()
        }

        #expect(store.explainedSentenceIDs.contains("database-sentence"))
        #expect(store.explanationCache.values.contains { $0.result.selection == "fresh" })
    }
}

private actor OrderedReadingExplanationCacheRepository: ReadingExplanationCacheRepositoryProtocol {
    private var recordedOperations: [String] = []
    private var firstInsertContinuation: CheckedContinuation<Void, Never>?
    private var firstInsertStarted = false

    func insert(_ entry: ReadingExplanationCacheEntry) async throws {
        recordedOperations.append("insert:\(entry.result.selection)")
        if !firstInsertStarted {
            firstInsertStarted = true
            await withCheckedContinuation { continuation in
                firstInsertContinuation = continuation
            }
        }
    }

    func lookup(
        documentID _: String,
        sourceAnchorID _: String,
        mode _: ExplanationLanguageMode
    ) async throws -> ReadingExplanationCacheEntry? {
        nil
    }

    func lookupBySentenceID(
        documentID _: String,
        contentRevision _: Int,
        sentenceID _: String
    ) async throws -> ReadingExplanationCacheEntry? {
        nil
    }

    func loadExplainedSentenceIDs(
        documentID _: String,
        contentRevision _: Int
    ) async throws -> Set<String> {
        []
    }

    func delete(id _: String) async throws {
        recordedOperations.append("delete")
    }

    func pruneStale(documentID _: String, currentContentRevision _: Int) async throws {}

    func waitForFirstInsert() async {
        while !firstInsertStarted {
            await Task.yield()
        }
    }

    func releaseFirstInsert() {
        firstInsertContinuation?.resume()
        firstInsertContinuation = nil
    }

    func waitForOperationCount(_ count: Int) async {
        while recordedOperations.count < count {
            await Task.yield()
        }
    }

    func operations() -> [String] {
        recordedOperations
    }
}

extension ControlledCacheExplanationAction {
    func waitForRequestCount(_ count: Int) async {
        while requestCount() < count {
            await Task.yield()
        }
    }
}

private extension ReadingSelectionExplanationResult {
    static func cacheConsistencySample(selection: String) -> ReadingSelectionExplanationResult {
        ReadingSelectionExplanationResult(
            schemaVersion: "reading_selection_explanation.v3",
            selection: selection,
            shortExplanation: "Explanation for \(selection)",
            meaningInNativeLanguage: "释义",
            usageNote: "Usage note.",
            exampleSentence: "Example sentence.",
            grammaticalNote: "Noun."
        )
    }
}
