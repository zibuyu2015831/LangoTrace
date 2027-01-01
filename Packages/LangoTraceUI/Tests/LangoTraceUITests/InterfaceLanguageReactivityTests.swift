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

    @Test("Search controls and scope resolve in the selected scene language")
    func searchUsesSceneLocale() {
        let chinese = Locale(identifier: "zh-Hans")
        let english = Locale(identifier: "en")
        for (key, zh, en) in [
            ("search.placeholder", "搜索记录、阅读与记忆", "Search your records, reading, and memory"),
            ("common.close", "关闭", "Close"),
            ("search.scope.currentSpace", "仅搜索当前语言空间", "Current language space only"),
            ("search.group.memory", "记忆", "Memory"),
            ("search.group.entry", "记录", "Records"),
        ] {
            #expect(localizedString(key, locale: chinese) == zh)
            #expect(localizedString(key, locale: english) == en)
        }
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
            "reading.editor.error.generic", "reading.editor.error.emptyBody", "reading.editor.error.conflict",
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
