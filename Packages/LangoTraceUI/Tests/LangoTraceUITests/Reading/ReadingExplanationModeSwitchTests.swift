import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Reading explanation mode switch (Phase 4)", .serialized)
struct ReadingExplanationModeSwitchTests {
    // MARK: - switchExplanationMode without a selection

    @Test("switchExplanationMode updates currentExplanationMode without selection")
    func switchModeNoSelection() {
        let store = makeStore(level: "A1")
        #expect(store.currentExplanationMode == .sourceLanguage)
        store.switchExplanationMode(.targetImmersion)
        #expect(store.currentExplanationMode == .targetImmersion)
    }

    @Test("switchExplanationMode to same mode is a no-op")
    func switchModeToSameIsNoOp() async {
        let explanation = CapturingReadingExplanationAction()
        let store = makeStore(level: "B2", explanationAction: explanation.explain)
        store.selectText("word", sentenceID: "s1")
        store.explainSelection()
        await explanation.waitForRequestCount(1)

        let countBefore = await explanation.requests.count
        store.switchExplanationMode(.bilingualBridge)
        await store.explanationTask?.value
        let countAfter = await explanation.requests.count
        #expect(countAfter == countBefore)
    }

    // MARK: - switchExplanationMode with an active selection re-issues request

    @Test("switchExplanationMode with selection triggers new explanation request")
    func switchModeWithSelectionTriggersRequest() async {
        let explanation = CapturingReadingExplanationAction()
        let store = makeStore(level: "A1", explanationAction: explanation.explain)
        store.selectText("reading", sentenceID: "s1")

        store.switchExplanationMode(.bilingualBridge)
        await explanation.waitForRequestCount(1)

        let request = await explanation.requests.last
        #expect(request?.explanationLanguageMode == .bilingualBridge)
        #expect(store.currentExplanationMode == .bilingualBridge)
    }

    @Test("switching mode back to cached mode is a cache hit — no new request")
    func switchModeBackToCachedHitsCache() async {
        let explanation = CapturingReadingExplanationAction()
        let store = makeStore(level: "B1", explanationAction: explanation.explain)
        store.selectText("context", sentenceID: "s1")

        // First explain at bilingualBridge (default for B1)
        store.explainSelection()
        await store.explanationTask?.value
        #expect(store.explanationSource != .cache)

        // Switch to sourceLanguage — new request
        store.switchExplanationMode(.sourceLanguage)
        await store.explanationTask?.value

        // Switch back to bilingualBridge — should hit cache
        store.switchExplanationMode(.bilingualBridge)
        await store.explanationTask?.value
        let total = await explanation.requests.count
        #expect(total == 2) // no third request
        #expect(store.explanationSource == .cache)
    }

    // MARK: - replaceDocument resets mode to Level-derived default

    @Test("replaceDocument resets currentExplanationMode to Level-derived default")
    func replaceDocumentResetsMode() {
        let store = makeStore(level: "C1")
        #expect(store.currentExplanationMode == .targetImmersion)
        store.switchExplanationMode(.sourceLanguage)
        #expect(store.currentExplanationMode == .sourceLanguage)
        store.replaceDocument(documentID: "doc-2", spaceID: "space-1")
        #expect(store.currentExplanationMode == .targetImmersion)
    }

    // MARK: - Helpers

    private func makeStore(
        level: String = "B2",
        explanationAction: @escaping ReadingExplanationAction = { _ in .modeTestSample() }
    ) -> ReadingDocumentStore {
        ReadingDocumentStore(
            documentID: "doc-1",
            spaceID: "space-1",
            proficiencyLevelCode: level,
            explanationAction: explanationAction,
            ttsAction: { _ in .cancelled }
        )
    }
}

// MARK: - Private test helpers

private actor CapturingReadingExplanationAction {
    private(set) var requests: [ReadingExplanationRequest] = []

    func explain(_ request: ReadingExplanationRequest) async throws -> ReadingSelectionExplanationResult {
        requests.append(request)
        return .modeTestSample()
    }

    func waitForRequestCount(_ count: Int) async {
        while requests.count < count {
            await Task.yield()
        }
    }
}

