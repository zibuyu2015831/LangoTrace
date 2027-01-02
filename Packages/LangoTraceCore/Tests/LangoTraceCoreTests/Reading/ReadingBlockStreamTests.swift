import Foundation
@testable import LangoTraceCore
import Testing

@Suite("Reading structure stream")
struct ReadingBlockStreamTests {
    @Test("Measure individual stages of reading structure construction",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_READING_BLOCK_SAMPLE"] == "1"))
    func measure() throws {
        for (kind, text) in [
            ("long", String(repeating: "reading ", count: 131_072)),
            ("many", String(repeating: "## 一段 **new** text.\r\n", count: 10000)),
        ] {
            var count = 0
            func sample(_ stage: String, _ op: () throws -> Int) rethrows {
                var times: [Duration] = []
                for _ in 0 ..< 4 {
                    let start = ContinuousClock.now
                    count = try op()
                    times.append(start.duration(to: .now))
                }
                print("READ_BLOCK kind=\(kind) step=\(stage) bytes=\(text.utf8.count) count=\(count)"
                    + " median=\(times.dropFirst().sorted()[1])")
            }
            sample("words") { ReadingWordCounter.wordCount(for: text, languageCode: "en") }
            sample("render") { ReadingMarkdownParser.parse(text, sourceFormat: .markdown).blocks.count }
            try sample("storage") {
                var length = 0
                try ReadingMarkdownParser.forEachBlock(in: text) { _, value, _ in length += value.utf8.count }
                return length
            }
            if kind == "long" {
                sample("sentences") {
                    ReadingTextSegmenter.segmentSentences(
                        text, documentID: "d", contentRevision: 1, structureVersion: 1, blockID: "b"
                    ).count
                }
            }
        }
    }
}

extension ReadingBlockStreamTests {
    @Test("Rendered Markdown keeps closed and open fences, rules and original code unit ranges")
    func fences() throws {
        let body = "  # 🌙\r\n\r---\n```swift\r\n*hello*\r\n```\r\n```\r*hello*\n"
        let rendered = ReadingMarkdownParser.parse(body, sourceFormat: .markdown)
        #expect(rendered.blocks.map(\.id) == ["block-1", "block-2", "block-3", "block-4"])
        #expect(rendered.plainText == "🌙\n*hello*\n*hello*\n")
        let sources = try rendered.blocks.map { block in
            let range = try #require(block.sourceRange?.toRange(in: body))
            return String(body[range])
        }
        #expect(sources == ["  # 🌙", "---", "```swift\r\n*hello*\r\n```", "```\r*hello*\n"])
        #expect(rendered.blocks.map { $0.inlineRuns.map(\.kind) } == [[.plain], [], [.plain], [.plain, .emphasis]])
    }

    @Test("Both storage and presentation keep Unicode ranges at scan window boundaries")
    func scanBoundaries() throws {
        for size in [65532, 65534, 65535, 65536, 65537] {
            let first = String(repeating: "a", count: size)
            let body = first + "\r\n  \r\n## 🧑🏿‍🚀\r東京\u{2028}é\n  12. cafe\u{301}  \n\n---"
            let blocks = ReadingMarkdownParser.parse(body, sourceFormat: .plainText).blocks
            #expect(blocks.map(\.kind) == [.paragraph, .heading(level: 2), .paragraph, .orderedList, .horizontalRule])
            var sources: [String] = []
            try ReadingMarkdownParser.forEachBlock(in: body) { kind, text, range in
                let index = sources.count
                let block = try #require(blocks.indices.contains(index) ? blocks[index] : nil)
                #expect(kind == block.kind)
                #expect(text.utf8.elementsEqual(block.text.utf8))
                #expect(range == block.sourceRange)
                sources.append((body as NSString).substring(with: range.toNSRange))
            }
            #expect(sources == [first, "## 🧑🏿‍🚀", "東京\u{2028}é", "  12. cafe\u{301}  ", "---"])
        }
    }

    @Test("Cancellation while scanning a long line stops before it can be delivered")
    func longLineCancellation() {
        var checks = 0
        let body = String(repeating: "🌙", count: 65536)
        func check() throws {
            checks += 1
            if checks == 3 { throw CancellationError() }
        }
        #expect(throws: CancellationError.self) {
            try ReadingMarkdownLines.scan(body, check: check) { _, _ in
                Issue.record("An interrupted line cannot be emitted")
            }
        }
        #expect(checks == 3)
    }

    @Test("Storage visitors fail fast on write errors or task cancellation")
    func cancellation() async {
        enum Closed: Error { case failed }
        var count = 0
        #expect(throws: Closed.self) {
            try ReadingMarkdownParser.forEachBlock(in: "a\nb\nc") { _, _, _ in
                count += 1
                throw Closed.failed
            }
        }
        #expect(count == 1)
        for text in ["first\nsecond", "last", "```\nunclosed"] {
            let task = Task {
                var visits = 0
                defer { #expect(visits == 1) }
                try ReadingMarkdownParser.forEachBlock(in: text) { _, _, _ in
                    visits += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            }
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }
}

extension ReadingBlockStreamTests {
    @Test("Long ASCII paragraphs still recognize every inline marker at the end")
    func markers() {
        let prefix = String(repeating: "a", count: 8192)
        let values: [(String, ReadingInlineRunKind)] = [
            ("*text*", .emphasis), ("**text**", .strong), ("`text`", .inlineCode), ("[text](url)", .link),
        ]
        for (tail, kind) in values {
            let result = ReadingMarkdownParser.parse(prefix + tail, sourceFormat: .markdown)
            #expect(result.inlineRuns.contains { $0.kind == kind && $0.text == "text" })
        }
    }
}
