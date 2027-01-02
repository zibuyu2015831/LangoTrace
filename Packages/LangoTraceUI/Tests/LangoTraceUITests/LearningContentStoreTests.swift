import Combine
import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@Suite("Learning content store")
@MainActor
// swiftlint:disable:next type_body_length
struct LearningContentStoreTests {
    @Test("Store applies one async projection snapshot to rendering and practice caches")
    func storeAppliesAsyncProjectionSnapshot() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let projection = testLearningContentProjection(
            entryID: "projected-entry",
            targetText: "Projected",
            practiceProgress: PracticeProgress(completedCount: 2, problemCount: 1)
        )
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in
                try await Task.sleep(nanoseconds: 5_000_000)
                return projection
            }
        )

        #expect(store.loadState == .loading)

        for _ in 0 ..< 50 where store.entries.isEmpty {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }

        #expect(store.loadState == .ready)
        let entry = try #require(store.entry(id: "projected-entry"))
        #expect(store.rendering(for: entry)?.targetText == "Projected")
        #expect(store.practiceItems(for: entry).map(\.id) == ["projected-practice"])
        #expect(store.practiceReadiness[entry.id] == true)
        #expect(store.practiceProgress(for: entry.id) == PracticeProgress(completedCount: 2, problemCount: 1))
        #expect(store.practiceSession(for: entry)?.targetText == "Projected")
    }

    @Test("Store keeps explicit selection through a projection refresh")
    func storeProjectionSelectionPersistsThroughRepositorySeam() async throws {
        let first = testLearningContentProjection(entryID: "first-entry", targetText: "First")
        let second = testLearningContentProjection(entryID: "second-entry", targetText: "Second")
        let repository = InMemoryLearningContentRepository(seedEntries: [first.entries[0], second.entries[0]])
        let projection = try LearningContentProjection(
            entries: [first.entries[0], second.entries[0]],
            selectedEntry: first.entries[0],
            memoryItems: [],
            settingsCapabilities: LearningContentProjection.defaultSettingsCapabilities,
            practiceReadiness: [:],
            practiceItemsByEntryID: [:],
            renderingsByEntryID: [
                first.entries[0].id: #require(first.renderingsByEntryID[first.entries[0].id]),
                second.entries[0].id: #require(second.renderingsByEntryID[second.entries[0].id]),
            ]
        )
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in projection }
        )

        for _ in 0 ..< 50 where store.entries.count < 2 {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        let secondEntry = try #require(store.entry(id: "second-entry"))

        store.selectEntry(secondEntry)

        #expect(store.selectedEntry?.id == "second-entry")
    }

    @Test("Projection mode keeps entry mutations visible if the follow-up read fails")
    func storeProjectionMutationFallbackKeepsLocalSnapshot() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let sequence = ProjectionFailureSequence(
            projection: testLearningContentProjection(entryID: "initial-entry", targetText: "Initial")
        )
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in try await sequence.load() }
        )

        await sequence.waitForFirstLoad()
        let created = try store.createEntry(title: "Created", body: "Body", source: .typedText)
        await sequence.waitForFailure()

        #expect(store.entry(id: created.id)?.title == "Created")
        try store.deleteEntry(id: created.id)
        #expect(store.entry(id: created.id) == nil)
    }

    @Test("Projection ensureSeeded does not reload an already loaded snapshot")
    func projectionEnsureSeededDoesNotReload() async {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let projection = testLearningContentProjection(entryID: "projection-entry", targetText: "Projection")
        let counter = ProjectionLoadCallCounter()
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in
                await counter.increment()
                return projection
            }
        )

        #expect(await waitForLearningContent { store.loadState == .ready })
        #expect(await counter.value() == 1)

        store.ensureSeeded()
        for _ in 0 ..< 20 {
            await Task.yield()
        }

        #expect(await counter.value() == 1)
    }

    @Test("Projection selection updates locally without reloading the snapshot")
    func projectionSelectionDoesNotReload() async throws {
        let first = testLearningContentProjection(entryID: "first-entry", targetText: "First")
        let second = testLearningContentProjection(entryID: "second-entry", targetText: "Second")
        let projection = try LearningContentProjection(
            entries: [first.entries[0], second.entries[0]],
            selectedEntry: first.entries[0],
            memoryItems: [],
            settingsCapabilities: LearningContentProjection.defaultSettingsCapabilities,
            practiceReadiness: [:],
            practiceItemsByEntryID: [:],
            renderingsByEntryID: [
                first.entries[0].id: #require(first.renderingsByEntryID[first.entries[0].id]),
                second.entries[0].id: #require(second.renderingsByEntryID[second.entries[0].id]),
            ]
        )
        let repository = InMemoryLearningContentRepository(seedEntries: projection.entries)
        let counter = ProjectionLoadCallCounter()
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in
                await counter.increment()
                return projection
            }
        )

        #expect(await waitForLearningContent { store.loadState == .ready })
        let secondEntry = try #require(store.entry(id: "second-entry"))
        #expect(await counter.value() == 1)

        store.selectEntry(secondEntry)
        for _ in 0 ..< 20 {
            await Task.yield()
        }

        #expect(store.selectedEntry?.id == "second-entry")
        #expect(await counter.value() == 1)
    }

    @Test("Store latest-wins projection loading and ignores a released stale result")
    func storeLatestWinsProjectionLoading() async {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let first = testLearningContentProjection(entryID: "stale-entry", targetText: "Stale")
        let second = testLearningContentProjection(entryID: "fresh-entry", targetText: "Fresh")
        let sequence = ProjectionSequence(first: first, second: second)
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in await sequence.load() }
        )

        await sequence.waitForFirstStart()
        store.retryLoading()
        for _ in 0 ..< 100 where store.entry(id: "fresh-entry") == nil {
            await Task.yield()
        }
        #expect(store.entry(id: "fresh-entry") != nil)

        await sequence.releaseFirst()
        for _ in 0 ..< 50 {
            await Task.yield()
        }
        #expect(store.entry(id: "stale-entry") == nil)
        #expect(store.entry(id: "fresh-entry") != nil)
    }

    @Test("Store keeps the previous projection when a refresh fails")
    func storeProjectionFailurePreservesPreviousSnapshot() async {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let projection = testLearningContentProjection(entryID: "stable-entry", targetText: "Stable")
        let sequence = ProjectionFailureSequence(projection: projection)
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in try await sequence.load() }
        )

        await sequence.waitForFirstLoad()
        #expect(store.entry(id: "stable-entry") != nil)

        store.retryLoading()
        await sequence.waitForFailure()
        for _ in 0 ..< 20 {
            await Task.yield()
        }

        #expect(store.entry(id: "stable-entry") != nil)
        #expect(store.rendering(for: "stable-entry")?.targetText == "Stable")
        #expect(store.loadState == .ready)
    }

    @Test("Store exposes a failed empty projection and retries it")
    func storeProjectionFailureExposesRetryableState() async {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let projection = testLearningContentProjection(entryID: "recovered-entry", targetText: "Recovered")
        let gate = ProjectionLoadGate(projection: projection)
        let store = LearningContentStore(
            repository: repository,
            spaceID: "en",
            loadProjection: { _ in try await gate.load() }
        )

        await gate.waitForStart(number: 1)
        await gate.failCurrent()
        #expect(await waitForLearningContent { store.loadState == .failed })
        #expect(store.entries.isEmpty)

        store.retryLoading()
        #expect(store.loadState == .loading)
        await gate.waitForStart(number: 2)
        await gate.succeedCurrent()
        #expect(await waitForLearningContent { store.loadState == .ready })
        #expect(store.entry(id: "recovered-entry") != nil)
    }

    @Test("Synchronous fallback stores start in ready state")
    func synchronousFallbackStartsReady() {
        let store = LearningContentStore(
            repository: InMemoryLearningContentRepository(seedEntries: []),
            spaceID: "en"
        )

        #expect(store.loadState == .ready)
    }

    @Test("Store memoizes repeated rendering reads until the next reload")
    func storeMemoizesRepeatedRenderingReads() {
        let repository = InMemoryLearningContentRepository.seeded(spaceID: "en")
        let store = LearningContentStore(repository: repository, spaceID: "en")
        let entry = store.entries[0]

        _ = store.rendering(for: entry.id)
        _ = store.rendering(for: entry.id)

        #expect(repository.renderingReadCount == 1)

        store.selectEntry(entry)
        _ = store.rendering(for: entry.id)
        #expect(repository.renderingReadCount == 2)
    }

    @Test("Store centralizes seed, selection, creation, and derived content reads")
    func storeCentralizesRepositoryReadsAndMutations() throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let store = LearningContentStore(repository: repository, spaceID: "en")

        store.ensureSeeded()
        let originalEntries = store.entries

        #expect(originalEntries.count == 3)
        #expect(store.selectedEntry?.id == originalEntries.first?.id)

        let created = try store.createEntry(
            title: "Evening walk",
            body: "I walked after dinner.",
            source: .typedText
        )

        #expect(store.entries.first?.id == created.id)
        #expect(store.selectedEntry?.id == created.id)
        #expect(store.rendering(for: created) == nil)
        #expect(store.practiceItems(for: created).isEmpty)
        #expect(store.practiceSession(for: created) == nil)
        #expect(!store.memoryItems.contains { $0.entryID == created.id })

        let preview = store.generateLocalPreview(for: created)

        #expect(preview?.entryID == created.id)
        #expect(store.rendering(for: created)?.entryID == created.id)
        #expect(store.practiceItems(for: created).count == 1)
        #expect(store.practiceSession(for: created)?.entryID == created.id)
        #expect(store.memoryItems.contains { $0.entryID == created.id })
        #expect(store.settingsCapabilities.map(\.kind).contains(.interfaceLanguage))
        #expect(store.settingsCapabilities.map(\.kind).contains(.importExport))
        #expect(!store.settingsCapabilities.map(\.kind.title).contains("export"))
    }

    @Test("Store selection ignores entries outside the active space")
    func storeSelectionIgnoresEntriesOutsideActiveSpace() {
        let repository = InMemoryLearningContentRepository.seeded(spaceID: "en")
        let store = LearningContentStore(repository: repository, spaceID: "en")
        store.ensureSeeded()
        let originalSelection = store.selectedEntry?.id

        let foreignEntry = LearningEntry(
            id: "foreign-entry",
            spaceID: "ja",
            title: "Foreign",
            body: "Foreign",
            source: .typedText,
            scene: "Fixture",
            createdAt: Date(timeIntervalSince1970: 0)
        )

        store.selectEntry(foreignEntry)

        #expect(store.selectedEntry?.id == originalSelection)

        let staleSameSpaceEntry = LearningEntry(
            id: "stale-entry",
            spaceID: "en",
            title: "Stale",
            body: "Stale",
            source: .typedText,
            scene: "Fixture",
            createdAt: Date(timeIntervalSince1970: 0)
        )
        store.selectEntry(staleSameSpaceEntry)

        #expect(store.selectedEntry?.id == originalSelection)
    }

    @Test("Store routes sentence audio taps through injected action contract")
    func storeRoutesSentenceAudioTapsThroughActions() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let recorder = SentenceAudioPlaybackActionRecorder()
        let store = LearningContentStore(
            repository: repository,
            spaceID: "space-1",
            sentenceAudioPlaybackActions: SentenceAudioPlaybackActions(
                handleTap: { request in
                    await recorder.record(request)
                    return .playing(SentenceAudioKey(
                        sentenceSource: request.sentenceSource,
                        sentenceTextHash: "hash",
                        targetLanguageCode: request.targetLanguageCode,
                        configurationFingerprint: "fingerprint"
                    ))
                },
                presentationState: { _ in .idle }
            )
        )
        let entry = try store.createEntry(title: "Walk", body: "I walked home.", source: .typedText)
        let rendering = try #require(store.generateLocalPreview(for: entry))
        let sentence = try #require(rendering.sentences.first)
        let languageSpace = LanguageSpacePreview(
            id: "space-1",
            name: "English",
            nativeLanguage: "zh-Hans",
            targetLanguage: "English",
            targetLanguageCode: "en",
            level: .a1
        )

        await store.handleSentenceAudioTap(
            rendering: rendering,
            sentence: sentence,
            sentenceIndex: 0,
            languageSpace: languageSpace
        )

        let recordedRequests = await recorder.requests
        let request = try #require(recordedRequests.first)
        #expect(request.languageSpaceID == "space-1")
        #expect(request.sentenceIndex == 0)
        #expect(request.targetText == sentence.targetText)
        #expect(store.sentenceAudioPlaybackState(for: sentence.id).activeKey?.targetLanguageCode == "en")
    }

    @Test("Store runs learning material generation action and exposes generated rendering")
    func storeRunsLearningMaterialGenerationAction() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-1") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)

        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())

        #expect(store.generationState(for: entry).materialID == "material-operation-1")
        #expect(store.generationState(for: entry).isRunning == false)
        #expect(store.rendering(for: entry)?.targetText == "I went to a cafe today.")
        #expect(store.rendering(for: entry)?.isMock == false)
    }

    @Test("Store commits generated rendering to repository so a reconstructed store can read it without shadow cache")
    func storeCommitsGeneratedRenderingToRepository() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-1") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)

        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())

        // The repository itself must have the rendering — not just the store's shadow cache.
        // This verifies that a reconstructed store (e.g., after space switch) can read it.
        #expect(repository.rendering(for: entry.id)?.targetText == "I went to a cafe today.")
    }

    @Test("Store blocks overlong learning material generation before action")
    func storeBlocksOverlongLearningMaterialGeneration() async throws {
        let actionCounter = LearningMaterialActionCallCounter()
        let blockedRecorder = LearningMaterialBlockedOperationRecorder()
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { _, _, _ in
                await actionCounter.increment()
                return .failed(.unknown)
            },
            recordBlockedOperation: { operationID, entryID, prompt, category, bucket in
                await blockedRecorder.record(operationID, entryID, prompt, category, bucket)
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "blocked-operation") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let longText = String(repeating: "我", count: 3100)
        let entry = try store.createEntry(title: "Long", body: longText, source: .typedText)

        let formal = "builtin.learning_material.generate_formal.v1"
        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace(), promptPresetID: formal)

        #expect(store.generationState(for: entry) == .blocked(.contentTooLong))
        #expect(await actionCounter.value == 0)
        #expect(await blockedRecorder.records == [
            LearningMaterialBlockedOperationRecord(
                operationID: DiagnosticOperationID(rawValue: "blocked-operation"),
                entryID: entry.id,
                prompt: .generation(presetID: formal),
                category: .contentTooLong,
                bucket: .tooLong
            ),
        ])
    }

    @Test("Store cancels running generation and discards late result")
    func storeCancelsRunningGenerationAndDiscardsLateResult() async throws {
        let gate = LearningMaterialGenerationGate()
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                await gate.waitUntilReleased()
                return .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            cancelOperation: { operationID, _, _, _, _ in
                await gate.recordCancelled(operationID)
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-cancel") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)

        let task = Task {
            await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())
        }
        await gate.waitUntilStarted()

        await store.cancelLearningMaterialGeneration(for: entry)
        await gate.release()
        await task.value

        #expect(store.generationState(for: entry) == LearningMaterialGenerationState.cancelled(materialID: nil))
        #expect(store.rendering(for: entry) == nil)
        #expect(await gate.cancelledOperations == [DiagnosticOperationID(rawValue: "operation-cancel")])
    }

    @Test("Store edits learning text as stale and refreshes analysis without regenerating text")
    func storeEditsLearningTextAndRefreshesAnalysis() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            updateLearningText: { materialID, learningText in
                .generated(sampleLearningMaterial(
                    materialID: materialID,
                    entryID: "entry-1-en",
                    learningText: learningText,
                    analysisStatus: .stale
                ))
            },
            analyzeCurrentText: { input, operationID, _ in
                .generated(sampleLearningMaterial(
                    materialID: input.materialID,
                    entryID: "entry-1-en",
                    learningText: input.learningText,
                    operationID: operationID,
                    analysisStatus: .fresh
                ))
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-1") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)

        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())
        await store.updateLearningText(
            materialID: "material-operation-1",
            entryID: entry.id,
            learningText: "I wrote at a cafe today."
        )

        #expect(store.generationState(for: entry).analysisIsStale == true)
        #expect(store.rendering(for: entry)?.targetText == "I wrote at a cafe today.")

        await store.analyzeCurrentLearningText(for: entry, languageSpace: sampleLanguageSpace())

        #expect(store.generationState(for: entry).analysisIsStale == false)
        #expect(store.rendering(for: entry)?.targetText == "I wrote at a cafe today.")
        #expect(store.rendering(for: entry)?.sentences.first?.targetText == "I wrote at a cafe today.")
    }

    @Test("Store updates source entry body and derives stale source material state")
    func storeUpdatesSourceEntryBodyAndDerivesSourceStaleState() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                .generated(sampleLearningMaterial(
                    entryID: input.entryID,
                    operationID: operationID,
                    sourceEntryBodyHash: LearningMaterialTextHash.sha256(for: input.sourceText)
                ))
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-1") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)
        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())

        let updated = try store.updateEntryBody(entryID: entry.id, body: "今天我去图书馆。")

        #expect(updated.body == "今天我去图书馆。")
        #expect(store.selectedEntry?.body == "今天我去图书馆。")
        #expect(store.entries.first?.body == "今天我去图书馆。")
        #expect(store.sourceEntryIsStale(for: updated))
        #expect(store.rendering(for: updated)?.targetText == "I went to a cafe today.")
    }

    @Test("Store regeneration clears source stale while learning text edit only marks analysis stale")
    func storeRegenerationClearsSourceStaleAndLearningTextEditKeepsSourceFreshness() async throws {
        let generationText = LearningMaterialGenerationText("I went to a cafe today.")
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                let text = await generationText.value
                return .generated(sampleLearningMaterial(
                    entryID: input.entryID,
                    learningText: text,
                    operationID: operationID,
                    sourceEntryBodyHash: LearningMaterialTextHash.sha256(for: input.sourceText)
                ))
            },
            updateLearningText: { materialID, learningText in
                .generated(sampleLearningMaterial(
                    materialID: materialID,
                    entryID: "entry-1-en",
                    learningText: learningText,
                    analysisStatus: .stale,
                    sourceEntryBodyHash: LearningMaterialTextHash.sha256(for: "今天我去图书馆。")
                ))
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-1") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)
        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())
        let updated = try store.updateEntryBody(entryID: entry.id, body: "今天我去图书馆。")

        #expect(store.sourceEntryIsStale(for: updated))

        await generationText.update("I went to the library today.")
        await store.generateLearningMaterial(for: updated, languageSpace: sampleLanguageSpace())

        #expect(!store.sourceEntryIsStale(for: updated))

        await store.updateLearningText(
            materialID: "material-operation-1",
            entryID: updated.id,
            learningText: "I wrote at the library today."
        )

        #expect(store.generationState(for: updated).analysisIsStale)
        #expect(!store.sourceEntryIsStale(for: updated))
    }

    @Test("Store keeps stale material retry context when reanalysis fails")
    func storeKeepsStaleMaterialRetryContextWhenReanalysisFails() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let actions = LearningMaterialGenerationActions(
            generateMaterial: { input, operationID, _ in
                .generated(sampleLearningMaterial(entryID: input.entryID, operationID: operationID))
            },
            updateLearningText: { materialID, learningText in
                .generated(sampleLearningMaterial(
                    materialID: materialID,
                    entryID: "entry-1-en",
                    learningText: learningText,
                    analysisStatus: .stale
                ))
            },
            analyzeCurrentText: { _, _, _ in
                .failed(.networkUnavailable)
            },
            operationIDGenerator: { DiagnosticOperationID(rawValue: "operation-1") }
        )
        let store = LearningContentStore(repository: repository, spaceID: "en", generationActions: actions)
        let entry = try store.createEntry(title: "Cafe", body: "今天我去咖啡馆。", source: .typedText)

        await store.generateLearningMaterial(for: entry, languageSpace: sampleLanguageSpace())
        await store.updateLearningText(
            materialID: "material-operation-1",
            entryID: entry.id,
            learningText: "I wrote at a cafe today."
        )
        await store.analyzeCurrentLearningText(for: entry, languageSpace: sampleLanguageSpace())

        let state = store.generationState(for: entry)
        #expect(state.materialID == "material-operation-1")
        #expect(state.analysisIsStale)
        #expect(state.canStartGeneration)
        #expect(state.operationID?.rawValue == "operation-1")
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

