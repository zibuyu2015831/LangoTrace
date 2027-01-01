import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Settings translations")
struct SettingsLocalizationTests {
    @Test("Every settings value resolves to the requested interface locale without fallback")
    func localizedSettings() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let keys = strings.keys.filter { $0.hasPrefix("settings.") }.sorted()
        for capability in LearningContentProjection.defaultSettingsCapabilities {
            let labels = [
                capability.kind.localizedTitleKey, capability.summary, capability.detail, capability.nextRequirement,
            ]
            for key in labels {
                #expect(keys.contains(key))
            }
        }
        var missing = [String]()
        for key in keys {
            let translations = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                guard let unit = translations[code]?["stringUnit"] as? [String: String],
                      let value = unit["value"], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else {
                    missing.append("\(key) \(code)")
                    continue
                }
                #expect(localizedString(key, locale: Locale(identifier: code)) == value, "\(key) \(code)")
            }
        }
        #expect(missing.count == 0, "Missing translations include \(missing.prefix(5))")
    }
}