private extension ReadingSelectionExplanationResult {
    static func modeTestSample() -> ReadingSelectionExplanationResult {
        ReadingSelectionExplanationResult(
            schemaVersion: "reading_selection_explanation.v3",
            selection: "word",
            shortExplanation: "Explanation",
            meaningInNativeLanguage: "释义",
            usageNote: "Usage note.",
            exampleSentence: "Example sentence."
        )
    }
}

extension ReadingExplanationModeSwitchTests {
    @Test("Audio and explanation settle independently in either launch order", arguments: [true, false])
    func independentCompletions(audioFirst: Bool) async {
        let store = makeStore()
        store.selectText("word", sentenceID: "s1")
        if audioFirst { store.playSelectionSentence() }
        store.explainSelection()
        if !audioFirst { store.playSelectionSentence() }
        await store.explanationTask?.value
        await store.ttsTask?.value
        #expect(store.audioState == .idle)
        #expect(store.explanationState == .idle)
        #expect(store.explanationResult != nil)
    }

    @Test("An explicit mode change supersedes a slow explanation")
    func switchDuringRequest() async {
        let gate = ReadingMutationGate()
        let store = makeStore { request in
            if request.explanationLanguageMode == .bilingualBridge { await gate.suspend() }
            var response = ReadingSelectionExplanationResult.modeTestSample()
            response.explanationLanguageMode = request.explanationLanguageMode
            return response
        }
        store.selectText("word", sentenceID: "s1")
        store.explainSelection()
        let old = store.explanationTask
        await gate.waitForEntry()
        store.switchExplanationMode(.targetImmersion)
        let current = store.explanationTask
        gate.release.continuation.finish()
        await old?.value
        await current?.value
        #expect(store.explanationResult?.explanationLanguageMode == .targetImmersion)
        #expect(store.explanationState == .idle)
        #expect(store.explanationCache.count == 1)
    }

    @Test("Returning to a cached mode ignores a late failure in a different mode")
    func cachedModeDuringRequest() async {
        let gate = ReadingMutationGate()
        let store = makeStore { request in
            if request.explanationLanguageMode == .targetImmersion {
                await gate.suspend()
                throw ReadingLibraryActionError.unavailable
            }
            return .modeTestSample()
        }
        store.selectText("word", sentenceID: "s1")
        store.explainSelection()
        await store.explanationTask?.value
        store.switchExplanationMode(.targetImmersion)
        let old = store.explanationTask
        await gate.waitForEntry()
        store.switchExplanationMode(.bilingualBridge)
        gate.release.continuation.finish()
        await old?.value
        #expect(store.explanationSource == .cache)
        #expect(store.explanationState == .idle)
        #expect(store.currentExplanationMode == .bilingualBridge)
    }
}

extension ReadingExplanationModeSwitchTests {
    @Test("Clearing before either task starts prevents both provider calls")
    func cancelBeforeStart() async {
        let store = ReadingDocumentStore(
            documentID: "doc", spaceID: "s",
            explanationAction: { _ in
                Issue.record("Cancelled explanation started")
                return .modeTestSample()
            },
            ttsAction: { _ in
                Issue.record("Cancelled playback started")
                return .cancelled
            }
        )
        store.selectText("word", sentenceID: "s1")
        store.playSelectionSentence()
        store.explainSelection()
        store.clearSelection()
        await store.explanationTask?.value
        await store.ttsTask?.value
        #expect(store.explanationState == .idle)
        #expect(store.audioState == .idle)
        #expect(store.explanationCache.isEmpty)
    }

    @Test("Audio failure is not hidden by a simultaneous successful explanation")
    func playbackFailure() async {
        let store = ReadingDocumentStore(
            documentID: "doc", spaceID: "s",
            explanationAction: { _ in .modeTestSample() }, ttsAction: { _ in .failed("fixture") }
        )
        store.selectText("word", sentenceID: "s1")
        store.playSelectionSentence()
        store.explainSelection()
        await store.explanationTask?.value
        await store.ttsTask?.value
        #expect(store.audioState == .failed)
        #expect(store.explanationResult != nil)
        #expect(store.explanationState == .idle)
    }
}
