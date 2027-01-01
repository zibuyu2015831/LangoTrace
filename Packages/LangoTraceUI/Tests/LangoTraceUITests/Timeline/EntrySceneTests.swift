import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Scene labels and timeline filters")
@MainActor
struct EntrySceneTests {
    private func entry(_ id: String, _ scene: String, space: String = "s") -> LearningEntry {
        LearningEntry(
            id: id, spaceID: space, title: id, body: "Body", source: .typedText,
            scene: scene, createdAt: Date(timeIntervalSince1970: 1)
        )
    }

    @Test("Scene suggestions are unique in timeline order and never project another space")
    func options() {
        let values = [entry("1", "work"), entry("2", "work "), entry("3", " "), entry("4", "%@ 100%"),
                      entry("5", "Work"), entry("6", "secret", space: "other")]
        #expect(EntrySceneFilter.labels(in: values, spaceID: "s") == ["work", "%@ 100%", "Work"])
        #expect(EntrySceneFilter.label("work").filtered(values).map(\.id) == ["1", "2"])
        #expect(EntrySceneFilter.untagged.filtered(values).map(\.id) == ["3"])
        #expect(EntryTimelineFilter.settled.filtered(
            EntrySceneFilter.label("work").filtered(values), practiceReadiness: [:], depositedEntryIDs: ["2", "5"]
        ).map(\.id) == ["2"])
    }

    @Test("Filtering is local to the timeline and editing the last match releases the filter")
    func edit() throws {
        let repo = InMemoryLearningContentRepository(seedEntries: [entry("a", "work"), entry("b", "travel")])
        let store = LearningContentStore(repository: repo, spaceID: "s")
        let first = try #require(store.entry(id: "a"))
        store.sceneFilter = .label("work")
        #expect(store.timelineEntries.map(\.id) == ["a"])
        #expect(store.entries.count == 2)
        #expect(store.entry(id: "b") != nil)
        try store.updateEntryScene(first, to: "  Open %@  ")
        #expect(store.sceneFilter == .all)
        #expect(store.entry(id: "a")?.scene == "Open %@")
        #expect(!store.sceneLabels.contains("work"))
        #expect(store.sceneLabels.contains("Open %@"))
        #expect(throws: LearningContentRepositoryError.spaceMismatch) {
            try store.updateEntryScene(entry("a", "Open %@", space: "other"), to: "no")
        }
        #expect(store.entry(id: "a")?.scene == "Open %@")
    }

    @Test("Failed saves keep the current entry, and conflicts refresh the stale label")
    func failures() throws {
        let repo = InMemoryLearningContentRepository(seedEntries: [entry("a", "work")])
        let store = LearningContentStore(repository: repo, spaceID: "s")
        let original = try #require(store.entry(id: "a"))
        #expect(throws: EntrySceneEditError.invalid) { try store.updateEntryScene(original, to: "bad\nline") }
        #expect(store.entry(id: "a")?.scene == "work")
        try repo.updateEntryScene(original, to: "Remote")
        #expect(throws: EntrySceneEditError.conflict) { try store.updateEntryScene(original, to: "Late") }
        #expect(store.entry(id: "a")?.scene == "Remote")
    }

    @Test("Scene controls and error messages are translated in every supported language")
    func labels() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        for suffix in ["title", "all", "untagged", "add", "reuse", "clear", "invalid", "conflict", "failure"] {
            let key = "entry.scene." + suffix
            let translations = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                let unit = try #require(translations[code]?["stringUnit"] as? [String: String])
                let text = localizedString(key, locale: Locale(identifier: code))
                #expect(!text.isEmpty && text != key && text == unit["value"])
            }
        }
    }
}

extension EntrySceneTests {
    @Test("Saving a new entry and tagging the last untagged entry never leaves an empty hidden timeline")
    func visibleAfterMutation() throws {
        let repo = InMemoryLearningContentRepository(seedEntries: [entry("a", "work")])
        let store = LearningContentStore(repository: repo, spaceID: "s")
        store.sceneFilter = .label("work")
        let new = try store.createEntry(title: "New", body: "Body", source: .typedText)
        #expect(store.timelineEntries.contains { $0.id == new.id })
        store.sceneFilter = .untagged
        try store.updateEntryScene(new, to: "work")
        #expect(store.sceneFilter == .all)
        #expect(store.timelineEntries.count == 2)
    }
}

extension EntrySceneTests {
    @Test(
        "Repeat scene-filtered timeline reads between two local edits",
        .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_SCENE_BENCHMARK"] == "1")
    )
    func repeatReads() throws {
        let entries = (0 ..< 10000).map { entry(String($0), $0.isMultiple(of: 10) ? "work" : "travel") }
        let repo = InMemoryLearningContentRepository(seedEntries: entries)
        let store = LearningContentStore(repository: repo, spaceID: "s")
        store.sceneFilter = .label("work")
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for _ in 0 ..< 7 {
            samples.append(clock.measure { #expect(store.timelineEntries.count == 1000) })
        }
        print("times: filtered read median \(samples.sorted()[3])")
        try store.updateEntryScene(entries[0], to: "travel")
        #expect(store.timelineEntries.count == 999)
        store.sceneFilter = .label("travel")
        #expect(store.timelineEntries.count == 9001)
    }
}
