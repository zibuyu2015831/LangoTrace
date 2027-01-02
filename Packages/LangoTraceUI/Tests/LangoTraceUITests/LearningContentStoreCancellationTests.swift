import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Synchronization
import Testing

@Suite("Learning content store cancellation")
@MainActor
struct LearningContentStoreCancellationTests {
    @Test("A blocked override and a cancelled request retain separate styles across preference changes")
    func preserveActiveStyle() async throws {
        let gate = ProviderCancellationGate()
        let captured = Mutex<[LearningMaterialOperationPrompt]>([])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { _, _, _ in
                _ = await gate.waitUntilCancelledOrReleased()
                return .failed(.cancelled)
            },
            recordBlockedOperation: { _, _, prompt, _, _ in captured.withLock { $0.append(prompt) } },
            cancelOperation: { _, _, _, prompt, _ in captured.withLock { $0.append(prompt) } }
        )
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []), spaceID: "en",
            generationActions: actions, promptPresetPreferenceRepository: TestPromptPresetPreferenceRepository()
        )
        let entry = try store.createEntry(title: "Story", body: "This morning.", source: .typedText)
        let spoken = "builtin.learning_material.generate_spoken.v1"
        let formal = "builtin.learning_material.generate_formal.v1"
        await store.selectLearningMaterialPromptPreset(id: spoken)
        let task = Task {
            await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())
            await gate.operationEnded()
        }
        await gate.waitUntilStarted()
        await store.selectLearningMaterialPromptPreset(id: formal)
        await store.generateLearningMaterial(
            for: entry, languageSpace: sampleLanguageSpace(), promptPresetID: "override"
        )
        await store.cancelLearningMaterialGeneration(for: entry)
        await gate.release()
        await task.value
        #expect(store.selectedLearningMaterialPromptPresetID == formal)
        #expect(captured.withLock { $0 } == [.generation(presetID: "override"), .generation(presetID: spoken)])
    }

    @Test("Store cancellation propagates to running generation task")
    func storeCancellationPropagatesToRunningGenerationTask() async throws {
        let gate = ProviderCancellationGate()
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                let outcome = await gate.waitUntilCancelledOrReleased()
                if outcome == .cancelled {
                    return .failed(.cancelled)
                }
                return .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            cancelOperation: { operationID, _, _, _, _ in
                await gate.recordCancelled(operationID)
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-cancel-task") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)

        let task = Task {
            await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())
            await gate.operationEnded()
        }
        await gate.waitUntilStarted()

        await store.cancelLearningMaterialGeneration(for: entry)
        await gate.release()
        await task.value

        let observedCancellation = await gate.observedCancellation
        #expect(observedCancellation)
        #expect(await gate.cancelledOperations == [DiagnosticOperationID(rawValue: "operation-cancel-task")])
        #expect(store.generationState(for: entry) == LearningMaterialGenerationState.cancelled(materialID: nil))
    }

    @Test("Store cancellation propagates to running analysis task")
    func storeCancellationPropagatesToRunningAnalysisTask() async throws {
        let gate = ProviderCancellationGate()
        let operationIDs = OperationIDSequence([
            DiagnosticOperationID(rawValue: "operation-generate-before-analysis"),
            DiagnosticOperationID(rawValue: "operation-cancel-analysis"),
        ])
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            analyzeCurrentText: { _, _, _ in
                let outcome = await gate.waitUntilCancelledOrReleased()
                return outcome == .cancelled ? .failed(.cancelled) : .failed(.unknown)
            },
            cancelOperation: { operationID, _, _, _, _ in
                await gate.recordCancelled(operationID)
            },
            operationIDGenerator: { operationIDs.next() }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)
        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())

        let task = Task {
            await store.analyzeCurrentLearningText(for: entry, languageSpace: sampleLanguageSpace())
            await gate.operationEnded()
        }
        await gate.waitUntilStarted()

        await store.cancelLearningMaterialGeneration(for: entry)
        await gate.release()
        await task.value

        let observedCancellation = await gate.observedCancellation
        #expect(observedCancellation)
        #expect(await gate.cancelledOperations == [DiagnosticOperationID(rawValue: "operation-cancel-analysis")])
        #expect(store.generationState(for: entry)
            == LearningMaterialGenerationState.cancelled(materialID: "material-operation-generate-before-analysis"))
    }

    @Test("Releasing the test provider without task cancellation is not a cancellation")
    func releaseAloneIsNotCancellation() async {
        let gate = ProviderCancellationGate()
        let task = Task { await gate.waitUntilCancelledOrReleased() }
        await gate.waitUntilStarted()
        await gate.release()
        #expect(await task.value == .released)
        #expect(await !gate.observedCancellation)
    }

    private func sampleLanguageSpace() -> LanguageSpacePreview {
        LanguageSpacePreview(
            id: "en",
            name: "English",
            nativeLanguage: "zh-Hans",
            targetLanguage: "English",
            targetLanguageCode: "en",
            level: .b1
        )
    }
}

private enum ProviderCancellationOutcome {
    case cancelled
    case released
}

private actor ProviderCancellationGate {
    private let started = AsyncStream<Void>.makeStream()
    private let held = AsyncStream<Void>.makeStream()
    private var didObserveCancellation = false
    private var cancellations: [DiagnosticOperationID] = []

    var cancelledOperations: [DiagnosticOperationID] {
        cancellations
    }

    var observedCancellation: Bool {
        didObserveCancellation
    }

    /// An early return before reaching the provider must also wake the test.
    func operationEnded() {
        started.continuation.finish()
    }

    func waitUntilStarted() async {
        for await _ in started.stream {}
    }

    func waitUntilCancelledOrReleased() async -> ProviderCancellationOutcome {
        started.continuation.finish()
        for await _ in held.stream {}
        didObserveCancellation = Task.isCancelled
        return didObserveCancellation ? .cancelled : .released
    }

    /// Called after the store returns, so a missing task.cancel() fails the
    /// assertion without leaving the test provider suspended indefinitely.
    func release() {
        held.continuation.finish()
    }

    func recordCancelled(_ operationID: DiagnosticOperationID) {
        cancellations.append(operationID)
    }
}

private final class OperationIDSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [DiagnosticOperationID]

    init(_ values: [DiagnosticOperationID]) {
        self.values = values
    }

    func next() -> DiagnosticOperationID {
        lock.lock()
        defer { lock.unlock() }
        if values.isEmpty {
            return DiagnosticOperationID(rawValue: "operation-fallback")
        }
        return values.removeFirst()
    }
}
