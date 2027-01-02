import Darwin
import Foundation

public struct ReadingMarkdownDocument: Equatable, Sendable {
    public var sourceFormat: ReadingSourceFormat
    public var blocks: [ReadingMarkdownBlock]
    public var plainText: String

    public var inlineRuns: [ReadingInlineRun] {
        blocks.flatMap(\.inlineRuns)
    }
}

public struct ReadingMarkdownBlock: Equatable, Sendable {
    public var id: String
    public var kind: ReadingMarkdownBlockKind
    public var text: String
    public var inlineRuns: [ReadingInlineRun]
    public var sourceRange: TextUnitRange?
}

public enum ReadingMarkdownBlockKind: Equatable, Hashable, Sendable {
    case heading(level: Int)
    case paragraph
    case blockquote
    case unorderedList
    case orderedList
    case codeBlock(language: String?)
    case horizontalRule
    case unsupported
}

public struct ReadingInlineRun: Equatable, Sendable {
    public var kind: ReadingInlineRunKind
    public var text: String
    public var sourceRange: TextUnitRange?
}

public enum ReadingInlineRunKind: Equatable, Hashable, Sendable {
    case plain
    case emphasis
    case strong
    case inlineCode
    case link
}

public enum ReadingMarkdownParser {
    public static func parse(_ markdown: String, sourceFormat: ReadingSourceFormat) -> ReadingMarkdownDocument {
        var blocks: [ReadingMarkdownBlock] = []
        var plainTextParts: [String] = []
        scanBlocks(in: markdown, check: {}, emit: { kind, text, range, style in
            let runs: [ReadingInlineRun] = switch style {
            case .empty: []
            case .literal: [ReadingInlineRun(kind: .plain, text: text, sourceRange: range)]
            case .formatted: parseInlineRuns(text, baseRange: range)
            }
            blocks.append(ReadingMarkdownBlock(
                id: "block-\(blocks.count + 1)",
                kind: kind,
                text: text,
                inlineRuns: runs,
                sourceRange: range
            ))
            if !text.isEmpty { plainTextParts.append(text) }
        })
        return ReadingMarkdownDocument(
            sourceFormat: sourceFormat,
            blocks: blocks,
            plainText: plainTextParts.joined(separator: "\n")
        )
    }

    /// Visits structure in display order without materializing inline runs or
    /// a second, joined document. A failed write stops parsing immediately.
    public static func forEachBlock(
        in source: String,
        _ visit: (ReadingMarkdownBlockKind, String, TextUnitRange) throws -> Void
    ) throws {
        try scanBlocks(in: source, check: Task<Never, Never>.checkCancellation) { kind, text, range, _ in
            try visit(kind, text, range)
        }
        try Task.checkCancellation()
    }

    private enum InlineStyle { case empty, literal, formatted }

    private static func scanBlocks(
        in source: String,
        check: () throws -> Void,
        emit: (ReadingMarkdownBlockKind, String, TextUnitRange, InlineStyle) throws -> Void
    ) rethrows {
        var fenceStart: Int?
        var language: String?
        var code = ""
        var hasCodeLine = false
        try ReadingMarkdownLines.scan(source, check: check) { line, range in
            try check()
            if let start = fenceStart {
                if line.hasPrefix("```") {
                    let span = TextUnitRange(lowerBound: start, upperBound: range.upperBound)
                    try emit(.codeBlock(language: language), code, span, .literal)
                    fenceStart = nil
                    code = ""
                    hasCodeLine = false
                } else {
                    if hasCodeLine { code.append("\n") }
                    code.append(line)
                    hasCodeLine = true
                }
                return
            }

            if line.hasPrefix("```") {
                fenceStart = range.lowerBound
                let tag = line.dropFirst(3).trimmingCharacters(in: .whitespacesAndNewlines)
                language = tag.isEmpty ? nil : tag
                return
            }

            try emitLine(line, range: range, emit: emit)
        }

        if let start = fenceStart {
            let span = TextUnitRange(lowerBound: start, upperBound: source.utf16.count)
            try emit(.codeBlock(language: language), code, span, .formatted)
        }
    }

