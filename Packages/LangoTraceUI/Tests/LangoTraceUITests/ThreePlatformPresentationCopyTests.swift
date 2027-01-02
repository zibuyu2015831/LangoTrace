import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Three-platform presentation copy")
struct ThreePlatformPresentationCopyTests {
    @Test("Learning style options and recovery hints cover every supported language")
    func presetCopy() throws {
        let catalog = try StringCatalog.load(from: sourceFileURL(named: "Resources/Localizable.xcstrings"))
        for suffix in [
            "label", "natural.title", "natural.summary", "simple.title", "simple.summary",
            "spoken.title", "spoken.summary", "formal.title", "formal.summary",
            "saveFailed", "loadFailed", "accessibilityLabel",
        ] {
            let key = "promptPreset.learningMaterial." + suffix
            let values = catalog.strings[key]?.localizedValues ?? []
            for locale in InterfaceLanguagePreference.supportedLanguageCodes {
                #expect(values.contains { $0.locale == locale && !$0.value.isEmpty }, "\(key) [\(locale)]")
            }
        }
    }

    @Test("Visible catalog copy avoids engineering-stage wording")
    func visibleCatalogCopyAvoidsEngineeringStageWording() throws {
        let catalog = try StringCatalog.load(from: sourceFileURL(named: "Resources/Localizable.xcstrings"))
        let checkedPrefixes = [
            "capabilityStatus.",
            "entry.",
            "mac.",
            "memory.",
            "pad.",
            "phone.",
            "practice.",
            "requestPreview.",
            "settings.",
            "search.",
            "transfer.",
            "unavailable.",
        ]
        let skippedKeys = Set([
            "settings.interfaceLanguage.systemBoundary",
        ])

        let checkedEntries = catalog.strings.filter { key, _ in
            checkedPrefixes.contains(where: key.hasPrefix) && !skippedKeys.contains(key)
        }

        for (key, entry) in checkedEntries {
            for (locale, value) in entry.localizedValues {
                let matches = forbiddenPresentationTerms.filter { term in
                    value.localizedCaseInsensitiveContains(term)
                }

                #expect(
                    matches.isEmpty,
                    "\(key) [\(locale)] exposes engineering wording: \(matches.joined(separator: ", "))"
                )
            }
        }
    }

    @Test("Local search has translated instructions and actions for every interface language")
    func searchCopy() throws {
        let catalog = try StringCatalog.load(from: sourceFileURL(named: "Resources/Localizable.xcstrings"))
        let languages = Set(InterfaceLanguagePreference.supportedLanguageCodes)
        for (key, entry) in catalog.strings
            where key.hasPrefix("search.") || key.hasPrefix("mac.searchFilter.") || key == "common.search"
        {
            #expect(languages.isSubset(of: entry.localizedValues.map(\.locale)), "Missing translations for \(key)")
        }
    }

    @Test("Transfer instructions and counts are translated in every interface language")
    func transferCopy() throws {
        let catalog = try StringCatalog.load(from: sourceFileURL(named: "Resources/Localizable.xcstrings"))
        let prefixes = [
            "transfer.", "settings.importExport.", "mac.bulkImport.", "mac.inspector.importExport.",
            "mac.section.importExport", "pad.learningPanel.importExport.",
        ]
        let languages = Set(InterfaceLanguagePreference.supportedLanguageCodes)
        for (key, entry) in catalog.strings where prefixes.contains(where: key.hasPrefix) {
            let values = Dictionary(uniqueKeysWithValues: entry.localizedValues.map { ($0.locale, $0.value) })
            #expect(languages.isSubset(of: values.keys), "Missing translations for \(key)")
            let twoCounts = key == "transfer.result" || key == "transfer.estimate"
            let expectedCount = key == "transfer.counts" ? 3 : (twoCounts ? 2 : 0)
            for (locale, value) in values {
                #expect(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(value.components(separatedBy: "%ld").count == expectedCount + 1, "\(key) [\(locale)]")
                #expect(!value.replacingOccurrences(of: "%ld", with: "").contains("%"))
            }
        }
        for language in languages {
            let locale = Locale(identifier: language)
            let title = localizedString("settings.importExport.title", locale: locale)
            #expect(title == localizedString("mac.section.importExport", locale: locale))
            if language != "en" { #expect(title != "Import / Export") }
        }
        let readingTerms = [
            "en": ["reading texts", "reading progress"], "zh-Hans": ["阅读正文", "阅读进度"],
            "es": ["textos de lectura", "progreso de lectura"], "ja": ["読み物の本文", "読書の進捗"],
            "fr": ["textes de lecture", "progression de lecture"], "de": ["Lesetexte", "Lesefortschritt"],
            "ko": ["읽기 자료 본문", "읽기 진도"], "ru": ["тексты для чтения", "прогресс чтения"],
        ]
        #expect(Set(readingTerms.keys) == languages)
        for key in ["transfer.exportDetail", "transfer.reviewExport"] {
            let entry = try #require(catalog.strings[key])
            for (locale, terms) in readingTerms {
                let copy = try #require(entry.localizations?[locale]?.stringUnit?.value)
                for term in terms {
                    #expect(copy.localizedCaseInsensitiveContains(term), "\(key) [\(locale)] missing \(term)")
                }
            }
        }
        let transferViewSource = try String(
            contentsOf: sourceFileURL(named: "ImportExport/PortableTransferView.swift"),
            encoding: .utf8
        )
        #expect(transferViewSource.contains("estimate.importedReadingDocuments"))
    }

    @Test("Main platform SwiftUI surfaces avoid hard-coded engineering-stage wording")
    func mainPlatformSwiftUISurfacesAvoidHardCodedEngineeringStageWording() throws {
        for fileName in [
            "PhoneMainSections.swift",
            "PhoneMainSupportingViews.swift",
            "PadMainSections.swift",
            "MacMainView.swift",
            "MacWorkspaceContentView.swift",
            "LearningContentComponents.swift",
            "PracticePromptCard.swift",
            "PracticeSessionViews.swift",
            "LanguageSpaceSwitcherSheet.swift",
            "LangoTraceSettingsSceneView.swift",
        ] {
            let source = try String(contentsOf: sourceFileURL(named: fileName), encoding: .utf8)
            let matches = forbiddenHardCodedTerms.filter { term in
                source.localizedCaseInsensitiveContains(term)
            }

            #expect(
                matches.isEmpty,
                "\(fileName) exposes hard-coded engineering wording: \(matches.joined(separator: ", "))"
            )
        }
    }

    @Test("Sample learning content avoids engineering-stage wording")
    func sampleLearningContentAvoidsEngineeringStageWording() {
        let repository = InMemoryLearningContentRepository.seeded(spaceID: "en")
        let entry = repository.entries(for: "en")[0]
        let rendering = repository.rendering(for: entry.id)
        let session = repository.practiceSession(for: entry.id)
        let entryStrings = repository.entries(for: "en").flatMap { entry in
            [
                entry.title,
                entry.body,
                entry.practiceStatus.displayLabel,
            ]
        }
        let memoryStrings = repository.memoryItems(for: "en").flatMap { item in
            [
                item.text,
                item.note,
            ]
        }
        let renderingStrings = [
            rendering?.providerLabel,
            rendering?.targetText,
            rendering?.promptLabel,
            session?.providerLabel,
        ].compactMap(\.self)
        let sentenceStrings = (rendering?.sentences ?? []).flatMap { sentence in
            [
                sentence.translation,
                sentence.targetText,
                sentence.note,
            ]
        }
        let visibleStrings = entryStrings + memoryStrings + renderingStrings + sentenceStrings

        for value in visibleStrings {
            let matches = forbiddenPresentationTerms.filter { term in
                value.localizedCaseInsensitiveContains(term)
            }

            #expect(
                matches.isEmpty,
                "Sample content exposes engineering wording: \(matches.joined(separator: ", ")) in \(value)"
            )
        }
    }

    @Test("Practice session interaction keys are localized")
    func practiceSessionInteractionKeysAreLocalized() throws {
        let catalog = try StringCatalog.load(from: sourceFileURL(named: "Resources/Localizable.xcstrings"))
        let requiredKeys = [
            "practice.navigation.previous",
            "practice.navigation.next",
            "practice.navigation.position",
            "practice.recording.recordAgain",
            "practice.prompt.translation.title",
            "practice.prompt.translation.expand",
            "practice.prompt.translation.collapse",
            "practice.prompt.translation.toggle.hint",
            "practice.prompt.explanation.expand",
            "practice.prompt.explanation.collapse",
            "practice.prompt.explanation.toggle.hint",
        ]

        for key in requiredKeys {
            let localizedValues = catalog.strings[key]?.localizedValues ?? []
            let locales = Set(localizedValues.map(\.locale))

            #expect(locales.contains("en"), "\(key) is missing English copy")
            #expect(locales.contains("zh-Hans"), "\(key) is missing Simplified Chinese copy")
            for value in localizedValues.map(\.value) {
                #expect(!value.isEmpty, "\(key) has empty localized copy")
                #expect(value != key, "\(key) exposes its raw localization key")
            }
        }
    }

    private var forbiddenPresentationTerms: [String] {
        [
            "mock",
            "SQLite",
            "GRDB",
            "Keychain",
            "API Key",
            "local database",
            "sample content",
            "not connected",
            "not implemented",
            "not saved yet",
            "read-only",
            "repository",
            "unavailable",
            "in-memory",
            "Prompt",
            "provider-backed",
            "内存",
            "本地示例",
            "真实接入",
            "尚未接入",
            "尚不能",
            "尚未实现",
            "未接入",
            "未支持",
            "未配置真实",
            "真实数据库",
            "真实配置",
            "本地数据库",
            "内存 mock",
            "页面闭环",
            "不会查询真实数据库",
            "当前边界",
            "后续接入条件",
            "不会发生",
            "本机预览",
            "Current Boundary",
            "Next Requirement",
            "Will Not Happen",
            "What Will Not Happen",
            "Required Before Connecting",
            "On-device preview",
        ]
    }

    private var forbiddenHardCodedTerms: [String] {
        [
            "Local Mock",
            "SQLite",
            "GRDB",
            "in-memory",
            "repository",
            "尚未接入",
            "尚不能",
            "尚未实现",
            "未接入",
            "未支持",
            "真实数据库",
            "真实配置",
            "内存",
            "内存 mock",
            "页面闭环",
            "不会查询真实数据库",
        ]
    }

    private func sourceFileURL(named relativePath: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources")
            .appendingPathComponent("LangoTraceUI")
            .appendingPathComponent(relativePath)
    }
}

private struct StringCatalog: Decodable {
    let strings: [String: StringCatalogEntry]

    static func load(from url: URL) throws -> StringCatalog {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(StringCatalog.self, from: data)
    }
}

private struct StringCatalogEntry: Decodable {
    let localizations: [String: StringCatalogLocalization]?

    var localizedValues: [(locale: String, value: String)] {
        (localizations ?? [:])
            .compactMap { locale, localization in
                guard let value = localization.stringUnit?.value else {
                    return nil
                }

                return (locale, value)
            }
    }
}

private struct StringCatalogLocalization: Decodable {
    let stringUnit: StringCatalogStringUnit?
}

private struct StringCatalogStringUnit: Decodable {
    let value: String
}