func testLearningContentProjection(
    entryID: String,
    targetText: String,
    practiceProgress: PracticeProgress = .zero
) -> LearningContentProjection {
    let entry = LearningEntry(
        id: entryID,
        spaceID: "en",
        title: entryID,
        body: "Source",
        source: .typedText,
        scene: "Scene",
        createdAt: Date(timeIntervalSince1970: 1)
    )
    let rendering = LearningRendering(
        id: "material-\(entryID)",
        entryID: entryID,
        targetText: targetText,
        promptLabel: "prompt",
        providerLabel: "provider",
        isMock: false,
        sourceEntryBodyHash: LearningMaterialTextHash.sha256(for: entry.body),
        sentences: [
            RenderingSentence(id: "sentence-\(entryID)", translation: "Native", targetText: targetText, note: "Note"),
        ]
    )
    let practice = PracticeItem(
        id: "projected-practice",
        entryID: entryID,
        title: "Practice",
        kind: .shadowing,
        summary: "Prompt"
    )
    return LearningContentProjection(
        entries: [entry],
        selectedEntry: entry,
        memoryItems: [],
        settingsCapabilities: LearningContentProjection.defaultSettingsCapabilities,
        practiceReadiness: [entryID: true],
        practiceItemsByEntryID: [entryID: [practice]],
        renderingsByEntryID: [entryID: rendering],
        practiceProgressByEntryID: [entryID: practiceProgress]
    )
}

