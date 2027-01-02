import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Synchronization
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

    @Test("Failed writes preserve the confirmed style until the next successful choice", arguments: [
        "builtin.learning_material.generate_simple.v1",
        "builtin.learning_material.generate_spoken.v1",
        "builtin.learning_material.generate_formal.v1",
    ])
    func failedWriteKeepsConfirmedID(id: String) async throws {
        let requests = Mutex<[String?]>([])
        let preferences = TestPromptPresetPreferenceRepository()
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                requests.withLock { $0.append(input.promptPresetID) }
                return .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "test") }
        )
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []), spaceID: "en",
            generationActions: actions, promptPresetPreferenceRepository: preferences
        )
        let entry = try store.createEntry(title: "Story", body: "This morning.", source: .typedText)
        await store.selectLearningMaterialPromptPreset(id: id)
        await preferences.setFailure(true)
        await store.selectLearningMaterialPromptPreset(id: "natural")
        #expect(store.promptPresetSelectionState == .failed)
        #expect(store.selectedLearningMaterialPromptPresetID == id)
        #expect(requests.withLock { $0.isEmpty })
        await store.generateLearningMaterial(for: entry, languageSpace: LanguageSpacePreview(
            id: "en", name: "English", nativeLanguage: "zh-Hans", targetLanguage: "English",
            targetLanguageCode: "en", level: .b1
        ))
        #expect(requests.withLock { $0 } == [id])
        await preferences.setFailure(false)
        await store.selectLearningMaterialPromptPreset(id: nil)
        #expect(store.selectedLearningMaterialPromptPresetID == nil)
        #expect(store.promptPresetSelectionState == .ready)
    }

    @Test("Read failure keeps the last choice and allows a retry")
    func retryRead() async {
        let preferences = TestPromptPresetPreferenceRepository()
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []),
            spaceID: "en", promptPresetPreferenceRepository: preferences
        )
        await store.selectLearningMaterialPromptPreset(id: "simple")
        await preferences.setFailure(true)
        await store.loadPromptPresetPreference()
        #expect(store.promptPresetSelectionState == .loadFailed)
        #expect(store.selectedLearningMaterialPromptPresetID == "simple")
        await preferences.setFailure(false)
        await store.loadPromptPresetPreference()
        #expect(store.promptPresetSelectionState == .ready)
        #expect(store.selectedLearningMaterialPromptPresetID == "simple")
    }

    @Test("Cancelled reads leave the last confirmed style usable")
    func cancelledRead() async throws {
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let preferences = TestPromptPresetPreferenceRepository(beforeLoad: {
            started.continuation.yield()
            for await _ in resume.stream { break }
        })
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []),
            spaceID: "en", promptPresetPreferenceRepository: preferences
        )
        await store.selectLearningMaterialPromptPreset(id: "simple")
        try await preferences.clear(spaceID: "en", task: .learningMaterialGeneration)
        let load = Task { await store.loadPromptPresetPreference() }
        for await _ in started.stream { break }
        #expect(store.promptPresetSelectionState == .loading)
        #expect(store.selectedLearningMaterialPromptPresetID == "simple")
        load.cancel()
        resume.continuation.finish()
        await load.value
        #expect(store.promptPresetSelectionState == .ready)
        #expect(store.selectedLearningMaterialPromptPresetID == "simple")
    }

    @Test("An earlier read cannot overwrite a completed selection")
    func staleLoad() async {
        let started = AsyncStream<Void>.makeStream()
        let resume = AsyncStream<Void>.makeStream()
        let preferences = TestPromptPresetPreferenceRepository(beforeLoad: {
            started.continuation.yield()
            for await _ in resume.stream { break }
        })
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []),
            spaceID: "en", promptPresetPreferenceRepository: preferences
        )
        let load = Task { await store.loadPromptPresetPreference() }
        for await _ in started.stream { break }
        await store.selectLearningMaterialPromptPreset(id: "simple")
        resume.continuation.finish()
        await load.value
        #expect(store.selectedLearningMaterialPromptPresetID == "simple")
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
    var shouldFail: Bool
    let beforeLoad: @Sendable () async -> Void

    func setFailure(_ value: Bool) { shouldFail = value }

    init(shouldFail: Bool = false, beforeLoad: @escaping @Sendable () async -> Void = {}) {
        self.beforeLoad = beforeLoad
        self.shouldFail = shouldFail
    }

    func load(spaceID: String, task: PromptPresetPreferenceTask) async throws -> PromptPresetPreference? {
        if shouldFail { throw TestPromptPresetPreferenceRepositoryError.failed }
        let value = value
        await beforeLoad()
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
