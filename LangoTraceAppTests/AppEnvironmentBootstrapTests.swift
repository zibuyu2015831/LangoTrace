import Foundation
@testable import LangoTrace
import LangoTraceAI
import LangoTraceCore
import LangoTraceData
import LangoTraceSpeech
import LangoTraceSync
import LangoTraceUI
import Synchronization
import XCTest

final class AppEnvironmentBootstrapTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppEnvironmentBootstrapTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    private var temporaryDatabaseURL: URL {
        temporaryDirectory.appendingPathComponent("LangoTrace.sqlite", isDirectory: false)
    }

    func testBootstrapUsesPersistentLearningContentRepositoryBoundary() {
        let environment = AppEnvironment.bootstrap(databaseURL: temporaryDatabaseURL)
        let repositoryType = String(describing: type(of: environment.learningContentRepository))

        XCTAssertEqual(repositoryType, "GRDBLearningContentRepositoryBridge")
        XCTAssertFalse(repositoryType.contains("InMemory"))
        XCTAssertFalse(repositoryType.contains("Unavailable"))
    }

    @MainActor
    func testPreviewTracksCommittedSettingsWithoutCredentialsOrRestart() async throws {
        let database = try AppDatabase.inMemory()
        let app = AppEnvironment.bootstrap(preopenedDatabase: database)
        let entry = LearningEntry(
            id: "e", spaceID: "s", title: "Example", body: "Local sample", source: .typedText,
            scene: "Daily", createdAt: Date()
        )
        var input = AIProviderProfileSaveInput(
            displayName: "Preview",
            endpoints: [
                AIProviderEndpointSaveInput(
                    purpose: .textGeneration, isEnabled: true, providerPresetID: "custom",
                    adapterKind: .openAICompatibleChat, baseURL: "https://example.invalid/v1",
                    modelName: "first", credentialMode: .none, supportsImageInput: false, imageInputEnabled: false
                ),
            ]
        )
        let actions = app.aiProviderSettingsActions
        let preview = app.aiRequestPreviewActions
        let initial = try await actions.saveDefaultProfile(input, actions.operationIDGenerator())
        XCTAssertEqual(preview.projection(entry)?.modelName, "first")
        let options = LangoTraceApp.learningMaterialPromptPresetOptions
        XCTAssertEqual(options.map(\.id), PromptPresetCatalog.builtIns(for: .learningMaterialGeneration).map(\.id))
        for option in options {
            let selected = try XCTUnwrap(preview.projection(entry, presetID: option.id))
            XCTAssertEqual(selected.promptID, option.id)
            XCTAssertEqual(selected.includedContent, [.currentEntryBody])
            XCTAssertEqual(selected.modelName, "first")
        }
        XCTAssertEqual(preview.projection(entry)?.promptID, LearningMaterialPromptRegistry.generationPromptID)
        XCTAssertNil(preview.projection(entry, presetID: LearningMaterialPromptRegistry.analysisPromptID))
        XCTAssertNil(preview.projection(entry, presetID: "unregistered"))
        input.profileID = initial.id
        input.endpoints[0].id = initial.endpoints.first?.id
        input.endpoints[0].modelName = "second"
        _ = try await actions.saveDefaultProfile(input, actions.operationIDGenerator())
        XCTAssertEqual(preview.projection(entry)?.modelName, "second")
        input.endpoints[0].isEnabled = false
        _ = try await actions.saveDefaultProfile(input, actions.operationIDGenerator())
        XCTAssertNil(preview.projection(entry))
        XCTAssertNil(preview.projection(entry, presetID: LearningMaterialGenerationStyle.spoken.rawValue))
    }

    func testUnregisteredGenerationStyleIsRejectedBeforeUsingProvider() async throws {
        let database = try AppDatabase.inMemory()
        let app = AppEnvironment.bootstrap(preopenedDatabase: database)
        let input = LearningMaterialGenerationInput(
            entryID: "entry", spaceID: "space", sourceText: "Testing", entrySource: .typedText,
            nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", proficiencyLevelCode: "b1",
            promptMode: .automaticLearningMaterial, promptPresetID: "private text"
        )
        let result = await app.learningMaterialGenerationActions.generateMaterial(
            input, DiagnosticOperationID(rawValue: "unknown-style"), .short
        )
        XCTAssertEqual(result, .failed(.invalidPromptPreset))
    }

    private func selectedFile(_ bytes: Data) throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let file = logs.appendingPathComponent("transfer-\(UUID().uuidString).json")
        try bytes.write(to: file)
        return file
    }

    func testPortableTransferActionsShareCurrentDatabaseAndRespectConfirmedSpace() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let actions = try XCTUnwrap(environment.portableTransferActions)
        let space = try environment.makeLanguageSpaceRepository().createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "English"
            )
        )
        _ = try GRDBLearningContentRepository(database: database).createEntry(
            NewLearningEntryDraft(title: "A", body: "Journal", source: .typedText, scene: "Daily"),
            in: space.id
        )
        let buffer = Mutex(Data())
        let target = PortableTransferTarget(spaceID: space.id, mode: .sameSpace)
        XCTAssertEqual(target.exportByteLimit, 32 * 1024 * 1024)
        let small = PortableTransferTarget(spaceID: space.id, mode: .sameSpace, exportByteLimit: 4)
        do {
            try await actions.export(small) { chunk in buffer.withLock { $0.append(chunk) } }
            XCTFail("An oversized file must fail")
        } catch let failure as PortableTransferFailure {
            XCTAssertEqual(failure, .tooLarge)
        }
        XCTAssertTrue(buffer.withLock { $0.isEmpty })
        try await actions.export(target) { chunk in buffer.withLock { $0.append(chunk) } }
        let file = try selectedFile(buffer.withLock { $0 })
        defer { try? FileManager.default.removeItem(at: file) }
        let prepared = try await actions.prepareSelection([file], target: target)
        let preview = prepared.preview
        let estimate = try XCTUnwrap(preview.estimate)
        XCTAssertEqual(estimate.skippedEntries, 1)
        XCTAssertEqual(estimate.importedEntries, 0)
        XCTAssertEqual(preview.spaceID, space.id)
        XCTAssertEqual(preview.entryCount, 1)
        let wrongTarget = PortableTransferTarget(spaceID: "not-this-space", mode: .sameSpace)
        let wrong = try await actions.prepareSelection([file], target: wrongTarget)
        XCTAssertNil(wrong.preview.estimate)
        for rejected in [wrong, prepared] {
            do {
                _ = try await rejected.confirm()
                XCTFail("Wrong-space and duplicate-only previews cannot commit")
            } catch let failure as PortableTransferFailure {
                XCTAssertEqual(failure, .previewChanged)
            }
        }
    }

    func testPortableTransferSeparatesReadErrorsFromMalformedInput() async throws {
        let environment = try AppEnvironment.bootstrap(preopenedDatabase: AppDatabase.inMemory())
        let actions = try XCTUnwrap(environment.portableTransferActions)
        let target = PortableTransferTarget(spaceID: "s", mode: .sameSpace)
        for expected in [PortableTransferFailure.read, .tooLarge, .invalid] {
            do {
                _ = try await actions.prepare({ _ in
                    if expected == .invalid { return Data("bad file".utf8) }
                    throw expected
                }, target)
                XCTFail("Cannot confirm a failed read")
            } catch let failure as PortableTransferFailure {
                XCTAssertEqual(failure, expected)
            }
        }
    }

    func testPortableTransferMigratesOnlyAfterSelectingTheMatchingMode() async throws {
        try await assertMigration(mode: .deviceMigration)
    }

    func testPortableTransferCarriesReviewsOnlyWhenSelected() async throws {
        try await assertMigration(mode: .migrationWithReviews)
    }

    private func assertMigration(mode: PortableTransferMode) async throws {
        let source = try AppDatabase.inMemory()
        let origin = AppEnvironment.bootstrap(preopenedDatabase: source)
        let destination = try AppDatabase.inMemory()
        let receiver = AppEnvironment.bootstrap(preopenedDatabase: destination)
        let input = CreateLanguageSpaceInput(
            nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "English"
        )
        let original = try origin.makeLanguageSpaceRepository().createLanguageSpace(input: input)
        let current = try receiver.makeLanguageSpaceRepository().createLanguageSpace(input: input)
        XCTAssertNotEqual(original.id, current.id)
        _ = try GRDBLearningContentRepository(database: source).createEntry(
            NewLearningEntryDraft(title: "A", body: "Journal", source: .typedText, scene: "Daily"),
            in: original.id
        )
        let cards = GRDBMemoryItemRepository(database: source)
        let item = try await cards.deposit(MemoryDepositInput(
            spaceID: original.id, entryID: nil, sourceCandidateID: "test-card", kind: .wordPhrase,
            text: "card", note: "", exampleTarget: "", exampleNative: "", difficulty: .easy
        ))
        try await cards.markMastered(item: item, now: Date())
        let sender = try XCTUnwrap(origin.portableTransferActions)
        let actions = try XCTUnwrap(receiver.portableTransferActions)
        let buffer = Mutex(Data())
        let export = PortableTransferTarget(spaceID: original.id, mode: mode)
        try await sender.export(export) { chunk in buffer.withLock { $0.append(chunk) } }
        let file = try selectedFile(buffer.withLock { $0 })
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let sameSpace = PortableTransferTarget(spaceID: current.id, mode: .sameSpace)
            _ = try await actions.prepareSelection([file], target: sameSpace)
            XCTFail("The default mode must not accept a migration file")
        } catch let failure as PortableTransferFailure {
            XCTAssertEqual(failure, .wrongMode)
        }
        let target = PortableTransferTarget(spaceID: current.id, mode: mode)
        let prepared = try await actions.prepareSelection([file], target: target)
        let preview = prepared.preview
        XCTAssertEqual(preview.spaceID, original.id)
        try FileManager.default.removeItem(at: file)
        let result = try await prepared.confirm()
        XCTAssertEqual(result, try XCTUnwrap(preview.estimate))
        do {
            _ = try await prepared.confirm()
            XCTFail("A confirmed import must not run twice")
        } catch let failure as PortableTransferFailure {
            XCTAssertEqual(failure, .previewChanged)
        }
        XCTAssertEqual(result.importedEntries, 1)
        let restored = try await GRDBLocalExportService(database: destination).exportPackage(spaceID: current.id)
        XCTAssertEqual(restored.entries.first?.body, "Journal")
        let moved = try await GRDBMemoryItemRepository(database: destination).listMemoryItems(spaceID: current.id)
        let expected: MemoryReviewState = mode.includesReviewProgress ? .mastered : .new
        XCTAssertEqual(moved.map(\.reviewState), [expected])
    }

    func testBootstrapKeepsUnimplementedExternalServicesDisabled() {
        let environment = AppEnvironment.bootstrap(databaseURL: temporaryDatabaseURL)

        XCTAssertTrue(environment.syncService is DisabledSyncService)
    }

    func testPreopenedDatabaseBootstrapUsesTheProductionRepositoryBoundary() throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)

        XCTAssertEqual(
            String(describing: type(of: environment.learningContentRepository)),
            "GRDBLearningContentRepositoryBridge"
        )
    }

    func testPreopenedDatabaseBootstrapPreservesCustomDatabaseURLForSettingsUsage() async throws {
        let database = try AppDatabase.persistent(at: temporaryDatabaseURL)
        let environment = AppEnvironment.bootstrap(
            preopenedDatabase: database,
            databaseURL: temporaryDatabaseURL
        )
        let actualUsage = await environment.loadSettingsStatus().localData
        let mediaRoot = try SentenceAudioPlaybackAssembly.defaultMediaArtifactsRoot()
        let expectedUsage = await LocalDataUsageService(
            databaseURL: temporaryDatabaseURL,
            mediaArtifactsRoot: mediaRoot
        ).computeUsage()

        XCTAssertEqual(actualUsage, expectedUsage)
    }

    func testMakeDiagnosticLoggerStaysDisabledWithoutExplicitOptIn() {
        let logger = makeDiagnosticLogger(
            databaseFactory: SharedAppDatabaseFactory(databaseURL: temporaryDatabaseURL),
            environment: [:]
        )

        XCTAssertTrue(logger is DisabledDiagnosticLogger)
    }

    func testMakeDiagnosticLoggerEnablesConsoleLoggingOnlyWhenOptedIn() {
        let logger = makeDiagnosticLogger(
            databaseFactory: SharedAppDatabaseFactory(databaseURL: temporaryDatabaseURL),
            environment: ["LANGOTRACE_DIAGNOSTICS": "1"]
        )

        XCTAssertTrue(logger is ConsoleDiagnosticLogger)
    }

    func testAIProviderCredentialResolverMapsMissingKeychainEntryToResolveFailure() async throws {
        let environment = AppEnvironment.bootstrap(databaseURL: temporaryDatabaseURL)
        let credential = AIProviderCredentialMetadata(
            id: "test-credential-\(UUID().uuidString)",
            profileID: "test-profile-id",
            providerPresetID: "openai",
            kind: .apiKey,
            label: "Test API Key",
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )

        do {
            _ = try await environment.aiProviderSettingsActions.resolveCredentialSecret(credential)
            XCTFail("Expected AIProviderCredentialResolveFailure to be thrown for missing Keychain entry")
        } catch let failure as AIProviderCredentialResolveFailure {
            XCTAssertEqual(failure.category, .missingCredential)
        }
    }

    func testCompanionTranscriptOpensOnTheLatestPage() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let space = try environment.makeLanguageSpaceRepository().createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "English"
            )
        )
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: space.id)
        for _ in 0 ..< 26 {
            _ = try repository.appendTurn(
                threadID: thread.id, userInput: "Hi", assistantText: "Hello", targetLanguageCode: "en"
            )
        }
        let actions = environment.companionChatActions
        let loaded = try await actions.loadThread(space.id, nil)
        let recent = try XCTUnwrap(loaded)
        XCTAssertEqual(recent.messages.map(\.sequence), Array(2 ..< 52))
        XCTAssertTrue(recent.hasEarlierMessages)
        let previous = try await actions.loadEarlierMessages(thread.id, 2, 50)
        XCTAssertEqual(previous.messages.map(\.sequence), [0, 1])
        XCTAssertFalse(previous.hasEarlierMessages)

        try repository.updateRollingSummary(threadID: thread.id, text: "earlier", coversThroughSequence: 37)
        let context = CompanionSendContext(
            threadID: thread.id, spaceID: space.id, sourceEntryID: nil,
            lastMessageID: recent.messages.last?.id, usesLearnerProfile: recent.usesLearnerProfile,
            isCancelled: { false }
        )
        let state = try XCTUnwrap(loadCompanionSendState(
            context: context, databaseFactory: SharedAppDatabaseFactory(preopenedDatabase: database)
        ))
        XCTAssertTrue(state.matchesWindow(context))
        XCTAssertTrue(state.needsSummaryFold)
        XCTAssertEqual(state.existingSummary?.text, "earlier")
        XCTAssertEqual(state.history.map(\.sequence), Array(38 ..< 52))
        XCTAssertTrue(state.sourceIsCurrent())
        let last = try XCTUnwrap(recent.messages.last)
        try repository.clearThread(threadID: thread.id, in: space.id, expectingLastMessageID: last.id)
        XCTAssertFalse(state.sourceIsCurrent())
    }

    func testCompanionSeedComesOnlyFromTheExplicitRoute() throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let space = try environment.makeLanguageSpaceRepository().createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "English"
            )
        )
        let content = GRDBLearningContentRepository(database: database)
        let entries = try ["original", "selected"].map { body in
            try content.createEntry(
                NewLearningEntryDraft(title: body, body: body, source: .typedText, scene: "Daily"), in: space.id
            )
        }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: space.id, sourceEntryID: entries[0].id)
        var tail: String?
        func resolve(_ source: String?, in spaceID: String) -> CompanionSendState? {
            let context = CompanionSendContext(
                threadID: thread.id, spaceID: spaceID, sourceEntryID: source,
                lastMessageID: tail, usesLearnerProfile: thread.usesLearnerProfile, isCancelled: { false }
            )
            return loadCompanionSendState(
                context: context, databaseFactory: SharedAppDatabaseFactory(preopenedDatabase: database)
            )
        }
        let ordinary = try XCTUnwrap(resolve(nil, in: space.id))
        XCTAssertNil(ordinary.seedEntryBody)
        tail = try repository.appendTurn(
            threadID: thread.id, userInput: "A", assistantText: "B", targetLanguageCode: "en"
        ).assistant.id
        XCTAssertEqual(try XCTUnwrap(resolve(entries[1].id, in: space.id)).seedEntryBody, "selected")
        XCTAssertNil(resolve("missing", in: space.id))
        XCTAssertNil(resolve(entries[1].id, in: "different"))
        let pending = try XCTUnwrap(resolve(entries[1].id, in: space.id))
        XCTAssertTrue(pending.sourceIsCurrent())
        try content.deleteEntry(id: entries[1].id)
        XCTAssertFalse(pending.sourceIsCurrent())
        XCTAssertNil(resolve(entries[1].id, in: space.id))
    }

    func testCompanionCredentialResolutionFailureDoesNotProduceSecret() async {
        let credentialID = "companion-credential-\(UUID().uuidString)"
        let profileID = "companion-profile-\(UUID().uuidString)"
        let endpoint = companionEndpoint(profileID: profileID, credentialID: credentialID)
        let profile = companionProfile(profileID: profileID, credentialID: credentialID)

        let resolution = await resolveCompanionSecret(
            endpoint: endpoint,
            profile: profile,
            credentialStore: InMemoryAIProviderCredentialStore()
        )

        XCTAssertEqual(resolution, .unavailable)
    }

    func testCompanionWithoutCredentialResolvesAsValidNilSecret() async {
        let profileID = "companion-profile-\(UUID().uuidString)"
        let endpoint = companionEndpoint(profileID: profileID, credentialID: nil)
        let profile = companionProfile(profileID: profileID, credentialID: nil)

        let resolution = await resolveCompanionSecret(
            endpoint: endpoint,
            profile: profile,
            credentialStore: InMemoryAIProviderCredentialStore()
        )

        XCTAssertEqual(resolution, .available(nil))
    }

    func testCompanionMutationGateSerializesClearAndLateAppend() async {
        let gate = CompanionMutationGate()
        let probe = CompanionMutationGateProbe()

        let append = Task {
            await gate.withExclusive {
                await probe.record("append-start")
                await probe.markEntered()
                await probe.waitUntilReleased()
                await probe.record("append-end")
            }
        }
        await probe.waitUntilEntered()

        let clear = Task {
            await gate.withExclusive {
                await probe.record("clear")
            }
        }

        await Task.yield()
        let eventsBeforeRelease = await probe.events
        XCTAssertEqual(eventsBeforeRelease, ["append-start"])

        await probe.release()
        await append.value
        await clear.value

        let eventsAfterRelease = await probe.events
        XCTAssertEqual(eventsAfterRelease, ["append-start", "append-end", "clear"])
    }

    private func companionEndpoint(profileID: String, credentialID: String?) -> AIProviderEndpointInput {
        AIProviderEndpointInput(
            id: "companion-endpoint",
            profileID: profileID,
            purpose: .textGeneration,
            isEnabled: true,
            providerPresetID: "openai",
            adapterKind: .openAICompatibleChat,
            baseURL: "https://api.openai.com/v1",
            modelName: "gpt-4.1-mini",
            credentialID: credentialID,
            supportsImageInput: false,
            imageInputEnabled: false
        )
    }

    private func companionProfile(profileID: String, credentialID: String?) -> AIProviderConfigurationProfile {
        let credentials = credentialID.map {
            AIProviderCredentialMetadata(
                id: $0,
                profileID: profileID,
                providerPresetID: "openai",
                kind: .apiKey,
                label: "Companion key",
                createdAt: Date(timeIntervalSince1970: 0),
                updatedAt: Date(timeIntervalSince1970: 0)
            )
        }
        return AIProviderConfigurationProfile(
            id: profileID,
            displayName: "Companion",
            isDefault: true,
            status: .draft,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0),
            credentials: credentials.map { [$0] } ?? []
        )
    }
}