private actor ProjectionSequence {
    private let first: LearningContentProjection
    private let second: LearningContentProjection
    private var callCount = 0
    private var firstStarted = false
    private var firstReleased = false

    init(first: LearningContentProjection, second: LearningContentProjection) {
        self.first = first
        self.second = second
    }

    func load() async -> LearningContentProjection {
        callCount += 1
        if callCount == 1 {
            firstStarted = true
            while !firstReleased {
                await Task.yield()
            }
            return first
        }
        return second
    }

    func waitForFirstStart() async {
        while !firstStarted {
            await Task.yield()
        }
    }

    func releaseFirst() {
        firstReleased = true
    }
}

private enum ProjectionFailureSequenceError: Error {
    case failed
}

private actor ProjectionFailureSequence {
    private let projection: LearningContentProjection
    private var callCount = 0
    private var firstLoaded = false
    private var secondAttempted = false

    init(projection: LearningContentProjection) {
        self.projection = projection
    }

    func load() throws -> LearningContentProjection {
        callCount += 1
        if callCount == 1 {
            firstLoaded = true
            return projection
        }
        secondAttempted = true
        throw ProjectionFailureSequenceError.failed
    }

    func waitForFirstLoad() async {
        while !firstLoaded {
            await Task.yield()
        }
    }

    func waitForFailure() async {
        while !secondAttempted {
            await Task.yield()
        }
    }
}

