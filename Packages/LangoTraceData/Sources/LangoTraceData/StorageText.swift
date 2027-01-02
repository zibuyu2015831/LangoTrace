import Darwin
import Foundation

/// GRDB binds and reads Swift strings as zero-terminated text. Do not let a
/// successful write replace a user value with just its prefix. Never include
/// the original text in this error.
enum StorageTextError: Error, Equatable {
    case embeddedNUL
}

enum StorageText {
    /// A visible ASCII prefix already proves the text is nonblank. Keep
    /// Foundation's exact whitespace rules for all other prefixes.
    static func hasContent(_ value: String) -> Bool {
        guard let first = value.utf8.first else { return false }
        if first >= 33, first <= 126 { return true }
        return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func requireBindable(_ values: String?...) throws {
        guard values.allSatisfy(isBindable) else { throw StorageTextError.embeddedNUL }
    }

    static func isBindable(_ values: String?...) -> Bool {
        values.allSatisfy(isBindable)
    }

    static func isBindable(_ value: String?) -> Bool {
        guard var value else { return true }
        // Search the exact UTF-8 span. A C string scan would stop at the
        // first NUL and cannot distinguish it from a trailing terminator.
        return value.withUTF8 { bytes in
            guard let start = bytes.baseAddress else { return true }
            return memchr(start, 0, bytes.count) == nil
        }
    }
}