extension AppEnvironmentBootstrapTests {
    private func savedCompanionProfile() throws -> AIProviderConfigurationProfile {
        var profile = companionProfile(profileID: "default", credentialID: "key")
        profile.endpoints = try [AIProviderEndpointConfiguration(
            input: companionEndpoint(profileID: profile.id, credentialID: "key"),
            createdAt: profile.createdAt, updatedAt: profile.updatedAt
        )]
        return profile
    }

    func testCancelledCompanionLookupSkipsCredentialRead() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBAIProviderConfigurationRepository(database: database)
        let profile = try savedCompanionProfile()
        try await repository.saveProfile(profile)
        let store = TestCompanionCredentialStore { XCTFail("Cancelled request must not read credentials") }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await resolveCompanionProvider(database: database, credentialStore: store)
        }
        let result = await task.value
        XCTAssertNil(result)
    }

    func testCompanionStopsIfProviderChangesDuringCredentialLookup() async throws {
        let database = try AppDatabase.inMemory()
        let repository = GRDBAIProviderConfigurationRepository(database: database)
        var profile = try savedCompanionProfile()
        try await repository.saveProfile(profile)
        let stable = await resolveCompanionProvider(
            database: database, credentialStore: TestCompanionCredentialStore(onResolve: {})
        )
        let binding = try XCTUnwrap(stable)
        let initiallyCurrent = await binding.isCurrent(in: database)
        XCTAssertTrue(initiallyCurrent)

        profile.endpoints[0].baseURL = "https://new.example.invalid/v1"
        let edited = profile
        let changed = await resolveCompanionProvider(
            database: database,
            credentialStore: TestCompanionCredentialStore { try await repository.saveProfile(edited) }
        )
        XCTAssertNil(changed)
        let stillCurrent = await binding.isCurrent(in: database)
        XCTAssertFalse(stillCurrent)
    }
}

