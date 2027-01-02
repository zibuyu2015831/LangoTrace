import Combine
import Foundation
import LangoTraceAI
import LangoTraceCore
import LangoTraceData
import LangoTraceLearnerModel
import LangoTraceSpeech
import LangoTraceSync
import LangoTraceUI
import os
import SwiftUI

// Bootstrap intentionally keeps the complete production dependency graph in one place.
// swiftlint:disable file_length

private let generationLogger = Logger(subsystem: "com.zibuyu.LangoTrace", category: "generation")

struct AppEnvironment {
    let makeLanguageSpaceRepository: @Sendable () throws -> any LanguageSpaceRepository
    let learningContentRepository: any LearningContentRepository
    let learningMaterialGenerationActions: LearningMaterialGenerationActions
    let promptPresetPreferenceRepository: (any PromptPresetPreferenceRepository)?
    let sentenceAudioPlaybackActions: SentenceAudioPlaybackActions
    let readingLibraryActions: ReadingLibraryActions
    let readingExplanationAction: ReadingExplanationAction
    let readingTTSAction: ReadingTTSAction
    let readingCacheStorage: (any ReadingExplanationCacheRepositoryProtocol)?
    let practiceActions: PracticeActions
    let photoWritingActions: PhotoWritingActions
    let photoDisplayActions: PhotoDisplayActions
    let aiProviderSettingsActions: AIProviderSettingsActions
    let aiRequestPreviewActions: AIRequestPreviewActions
    let aiRequestLogActions: AIRequestLogActions
    let portableTransferActions: PortableTransferActions?
    let localSearchActions: LocalSearchActions
    let memoryDepositActions: MemoryDepositActions
    let memoryReviewActions: MemoryReviewActions
    /// LM02 Slice 1: learner profile overview seam (snapshot load + Memory governance).
    let learnerProfileActions: LearnerProfileActions
    // LM03-S1: Language Companion conversation seam + per-device feature switch (default OFF).
    let companionChatActions: CompanionChatActions
    let companionFeatureStore: any CompanionFeaturePreferenceStore
    let syncService: any SyncService
    // LM01: the Learner Model seam is assembled here so LM02's overview UI can consume
    // Ability knowledge coverage without re-wiring. No UI reads it yet (compute-on-read,
    // pure local; nil when the database is unavailable).
    let learnerContextProvider: (any LearnerContextProvider)?
    // LM02-S2: Style surface-imprint seam (seam-only forward infra, no consumer yet).
    let learnerStyleProvider: (any LearnerStyleProvider)?
    // LM02-S4a: reading lookup-capture action persisting behaviour-signal events.
    let readingLookupCaptureAction: ReadingLookupCaptureAction
    // LM02-S4b: band-level source driving derive() (via hysteresis in the store).
    let readingBandLevelSource: ReadingBandLevelSource
    // E12: recomputes settings row values (AI provider / sync / local data) off the main
    // thread from non-sensitive snapshots only — never Keychain plaintext, never a probe.
    let loadSettingsStatus: @Sendable () async -> SettingsStatusProjection
    let loadLearningContentProjection: (@Sendable (String) async throws -> LearningContentProjection)?

    // AppEnvironment assembles the cross-package production graph in one place.
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    static func bootstrap(databaseURL: URL? = nil) -> AppEnvironment {
        bootstrap(
            databaseFactory: SharedAppDatabaseFactory(databaseURL: databaseURL),
            databaseURL: databaseURL
        )
    }

    static func bootstrap(preopenedDatabase: AppDatabase, databaseURL: URL? = nil) -> AppEnvironment {
        bootstrap(
            databaseFactory: SharedAppDatabaseFactory(preopenedDatabase: preopenedDatabase),
            databaseURL: databaseURL
        )
    }

