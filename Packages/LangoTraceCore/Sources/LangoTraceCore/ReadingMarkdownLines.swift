import Darwin

/// CR and LF cannot occur inside a multibyte UTF-8 scalar. Only cut at
/// those bytes, never at a scan boundary, and preserve the original UTF-16
/// positions even though code blocks join their lines with LF.
enum ReadingMarkdownLines {
    static func scan(
        _ source: String,
        check: () throws -> Void,
        visit: (String, TextUnitRange) throws -> Void
    ) rethrows {
        try check()
        var text = source
        try text.withUTF8 { bytes in
            var lineStart = 0
            var offset = 0
            func emit(until end: Int, separatorLength: Int) throws {
                let line: String = if lineStart == 0, end == bytes.count {
                    source
                } else {
                    // These bytes come from a String and both endpoints are scalar boundaries.
                    // swiftlint:disable:next optional_data_string_conversion
                    String(decoding: bytes[lineStart ..< end], as: UTF8.self)
                }
                let range = TextUnitRange(lowerBound: offset, upperBound: offset + line.utf16.count)
                try visit(line, range)
                offset = range.upperBound + separatorLength
                lineStart = end + separatorLength
            }

            var cursor = 0
            while cursor < bytes.count {
                try check()
                let end = min(bytes.count, cursor + 65536)
                // Remember the next CR so a file with thousands of short LF
                // lines doesn't repeatedly search the remainder of the window.
                var cr = next(13, in: bytes, from: cursor, to: end)
                while cursor < end {
                    let boundary = next(10, in: bytes, from: cursor, to: cr)
                    guard boundary < end else {
                        cursor = end
                        break
                    }
                    let atCR = boundary == cr
                    let paired = atCR && boundary + 1 < bytes.count && bytes[boundary + 1] == 10
                    try emit(until: boundary, separatorLength: paired ? 2 : 1)
                    cursor = lineStart
                    if atCR, cursor < end { cr = next(13, in: bytes, from: cursor, to: end) }
                }
            }
            try check()
            try emit(until: bytes.count, separatorLength: 0)
        }
    }

    private static func next(_ byte: Int32, in bytes: UnsafeBufferPointer<UInt8>, from start: Int, to end: Int) -> Int {
        guard start < end, let base = bytes.baseAddress,
              let match = memchr(base + start, byte, end - start)
        else { return end }
        return UnsafeRawPointer(base).distance(to: match)
    }
}