actor ProjectionLoadCallCounter {
    private var count = 0

    func increment() {
        count += 1
    }

    func value() -> Int {
        count
    }
}

private enum ProjectionLoadGateError: Error {
    case failed
}

private actor ProjectionLoadGate {
    private let projection: LearningContentProjection
    private var startedCount = 0
    private var startContinuations: [Int: [CheckedContinuation<Void, Never>]] = [:]
    private var resultContinuations: [CheckedContinuation<Result<LearningContentProjection, Error>, Never>] = []

    init(projection: LearningContentProjection) {
        self.projection = projection
    }

    func load() async throws -> LearningContentProjection {
        startedCount += 1
        let currentCount = startedCount
        startContinuations[currentCount, default: []].forEach { $0.resume() }
        startContinuations[currentCount] = nil
        let result = await withCheckedContinuation { continuation in
            resultContinuations.append(continuation)
        }
        return try result.get()
    }

    func waitForStart(number: Int) async {
        guard startedCount < number else { return }
        await withCheckedContinuation { continuation in
            startContinuations[number, default: []].append(continuation)
        }
    }

    func failCurrent() {
        guard !resultContinuations.isEmpty else { return }
        resultContinuations.removeFirst().resume(returning: .failure(ProjectionLoadGateError.failed))
    }

    func succeedCurrent() {
        guard !resultContinuations.isEmpty else { return }
        resultContinuations.removeFirst().resume(returning: .success(projection))
    }
}