    // The database factory is injected so async startup can open SQLite and run
    // migrations off the main actor, then assemble the graph against that same pool.
    // swiftlint:disable:next function_body_length cyclomatic_complexity
    private static func bootstrap(
        databaseFactory: SharedAppDatabaseFactory,
        databaseURL: URL?
    ) -> AppEnvironment {
        let credentialStore = KeychainAIProviderCredentialStore()
        let diagnosticLogger = makeDiagnosticLogger(databaseFactory: databaseFactory)
        let learningContentRepository = makeLearningContentRepository(
            databaseFactory: databaseFactory,
            diagnosticLogger: diagnosticLogger
        )
        let learningContentProjectionReader: LearningContentProjectionReader? = try? LearningContentProjectionReader(
            database: databaseFactory.database(),
            diagnosticLogger: diagnosticLogger
        )
        let loadLearningContentProjection: (@Sendable (String) async throws -> LearningContentProjection)? = if let reader = learningContentProjectionReader {
            { spaceID in
                try await reader.load(spaceID: spaceID)
            }
        } else {
            nil
        }
        let ttsPreviewStore = InMemoryTTSAudioPreviewStore()
        let ttsPreviewPlaybackService = DefaultTTSAudioPreviewPlaybackService(previewStore: ttsPreviewStore)
        let sentenceAudioPlaybackCoordinatorBox = SentenceAudioPlaybackCoordinatorBox {
            try SentenceAudioPlaybackAssembly.makeCoordinator(
                database: databaseFactory.database(),
                mediaArtifactsRoot: SentenceAudioPlaybackAssembly.defaultMediaArtifactsRoot(),
                credentialStore: credentialStore,
                diagnosticLogger: diagnosticLogger,
                ttsPreviewStore: ttsPreviewStore
            )
        }

        // E6/E5-Slice2: local, non-sensitive AI request log recorder (built early
        // so practice actions can write critique request logs).
        let aiRequestLogRepository: (any AIRequestLogRepository)? =
            (try? databaseFactory.database()).map { GRDBAIRequestLogRepository(database: $0) }
        let aiRequestLogRecorder = AIRequestLogRecorder(repository: aiRequestLogRepository)

        let readingCacheStorage: (any ReadingExplanationCacheRepositoryProtocol)?
        do {
            readingCacheStorage = try GRDBReadingExplanationCacheRepository(
                database: databaseFactory.database()
            )
        } catch {
            readingCacheStorage = nil
            recordBootstrapComponentFailure(
                component: "reading_explanation_cache",
                error: error,
                name: .aiProviderConfigurationDatabaseWriteFailed,
                domain: .dataStorage,
                diagnosticLogger: diagnosticLogger
            )
        }

        let practiceActions: PracticeActions
        do {
            practiceActions = try PracticeActionsAssembly.makeActions(
                database: databaseFactory.database(),
                mediaArtifactsRoot: SentenceAudioPlaybackAssembly.defaultMediaArtifactsRoot(),
                diagnosticLogger: diagnosticLogger,
                credentialStore: credentialStore,
                aiRequestLogRecorder: aiRequestLogRecorder
            )
        } catch {
            practiceActions = .disabled
            recordBootstrapComponentFailure(
                component: "practice_actions",
                error: error,
                name: .practiceRecordingFailed,
                domain: .practiceRecording,
                diagnosticLogger: diagnosticLogger
            )
        }

        let photoWritingActions: PhotoWritingActions
        do {
            let database = try databaseFactory.database()
            let mediaRoot = try SentenceAudioPlaybackAssembly.defaultMediaArtifactsRoot()
            let fileStore = try LocalMediaArtifactFileStore(rootDirectory: mediaRoot)
            photoWritingActions = PhotoWritingActionsAssembly.makeActions(
                database: database,
                fileStore: fileStore,
                credentialStore: credentialStore,
                aiRequestLogRecorder: aiRequestLogRecorder
            )
        } catch {
            photoWritingActions = .disabled
            recordBootstrapComponentFailure(
                component: "photo_writing_actions",
                error: error,
                name: .aiProviderConfigurationDatabaseWriteFailed,
                domain: .dataStorage,
                diagnosticLogger: diagnosticLogger
            )
        }

        let photoDisplayActions: PhotoDisplayActions
        do {
            let database = try databaseFactory.database()
            let mediaRoot = try SentenceAudioPlaybackAssembly.defaultMediaArtifactsRoot()
            let fileStore = try LocalMediaArtifactFileStore(rootDirectory: mediaRoot)
            let attachmentRepo = GRDBEntryPhotoAttachmentRepository(database: database)
            photoDisplayActions = PhotoDisplayActions { request in
                await Task.detached(priority: .utility) {
                    guard let relativePaths = try? attachmentRepo.photoRelativePaths(forEntryID: request.entryID) else {
                        return nil
                    }
                    let urls = relativePaths.compactMap {
                        try? fileStore.absoluteURLForInternalUse(relativePath: $0)
                    }
                    return PhotoDisplayImageLoader.loadData(
                        from: urls,
                        maxPixelSize: request.maxPixelSize
                    )
                }.value
            }
        } catch {
            photoDisplayActions = .disabled
            recordBootstrapComponentFailure(
                component: "photo_display_actions",
                error: error,
                name: .aiProviderConfigurationDatabaseWriteFailed,
                domain: .dataStorage,
                diagnosticLogger: diagnosticLogger
            )
        }

        let previewStore = makeRequestPreviewStore(databaseFactory: databaseFactory)
        Task { await previewStore.refresh() }
        let aiRequestPreviewActions = AIRequestPreviewActions { entry, presetID in
            let id = presetID ?? LearningMaterialPromptRegistry.generationPromptID
            guard let style = LearningMaterialGenerationStyle(rawValue: id),
                  var projection = previewStore.projection(
                      length: AIRequestLengthBucket(characterCount: entry.body.count)
                  )
            else { return nil }
            projection.promptID = style.rawValue
            return projection
        }
        let aiRequestLogActions = aiRequestLogRepository.map { repository in
            AIRequestLogActions { try await repository.recentAll(limit: 100) }
        } ?? .disabled

        // E9: local FTS search (rebuildable derived data; source-revision freshness gate).
        let localSearchRepository: (any LocalSearchRepository)? =
            (try? databaseFactory.database()).map { GRDBLocalSearchRepository(database: $0) }
        let localSearchActions = LocalSearchActions(
            search: { query, spaceID, perGroupLimit in
                guard let localSearchRepository else {
                    throw NSError(domain: "LangoTrace.LocalSearch", code: 2)
                }
                return try await localSearchRepository.search(query: query, spaceID: spaceID, perGroupLimit: perGroupLimit)
            },
            rebuildIndex: { spaceID in
                guard let localSearchRepository else {
                    throw NSError(domain: "LangoTrace.LocalSearch", code: 1)
                }
                try await localSearchRepository.ensureSearchIndex(spaceID: spaceID)
            }
        )

        // E7: memory deposit (user main data; explicit "add to memory" action).
        let memoryItemRepository: (any MemoryItemRepository)? =
            (try? databaseFactory.database()).map { GRDBMemoryItemRepository(database: $0) }

        // LM01: Learner Model Ability coverage (compute-on-read, pure local).
        let learnerContextProvider: (any LearnerContextProvider)? =
            (try? databaseFactory.database()).map { GRDBLearnerContextProvider(reader: $0.reader) }

        // LM02-S2: Style surface-imprint provider (seam-only, no consumer yet).
        let learnerStyleProvider: (any LearnerStyleProvider)? =
            (try? databaseFactory.database()).map { GRDBLearnerStyleProvider(reader: $0.reader) }

        // LM02-S4a/S4b: reading lookup-capture action + band-level source.
        let readingLookupCaptureAction = makeReadingLookupCaptureAction(databaseFactory: databaseFactory)
        let readingBandLevelSource = makeReadingBandLevelSource(databaseFactory: databaseFactory)

        // E12: settings status projection. Reads only the non-sensitive config snapshot and
        // the on-disk footprint; the sync value comes from the (disabled) sync service.
        let settingsConfigRepository: GRDBAIProviderConfigurationRepository? =
            (try? databaseFactory.database()).map { GRDBAIProviderConfigurationRepository(database: $0) }
        let settingsUsageService: LocalDataUsageService? = {
            guard let settingsDatabaseURL = databaseURL ?? (try? LanguageSpaceDatabaseLocation.defaultDatabaseURL()),
                  let settingsMediaArtifactsRoot = try? SentenceAudioPlaybackAssembly.defaultMediaArtifactsRoot()
            else { return nil }
            return LocalDataUsageService(
                databaseURL: settingsDatabaseURL,
                mediaArtifactsRoot: settingsMediaArtifactsRoot
            )
        }()
        let settingsSyncService = DisabledSyncService()
        let syncEnabledSnapshot = settingsSyncService.isEnabled
        let loadSettingsStatus: @Sendable () async -> SettingsStatusProjection = {
            var aiProvider: AIProviderListStatus = .readFailed
            if let settingsConfigRepository {
                aiProvider = await SettingsCapabilityProjectionService(
                    configurationRepository: settingsConfigRepository
                ).aiProviderStatus()
            }
            let localData = await settingsUsageService?.computeUsage()
            return SettingsStatusProjection(
                aiProvider: aiProvider,
                sync: SyncListStatus.make(isEnabled: syncEnabledSnapshot),
                localData: localData
            )
        }
        let memoryDepositActions = MemoryDepositActions(
            depositCandidate: { candidateID, spaceID in
                guard let memoryItemRepository else {
                    throw MemoryDepositFailure.unavailable
                }
                do {
                    return try await memoryItemRepository.depositCandidate(candidateID: candidateID, spaceID: spaceID) != nil
                } catch {
                    throw MemoryDepositFailure.other
                }
            },
            listDeposited: { request in
                guard let memoryItemRepository else {
                    throw MemoryDepositFailure.unavailable
                }
                do {
                    return try await memoryItemRepository.memoryPage(request)
                } catch {
                    throw MemoryDepositFailure.other
                }
            },
            depositedCandidateIDs: { spaceID in
                guard let memoryItemRepository else {
                    throw MemoryDepositFailure.unavailable
                }
                do {
                    return try await memoryItemRepository.depositedEntryCandidateIDs(spaceID: spaceID)
                } catch {
                    throw MemoryDepositFailure.other
                }
            },
            depositedEntryIDs: { spaceID in
                guard let memoryItemRepository else {
                    throw MemoryDepositFailure.unavailable
                }
                do {
                    return try await memoryItemRepository.depositedEntryIDs(spaceID: spaceID)
                } catch {
                    throw MemoryDepositFailure.other
                }
            }
        )

        // E8: local memory review queue (fixed-interval scheduler over E7 columns).
        let memoryReviewActions = makeMemoryReviewActions(memoryItemRepository: memoryItemRepository)

        let learnerProfileActions = makeLearnerProfileActions(
            databaseFactory: databaseFactory,
            learnerContextProvider: learnerContextProvider,
            memoryItemRepository: memoryItemRepository
        )
        return AppEnvironment(
            makeLanguageSpaceRepository: {
                try GRDBLanguageSpaceRepository(
                    database: databaseFactory.database()
                )
            },
            learningContentRepository: learningContentRepository,
            learningMaterialGenerationActions: makeLearningMaterialGenerationActions(
                databaseFactory: databaseFactory,
                credentialStore: credentialStore,
                aiRequestLogRecorder: aiRequestLogRecorder
            ),
            promptPresetPreferenceRepository: (try? databaseFactory.database()).map {
                GRDBPromptPresetPreferenceRepository(database: $0)
            },
            sentenceAudioPlaybackActions: sentenceAudioPlaybackCoordinatorBox.actions(),
            readingLibraryActions: makeReadingLibraryActions(databaseFactory: databaseFactory),
            readingExplanationAction: makeReadingExplanationAction(
                databaseFactory: databaseFactory,
                credentialStore: credentialStore,
                aiRequestLogRecorder: aiRequestLogRecorder
            ),
            readingTTSAction: makeReadingTTSAction(
                sentenceAudioPlaybackActions: sentenceAudioPlaybackCoordinatorBox.actions()
            ),
            readingCacheStorage: readingCacheStorage,
            practiceActions: practiceActions,
            photoWritingActions: photoWritingActions,
            photoDisplayActions: photoDisplayActions,
            aiProviderSettingsActions: AIProviderSettingsActions(
                loadDefaultProfile: {
                    let service = try makeAIProviderConfigurationService(
                        databaseFactory: databaseFactory,
                        credentialStore: credentialStore,
                        diagnosticLogger: diagnosticLogger,
                        ttsPreviewStore: ttsPreviewStore
                    )
                    return try await service.loadDefaultProfile()
                },
                loadTTSVoiceProfile: { endpointID, languageCode in
                    let service = try makeAIProviderConfigurationService(
                        databaseFactory: databaseFactory,
                        credentialStore: credentialStore,
                        diagnosticLogger: diagnosticLogger,
                        ttsPreviewStore: ttsPreviewStore
                    )
                    return try await service.loadTTSVoiceProfile(endpointID: endpointID, languageCode: languageCode)
                },
                resolveCredentialSecret: { credential in
                    do {
                        let secret = try await credentialStore.resolveSecret(
                            for: AIProviderCredentialKeychainReference(metadata: credential)
                        )
                        return secret.value
                    } catch let error as AIProviderCredentialStoreError {
                        throw AIProviderCredentialResolveFailure(
                            category: credentialResolveFailureCategory(for: error)
                        )
                    }
                },
                saveDefaultProfile: { input, operationID in
                    let service = try makeAIProviderConfigurationService(
                        databaseFactory: databaseFactory,
                        credentialStore: credentialStore,
                        diagnosticLogger: diagnosticLogger,
                        ttsPreviewStore: ttsPreviewStore
                    )
                    return try await previewStore.withProfileSave {
                        try await service.saveDefaultProfile(input, operationID: operationID)
                    }
                },
                validateDefaultProfileCredentials: {
                    let service = try makeAIProviderConfigurationService(
                        databaseFactory: databaseFactory,
                        credentialStore: credentialStore,
                        diagnosticLogger: diagnosticLogger,
                        ttsPreviewStore: ttsPreviewStore
                    )
                    return try await service.validateDefaultProfileCredentials()
                },
                testProviderConfiguration: { source, snapshot, languageContext, operationID in
                    let service = try makeAIProviderConfigurationService(
                        databaseFactory: databaseFactory,
                        credentialStore: credentialStore,
                        diagnosticLogger: diagnosticLogger,
                        ttsPreviewStore: ttsPreviewStore
                    )
                    switch source {
                    case .draft:
                        guard let snapshot else {
                            throw AIProviderConfigurationError.missingRequiredEndpointField
                        }
                        return try await service.testDraftConfiguration(
                            AIProviderConfigurationProbeDraftInput(
                                endpoint: snapshot.endpoint,
                                plaintextSecret: snapshot.plaintextSecret,
                                ttsEndpoint: snapshot.ttsEndpoint,
                                ttsSettings: snapshot.ttsSettings,
                                ttsVoiceProfile: snapshot.ttsVoiceProfile,
                                ttsPlaintextSecret: snapshot.ttsPlaintextSecret,
                                embeddingEndpoint: snapshot.embeddingEndpoint,
                                embeddingPlaintextSecret: snapshot.embeddingPlaintextSecret,
                                languageContext: snapshot.languageContext,
                                operationID: operationID
                            )
                        )
                    case .savedProfile:
                        return try await service.testDefaultConfiguration(
                            languageContext: languageContext,
                            operationID: operationID
                        )
                    }
                },
                playSpeechPreview: { resource in
                    try await ttsPreviewPlaybackService.playPreview(resource)
                },
                recordDiagnosticEvent: { event in
                    await diagnosticLogger.record(event)
                }
            ),
            aiRequestPreviewActions: aiRequestPreviewActions,
            aiRequestLogActions: aiRequestLogActions,
            portableTransferActions: makePortableTransferActions(databaseFactory: databaseFactory),
            localSearchActions: localSearchActions,
            memoryDepositActions: memoryDepositActions,
            memoryReviewActions: memoryReviewActions,
            learnerProfileActions: learnerProfileActions,
            companionChatActions: makeCompanionChatActions(
                databaseFactory: databaseFactory,
                credentialStore: credentialStore
            ),
            companionFeatureStore: makeCompanionFeatureStore(),
            syncService: DisabledSyncService(),
            learnerContextProvider: learnerContextProvider,
            learnerStyleProvider: learnerStyleProvider,
            readingLookupCaptureAction: readingLookupCaptureAction,
            readingBandLevelSource: readingBandLevelSource,
            loadSettingsStatus: loadSettingsStatus,
            loadLearningContentProjection: loadLearningContentProjection
        )
    }
}

