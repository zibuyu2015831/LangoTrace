public enum ReadingWordCounter {
    private static let cjkLanguagePrefixes: Set<String> = ["zh", "ja", "ko"]

    /// CJK languages count non-whitespace scalars. Other languages count
    /// runs of non-whitespace Characters, preserving Swift grapheme semantics.
    public static func wordCount(for text: String, languageCode: String) -> Int {
        wordCount(for: text, languageCode: languageCode, checkingCancellation: {})
    }

    public static func cancellableWordCount(for text: String, languageCode: String) throws -> Int {
        try wordCount(for: text, languageCode: languageCode, checkingCancellation: Task<Never, Never>.checkCancellation)
    }

    static func wordCount(
        for text: String, languageCode: String, checkingCancellation check: () throws -> Void
    ) rethrows -> Int {
        try check()
        let countScalars = cjkLanguagePrefixes.contains(String(languageCode.prefix(2)))
        if text.utf8.count >= 64, let total = try asciiCount(text, countScalars: countScalars, check: check) {
            return total
        }

        var total = 0
        var remaining = 16384
        if countScalars {
            for scalar in text.unicodeScalars {
                remaining -= 1
                if remaining == 0 {
                    remaining = 16384
                    try check()
                }
                if !scalar.properties.isWhitespace { total += 1 }
            }
        } else {
            var inWord = false
            for character in text {
                let word = !character.isWhitespace
                if word, !inWord { total += 1 }
                inWord = word
                remaining -= 1
                if remaining == 0 {
                    remaining = 16384
                    try check()
                }
            }
        }
        return total
    }

    /// Count eight ASCII bytes per load. Fall back for the entire string if
    /// a non-ASCII byte appears, even when a grapheme spans the boundary.
    private static func asciiCount(
        _ text: String, countScalars: Bool, check: () throws -> Void
    ) rethrows -> Int? {
        var source = text
        return try source.withUTF8 { utf8 in
            let bytes = UnsafeRawBufferPointer(utf8)
            let highBits: UInt64 = 0x8080_8080_8080_8080
            var previous: UInt64 = 0
            var total = 0
            var offset = 0
            while offset + 8 <= bytes.count {
                let chunk = UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
                guard chunk & highBits == 0 else { return nil }
                // ASCII + a value below 128 cannot carry into the next byte.
                // The top bits of (x + 119) and (x + 114) differ only for 9...13.
                let tabsAndBreaks = (chunk &+ 0x7777_7777_7777_7777) ^ (chunk &+ 0x7272_7272_7272_7272)
                // XOR maps space to zero. Adding 127 sets the top bit for every other byte.
                let notSpace = (chunk ^ 0x2020_2020_2020_2020) &+ 0x7F7F_7F7F_7F7F_7F7F
                let words = notSpace & ~tabsAndBreaks & highBits
                let starts = words & ~((words << 8) | previous)
                total += (countScalars ? words : starts).nonzeroBitCount
                previous = words >> 56
                offset += 8
                if offset & 32767 == 0 { try check() }
            }

            var inWord = previous != 0
            while offset < bytes.count {
                let byte = bytes[offset]
                guard byte < 128 else { return nil }
                let word = byte != 32 && !(9 ... 13).contains(byte)
                if word, countScalars || !inWord { total += 1 }
                inWord = word
                offset += 1
            }
            return total
        }
    }
}