@MainActor
extension LearningContentStoreTests {
    @Test("Store clears stale active sentence audio state when another sentence starts")
    func storeClearsStaleActiveSentenceAudioStateWhenAnotherSentenceStarts() async {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let store = LearningContentStore(
            repository: repository,
            spaceID: "space-1",
            sentenceAudioPlaybackActions: SentenceAudioPlaybackActions(
                handleTap: { request in
                    .playing(SentenceAudioKey(
                        sentenceSource: request.sentenceSource,
                        sentenceTextHash: "hash-\(request.sentenceIndex)",
                        targetLanguageCode: request.targetLanguageCode,
                        configurationFingerprint: "fingerprint"
                    ))
                },
                presentationState: { _ in .idle }
            )
        )
        let rendering = LearningRendering(
            id: "material-1",
            entryID: "entry-1",
            targetText: "First sentence. Second sentence.",
            promptLabel: "Local",
            providerLabel: "Fixture",
            isMock: false,
            sourceEntryBodyHash: "hash",
            sentences: [
                RenderingSentence(
                    id: "sentence-1",
                    translation: "第一句。",
                    targetText: "First sentence.",
                    note: ""
                ),
                RenderingSentence(
                    id: "sentence-2",
                    translation: "第二句。",
                    targetText: "Second sentence.",
                    note: ""
                ),
            ]
        )
        let languageSpace = LanguageSpacePreview(
            id: "space-1",
            name: "English",
            nativeLanguage: "zh-Hans",
            targetLanguage: "English",
            targetLanguageCode: "en",
            level: .a1
        )

        await store.handleSentenceAudioTap(
            rendering: rendering,
            sentence: rendering.sentences[0],
            sentenceIndex: 0,
            languageSpace: languageSpace
        )
        await store.handleSentenceAudioTap(
            rendering: rendering,
            sentence: rendering.sentences[1],
            sentenceIndex: 1,
            languageSpace: languageSpace
        )

        #expect(store.sentenceAudioPlaybackState(for: "sentence-1") == .idle)
        #expect(store.sentenceAudioPlaybackState(for: "sentence-2").activeKey?.sentenceSource
            == .learningMaterialSentence(materialID: "material-1", sentenceIndex: 1))
    }

    @Test("Store applies sentence audio completion updates from action stream")
    func storeAppliesSentenceAudioCompletionUpdatesFromActionStream() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let updates = SentenceAudioPlaybackStateUpdateProbe()
        let store = LearningContentStore(
            repository: repository,
            spaceID: "space-1",
            sentenceAudioPlaybackActions: SentenceAudioPlaybackActions(
                handleTap: { request in
                    .playing(SentenceAudioKey(
                        sentenceSource: request.sentenceSource,
                        sentenceTextHash: "hash",
                        targetLanguageCode: request.targetLanguageCode,
                        configurationFingerprint: "fingerprint"
                    ))
                },
                presentationState: { _ in .idle },
                stateUpdates: { _ in
                    updates.stream()
                }
            )
        )
        let entry = try store.createEntry(title: "Walk", body: "I walked home.", source: .typedText)
        let rendering = try #require(store.generateLocalPreview(for: entry))
        let sentence = try #require(rendering.sentences.first)
        let languageSpace = LanguageSpacePreview(
            id: "space-1",
            name: "English",
            nativeLanguage: "zh-Hans",
            targetLanguage: "English",
            targetLanguageCode: "en",
            level: .a1
        )

        await store.handleSentenceAudioTap(
            rendering: rendering,
            sentence: sentence,
            sentenceIndex: 0,
            languageSpace: languageSpace
        )
        #expect(store.sentenceAudioPlaybackState(for: sentence.id).activeKey != nil)

        updates.yield(.idle)
        let didReset = await waitForLearningContent {
            store.sentenceAudioPlaybackState(for: sentence.id) == .idle
        }
        #expect(didReset)
    }

    @Test("Store publishes sentence audio completion updates for visible detail views")
    func storePublishesSentenceAudioCompletionUpdatesForVisibleDetailViews() async throws {
        let repository = InMemoryLearningContentRepository(seedEntries: [])
        let updates = SentenceAudioPlaybackStateUpdateProbe()
        let store = LearningContentStore(
            repository: repository,
            spaceID: "space-1",
            sentenceAudioPlaybackActions: SentenceAudioPlaybackActions(
                handleTap: { request in
                    .playing(SentenceAudioKey(
                        sentenceSource: request.sentenceSource,
                        sentenceTextHash: "hash",
                        targetLanguageCode: request.targetLanguageCode,
                        configurationFingerprint: "fingerprint"
                    ))
                },
                presentationState: { _ in .idle },
                stateUpdates: { _ in
                    updates.stream()
                }
            )
        )
        let changeCounter = PublishedChangeCounter()
        let cancellable = store.objectWillChange.sink {
            changeCounter.increment()
        }
        defer {
            cancellable.cancel()
        }
        let entry = try store.createEntry(title: "Walk", body: "I walked home.", source: .typedText)
        let rendering = try #require(store.generateLocalPreview(for: entry))
        let sentence = try #require(rendering.sentences.first)

        await store.handleSentenceAudioTap(
            rendering: rendering,
            sentence: sentence,
            sentenceIndex: 0,
            languageSpace: LanguageSpacePreview(
                id: "space-1",
                name: "English",
                nativeLanguage: "zh-Hans",
                targetLanguage: "English",
                targetLanguageCode: "en",
                level: .a1
            )
        )
        let countAfterPlaying = changeCounter.value

        updates.yield(.idle)
        let didPublishIdle = await waitForLearningContent {
            store.sentenceAudioPlaybackState(for: sentence.id) == .idle
                && changeCounter.value > countAfterPlaying
        }

        #expect(didPublishIdle)
    }
}

