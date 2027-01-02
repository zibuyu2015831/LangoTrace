import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Prompt preset selection")
@MainActor
struct PromptPresetSelectionTests {
    @Test("The app supplies preset preferences through the SwiftUI environment only")
    func rootPreferenceInjection() throws {
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while root.pathComponents.count > 1,
              !FileManager.default.fileExists(atPath: root.appendingPathComponent("project.yml").path)
        {
            root.deleteLastPathComponent()
        }
        let source = try String(contentsOf: root.appendingPathComponent("LangoTraceApp/LangoTraceApp.swift"),
                                encoding: .utf8)
        let call = try #require(source.components(separatedBy: "LangoTraceRootView(").dropFirst().first)
        let content = try #require(call.components(separatedBy: "private func").first)
        let injection = #".environment(\.promptPresetPreferenceRepository, environment.promptPresetPreferenceRepository)"#
        #expect(content.contains(injection))
        #expect(!content.contains("promptPresetPreferenceRepository:"))
    }

    @Test("Store loads and saves a language-space generation preset")
    func storeLoadsAndSavesPreference() async throws {
        let preferences = TestPromptPresetPreferenceRepository()
        try await preferences.save(
            PromptPresetPreference(
                spaceID: "en",
                task: .learningMaterialGeneration,
                promptPresetID: "builtin.learning_material.generate_simple.v1",
                updatedAt: Date()
            )
        )
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []),
            spaceID: "en",
            promptPresetPreferenceRepository: preferences
        )

        await store.loadPromptPresetPreference()
        #expect(store.selectedLearningMaterialPromptPresetID == "builtin.learning_material.generate_simple.v1")

        await store.selectLearningMaterialPromptPreset(id: "builtin.learning_material.generate.v1")
        #expect(store.selectedLearningMaterialPromptPresetID == "builtin.learning_material.generate.v1")
        let saved = try #require(await preferences.load(spaceID: "en", task: .learningMaterialGeneration))
        #expect(saved.promptPresetID == "builtin.learning_material.generate.v1")
    }

    @Test("Store exposes a save failure instead of swallowing it")
    func storeExposesSaveFailure() async {
        let preferences = TestPromptPresetPreferenceRepository(shouldFail: true)
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []),
            spaceID: "en",
            promptPresetPreferenceRepository: preferences
        )

        await store.selectLearningMaterialPromptPreset(id: "preset")
        #expect(store.promptPresetSelectionState == .failed)
    }
}

private actor TestPromptPresetPreferenceRepository: PromptPresetPreferenceRepository {
    var value: PromptPresetPreference?
    let shouldFail: Bool

    init(shouldFail: Bool = false) {
        self.shouldFail = shouldFail
    }

    func load(spaceID: String, task: PromptPresetPreferenceTask) async throws -> PromptPresetPreference? {
        if shouldFail { throw TestPromptPresetPreferenceRepositoryError.failed }
        guard value?.spaceID == spaceID, value?.task == task else { return nil }
        return value
    }

    func save(_ preference: PromptPresetPreference) async throws {
        if shouldFail { throw TestPromptPresetPreferenceRepositoryError.failed }
        value = preference
    }

    func clear(spaceID: String, task: PromptPresetPreferenceTask) async throws {
        if shouldFail { throw TestPromptPresetPreferenceRepositoryError.failed }
        if value?.spaceID == spaceID, value?.task == task { value = nil }
    }
}

private enum TestPromptPresetPreferenceRepositoryError: Error {
    case failed
}