enum AppBootstrapPhase: Equatable {
    case idle
    case loading
    case ready
    case failed
}

@MainActor
final class AppBootstrapState: ObservableObject {
    @Published private(set) var phase: AppBootstrapPhase = .idle
    @Published private(set) var environment: AppEnvironment?
    @Published private(set) var session: AppSessionState? {
        didSet {
            // The app observes bootstrapState, while routing lives in its nested session.
            sessionChanges = session?.objectWillChange.sink { [weak self] in
                self?.objectWillChange.send()
            }
        }
    }

    private var sessionChanges: AnyCancellable?
    private let databaseURL: URL?
    private let openDatabase: @Sendable (URL?) async throws -> AppDatabase
    private var bootstrapTask: Task<Void, Never>?
    private var databaseOpenTask: Task<AppDatabase, Error>?
    private var generation = 0
    private var startRequestID = 0

    init(
        databaseURL: URL? = nil,
        openDatabase: @escaping @Sendable (URL?) async throws -> AppDatabase = { databaseURL in
            try SharedAppDatabaseFactory(databaseURL: databaseURL).database()
        }
    ) {
        self.databaseURL = databaseURL
        self.openDatabase = openDatabase
    }

    deinit {
        bootstrapTask?.cancel()
        databaseOpenTask?.cancel()
    }

