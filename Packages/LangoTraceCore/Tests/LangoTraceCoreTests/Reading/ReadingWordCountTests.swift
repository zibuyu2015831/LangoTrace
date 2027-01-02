import Darwin
import Foundation
@testable import LangoTraceCore
import Testing

@Suite("Reading word count")
struct ReadingWordCountTests {
    @Test("English text counts whitespace-delimited words")
    func englishTextCountsWhitespaceWords() {
        #expect(ReadingWordCounter.wordCount(for: "Hello world", languageCode: "en") == 2)
        #expect(ReadingWordCounter.wordCount(for: "She went to the market.", languageCode: "en") == 5)
        #expect(ReadingWordCounter.wordCount(for: "  leading and trailing  ", languageCode: "en") == 3)
    }

    @Test("CJK text counts characters")
    func cjkTextCountsCharacters() {
        // Japanese
        let jpText = "猫が好き"
        #expect(ReadingWordCounter.wordCount(for: jpText, languageCode: "ja") == 4)
        // Chinese
        let zhText = "你好世界"
        #expect(ReadingWordCounter.wordCount(for: zhText, languageCode: "zh") == 4)
    }

    @Test("empty text returns zero")
    func emptyTextReturnsZero() {
        #expect(ReadingWordCounter.wordCount(for: "", languageCode: "en") == 0)
        #expect(ReadingWordCounter.wordCount(for: "   ", languageCode: "en") == 0)
    }

    @Test("unknown language code falls back to whitespace splitting")
    func unknownLanguageCodeFallsBackToWhitespaceSplitting() {
        #expect(ReadingWordCounter.wordCount(for: "one two three", languageCode: "xx") == 3)
    }
}

extension ReadingWordCountTests {
    @Test("Compare word counting duration and peak process memory on the same synthetic text",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_WORD_SAMPLE"] != nil))
    func measure() throws {
        let mode = try #require(ProcessInfo.processInfo.environment["LANGOTRACE_WORD_SAMPLE"])
        let unit = switch mode {
        case "zh": "北京。 東京 にほん \t가을。\r\n"
        case "mixed": "cafe\u{301} 👩‍💻 spring 雪\tchair\u{A0}"
        default: "reading "
        }
        let text = String(repeating: unit, count: 4_194_304 / unit.utf8.count)
        var times: [Duration] = []
        var words = 0
        for _ in 0 ..< 4 {
            let start = ContinuousClock.now
            words = ReadingWordCounter.wordCount(for: text, languageCode: mode)
            times.append(start.duration(to: .now))
        }
        var usage = rusage()
        #expect(getrusage(RUSAGE_SELF, &usage) == 0)
        let elapsed = times.dropFirst().sorted()[1]
        print("WORD_SAMPLE mode=\(mode) words=\(words) bytes=\(text.utf8.count)"
            + " median=\(elapsed) peak=\(usage.ru_maxrss)")
    }
}

extension ReadingWordCountTests {
    private func reference(_ text: String, _ code: String) -> Int {
        if ["zh", "ja", "ko"].contains(String(code.prefix(2))) {
            return text.unicodeScalars.count(where: { !$0.properties.isWhitespace })
        }
        return text.split(whereSeparator: \.isWhitespace).count
    }

    @Test("Every ASCII byte pair, each tail length and cross-window word retain their original counts")
    func asciiBoundaries() throws {
        var bytes = [UInt8]()
        for first in UInt8(0) ... 127 {
            for second in UInt8(0) ... 127 { bytes.append(contentsOf: [first, second, 32]) }
        }
        let pairs = try #require(String(bytes: bytes, encoding: .utf8))
        let cases = [pairs, String(repeating: "word", count: 20000), String(repeating: "\r\n", count: 40000)]
        for sample in cases {
            for length in 0 ..< 9 {
                let text = String(repeating: "x", count: length) + sample
                for code in ["en", "zh-Hans"] {
                    #expect(ReadingWordCounter.wordCount(for: text, languageCode: code) == reference(text, code))
                }
            }
        }
    }

    @Test("Do not confuse non-whitespace scalars with whitespace-delimited graphemes")
    func multilingual() {
        let whitespace = "\u{85}\u{a0}\u{1680}\u{2000}\u{200a}\u{2028}\u{2029}\u{202f}\u{205f}\u{3000}"
        let inputs = ["cafe\u{301} 🇨🇳 👋🏿", " \u{301}x\u{a0}日本語", "abc\u{200d} \u{200b}w", "a\r\nb",
                      whitespace, "🌍" + whitespace + "hello", "hello\t🇨🇳\u{200d}🇰🇷", "a\u{0}b\u{feff}"]
        for code in ["zh-Hans", "ja-JP", "ko", "ZH", "en", ""] {
            for value in inputs {
                let text = String(repeating: value, count: 21)
                #expect(ReadingWordCounter.wordCount(for: text, languageCode: code) == reference(text, code))
            }
        }
    }

    @Test("An uninterrupted word, a CJK run and a multilingual paragraph can all be stopped during counting")
    func cancellation() {
        for (code, unit) in [("en", "a"), ("zh", "語"), ("es", "niño 👨‍💻 ")] {
            let text = String(repeating: unit, count: 131_072)
            var checks = 0
            #expect(throws: CancellationError.self) {
                _ = try ReadingWordCounter.wordCount(for: text, languageCode: code) {
                    checks += 1
                    if checks == 3 { throw CancellationError() }
                }
            }
            #expect(checks == 3)
        }
    }
}

extension ReadingWordCountTests {
    @Test("Each lane, tail, and non-ASCII fallback agrees with the original word boundary rule")
    func allLanes() {
        for lane in 0 ..< 8 {
            let prefix = String(repeating: "a", count: 64 + lane)
            for byte in UInt8(0) ... 127 {
                let separator = String(UnicodeScalar(byte))
                let text = prefix + separator + "bbbbbbbb"
                let whitespace = Character(separator).isWhitespace
                #expect(ReadingWordCounter.wordCount(for: text, languageCode: "en") == (whitespace ? 2 : 1))
                let scalarCount = text.utf8.count - (whitespace ? 1 : 0)
                #expect(ReadingWordCounter.wordCount(for: text, languageCode: "ko") == scalarCount)
            }
            for suffix in ["日", " \u{301}A", "\u{a0}", "•a", "👨‍👩‍👧‍👧"] {
                let text = prefix + suffix
                for code in ["zh", "en"] {
                    #expect(ReadingWordCounter.wordCount(for: text, languageCode: code) == reference(text, code))
                }
            }
        }
    }

    @Test("A cancelled task cannot start a count, even for a short string")
    func cancelledTask() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try ReadingWordCounter.cancellableWordCount(for: "one", languageCode: "en")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