    private static func emitLine(
        _ line: String,
        range: TextUnitRange,
        emit: (ReadingMarkdownBlockKind, String, TextUnitRange, InlineStyle) throws -> Void
    ) rethrows {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        if trimmed == "---" || trimmed == "***" {
            try emit(.horizontalRule, "", range, .empty)
        } else if trimmed.hasPrefix("#") {
            let level = trimmed.prefix(6).prefix { $0 == "#" }.count
            let text = trimmed.dropFirst(level).trimmingCharacters(in: .whitespaces)
            try emit(.heading(level: level), text, range, .formatted)
        } else if trimmed.hasPrefix(">") {
            let text = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
            try emit(.blockquote, text, range, .formatted)
        } else if isOrderedListLine(trimmed) {
            try emit(.orderedList, stripOrderedMarker(trimmed), range, .formatted)
        } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            try emit(.unorderedList, String(trimmed.dropFirst(2)), range, .formatted)
        } else if trimmed.hasPrefix("<"), trimmed.contains(">") {
            try emit(.unsupported, stripSimpleHTML(trimmed), range, .formatted)
        } else {
            try emit(.paragraph, line, range, .formatted)
        }
    }

    private static func isOrderedListLine(_ line: String) -> Bool {
        guard line.first?.isNumber == true, let dot = line.firstIndex(of: ".") else {
            return false
        }
        return line[..<dot].allSatisfy(\.isNumber)
            && line.index(after: dot) < line.endIndex
            && line[line.index(after: dot)] == " "
    }

    private static func stripOrderedMarker(_ line: String) -> String {
        guard let dot = line.firstIndex(of: ".") else {
            return line
        }
        return String(line[line.index(dot, offsetBy: 2)...])
    }

    private static func stripSimpleHTML(_ line: String) -> String {
        var result = ""
        var insideTag = false
        for char in line {
            if char == "<" {
                insideTag = true
                continue
            }
            if char == ">" {
                insideTag = false
                continue
            }
            if !insideTag {
                result.append(char)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseInlineRuns(
        _ text: String,
        baseRange: TextUnitRange?
    ) -> [ReadingInlineRun] {
        var runs = [ReadingInlineRun(kind: .plain, text: text, sourceRange: baseRange)]

        // A long ASCII paragraph with no possible opening delimiter needs
        // no canonical string searches. Keep Unicode matching unchanged.
        if text.utf8.count >= 1024, text.utf8.count == text.utf16.count {
            var copy = text
            let plain = copy.withUTF8 { bytes in
                guard let start = bytes.baseAddress else { return true }
                return memchr(start, 42, bytes.count) == nil // *
                    && memchr(start, 96, bytes.count) == nil // backtick
                    && memchr(start, 91, bytes.count) == nil // [
            }
            if plain { return runs }
        }

        func appendDelimited(_ delimiter: String, kind: ReadingInlineRunKind) {
            var searchStart = text.startIndex
            while let open = text.range(of: delimiter, range: searchStart ..< text.endIndex),
                  let close = text.range(of: delimiter, range: open.upperBound ..< text.endIndex)
            {
                let value = String(text[open.upperBound ..< close.lowerBound])
                if !value.isEmpty {
                    runs.append(ReadingInlineRun(kind: kind, text: value, sourceRange: nil))
                }
                searchStart = close.upperBound
            }
        }

        appendDelimited("**", kind: .strong)
        appendDelimited("*", kind: .emphasis)
        appendDelimited("`", kind: .inlineCode)

        var searchStart = text.startIndex
        while let labelStart = text.range(of: "[", range: searchStart ..< text.endIndex),
              let labelEnd = text.range(of: "](", range: labelStart.upperBound ..< text.endIndex),
              let urlEnd = text.range(of: ")", range: labelEnd.upperBound ..< text.endIndex)
        {
            let label = String(text[labelStart.upperBound ..< labelEnd.lowerBound])
            if !label.isEmpty {
                runs.append(ReadingInlineRun(kind: .link, text: label, sourceRange: nil))
            }
            searchStart = urlEnd.upperBound
        }

        return runs
    }
}