private final class PublishedChangeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var value: Int {
        lock.lock()
        defer {
            lock.unlock()
        }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }
}

private actor SentenceAudioPlaybackActionRecorder {
    private(set) var requests: [SentenceAudioRequest] = []

    func record(_ request: SentenceAudioRequest) {
        requests.append(request)
    }
}

private final class SentenceAudioPlaybackStateUpdateProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<SentenceAudioPresentationState>.Continuation?
    private var pendingStates: [SentenceAudioPresentationState] = []

    func stream() -> AsyncStream<SentenceAudioPresentationState> {
        AsyncStream { continuation in
            lock.lock()
            self.continuation = continuation
            let pendingStates = self.pendingStates
            self.pendingStates.removeAll()
            lock.unlock()
            for state in pendingStates {
                continuation.yield(state)
            }
        }
    }

    func yield(_ state: SentenceAudioPresentationState) {
        lock.lock()
        let continuation = continuation
        if continuation == nil {
            pendingStates.append(state)
        }
        lock.unlock()
        continuation?.yield(state)
    }
}

@MainActor
func waitForLearningContent(
    timeoutNanoseconds: UInt64 = 1_000_000_000,
    condition: @escaping () -> Bool
) async -> Bool {
    let deadline = ContinuousClock.now + .nanoseconds(Int(timeoutNanoseconds))
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
    }
    return condition()
}

