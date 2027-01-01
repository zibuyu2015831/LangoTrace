import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@Suite("Reading Markdown block renderer")
struct ReadingMarkdownBlockRendererTests {
    @Test("renderer maps markdown blocks without flattening to one chunk")
    func rendererMapsBlocksWithoutFlattening() {
        let document = ReadingMarkdownParser.parse(
            """
            # Title

            Body with **strong**, *emphasis*, `code`, and [link](https://example.com).

            > Quote

            1. First

            ```swift
            let value = 1
            ```
            """,
            sourceFormat: .markdown
        )

        let rendered = ReadingMarkdownBlockRenderer.render(
            document: document,
            appearance: .default,
            platform: .phone,
            identity: ReadingDocumentRenderIdentity(
                documentID: "doc-1",
                contentRevision: 1,
                structureVersion: 1
            )
        )

        #expect(rendered.blocks.count > 1)
        #expect(rendered.blocks.contains { $0.kind == .heading(level: 1) })
        #expect(rendered.blocks.contains { $0.kind == .paragraph })
        #expect(rendered.blocks.contains { $0.kind == .blockquote })
        #expect(rendered.blocks.contains { $0.kind == .orderedList })
        #expect(rendered.blocks.contains { $0.kind == .codeBlock(language: "swift") })
        #expect(rendered.inlineRuns.contains { $0.role == .strong })
        #expect(rendered.inlineRuns.contains { $0.role == .inlineCode })
        #expect(rendered.inlineRuns.contains { $0.role == .link })
    }

    @Test("dynamic type changes style without changing source identity")
    func dynamicTypeChangesStyleWithoutChangingSourceIdentity() {
        let document = ReadingMarkdownParser.parse("# Title\n\nこんにちは café שלום", sourceFormat: .markdown)
        var compact = ReadingAppearanceProfile.default
        compact.lineSpacing = 4
        var accessible = ReadingAppearanceProfile.default
        accessible.lineSpacing = 8

        let first = ReadingMarkdownBlockRenderer.render(
            document: document,
            appearance: compact,
            platform: .phone,
            identity: ReadingDocumentRenderIdentity(
                documentID: "doc-1",
                contentRevision: 1,
                structureVersion: 1
            )
        )
        let second = ReadingMarkdownBlockRenderer.render(
            document: document,
            appearance: accessible,
            platform: .phone,
            identity: ReadingDocumentRenderIdentity(
                documentID: "doc-1",
                contentRevision: 1,
                structureVersion: 1
            )
        )

        #expect(first.blocks.map(\.id) == second.blocks.map(\.id))
        #expect(first.blocks.map(\.sourceRangeDescription) == second.blocks.map(\.sourceRangeDescription))
        #expect(first.style.lineSpacing == 4)
        #expect(second.style.lineSpacing == 8)
        #expect(second.style.colorRoles.contains(.darkModeBackground))
    }
}

extension ReadingMarkdownBlockRendererTests {
    @Test("Long articles prepare the document once, outside the sentence map")
    func preparesContextOnce() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = root.appendingPathComponent("Sources/LangoTraceUI/ReadingMarkdownBlockRenderer.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let prepared = try #require(source.range(of: "ReadingDocumentContext("))
        let loop = try #require(source.range(of: "document.blocks.enumerated()"))
        #expect(prepared.lowerBound < loop.lowerBound)
        #expect(!source.contains("fullDocumentText: context."))
    }

    @Test("A long document preserves sentence context and the first and last paragraph limits")
    func adjacentOnly() throws {
        let padding = String(repeating: "語", count: 650)
        let text = ["First.", padding, "Hello. Read me. Goodbye.", padding, "Last."].joined(separator: "\n\n")
        let rendered = render(text)
        let first = try #require(rendered.blocks.first?.sentences.first?.selection)
        let last = try #require(rendered.blocks.last?.sentences.last?.selection)
        #expect(first.contextMode == .currentParagraph)
        #expect(last.contextMode == .currentParagraph)
        let middle = try #require(rendered.blocks.flatMap(\.sentences).first { $0.text == "Read me." }?.selection)
        #expect(middle.previousSentence == "Hello.")
        #expect(middle.nextSentence == "Goodbye.")
        #expect(middle.contextMode == .adjacentParagraphs)
        #expect(middle.contextText == [padding, "Hello. Read me. Goodbye.", padding].joined(separator: "\n\n"))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_READING_BENCHMARK"] == "1"))
    func benchmarkReadingRender() throws {
        for count in [32, 128, 768] {
            let text = (0 ..< count).map { "Paragraph \($0) café. Next sentence." }.joined(separator: "\n\n")
            let sample = render(text)
            let reference = try #require(sample.blocks.last?.sentences.last?.selection)
            var times = [Double]()
            for _ in 0 ..< 3 {
                let start = DispatchTime.now().uptimeNanoseconds
                let result = render(text)
                times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                #expect(result.blocks.count == count)
                #expect(result.blocks.last?.sentences.last?.selection == reference)
                #expect(result.blocks.allSatisfy { $0.sentences.count == 2 })
            }
            print("render-sample blocks=\(count) median-ms=\(times.sorted()[1])")
        }
    }

    private func render(_ text: String) -> ReadingDocumentPresentation {
        ReadingMarkdownBlockRenderer.render(
            document: ReadingMarkdownParser.parse(text, sourceFormat: .markdown),
            appearance: .default, platform: .phone,
            identity: .init(documentID: "demo", contentRevision: 3, structureVersion: 2)
        )
    }
}