    func start() async {
        guard phase != .loading, phase != .ready else { return }
        startRequestID &+= 1
        let requestID = startRequestID

        // MainActor methods can re-enter while awaiting a canceled opener. Keep
        // the previous task as a serialization barrier so repeated retry taps
        // cannot create overlapping SQLite open / migration operations.
        if let previousTask = bootstrapTask {
            previousTask.cancel()
            databaseOpenTask?.cancel()
            await previousTask.value
            guard requestID == startRequestID else { return }
            bootstrapTask = nil
            databaseOpenTask = nil
            guard phase != .ready else { return }
        }

        generation &+= 1
        let generation = generation
        environment = nil
        session = nil
        phase = .loading

        let databaseURL = databaseURL
        let openDatabase = openDatabase
        let databaseTask = Task.detached(priority: .userInitiated) {
            try await openDatabase(databaseURL)
        }
        databaseOpenTask = databaseTask
        let task = Task { [weak self] in
            do {
                let database = try await databaseTask.value
                try Task.checkCancellation()
                guard self?.generation == generation else { return }

                let environment = AppEnvironment.bootstrap(
                    preopenedDatabase: database,
                    databaseURL: databaseURL
                )
                let session = AppSessionState(
                    languageSpaceRepositoryFactory: environment.makeLanguageSpaceRepository
                )
                guard self?.publish(
                    environment: environment,
                    session: session,
                    generation: generation
                ) == true else { return }
                await session.restoreLanguageSpaceAsync()
            } catch is CancellationError {
                guard let self, self.generation == generation else { return }
                phase = .idle
            } catch {
                guard let self, self.generation == generation else { return }
                environment = nil
                session = nil
                phase = .failed
            }
        }
        bootstrapTask = task
        await task.value
        if requestID == startRequestID {
            bootstrapTask = nil
            databaseOpenTask = nil
        }
    }

    func retry() async {
        await start()
    }

    func cancel() {
        generation &+= 1
        bootstrapTask?.cancel()
        databaseOpenTask?.cancel()
        environment = nil
        session = nil
        phase = .idle
    }

    private func publish(
        environment: AppEnvironment,
        session: AppSessionState,
        generation: Int
    ) -> Bool {
        guard self.generation == generation else { return false }
        self.environment = environment
        self.session = session
        phase = .ready
        return true
    }
}

