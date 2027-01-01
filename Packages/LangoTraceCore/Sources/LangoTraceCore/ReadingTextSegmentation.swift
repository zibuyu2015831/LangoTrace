import Foundation

public struct ReadingTextChunk: Equatable, Sendable {
    public var id: String
    public var documentID: String
    public var contentRevision: Int
    public var text: String
    public var range: TextUnitRange

    public init(
        id: String,
        documentID: String,
        contentRevision: Int,
        text: String,
        range: TextUnitRange
    ) {
        self.id = id
        self.documentID = documentID
        self.contentRevision = contentRevision
        self.text = text
        self.range = range
    }
}

public struct ReadingSelection: Equatable, Sendable {
    public var documentID: String
    public var contentRevision: Int
    public var selectedText: String
    public var contextText: String
    public var characterOffset: Int
    public var characterLength: Int

    public init(
        documentID: String,
        contentRevision: Int,
        selectedText: String,
        contextText: String,
        characterOffset: Int,
        characterLength: Int? = nil
    ) {
        self.documentID = documentID
        self.contentRevision = contentRevision
        self.selectedText = selectedText
        self.contextText = contextText
        self.characterOffset = characterOffset
        self.characterLength = characterLength ?? selectedText.count
    }
}

public enum ReadingSelectionScope: String, Codable, Equatable, Hashable, Sendable {
    case sentence
    case textFragment = "text_fragment"
}

public enum ReadingContextMode: String, Equatable, Hashable, Sendable {
    case fullDocument = "full_document"
    case adjacentParagraphs = "adjacent_paragraphs"
    case currentParagraph = "current_paragraph"
}

public struct ReadingSentenceSegment: Equatable, Sendable {
    public var id: String
    public var documentID: String
    public var contentRevision: Int
    public var structureVersion: Int
    public var blockID: String
    public var paragraphIndex: Int
    public var sentenceIndex: Int
    public var text: String
    public var containingParagraph: String
    /// UTF-16 code units in the containing block, matching NSString and stored sentence rows.
    public var characterOffset: Int
    public var characterLength: Int

    public init(
        id: String,
        documentID: String,
        contentRevision: Int,
        structureVersion: Int,
        blockID: String,
        paragraphIndex: Int,
        sentenceIndex: Int,
        text: String,
        containingParagraph: String,
        characterOffset: Int,
        characterLength: Int
    ) {
        self.id = id
        self.documentID = documentID
        self.contentRevision = contentRevision
        self.structureVersion = structureVersion
        self.blockID = blockID
        self.paragraphIndex = paragraphIndex
        self.sentenceIndex = sentenceIndex
        self.text = text
        self.containingParagraph = containingParagraph
        self.characterOffset = characterOffset
        self.characterLength = characterLength
    }
}

public struct ReadingSelectionContext: Equatable, Sendable {
    public var sourceAnchorID: String
    public var blockID: String
    public var sentenceID: String
    public var selectionScope: ReadingSelectionScope
    public var selectedText: String
    public var selectedTextHash: String
    /// Block-relative UTF-16 units for sentences and Swift Characters for manual fragments.
    public var characterOffset: Int
    public var characterLength: Int
    public var containingSentence: String
    public var previousSentence: String?
    public var nextSentence: String?
    public var containingParagraph: String
    public var contextMode: ReadingContextMode
    public var contextText: String

    public init(
        sourceAnchorID: String,
        blockID: String,
        sentenceID: String,
        selectionScope: ReadingSelectionScope,
        selectedText: String,
        selectedTextHash: String,
        characterOffset: Int,
        characterLength: Int,
        containingSentence: String,
        previousSentence: String?,
        nextSentence: String?,
        containingParagraph: String,
        contextMode: ReadingContextMode,
        contextText: String
    ) {
        self.sourceAnchorID = sourceAnchorID
        self.blockID = blockID
        self.sentenceID = sentenceID
        self.selectionScope = selectionScope
        self.selectedText = selectedText
        self.selectedTextHash = selectedTextHash
        self.characterOffset = characterOffset
        self.characterLength = characterLength
        self.containingSentence = containingSentence
        self.previousSentence = previousSentence
        self.nextSentence = nextSentence
        self.containingParagraph = containingParagraph
        self.contextMode = contextMode
        self.contextText = contextText
    }
}

