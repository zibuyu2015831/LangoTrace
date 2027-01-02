import Darwin
import Foundation

/// Locate the end of a top-level member or a batch of complete rows. This
/// never interprets individual values. JSONDecoder validates the framed bytes.
struct PortableJSONFrame {
    enum Kind { case key, member, rows }

    let kind: Kind
    private var quoted = false
    private var escaped = false
    private var depth = 0
    private var previous: UInt8 = 0

    init(_ kind: Kind) {
        self.kind = kind
    }

    /// The returned count excludes the delimiter, which belongs to the caller.
    mutating func scan(_ bytes: UnsafeRawBufferPointer, accumulated: Int) throws -> Int {
        var index = 0
        while index < bytes.count {
            if quoted {
                index = skipString(bytes, from: index)
                continue
            }
            let byte = bytes[index]
            if depth == 0, try atBoundary(byte, size: accumulated + index) { return index }
            switch byte {
            case 34: quoted = true
            case 91, 123:
                depth += 1
                guard depth <= 512 else { throw ImportError(reason: .malformed) }
            case 93, 125:
                depth -= 1
            default: break
            }
            if depth == 0, byte == 125 { previous = byte }
            index += 1
        }
        return index
    }

    private mutating func atBoundary(_ byte: UInt8, size: Int) throws -> Bool {
        if kind != .rows {
            return byte == 44 || byte == 93 || byte == 125 || (kind == .key && byte == 58)
        }
        if Self.isWhitespace(byte) { return false }
        // Split only after a complete row. An extra comma must remain invalid
        // even when it is the first byte of the next batch.
        switch byte {
        case 93: return true
        case 123 where previous == 0 || previous == 44: break
        case 44 where previous == 125:
            if size >= 65536 { return true }
        default: throw ImportError(reason: .malformed)
        }
        previous = byte
        return false
    }

    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 9 || byte == 10 || byte == 13
    }

    /// Skip ordinary UTF-8 spans without decoding or visiting every scalar.
    /// Backslash parity survives a chunk ending in the middle of an escape.
    private mutating func skipString(_ bytes: UnsafeRawBufferPointer, from start: Int) -> Int {
        guard let base = bytes.baseAddress else { return bytes.count }
        let match = memchr(base + start, 34, bytes.count - start)
        let end: Int
        if let match {
            end = base.distance(to: match)
            if end > start, bytes[end - 1] != 92 {
                quoted = false
                escaped = false
                return end + 1
            }
        } else {
            end = bytes.count
        }
        var cursor = end
        while cursor > start, bytes[cursor - 1] == 92 { cursor -= 1 }
        let odd = (end - cursor) % 2 == 1
        let escapedQuote = odd != (cursor == start && escaped)
        if match == nil {
            escaped = escapedQuote
            return end
        }
        escaped = false
        quoted = escapedQuote
        return end + 1
    }
}