private func makePortableTransferActions(databaseFactory: SharedAppDatabaseFactory) -> PortableTransferActions? {
    guard let database = try? databaseFactory.database() else { return nil }
    let service = GRDBLocalExportService(database: database)
    return PortableTransferActions(
        export: { target, write in
            do {
                _ = try await service.writeExportPackage(
                    spaceID: target.spaceID, mode: target.mode, byteLimit: target.exportByteLimit, write: write
                )
            } catch ExportStreamError.byteLimitExceeded {
                throw PortableTransferFailure.tooLarge
            } catch let error as ImportError {
                throw PortableTransferFailure(error.reason)
            }
        },
        prepare: { read, target in
            do {
                let prepared = try await service.prepareImport(
                    byteLimit: PortableTransferTarget.fileByteLimit,
                    expectedSpaceID: target.spaceID, mode: target.mode, read: read
                )
                return PortableTransferPlan(preview: prepared.preview) {
                    do {
                        return try await prepared.confirm()
                    } catch let error as ImportError {
                        throw PortableTransferFailure(error.reason)
                    }
                }
            } catch ImportStreamError.byteLimitExceeded {
                throw PortableTransferFailure.tooLarge
            } catch let failure as PortableTransferFailure {
                throw failure
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as ImportError {
                throw PortableTransferFailure(error.reason)
            } catch {
                throw PortableTransferFailure.unavailable
            }
        }
    )
}

private func makeReadingExplanationAction(
    databaseFactory: SharedAppDatabaseFactory,
    credentialStore: any AIProviderCredentialStore,
    aiRequestLogRecorder: AIRequestLogRecorder
) -> ReadingExplanationAction {
    { request in
        let database = try databaseFactory.database()
        let readingRepository = GRDBReadingLibraryRepository(database: database)
        let promptID = ReadingSelectionExplanationPromptRegistry.promptID
        let promptVersion = ReadingSelectionExplanationPromptRegistry.promptVersion
        let configurationRepository = GRDBAIProviderConfigurationRepository(
            database: database
        )
        var baseRecord = ReadingAIExplanationOperationRecord()
        baseRecord.documentID = request.documentID
        baseRecord.spaceID = request.spaceID
        baseRecord.promptID = promptID
        baseRecord.promptVersion = promptVersion
        baseRecord.selectedText = request.selectedText
        baseRecord.sentenceText = request.containingSentence.isEmpty ? nil : request.containingSentence
        baseRecord.contextCharacterCount = request.contextText.count
        let recorder = ReadingExplanationOperationRecorder(
            repository: readingRepository,
            base: baseRecord
        )
        guard let profile = try await configurationRepository.loadDefaultProfile(),
              let endpoint = profile.textGenerationEndpointInput
        else {
            recorder.record(.failed(category: "providerNotConfigured"))
            throw ReadingSelectionExplanationServiceError(category: .providerNotConfigured)
        }
        recorder.record(.pending, profile: profile, endpoint: endpoint)
        let plaintextSecret = try await resolveLearningMaterialSecret(
            endpoint: endpoint,
            profile: profile,
            credentialStore: credentialStore
        )
        let serviceRequest = ReadingSelectionExplanationServiceRequest(
            endpoint: endpoint,
            plaintextSecret: plaintextSecret,
            input: ReadingSelectionExplanationInput(
                documentID: request.documentID,
                sourceAnchorID: request.sourceAnchorID,
                selectedText: request.selectedText,
                selectionScope: request.selectionScope,
                containingSentence: request.containingSentence,
                previousSentence: request.previousSentence,
                nextSentence: request.nextSentence,
                containingParagraph: request.containingParagraph,
                contextMode: request.contextMode,
                contextText: request.contextText,
                nativeLanguageCode: request.nativeLanguageCode,
                targetLanguageCode: request.targetLanguageCode,
                proficiencyLevelCode: request.proficiencyLevelCode,
                explanationLanguageMode: request.explanationLanguageMode
            )
        )
        let service = ReadingSelectionExplanationService(httpClient: URLSessionAIProviderHTTPClient())
        func recordRequestLog(_ outcome: AIRequestLogOutcome) async {
            await aiRequestLogRecorder.record(
                serviceRequest.makeLogEntry(id: UUID().uuidString, outcome: outcome, createdAt: Date())
            )
        }
        do {
            let result = try await service.explain(serviceRequest)
            recorder.record(.succeeded, profile: profile, endpoint: endpoint)
            await recordRequestLog(.success)
            return result
        } catch let error as CancellationError {
            recorder.record(.cancelled, profile: profile, endpoint: endpoint)
            await recordRequestLog(.cancelled)
            throw error
        } catch let error as ReadingSelectionExplanationServiceError {
            recorder.record(.failed(category: "\(error.category)"), profile: profile, endpoint: endpoint)
            await recordRequestLog(
                error.category == .cancelled ? .cancelled : .failed(AIRequestLogFailureBucket(error.category))
            )
            throw error
        } catch {
            recorder.record(.failed(category: "providerRejected"), profile: profile, endpoint: endpoint)
            await recordRequestLog(.failed(.providerRejected))
            throw error
        }
    }
}

private func makeReadingTTSAction(
    sentenceAudioPlaybackActions: SentenceAudioPlaybackActions
) -> ReadingTTSAction {
    { request in
        let audioRequest = SentenceAudioRequest(
            languageSpaceID: request.spaceID,
            owner: .readingDocumentSentence(
                documentID: request.documentID,
                sentenceID: request.sentenceID
            ),
            sentenceSource: .readingDocumentSentence(
                documentID: request.documentID,
                sentenceID: request.sentenceID
            ),
            sentenceIndex: request.sentenceIndex,
            targetText: request.text,
            targetLanguageCode: request.targetLanguageCode
        )
        let state = await sentenceAudioPlaybackActions.handleTap(audioRequest)
        switch state {
        case .idle, .playing, .generating, .paused:
            return .success
        case let .failed(failure):
            return .failed(failure.rawValue)
        case let .requiresConfiguration(issue):
            return .failed(issue.rawValue)
        }
    }
}

private func makeReadingLibraryActions(
    databaseFactory: SharedAppDatabaseFactory
) -> ReadingLibraryActions {
    ReadingLibraryActions(
        listDocuments: { spaceID, includeDeleted, filter, query in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.listDocuments(
                spaceID: spaceID,
                includeDeleted: includeDeleted,
                filter: filter,
                search: query
            )
        },
        listDocumentsPage: { spaceID, request in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.listDocumentsPage(spaceID: spaceID, request: request)
        },
        listDeletedDocuments: { spaceID in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.listDeletedDocuments(spaceID: spaceID)
        },
        listDeletedDocumentsPage: { spaceID, request in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.listDeletedDocumentsPage(spaceID: spaceID, request: request)
        },
        importPastedText: { input in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.importInlineDocument(input)
        },
        loadDocument: { id, spaceID in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.documentContent(id: id, spaceID: spaceID)
        },
        updateDocument: { input in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            return try repository.updateDocument(input)
        },
        softDeleteDocument: { id, spaceID in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.softDeleteDocument(id: id, spaceID: spaceID)
        },
        restoreDocument: { id, spaceID in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.restoreDocument(id: id, spaceID: spaceID)
        },
        markDocumentOpened: { id, spaceID in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.markDocumentOpened(id: id, spaceID: spaceID)
        },
        assignCollection: { id, spaceID, title in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.assignCollection(documentID: id, spaceID: spaceID, title: title)
        },
        tagDocument: { id, spaceID, name in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.tagDocument(documentID: id, spaceID: spaceID, name: name)
        },
        setFavorite: { id, spaceID, isFavorite in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.setFavorite(documentID: id, spaceID: spaceID, isFavorite: isFavorite)
        },
        updateReadingProgress: { id, spaceID, percent, blockIndex, characterOffset, structureVersion, contentRevision, completedAt in
            let repository = try GRDBReadingLibraryRepository(database: databaseFactory.database())
            try repository.updateReadingProgress(
                documentID: id, spaceID: spaceID,
                percent: percent, blockIndex: blockIndex, characterOffset: characterOffset,
                structureVersion: structureVersion, contentRevision: contentRevision,
                completedAt: completedAt
            )
        }
    )
}

private func makeLearningContentRepository(
    databaseFactory: SharedAppDatabaseFactory,
    diagnosticLogger: any DiagnosticLogging
) -> any LearningContentRepository {
    do {
        return try GRDBLearningContentRepositoryBridge(
            repository: GRDBLearningContentRepository(database: databaseFactory.database())
        )
    } catch {
        recordBootstrapComponentFailure(
            component: "learning_content_repository",
            error: error,
            name: .aiProviderConfigurationDatabaseWriteFailed,
            domain: .dataStorage,
            diagnosticLogger: diagnosticLogger
        )
        return UnavailableLearningContentRepository()
    }
}

/// Bootstrap fallbacks must not fail silently. There is no dedicated bootstrap event name in
/// `DiagnosticEventName` yet, so storage-related fallbacks reuse the closest database failure
/// name with `.dataStorage` domain and a `bootstrap_*` failure phase attribute.
private func recordBootstrapComponentFailure(
    component: String,
    error: Error,
    name: DiagnosticEventName,
    domain: DiagnosticDomain,
    diagnosticLogger: any DiagnosticLogging
) {
    let event = DiagnosticEvent(
        id: UUID().uuidString,
        name: name,
        domain: domain,
        level: .error,
        outcome: .failed,
        attributes: [
            .failurePhase("bootstrap_\(component)"),
            .errorCategory(String(describing: type(of: error))),
        ],
        createdAt: Date()
    )
    Task {
        await diagnosticLogger.record(event)
    }
}

private extension LearningMaterialOperationPrompt {
    var registeredID: String? {
        switch self {
        case let .generation(presetID):
            LearningMaterialGenerationStyle(
                rawValue: presetID ?? LearningMaterialPromptRegistry.generationPromptID
            )?.rawValue
        case .analysis:
            LearningMaterialPromptRegistry.analysisPromptID
        }
    }
}

// swiftlint:disable:next function_body_length
private func makeLearningMaterialGenerationActions(
    databaseFactory: SharedAppDatabaseFactory,
    credentialStore: any AIProviderCredentialStore,
    aiRequestLogRecorder: AIRequestLogRecorder
) -> LearningMaterialGenerationActions {
    LearningMaterialGenerationActions(
        generateMaterial: { input, operationID, bucket in
            let prompt = LearningMaterialOperationPrompt.generation(presetID: input.promptPresetID)
            guard let promptID = prompt.registeredID else {
                return .failed(.invalidPromptPreset)
            }
            do {
                let database = try databaseFactory.database()
                let learningRepository = GRDBLearningContentRepository(database: database)
                let configurationRepository = GRDBAIProviderConfigurationRepository(database: database)
                try learningRepository.recordOperation(
                    .started(
                        operationID: operationID,
                        entryID: input.entryID,
                        kind: .generate,
                        bucket: bucket,
                        createdAt: Date(),
                        promptID: promptID
                    )
                )

                guard let profile = try await configurationRepository.loadDefaultProfile(),
                      let endpoint = profile.textGenerationEndpointInput
                else {
                    generationLogger.error("generate failed: providerNotConfigured — no default profile or no enabled textGeneration endpoint")
                    try recordLearningMaterialFailure(
                        .providerNotConfigured,
                        operationID: operationID,
                        entryID: input.entryID,
                        kind: .generate,
                        bucket: bucket,
                        promptID: promptID,
                        repository: learningRepository
                    )
                    await aiRequestLogRecorder.recordLearningMaterial(
                        operationID: operationID,
                        endpoint: nil,
                        bucket: bucket,
                        promptID: promptID,
                        outcome: .failed(.providerNotConfigured)
                    )
                    return .failed(.providerNotConfigured)
                }

                let plaintextSecret = try await resolveLearningMaterialSecret(
                    endpoint: endpoint,
                    profile: profile,
                    credentialStore: credentialStore
                )
                let service = LearningMaterialGenerationService(
                    httpClient: URLSessionAIProviderProbeHTTPClient()
                )
                let result = try await service.generate(
                    LearningMaterialServiceGenerationRequest(
                        endpoint: endpoint,
                        plaintextSecret: plaintextSecret,
                        input: input,
                        operationID: operationID,
                        lengthBucket: bucket
                    )
                )
                let material = try persistLearningResult {
                    try learningRepository.saveGeneratedMaterial(
                        result,
                        for: input.entryID,
                        sourceText: input.sourceText,
                        operationSummary: LearningMaterialOperationSummary(
                            operationID: operationID,
                            entryID: input.entryID,
                            materialID: nil,
                            kind: .generate,
                            status: .succeeded,
                            failureCategory: nil,
                            promptID: result.metadata.promptID,
                            promptVersion: result.metadata.promptVersion,
                            providerProfileID: result.metadata.providerProfileID,
                            providerEndpointID: result.metadata.providerEndpointID,
                            providerPresetID: result.metadata.providerPresetID,
                            modelName: result.metadata.modelName,
                            inputKind: result.inputKind,
                            estimatedTokenBucket: bucket,
                            durationMilliseconds: nil,
                            createdAt: result.metadata.generatedAt,
                            completedAt: Date()
                        )
                    )
                }
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: endpoint,
                    bucket: bucket,
                    promptID: promptID,
                    outcome: .success
                )
                return .generated(material)
            } catch let error as LearningMaterialGenerationServiceError {
                generationLogger.error("generate failed: \(error.category.rawValue, privacy: .public)")
                try? recordLearningMaterialFailure(
                    error.category,
                    operationID: operationID,
                    entryID: input.entryID,
                    kind: .generate,
                    bucket: bucket,
                    promptID: promptID,
                    repository: GRDBLearningContentRepository(database: databaseFactory.database())
                )
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: nil,
                    bucket: bucket,
                    promptID: promptID,
                    outcome: AIRequestLogRecorder.outcome(for: error.category)
                )
                return .failed(error.category)
            } catch let error as AIProviderCredentialStoreError {
                generationLogger.error("generate failed: credentialMissing")
                let category: LearningMaterialGenerationFailureCategory = switch error {
                case .missingCredential, .credentialInaccessible, .credentialCorrupted, .userInteractionRequired:
                    .credentialMissing
                }
                try? recordLearningMaterialFailure(
                    category,
                    operationID: operationID,
                    entryID: input.entryID,
                    kind: .generate,
                    bucket: bucket,
                    promptID: promptID,
                    repository: GRDBLearningContentRepository(database: databaseFactory.database())
                )
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: nil,
                    bucket: bucket,
                    promptID: promptID,
                    outcome: .failed(AIRequestLogFailureBucket(category))
                )
                return .failed(category)
            } catch {
                generationLogger.error("generate failed: unknown")
                try? recordLearningMaterialFailure(
                    .unknown,
                    operationID: operationID,
                    entryID: input.entryID,
                    kind: .generate,
                    bucket: bucket,
                    promptID: promptID,
                    repository: GRDBLearningContentRepository(database: databaseFactory.database())
                )
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: nil,
                    bucket: bucket,
                    promptID: promptID,
                    outcome: .failed(.unknown)
                )
                return .failed(.unknown)
            }
        },
        updateLearningText: { materialID, learningText in
            do {
                let repository = try GRDBLearningContentRepository(database: databaseFactory.database())
                let material = try repository.updateLearningText(
                    materialID: materialID,
                    learningText: learningText
                )
                return .generated(material)
            } catch {
                return .failed(.persistenceFailed)
            }
        },
        analyzeCurrentText: { input, operationID, bucket in
            do {
                let database = try databaseFactory.database()
                let learningRepository = GRDBLearningContentRepository(database: database)
                let configurationRepository = GRDBAIProviderConfigurationRepository(database: database)
                guard let existingMaterial = try learningRepository.material(id: input.materialID) else {
                    return .failed(.persistenceFailed)
                }
                try learningRepository.recordOperation(
                    .started(
                        operationID: operationID,
                        entryID: existingMaterial.entryID,
                        kind: .analyze,
                        bucket: bucket,
                        createdAt: Date(),
                        promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID
                    )
                )
                guard let profile = try await configurationRepository.loadDefaultProfile(),
                      let endpoint = profile.textGenerationEndpointInput
                else {
                    generationLogger.error("analyze failed: providerNotConfigured — no default profile or no enabled textGeneration endpoint")
                    try recordLearningMaterialFailure(
                        .providerNotConfigured,
                        operationID: operationID,
                        entryID: existingMaterial.entryID,
                        kind: .analyze,
                        bucket: bucket,
                        promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                        repository: learningRepository
                    )
                    await aiRequestLogRecorder.recordLearningMaterial(
                        operationID: operationID,
                        endpoint: nil,
                        bucket: bucket,
                        promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                        outcome: .failed(.providerNotConfigured)
                    )
                    return .failed(.providerNotConfigured)
                }
                let plaintextSecret = try await resolveLearningMaterialSecret(
                    endpoint: endpoint,
                    profile: profile,
                    credentialStore: credentialStore
                )
                let service = LearningMaterialGenerationService(
                    httpClient: URLSessionAIProviderProbeHTTPClient()
                )
                let result = try await service.analyze(
                    LearningMaterialServiceAnalysisRequest(
                        endpoint: endpoint,
                        plaintextSecret: plaintextSecret,
                        input: input,
                        operationID: operationID,
                        lengthBucket: bucket
                    )
                )
                let material = try persistLearningResult {
                    try learningRepository.replaceAnalysis(
                        result,
                        materialID: input.materialID,
                        sourceText: input.learningText,
                        operationSummary: LearningMaterialOperationSummary(
                            operationID: operationID,
                            entryID: existingMaterial.entryID,
                            materialID: existingMaterial.id,
                            kind: .analyze,
                            status: .succeeded,
                            failureCategory: nil,
                            promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                            promptVersion: LearningMaterialPromptRegistry.promptVersion,
                            providerProfileID: existingMaterial.metadata.providerProfileID,
                            providerEndpointID: existingMaterial.metadata.providerEndpointID,
                            providerPresetID: existingMaterial.metadata.providerPresetID,
                            modelName: existingMaterial.metadata.modelName,
                            inputKind: existingMaterial.inputKind,
                            estimatedTokenBucket: bucket,
                            durationMilliseconds: nil,
                            createdAt: existingMaterial.updatedAt,
                            completedAt: Date()
                        )
                    )
                }
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: endpoint,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    outcome: .success
                )
                return .generated(material)
            } catch let error as LearningMaterialGenerationServiceError {
                generationLogger.error("analyze failed: \(error.category.rawValue, privacy: .public)")
                try? recordLearningMaterialFailure(
                    error.category,
                    operationID: operationID,
                    materialID: input.materialID,
                    kind: .analyze,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    repository: GRDBLearningContentRepository(database: databaseFactory.database())
                )
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: nil,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    outcome: AIRequestLogRecorder.outcome(for: error.category)
                )
                return .failed(error.category)
            } catch let error as AIProviderCredentialStoreError {
                generationLogger.error("analyze failed: credentialMissing")
                let category: LearningMaterialGenerationFailureCategory = switch error {
                case .missingCredential, .credentialInaccessible, .credentialCorrupted, .userInteractionRequired:
                    .credentialMissing
                }
                try? recordLearningMaterialFailure(
                    category,
                    operationID: operationID,
                    materialID: input.materialID,
                    kind: .analyze,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    repository: GRDBLearningContentRepository(database: databaseFactory.database())
                )
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: nil,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    outcome: .failed(AIRequestLogFailureBucket(category))
                )
                return .failed(category)
            } catch {
                generationLogger.error("analyze failed: unknown")
                try? recordLearningMaterialFailure(
                    .unknown,
                    operationID: operationID,
                    materialID: input.materialID,
                    kind: .analyze,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    repository: GRDBLearningContentRepository(database: databaseFactory.database())
                )
                await aiRequestLogRecorder.recordLearningMaterial(
                    operationID: operationID,
                    endpoint: nil,
                    bucket: bucket,
                    promptID: input.promptPresetID ?? LearningMaterialPromptRegistry.analysisPromptID,
                    outcome: .failed(.unknown)
                )
                return .failed(.unknown)
            }
        },
        recordBlockedOperation: { operationID, entryID, prompt, category, bucket in
            guard let promptID = prompt.registeredID else { return }
            do {
                try GRDBLearningContentRepository(database: databaseFactory.database()).recordOperation(
                    .failed(
                        operationID: operationID,
                        entryID: entryID,
                        kind: prompt.kind,
                        failureCategory: category,
                        bucket: bucket,
                        createdAt: Date(),
                        completedAt: Date(),
                        promptID: promptID,
                        promptVersion: LearningMaterialPromptRegistry.promptVersion
                    )
                )
            } catch {}
        },
        cancelOperation: { operationID, entryID, materialID, prompt, bucket in
            guard let promptID = prompt.registeredID else { return }
            do {
                try GRDBLearningContentRepository(database: databaseFactory.database()).recordOperation(
                    .cancelled(
                        operationID: operationID,
                        entryID: entryID,
                        materialID: materialID,
                        kind: prompt.kind,
                        bucket: bucket,
                        createdAt: Date(),
                        completedAt: Date(),
                        promptID: promptID,
                        promptVersion: LearningMaterialPromptRegistry.promptVersion
                    )
                )
            } catch {}
        }
    )
}