private struct TestCompanionCredentialStore: AIProviderCredentialStore {
    let onResolve: @Sendable () async throws -> Void

    func resolveSecret(for _: AIProviderCredentialKeychainReference) async throws -> AIProviderResolvedSecret {
        try await onResolve()
        return AIProviderResolvedSecret(value: "fixture")
    }

    func hasSecret(for _: AIProviderCredentialKeychainReference) async -> AIProviderSecretPresence { .present }

    func upsertSecret(_: AIProviderSecretInput, for _: AIProviderCredentialKeychainReference) async throws {
        XCTFail("Unexpected write")
    }

    func deleteSecret(for _: AIProviderCredentialKeychainReference) async throws {
        XCTFail("Unexpected deletion")
    }
}

private actor CompanionMutationGateProbe {
    private(set) var events: [String] = []
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var releaseContinuation: CheckedContinuation<Void, Never>?

    func record(_ event: String) {
        events.append(event)
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { continuation in
            enteredContinuation = continuation
        }
    }

    func waitUntilReleased() async {
        await withCheckedContinuation { continuation in
            releaseContinuation = continuation
        }
    }

    func release() {
        releaseContinuation?.resume()
        releaseContinuation = nil
    }

    func markEntered() {
        entered = true
        enteredContinuation?.resume()
        enteredContinuation = nil
    }
}

extension AppEnvironmentBootstrapTests {
    func testLearningCommitDistinguishesCancellationFromStaleInputs() {
        let cases: [(LearningContentRepositoryError, LearningMaterialGenerationFailureCategory)] = [
            (.operationCancelled, .cancelled), (.staleOperation, .persistenceFailed),
            (.entryNotFound, .persistenceFailed),
        ]
        for (failure, category) in cases {
            XCTAssertThrowsError(try persistLearningResult { throw failure }) { error in
                XCTAssertEqual((error as? LearningMaterialGenerationServiceError)?.category, category)
            }
        }
    }

    func testCancelledTaskDoesNotStartLearningCommit() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            XCTAssertThrowsError(try persistLearningResult {
                XCTFail("A cancelled task must not start the write")
                throw LearningContentRepositoryError.staleOperation
            }) { error in
                XCTAssertEqual((error as? LearningMaterialGenerationServiceError)?.category, .cancelled)
            }
        }
        try await task.value
    }
}