private actor LearningMaterialActionCallCounter {
    private var callCount = 0

    var value: Int {
        callCount
    }

    func increment() {
        callCount += 1
    }
}

private struct LearningMaterialBlockedOperationRecord: Equatable {
    var operationID: DiagnosticOperationID
    var entryID: String
    var prompt: LearningMaterialOperationPrompt
    var category: LearningMaterialGenerationFailureCategory
    var bucket: LearningMaterialEstimatedTokenBucket
}

private actor LearningMaterialBlockedOperationRecorder {
    private var values: [LearningMaterialBlockedOperationRecord] = []

    var records: [LearningMaterialBlockedOperationRecord] {
        values
    }

    func record(
        _ operationID: DiagnosticOperationID,
        _ entryID: String,
        _ prompt: LearningMaterialOperationPrompt,
        _ category: LearningMaterialGenerationFailureCategory,
        _ bucket: LearningMaterialEstimatedTokenBucket
    ) {
        values.append(
            LearningMaterialBlockedOperationRecord(
                operationID: operationID,
                entryID: entryID,
                prompt: prompt,
                category: category,
                bucket: bucket
            )
        )
    }
}

private actor LearningMaterialGenerationGate {
    private var started = false
    private var released = false
    private var startContinuations: [CheckedContinuation<Void, Never>] = []
    private var releaseContinuations: [CheckedContinuation<Void, Never>] = []
    private var cancellations: [DiagnosticOperationID] = []

    var cancelledOperations: [DiagnosticOperationID] {
        cancellations
    }

    func waitUntilStarted() async {
        if started {
            return
        }
        await withCheckedContinuation { continuation in
            startContinuations.append(continuation)
        }
    }

    func waitUntilReleased() async {
        started = true
        startContinuations.forEach { $0.resume() }
        startContinuations.removeAll()
        if released {
            return
        }
        await withCheckedContinuation { continuation in
            releaseContinuations.append(continuation)
        }
    }

    func release() {
        released = true
        releaseContinuations.forEach { $0.resume() }
        releaseContinuations.removeAll()
    }

    func recordCancelled(_ operationID: DiagnosticOperationID) {
        cancellations.append(operationID)
    }
}