func persistLearningResult(_ write: () throws -> LearningMaterial) throws -> LearningMaterial {
    guard !Task.isCancelled else { throw LearningMaterialGenerationServiceError(category: .cancelled) }
    do {
        return try write()
    } catch LearningContentRepositoryError.operationCancelled {
        throw LearningMaterialGenerationServiceError(category: .cancelled)
    } catch {
        throw LearningMaterialGenerationServiceError(category: .persistenceFailed)
    }
}

func resolveLearningMaterialSecret(
    endpoint: AIProviderEndpointInput,
    profile: AIProviderConfigurationProfile,
    credentialStore: any AIProviderCredentialStore
) async throws -> String? {
    guard let credentialID = endpoint.credentialID else {
        return nil
    }
    guard let credential = profile.credentials.first(where: { $0.id == credentialID }) else {
        throw AIProviderCredentialStoreError.missingCredential
    }
    return try await credentialStore.resolveSecret(
        for: AIProviderCredentialKeychainReference(metadata: credential)
    ).value
}

private func credentialResolveFailureCategory(
    for error: AIProviderCredentialStoreError
) -> AIProviderValidationErrorCategory {
    switch error {
    case .missingCredential:
        .missingCredential
    case .credentialInaccessible, .credentialCorrupted, .userInteractionRequired:
        .credentialInaccessible
    }
}

