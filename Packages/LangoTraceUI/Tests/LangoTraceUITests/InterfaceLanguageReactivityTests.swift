import Foundation
@testable import LangoTraceUI
import Testing

/// Guards the fix for the bug where switching the interface language left some
/// home fields (filter chips, empty-state card) stuck in the previous language.
///
/// Root cause: those leaf views received only value-stable inputs and did not
/// depend on any value that changes with the language, so SwiftUI's structural
/// diff skipped re-evaluating their `body`. The fix makes the affected leaves
/// read `@Environment(\.locale)` (which the App injects from the resolved
/// interface-language code) and resolve copy from that locale, via `LocalizedText`.
///
/// Real re-rendering is verified manually on the simulator; these checks are the
/// structural + resolution guardrails, matching the source-assertion style used
/// across the UI test target.
@Suite("Interface language reactivity")
struct InterfaceLanguageReactivityTests {
    @Test("LocalizedText leaf reads the locale environment")
    func localizedTextLeafReadsLocaleEnvironment() throws {
        let source = try chromeSource(named: "LocalizedChrome.swift")
        #expect(source.contains("struct LocalizedText"))
        #expect(source.contains("@Environment(\\.locale)"))
    }

    @Test("Affected value-stable leaves use LocalizedText")
    func affectedLeavesUseLocalizedText() throws {
        let utility = try chromeSource(named: "ContentUtilityComponents.swift")
        #expect(utility.contains("LocalizedText"), "LocalizedCompactPanel must render via LocalizedText")

        let sections = try chromeSource(named: "PhoneMainSections.swift")
        #expect(sections.contains("LocalizedText"), "FilterChipButton must render via LocalizedText")
    }

    @Test("Search follows the scene locale without rebuilding the query or translating user text")
    func searchUsesSceneLocale() throws {
        let view = try chromeSource(named: "SearchPaletteView.swift")
        #expect(view.contains("@Environment(\\.locale)"))
        #expect(view.contains("localizedString(\"search.placeholder\", locale: locale)"))
        #expect(view.contains("localizedString(\"common.close\", locale: locale)"))
        #expect(!view.contains("localizedText("))
        #expect(!view.contains(".id(locale"))
        #expect(view.contains(".id(spaceID)"))
        #expect(view.contains("Text(hit.title)"))
        #expect(view.contains("Text(hit.snippet)"))
        let chinese = Locale(identifier: "zh-Hans")
        #expect(localizedString("search.scope.currentSpace", locale: chinese) == "仅搜索当前语言空间")
        let english = Locale(identifier: "en")
        #expect(localizedString("search.scope.currentSpace", locale: english) == "Current language space only")
    }

    @Test("localizedString resolves per supplied locale")
    func localizedStringResolvesPerLocale() {
        #expect(localizedString("timeline.empty.title", locale: Locale(identifier: "en")) == "No entries yet")
        #expect(localizedString("timeline.empty.title", locale: Locale(identifier: "zh-Hans")) == "暂无记录")
        #expect(localizedString("pad.filter.all", locale: Locale(identifier: "zh-Hans")) == "全部")
    }

    private func chromeSource(named fileName: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
            .appendingPathComponent("LangoTraceUI")
            .appendingPathComponent(fileName)
        return try String(contentsOf: url, encoding: .utf8)
    }
}

extension InterfaceLanguageReactivityTests {
    @Test("Reading failure labels and accessible retry hints follow the scene language")
    func readingFailuresUseSceneLocale() throws {
        let feedback = try chromeSource(named: "ReadingLibraryFeedback.swift")
        #expect(feedback.contains("@Environment(\\.locale)"))
        #expect(feedback.contains("localizedString(messageKey, locale: locale)"))
        #expect(feedback.contains("LocalizedText(\"reading.retry\")"))
        let components = try chromeSource(named: "ReadingViewComponents.swift")
        let reader = try chromeSource(named: "ReadingViews.swift")
        for key in ["reading.import.error.generic", "reading.library.metadata.error", "reading.panel.failed"] {
            #expect(components.contains("LocalizedText(\"\(key)\")"))
        }
        #expect(components.contains("LocalizedText(errorTextKey)"))
        #expect(reader.contains("LocalizedText(saveFailure.messageKey)"))
        #expect(reader.contains("LocalizedText(\"reading.import.error.generic\")"))
        for key in [
            "reading.editor.error.generic", "reading.editor.error.emptyBody",
            "reading.library.metadata.error", "reading.panel.failed",
        ] {
            let english = localizedString(key, locale: Locale(identifier: "en"))
            #expect(english != key)
            for code in ["zh-Hans", "de", "fr", "es", "ja", "ko", "ru"] {
                let value = localizedString(key, locale: Locale(identifier: code))
                #expect(!value.isEmpty && value != key && value != english, "\(key) / \(code)")
            }
        }
    }
}