public struct ReadingFragmentSelectionInput: Sendable {
    public var selectedText: String
    public var blockID: String
    /// Swift Characters relative to the beginning of the rendered block.
    public var characterOffset: Int
    public var characterLength: Int
    public var precomputedSentences: [ReadingSentenceSegment]
    public var documentID: String
    public var contentRevision: Int
    public var structureVersion: Int
    public var paragraphs: [ReadingTextChunk]
    public var fullDocumentText: String

    public init(
        selectedText: String,
        blockID: String,
        characterOffset: Int,
        characterLength: Int,
        precomputedSentences: [ReadingSentenceSegment],
        documentID: String,
        contentRevision: Int,
        structureVersion: Int,
        paragraphs: [ReadingTextChunk],
        fullDocumentText: String
    ) {
        self.selectedText = selectedText
        self.blockID = blockID
        self.characterOffset = characterOffset
        self.characterLength = characterLength
        self.precomputedSentences = precomputedSentences
        self.documentID = documentID
        self.contentRevision = contentRevision
        self.structureVersion = structureVersion
        self.paragraphs = paragraphs
        self.fullDocumentText = fullDocumentText
    }
}

/// Immutable input for all selections produced during one document render.
/// Keep empty blocks in place so a block index always addresses the same paragraph.
public struct ReadingDocumentContext: Sendable {
    private let shortDocument: String?
    private let paragraphs: [String]

    public init(paragraphs: [String], fullDocumentText: String) {
        let normalized = fullDocumentText.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.count <= 1200 {
            shortDocument = normalized
            self.paragraphs = []
        } else {
            shortDocument = nil
            self.paragraphs = paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
    }

    func window(at index: Int, current: String) -> (mode: ReadingContextMode, text: String) {
        if let shortDocument { return (.fullDocument, shortDocument) }
        guard index > 0, index < paragraphs.count - 1 else { return (.currentParagraph, current) }
        return (.adjacentParagraphs, "\(paragraphs[index - 1])\n\n\(current)\n\n\(paragraphs[index + 1])")
    }
}

public enum ReadingTextSegmenter {
    public static func segmentParagraphs(
        _ text: String,
        documentID: String,
        contentRevision: Int
    ) -> [ReadingTextChunk] {
        var chunks: [ReadingTextChunk] = []
        var chunkIndex = 0
        var paragraphStart = text.startIndex

        func appendParagraph(upTo end: String.Index) {
            let rawRange = paragraphStart ..< end
            let trimmed = text[rawRange].trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                chunkIndex += 1
                chunks.append(ReadingTextChunk(
                    id: "\(documentID)-paragraph-\(chunkIndex)",
                    documentID: documentID,
                    contentRevision: contentRevision,
                    text: String(text[rawRange]),
                    range: TextUnitRange(rawRange, in: text)
                ))
            }
            paragraphStart = end
        }

        var currentIndex = text.startIndex
        while currentIndex < text.endIndex {
            if isLineBreak(text[currentIndex]) {
                let nextIndex = text.index(after: currentIndex)
                if nextIndex < text.endIndex, isLineBreak(text[nextIndex]) {
                    appendParagraph(upTo: currentIndex)
                    paragraphStart = text.index(after: nextIndex)
                    currentIndex = paragraphStart
                    continue
                }
            }
            currentIndex = text.index(after: currentIndex)
        }
        appendParagraph(upTo: text.endIndex)
        return chunks
    }