private func recordLearningMaterialFailure(
    _ category: LearningMaterialGenerationFailureCategory,
    operationID: DiagnosticOperationID,
    entryID: String,
    kind: LearningMaterialOperationKind,
    bucket: LearningMaterialEstimatedTokenBucket,
    promptID: String = LearningMaterialPromptRegistry.generationPromptID,
    repository: GRDBLearningContentRepository
) throws {
    try repository.recordOperation(
        .failed(
            operationID: operationID,
            entryID: entryID,
            kind: kind,
            failureCategory: category,
            bucket: bucket,
            createdAt: Date(),
            completedAt: Date(),
            promptID: promptID
        )
    )
}

private func recordLearningMaterialFailure(
    _ category: LearningMaterialGenerationFailureCategory,
    operationID: DiagnosticOperationID,
    materialID: String,
    kind: LearningMaterialOperationKind,
    bucket: LearningMaterialEstimatedTokenBucket,
    promptID: String,
    repository: GRDBLearningContentRepository
) throws {
    guard let material = try repository.material(id: materialID) else {
        return
    }
    try recordLearningMaterialFailure(
        category,
        operationID: operationID,
        entryID: material.entryID,
        kind: kind,
        bucket: bucket,
        promptID: promptID,
        repository: repository
    )
}

extension AIProviderConfigurationProfile {
    var textGenerationEndpointInput: AIProviderEndpointInput? {
        endpoints.first { endpoint in
            endpoint.purpose == .textGeneration && endpoint.isEnabled
        }.map { endpoint in
            AIProviderEndpointInput(
                id: endpoint.id,
                profileID: endpoint.profileID,
                purpose: endpoint.purpose,
                isEnabled: endpoint.isEnabled,
                providerPresetID: endpoint.providerPresetID,
                adapterKind: endpoint.adapterKind,
                baseURL: endpoint.baseURL,
                modelName: endpoint.modelName,
                credentialID: endpoint.credentialID,
                supportsImageInput: endpoint.supportsImageInput,
                imageInputEnabled: endpoint.imageInputEnabled,
                requestTimeoutSeconds: endpoint.requestTimeoutSeconds
            )
        }
    }
}

private func makeAIProviderConfigurationService(
    databaseFactory: SharedAppDatabaseFactory,
    credentialStore: any AIProviderCredentialStore,
    diagnosticLogger: any DiagnosticLogging,
    ttsPreviewStore: any TTSAudioPreviewStore
) throws -> AIProviderConfigurationService {
    try AIProviderConfigurationService(
        repository: GRDBAIProviderConfigurationRepository(database: databaseFactory.database()),
        credentialStore: credentialStore,
        configurationProbeService: AIProviderConfigurationProbeService(
            httpClient: URLSessionAIProviderProbeHTTPClient(),
            diagnosticLogger: diagnosticLogger
        ),
        ttsConfigurationProbeService: TTSConfigurationProbeService(
            httpClient: URLSessionAIProviderProbeHTTPClient(),
            audioValidationService: DefaultTTSAudioValidationService(previewStore: ttsPreviewStore),
            diagnosticLogger: diagnosticLogger
        ),
        embeddingConfigurationProbeService: EmbeddingConfigurationProbeService(
            httpClient: URLSessionAIProviderProbeHTTPClient()
        ),
        diagnosticLogger: diagnosticLogger
    )
}