private actor LearningMaterialGenerationText {
    private var text: String

    init(_ text: String) {
        self.text = text
    }

    var value: String {
        text
    }

    func update(_ text: String) {
        self.text = text
    }
}

func sampleLearningMaterial(
    entryID: String,
    operationID: DiagnosticOperationID,
    sourceEntryBodyHash: String = LearningMaterialTextHash.sha256(for: "今天我去咖啡馆。")
) -> LearningMaterial {
    sampleLearningMaterial(
        materialID: "material-\(operationID.rawValue)",
        entryID: entryID,
        learningText: "I went to a cafe today.",
        operationID: operationID,
        analysisStatus: .fresh,
        sourceEntryBodyHash: sourceEntryBodyHash
    )
}

func sampleLearningMaterial(
    entryID: String,
    learningText: String,
    operationID: DiagnosticOperationID,
    sourceEntryBodyHash: String
) -> LearningMaterial {
    sampleLearningMaterial(
        materialID: "material-\(operationID.rawValue)",
        entryID: entryID,
        learningText: learningText,
        operationID: operationID,
        analysisStatus: .fresh,
        sourceEntryBodyHash: sourceEntryBodyHash
    )
}

func sampleLearningMaterial(
    materialID: String,
    entryID: String,
    learningText: String,
    operationID _: DiagnosticOperationID = DiagnosticOperationID(rawValue: "operation-1"),
    analysisStatus: LearningMaterialAnalysisStatus,
    sourceEntryBodyHash: String = LearningMaterialTextHash.sha256(for: "今天我去咖啡馆。")
) -> LearningMaterial {
    LearningMaterial(
        id: materialID,
        entryID: entryID,
        spaceID: "en",
        inputKind: .nativeRecord,
        promptMode: .automaticLearningMaterial,
        learningText: learningText,
        originalGeneratedText: "I went to a cafe today.",
        sourceEntryBodyHash: sourceEntryBodyHash,
        revisionSummary: [],
        analysis: LearningMaterialAnalysis(
            status: analysisStatus,
            sourceTextHash: "hash",
            sentences: [
                LearningSentenceAnalysis(
                    id: "sentence-1",
                    nativeSentence: "我今天去咖啡馆。",
                    targetSentence: learningText,
                    literalTranslation: "I today went cafe.",
                    naturalTranslation: learningText,
                    grammarNotes: ["went is past tense."],
                    keyPoints: ["went to"],
                    position: 0
                ),
            ],
            memoryCandidates: [],
            practiceCandidates: []
        ),
        metadata: LearningMaterialGenerationMetadata(
            promptID: "builtin.learning_material.generate.v1",
            promptVersion: "1",
            providerProfileID: "profile-1",
            providerEndpointID: "endpoint-1",
            providerPresetID: "openai",
            modelName: "gpt-4.1-mini",
            generatedAt: Date(timeIntervalSince1970: 0)
        ),
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 0),
        isCurrent: true
    )
}
