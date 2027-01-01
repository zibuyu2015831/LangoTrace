import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

private extension ReadingSelectionExplanationResult {
    static func sample(selection: String) -> ReadingSelectionExplanationResult {
        ReadingSelectionExplanationResult(
            schemaVersion: "reading_selection_explanation.v3",
            selection: selection,
            shortExplanation: "Explanation",
            meaningInNativeLanguage: "释义",
            usageNote: "Usage",
            exampleSentence: "Example.",
            grammaticalNote: "Noun, singular."
        )
    }
}

@MainActor
@Suite("Reading document store selection (text fragment)")
struct ReadingDocumentStoreSelectionTests {
    private static func makeStore() -> ReadingDocumentStore {
        ReadingDocumentStore(
            documentID: "doc-1",
            spaceID: "space-1",
            explanationAction: { _ in .sample(selection: "word") },
            ttsAction: { _ in .cancelled }
        )
    }

    private static func makeBlockData() -> (
        blockText: String,
        sentences: [ReadingSentenceSegment],
        paragraphs: [ReadingTextChunk]
    ) {
        let blockText = "The old clocktower had been silent for fifty years. Leo wanted to solve the mystery."
        let sentences = ReadingTextSegmenter.segmentSentences(
            blockText,
            documentID: "doc-1",
            contentRevision: 1,
            structureVersion: 1,
            blockID: "block-1"
        )
        let paragraphs = ReadingTextSegmenter.segmentParagraphs(
            blockText,
            documentID: "doc-1",
            contentRevision: 1
        )
        return (blockText, sentences, paragraphs)
    }

    @Test("selectTextFragment builds selection context with textFragment scope")
    func selectTextFragmentBuildsSelectionContextWithFragmentScope() throws {
        let store = Self.makeStore()
        let (blockText, sentences, paragraphs) = Self.makeBlockData()
        let selectedText = "clocktower"
        let offset = try blockText.distance(
            from: blockText.startIndex,
            to: #require(blockText.range(of: selectedText)?.lowerBound)
        )

        store.selectTextFragment(
            selectedText: selectedText,
            blockID: "block-1",
            characterOffset: offset,
            characterLength: selectedText.count,
            sentences: sentences,
            paragraphs: paragraphs,
            fullDocumentText: blockText
        )

        #expect(store.selectedSelection?.selectionScope == .textFragment)
        #expect(store.selectedText == selectedText)
    }

    @Test("selectTextFragment clears existing explanation result")
    func selectTextFragmentClearsExistingExplanationResult() async throws {
        let store = Self.makeStore()
        let (blockText, sentences, paragraphs) = Self.makeBlockData()

        // First selection: trigger explain and fake a result via selectSelection directly
        store.selectText("first word", sentenceID: "s1")
        store.explainSelection()
        // Drive the explanation to completion synchronously via a stub
        await Task.yield()

        // Simulate having a result by selecting a pre-built context with known state
        store.selectText("prior selection", sentenceID: "prior-s")
        // Inject a fake result by going through the explanation path
        // Since we can't easily inject an explanationResult, instead verify
        // that after selectTextFragment the explanationState resets to idle
        store.explainSelection()
        await Task.yield()

        let selectedText = "clocktower"
        let offset = try blockText.distance(
            from: blockText.startIndex,
            to: #require(blockText.range(of: selectedText)?.lowerBound)
        )
        store.selectTextFragment(
            selectedText: selectedText,
            blockID: "block-1",
            characterOffset: offset,
            characterLength: selectedText.count,
            sentences: sentences,
            paragraphs: paragraphs,
            fullDocumentText: blockText
        )

        #expect(store.explanationResult == nil)
        #expect(store.explanationState == .idle)
    }

    @Test("selectTextFragment updates selectedText and selectedSentenceID")
    func selectTextFragmentUpdatesSelectedTextAndSentenceID() throws {
        let store = Self.makeStore()
        let (blockText, sentences, paragraphs) = Self.makeBlockData()
        let selectedText = "Leo"
        let offset = try blockText.distance(
            from: blockText.startIndex,
            to: #require(blockText.range(of: selectedText)?.lowerBound)
        )

        store.selectTextFragment(
            selectedText: selectedText,
            blockID: "block-1",
            characterOffset: offset,
            characterLength: selectedText.count,
            sentences: sentences,
            paragraphs: paragraphs,
            fullDocumentText: blockText
        )

        #expect(store.selectedText == selectedText)
        let expectedSentenceID = sentences.first(where: {
            $0.characterOffset <= offset && offset < $0.characterOffset + $0.characterLength
        })?.id
        #expect(store.selectedSentenceID == expectedSentenceID)
    }