/// Diagnostics are disabled by default (spec 008); console logging is only attached
/// when the user explicitly opts in through LANGOTRACE_DIAGNOSTICS=1.
func makeDiagnosticLogger(
    databaseFactory: SharedAppDatabaseFactory,
    environment: [String: String] = ProcessInfo.processInfo.environment
) -> any DiagnosticLogging {
    var loggers: [any DiagnosticLogging] = []

    if environment["LANGOTRACE_DIAGNOSTICS"] == "1" {
        loggers.append(
            ConsoleDiagnosticLogger(
                minimumLevel: diagnosticLevel(from: environment["LANGOTRACE_LOG_LEVEL"])
            )
        )
    }

    if environment["LANGOTRACE_DIAGNOSTIC_STORE"] == "1",
       let repository = try? GRDBDiagnosticEventRepository(database: databaseFactory.database())
    {
        loggers.append(RepositoryDiagnosticLogger(repository: repository))
    }

    switch loggers.count {
    case 0:
        return DisabledDiagnosticLogger()
    case 1:
        return loggers[0]
    default:
        return CompositeDiagnosticLogger(loggers: loggers)
    }
}

private func diagnosticLevel(from value: String?) -> DiagnosticLevel {
    switch value {
    case "debug":
        .debug
    case "warning":
        .warning
    case "error":
        .error
    default:
        .info
    }
}

@MainActor
final class AppSessionState: ObservableObject {
    @Published var phase: LangoTraceAppPhase = .welcome
    @Published var onboardingDraft = OnboardingDraft()
    @Published private(set) var currentLanguageSpace: LanguageSpacePreview?
    @Published private(set) var languageSpaces: [LanguageSpace] = []
    @Published private(set) var recoveryState: LanguageSpaceRecoveryState = .idle

    private let languageSpaceRepositoryFactory: @Sendable () throws -> any LanguageSpaceRepository
    private var languageSpaceRepository: (any LanguageSpaceRepository)?
    private var restoreGeneration = 0

    init(
        languageSpaceRepositoryFactory: @escaping @Sendable () throws -> any LanguageSpaceRepository = {
            EmptyLanguageSpaceRepository()
        }
    ) {
        self.languageSpaceRepositoryFactory = languageSpaceRepositoryFactory
    }

    /// Restores the persisted language spaces and current selection. The method is
    /// intentionally re-runnable from `.failed`: the welcome screen retry button
    /// calls it again after a failed database open or migration.
    func restoreLanguageSpace() {
        guard recoveryState != .restoring else {
            return
        }
        restoreGeneration &+= 1

        recoveryState = .restoring
        do {
            let repository = try repository()
            let current = try repository.currentLanguageSpace()
            let spaces = try repository.listActiveLanguageSpaces()
            languageSpaces = spaces
            currentLanguageSpace = current?.preview
            recoveryState = .restored
        } catch {
            recoveryState = .failed
            currentLanguageSpace = nil
            languageSpaces = []
        }
    }

    /// Restores the persisted language spaces without performing database reads
    /// on the MainActor. The repository remains cached on the MainActor after a
    /// successful snapshot is committed so subsequent edits keep their existing
    /// synchronous semantics.
    func restoreLanguageSpaceAsync() async {
        guard recoveryState != .restoring else {
            return
        }
        restoreGeneration &+= 1
        let generation = restoreGeneration

        recoveryState = .restoring
        let factory = languageSpaceRepositoryFactory
        do {
            let snapshot = try await Task.detached(priority: .utility) {
                let repository = try factory()
                let current = try repository.currentLanguageSpace()
                let spaces = try repository.listActiveLanguageSpaces()
                return LanguageSpaceRestoreSnapshot(
                    repository: repository,
                    current: current,
                    spaces: spaces
                )
            }.value
            try Task.checkCancellation()
            guard generation == restoreGeneration else {
                return
            }
            languageSpaceRepository = snapshot.repository
            languageSpaces = snapshot.spaces
            currentLanguageSpace = snapshot.current?.preview
            recoveryState = .restored
        } catch is CancellationError {
            guard generation == restoreGeneration else {
                return
            }
            recoveryState = .idle
        } catch {
            guard generation == restoreGeneration else {
                return
            }
            recoveryState = .failed
            currentLanguageSpace = nil
            languageSpaces = []
        }
    }

    func completeWelcome() {
        guard recoveryState != .restoring, recoveryState != .failed else {
            return
        }
        phase = LaunchRoute.route(hasLanguageSpace: currentLanguageSpace != nil).appPhase
    }

    func createLanguageSpace() {
        // Draft validation failure is not a storage recovery failure: the draft is
        // normalized before producing the input, so in practice this cannot throw.
        // If it ever does, stay on onboarding instead of poisoning `recoveryState`.
        guard let input = try? onboardingDraft.makeLanguageSpaceInput() else {
            return
        }
        addLanguageSpace(input)
        phase = LaunchRoute.route(hasLanguageSpace: currentLanguageSpace != nil).appPhase
    }

    func addLanguageSpace(_ input: CreateLanguageSpaceInput) {
        restoreGeneration &+= 1
        do {
            let created = try repository().createLanguageSpace(input: input)
            try refreshLanguageSpaces(selecting: created)
        } catch {
            recoveryState = .failed
        }
    }

    func selectLanguageSpace(id: String) {
        restoreGeneration &+= 1
        do {
            let selected = try repository().selectCurrentLanguageSpace(id: id)
            try refreshLanguageSpaces(selecting: selected)
        } catch {
            recoveryState = .failed
        }
    }

    func updateLanguageSpace(id: String, input: UpdateLanguageSpaceInput) {
        restoreGeneration &+= 1
        do {
            let updated = try repository().updateLanguageSpace(id: id, input: input)
            try refreshLanguageSpaces(selecting: updated.id == currentLanguageSpace?.id ? updated : nil)
        } catch {
            recoveryState = .failed
        }
    }

    func deleteLanguageSpace(id: String) {
        restoreGeneration &+= 1
        do {
            let result = try repository().deleteLanguageSpace(id: id)
            try refreshLanguageSpaces(selecting: result.fallbackCurrentSpace)
            if result.remainingActiveCount == 0 {
                phase = .onboarding
            }
        } catch {
            recoveryState = .failed
        }
    }

    private func repository() throws -> any LanguageSpaceRepository {
        if let languageSpaceRepository {
            return languageSpaceRepository
        }
        let repository = try languageSpaceRepositoryFactory()
        languageSpaceRepository = repository
        return repository
    }

    private func refreshLanguageSpaces(selecting selectedSpace: LanguageSpace?) throws {
        let repository = try repository()
        languageSpaces = try repository.listActiveLanguageSpaces()
        if let selectedSpace {
            currentLanguageSpace = selectedSpace.preview
        } else {
            currentLanguageSpace = try repository.currentLanguageSpace()?.preview
        }
        recoveryState = .restored
    }
}

private struct LanguageSpaceRestoreSnapshot: Sendable {
    let repository: any LanguageSpaceRepository
    let current: LanguageSpace?
    let spaces: [LanguageSpace]
}

enum LanguageSpaceRecoveryState: Equatable {
    case idle
    case restoring
    case restored
    case failed
}

private extension LaunchRoute {
    var appPhase: LangoTraceAppPhase {
        switch self {
        case .onboarding:
            .onboarding
        case .main:
            .main
        }
    }
}