    /// Treats "\n", "\r\n", and lone "\r" as one line break each. "\r\n" is a single grapheme
    /// cluster, so CRLF documents segment into paragraphs without rewriting the input string
    /// and all chunk ranges keep pointing into the original text.
    private static func isLineBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r\n" || character == "\r"
    }

    public static func segmentSentences(
        _ text: String,
        documentID: String,
        contentRevision: Int,
        structureVersion: Int,
        blockID: String,
        paragraphIndex: Int = 0
    ) -> [ReadingSentenceSegment] {
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var segments: [ReadingSentenceSegment] = []

        nsText.enumerateSubstrings(in: fullRange, options: [.bySentences, .substringNotRequired]) { _, range, _, _ in
            let sentenceText = nsText.substring(with: range)
            let trimmedSentence = sentenceText.trimmingCharacters(in: .whitespacesAndNewlines)

            guard !trimmedSentence.isEmpty else { return }

            // Find the actual UTF-16 offset of the trimmed part within the original block.
            // range.location is in UTF-16 units (NSString convention); leading whitespace
            // must also be measured in UTF-16 units to keep units consistent.
            let leadingWhitespace = sentenceText.prefix(while: { $0.isWhitespace || $0.isNewline })
            let leadingWhitespaceUTF16Count = leadingWhitespace.utf16.count
            let characterOffset = range.location + leadingWhitespaceUTF16Count
            let characterLength = trimmedSentence.utf16.count

            let sentenceIndex = segments.count
            segments.append(ReadingSentenceSegment(
                id: "\(blockID)-sentence-\(sentenceIndex)",
                documentID: documentID,
                contentRevision: contentRevision,
                structureVersion: structureVersion,
                blockID: blockID,
                paragraphIndex: paragraphIndex,
                sentenceIndex: sentenceIndex,
                text: trimmedSentence,
                containingParagraph: text,
                characterOffset: characterOffset,
                characterLength: characterLength
            ))
        }

        if segments.isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            return [
                ReadingSentenceSegment(
                    id: "\(blockID)-sentence-0",
                    documentID: documentID,
                    contentRevision: contentRevision,
                    structureVersion: structureVersion,
                    blockID: blockID,
                    paragraphIndex: paragraphIndex,
                    sentenceIndex: 0,
                    text: trimmed,
                    containingParagraph: text,
                    characterOffset: 0,
                    characterLength: trimmed.utf16.count
                ),
            ]
        }

        return segments
    }

    private static func containingSentenceIndex(_ input: ReadingFragmentSelectionInput) -> Int? {
        let sentences = input.precomputedSentences
        guard let block = sentences.first?.containingParagraph,
              input.characterOffset >= 0, input.characterOffset <= block.utf8.count,
              input.characterLength > 0, input.characterLength <= block.utf8.count,
              let start = block.index(block.startIndex, offsetBy: input.characterOffset, limitedBy: block.endIndex)
        else { return nil }

        func index(at point: String.Index) -> Int? {
            let position = point.utf16Offset(in: block)
            return sentences.firstIndex {
                $0.characterOffset >= 0 && $0.characterOffset <= position &&
                    position - $0.characterOffset < $0.characterLength
            }
        }

        if let match = index(at: start) { return match }
        // A drag can start in the gap between sentences. Compute the midpoint in
        // Characters before converting it, so it never splits a grapheme.
        guard let midpoint = block.index(start, offsetBy: input.characterLength / 2, limitedBy: block.endIndex)
        else { return nil }
        return index(at: midpoint)
    }

    public static func makeFragmentSelectionContext(
        input: ReadingFragmentSelectionInput
    ) -> ReadingSelectionContext {
        let sentences = input.precomputedSentences
        let sentenceID: String
        let containingSentence: String
        var previousSentence: String?
        var nextSentence: String?

        if let index = containingSentenceIndex(input) {
            sentenceID = sentences[index].id
            containingSentence = sentences[index].text
            if index > 0 { previousSentence = sentences[index - 1].text }
            if index + 1 < sentences.count { nextSentence = sentences[index + 1].text }
        } else {
            // Fallback: use the block's full text as containing sentence
            let trimmed = input.fullDocumentText.trimmingCharacters(in: .whitespacesAndNewlines)
            sentenceID = "\(input.blockID)-fragment"
            containingSentence = trimmed
            previousSentence = nil
            nextSentence = nil
        }

        let context = ReadingDocumentContext(
            paragraphs: input.paragraphs.map(\.text), fullDocumentText: input.fullDocumentText
        )
        let (contextMode, contextText) = context.window(
            at: input.precomputedSentences.first?.paragraphIndex ?? 0, current: containingSentence
        )

        let selectedTextHash = StableHashing.sha256Hex(input.selectedText)
        return ReadingSelectionContext(
            sourceAnchorID: sourceAnchorID(
                documentID: input.documentID,
                contentRevision: input.contentRevision,
                structureVersion: input.structureVersion,
                blockID: input.blockID,
                sentenceID: sentenceID,
                selectedTextHash: selectedTextHash,
                characterOffset: input.characterOffset,
                characterLength: input.characterLength
            ),
            blockID: input.blockID,
            sentenceID: sentenceID,
            selectionScope: .textFragment,
            selectedText: input.selectedText,
            selectedTextHash: selectedTextHash,
            characterOffset: input.characterOffset,
            characterLength: input.characterLength,
            containingSentence: containingSentence,
            previousSentence: previousSentence,
            nextSentence: nextSentence,
            containingParagraph: containingSentence,
            contextMode: contextMode,
            contextText: contextText
        )
    }

    public static func makeSentenceSelectionContext(
        _ sentence: ReadingSentenceSegment,
        documentID: String,
        contentRevision: Int,
        structureVersion: Int,
        paragraphs: [ReadingTextChunk],
        fullDocumentText: String,
        precomputedSentences: [ReadingSentenceSegment]? = nil
    ) -> ReadingSelectionContext {
        makeSentenceSelectionContext(
            sentence, documentID: documentID, contentRevision: contentRevision, structureVersion: structureVersion,
            context: ReadingDocumentContext(paragraphs: paragraphs.map(\.text), fullDocumentText: fullDocumentText),
            precomputedSentences: precomputedSentences
        )
    }

    public static func makeSentenceSelectionContext(
        _ sentence: ReadingSentenceSegment,
        documentID: String,
        contentRevision: Int,
        structureVersion: Int,
        context: ReadingDocumentContext,
        precomputedSentences: [ReadingSentenceSegment]? = nil
    ) -> ReadingSelectionContext {
        let currentParagraph = sentence.containingParagraph
        let sentencesInParagraph = precomputedSentences ?? segmentSentences(
            currentParagraph,
            documentID: documentID,
            contentRevision: contentRevision,
            structureVersion: structureVersion,
            blockID: sentence.blockID,
            paragraphIndex: sentence.paragraphIndex
        )

        var previousSentence: String?
        var nextSentence: String?

        let index = sentence.sentenceIndex
        let matches = sentencesInParagraph.indices.contains(index) && sentencesInParagraph[index].id == sentence.id
        if let idx = matches ? index : sentencesInParagraph.firstIndex(where: { $0.id == sentence.id }) {
            if idx > 0 {
                previousSentence = sentencesInParagraph[idx - 1].text
            }
            if idx < sentencesInParagraph.count - 1 {
                nextSentence = sentencesInParagraph[idx + 1].text
            }
        }

        let (contextMode, contextText) = context.window(at: sentence.paragraphIndex, current: currentParagraph)
        let selectedTextHash = StableHashing.sha256Hex(sentence.text)
        return ReadingSelectionContext(
            sourceAnchorID: sourceAnchorID(
                documentID: documentID,
                contentRevision: contentRevision,
                structureVersion: structureVersion,
                blockID: sentence.blockID,
                sentenceID: sentence.id,
                selectedTextHash: selectedTextHash,
                characterOffset: sentence.characterOffset,
                characterLength: sentence.characterLength
            ),
            blockID: sentence.blockID,
            sentenceID: sentence.id,
            selectionScope: .sentence,
            selectedText: sentence.text,
            selectedTextHash: selectedTextHash,
            characterOffset: sentence.characterOffset,
            characterLength: sentence.characterLength,
            containingSentence: sentence.text,
            previousSentence: previousSentence,
            nextSentence: nextSentence,
            containingParagraph: currentParagraph,
            contextMode: contextMode,
            contextText: contextText
        )
    }

    public static func sourceAnchorID(
        documentID: String,
        contentRevision: Int,
        structureVersion: Int,
        blockID: String,
        sentenceID: String,
        selectedTextHash: String,
        characterOffset: Int,
        characterLength: Int
    ) -> String {
        let components = [
            documentID,
            "\(contentRevision)",
            "\(structureVersion)",
            blockID,
            sentenceID,
            selectedTextHash,
            "\(characterOffset)",
            "\(characterLength)",
        ]
        return StableHashing.sha256Hex(components.joined(separator: "|"))
    }
}