    @Test("selectTextFragment convenience overload reconstructs sentence data from presentation layer")
    func selectTextFragmentConvenienceOverloadWorksFromPresentationLayer() throws {
        let store = Self.makeStore()
        let (blockText, sentences, paragraphs) = Self.makeBlockData()
        let sentencePresentations = sentences.map { seg in
            ReadingSentencePresentation(
                id: seg.id,
                blockID: seg.blockID,
                sentenceIndex: seg.sentenceIndex,
                text: seg.text,
                selection: ReadingTextSegmenter.makeSentenceSelectionContext(
                    seg,
                    documentID: "doc-1",
                    contentRevision: 1,
                    structureVersion: 1,
                    paragraphs: paragraphs,
                    fullDocumentText: blockText
                )
            )
        }
        let selectedText = "clocktower"
        let offset = try blockText.distance(
            from: blockText.startIndex,
            to: #require(blockText.range(of: selectedText)?.lowerBound)
        )

        store.selectTextFragment(
            selectedText: selectedText,
            blockID: "block-1",
            characterOffset: offset,
            characterLength: selectedText.count,
            sentencePresentations: sentencePresentations,
            blockText: blockText
        )

        #expect(store.selectedSelection?.selectionScope == .textFragment)
        #expect(store.selectedText == selectedText)
    }

    @Test("clearSelection resets all selection state after selectTextFragment")
    func clearSelectionResetsAfterFragmentSelection() {
        let store = Self.makeStore()
        let (blockText, sentences, paragraphs) = Self.makeBlockData()
        store.selectTextFragment(
            selectedText: "clocktower",
            blockID: "block-1",
            characterOffset: 8,
            characterLength: 10,
            sentences: sentences,
            paragraphs: paragraphs,
            fullDocumentText: blockText
        )

        store.clearSelection()

        #expect(store.selectedSelection == nil)
        #expect(store.selectedText == nil)
        #expect(store.selectedSentenceID == nil)
        #expect(store.explanationState == .idle)
    }
}

extension ReadingDocumentStoreSelectionTests {
    @Test("A committed fragment and an explained sentence highlight the correct native ranges")
    func mixedSelectionUnits() throws {
        let text = "Second 👩🏽‍💻. Second word. Last."
        let presentation = ReadingMarkdownBlockRenderer.render(
            document: ReadingMarkdownParser.parse(text, sourceFormat: .plainText),
            appearance: .default, platform: .phone,
            identity: .init(documentID: "doc-1", contentRevision: 1, structureVersion: 1)
        )
        let block = try #require(presentation.blocks.first)
        let second = try #require(block.sentences.dropFirst().first)
        let expected = (text as NSString).range(of: "Second word.")
        #expect(second.selection.nativeRange(in: text) == expected)
        #expect(second.selection.nativeRange(in: "This changed elsewhere.") == nil)
        let word = (text as NSString).range(of: "Second", options: .backwards)
        let fragment = try #require(characterRange(from: word, in: text))
        let store = Self.makeStore()
        store.selectTextFragment(
            selectedText: "Second", blockID: block.id,
            characterOffset: fragment.offset, characterLength: fragment.length,
            sentencePresentations: block.sentences, blockText: text
        )
        var selection = try #require(store.selectedSelection)
        #expect(selection.sentenceID == second.id)
        #expect(selection.containingSentence == "Second word.")
        #expect(selection.nativeRange(in: text) == word)
        #expect(selection.nativeRange(in: text.replacingOccurrences(of: "Second", with: "Before")) == nil)
        selection.characterOffset = -1
        #expect(selection.nativeRange(in: text) == nil)
        var broken = second.selection
        broken.characterOffset = (text as NSString).range(of: "👩🏽‍💻").location + 1
        broken.characterLength = 1
        #expect(broken.nativeRange(in: text) == nil)
        broken.characterOffset = Int.max
        #expect(broken.nativeRange(in: text) == nil)
    }
}
