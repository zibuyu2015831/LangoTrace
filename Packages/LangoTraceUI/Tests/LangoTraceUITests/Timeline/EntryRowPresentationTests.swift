import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Timeline reading and visual labels")
struct EntryRowPresentationTests {
    private func entry(title: String = "50% %@", scene: String = "") -> LearningEntry {
        LearningEntry(
            id: "entry", spaceID: "space", title: title, body: "Not part of the label",
            source: .typedText, scene: scene, createdAt: Date(timeIntervalSince1970: 42)
        )
    }

    @Test("Every locale speaks the actual number, with the visible label and no private body")
    func spokenCount() {
        for code in InterfaceLanguagePreference.supportedLanguageCodes {
            for count in [0, 1, 22] {
                let row = EntryRowPresentation(
                    entry: entry(), targetLanguage: "日本語", status: .fresh(sentenceCount: count),
                    locale: Locale(identifier: code)
                )
                #expect(row.statusText.contains(String(count)))
                #expect(!row.statusText.contains("%"))
                #expect(row.accessibilityLabel.contains(row.statusText))
                #expect(row.accessibilityLabel.contains("50% %@"))
                #expect(row.accessibilityLabel.contains("日本語"))
                #expect(!row.accessibilityLabel.contains("Not part"))
                #expect(!row.metadata.hasSuffix(" · "))
            }
        }
    }

    @Test("Empty titles fall back, custom scenes stay literal, and stale content never sounds current")
    func customScene() {
        let row = EntryRowPresentation(
            entry: entry(title: "", scene: "Cafe 100%"), targetLanguage: "English",
            status: .stale(sentenceCount: 5), locale: Locale(identifier: "zh-Hans")
        )
        #expect(row.title == "新的记录")
        #expect(row.metadata == "文本输入 · English · Cafe 100%")
        #expect(row.statusText == "基于旧记录")
        #expect(row.accessibilityLabel.contains("Cafe 100%"))
        #expect(!row.accessibilityLabel.contains("5"))
        let blank = EntryRowPresentation(
            entry: entry(title: " ", scene: "  "), targetLanguage: "",
            status: .noMaterial, locale: Locale(identifier: "en")
        )
        #expect(blank.title == "New Entry")
        #expect(blank.metadata == "Typed Text")
        #expect(blank.statusText == "Not Generated")
    }
}

extension EntryRowPresentationTests {
    @Test("Opening an entry preserves the title literally and uses singular wording")
    func phoneActionAndSingular() {
        let row = EntryRowPresentation(
            entry: entry(), targetLanguage: "日本語", status: .fresh(sentenceCount: 1),
            locale: Locale(identifier: "en-US"), opensDetail: true
        )
        #expect(row.statusText == "Learning Material · 1 sentence")
        #expect(row.accessibilityLabel == "Open detail for 50% %@, Typed Text · 日本語, Learning Material · 1 sentence")
    }
}

extension EntryRowPresentationTests {
    @Test("Phone rows provide a stacked status fallback without truncating the title")
    func compactRowHeader() throws {
        let url = langoTraceUISourceFileURL(named: "PhoneMainSupportingViews.swift")
        let source = try String(contentsOf: url, encoding: .utf8)
        let card = try #require(source.components(separatedBy: "struct EntryCard: View {").dropFirst().first)
        let header = try #require(card.components(separatedBy: "struct EmptyEntryPanel: View").first)
        #expect(header.contains("ViewThatFits(in: .horizontal)"))
        #expect(!header.contains(".minimumScaleFactor("))
        #expect(!header.contains(".lineLimit("))
    }
}
