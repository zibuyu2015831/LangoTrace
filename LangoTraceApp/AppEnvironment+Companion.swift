import Foundation
import LangoTraceAI
import LangoTraceCore
import LangoTraceData
import LangoTraceLearnerModel
import LangoTraceUI

/// Adapts the multi-turn streaming service to the companion engine's transport
/// seam, binding the resolved provider endpoint + secret (LM03-S1, §12.6).
private struct CompanionStreamingTransport: CompanionReplyTransport {
    let service: AIChatStreamingService
    let endpoint: AIProviderEndpointInput
    let plaintextSecret: String?

    func streamReply(
        system: String,
        messages: [ConversationMessage]
    ) -> AsyncThrowingStream<AIChatStreamEvent, Error> {
        service.stream(AIChatStreamingServiceRequest(
            endpoint: endpoint,
            plaintextSecret: plaintextSecret,
            system: system,
            messages: messages
        ))
    }
}

private struct CompanionReplyEnrichment {
    let memoryContext: [String]
    let styleDescriptor: CompanionStyleDescriptor?
    let broughtInRecords: [String]
}

private struct CompanionInjectionConsents: Equatable, Sendable {
    let memory: CompanionMemoryConsent
    let topic: CompanionTopicSourcingConsent
}

private struct CompanionSendDependencies: Sendable {
    let mutationGate: CompanionMutationGate
    let databaseFactory: SharedAppDatabaseFactory
    let credentialStore: any AIProviderCredentialStore
    let detectLanguage: @Sendable (String) -> String?
    let readConsents: @Sendable () -> CompanionInjectionConsents
}

/// Serializes the small set of Companion database mutations that can race with
/// an in-flight provider request. The request itself stays outside this gate so
/// clear/delete remain responsive. Callers must re-check their cancellation
/// token after acquiring the gate and immediately before writing.
actor CompanionMutationGate {
    private var isOccupied = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    private func acquire() async {
        guard isOccupied else {
            isOccupied = true
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            isOccupied = false
        }
    }

    func withExclusive<T: Sendable>(
        _ operation: @escaping @Sendable () async -> T
    ) async -> T {
        await acquire()
        let result = await operation()
        release()
        return result
    }
}

enum CompanionSecretResolution: Equatable, Sendable {
    case available(String?)
    case unavailable
}

private func applyCompanionDeletion(
    _ databaseFactory: SharedAppDatabaseFactory,
    _ gate: CompanionMutationGate,
    delete: @escaping @Sendable (GRDBCompanionRepository) throws -> Void
) async throws {
    guard let database = try? databaseFactory.database() else { throw CompanionMutationFailure.unavailable }
    let result: Result<Void, Error> = await gate.withExclusive {
        Result { try delete(GRDBCompanionRepository(writer: database.writer)) }
    }
    do {
        try result.get()
    } catch is CompanionDeletionConflict {
        throw CompanionTranscriptChanged()
    } catch {
        throw CompanionMutationFailure.other
    }
}

private func persistCompanionLearnerProfileToggle(
    threadID: String,
    enabled: Bool,
    databaseFactory: SharedAppDatabaseFactory
) throws {
    guard let database = try? databaseFactory.database() else {
        throw CompanionMutationFailure.unavailable
    }
    do {
        try GRDBCompanionRepository(writer: database.writer)
            .setUsesLearnerProfile(threadID: threadID, enabled)
    } catch {
        throw CompanionMutationFailure.other
    }
}

private func persistCompanionGentleRecast(
    spaceID: String,
    enabled: Bool,
    databaseFactory: SharedAppDatabaseFactory
) throws {
    guard let database = try? databaseFactory.database() else {
        throw CompanionMutationFailure.unavailable
    }
    let repository = GRDBCompanionRepository(writer: database.writer)
    let current: CompanionPersona
    do {
        current = try repository.loadPersona(spaceID: spaceID)
    } catch {
        throw CompanionMutationFailure.other
    }
    let updated = CompanionPersona(
        tone: current.tone,
        formality: current.formality,
        correction: enabled ? .warmRecast : .ifNeeded
    )
    do {
        try repository.savePersona(updated, spaceID: spaceID)
    } catch {
        throw CompanionMutationFailure.other
    }
}

func resolveCompanionSecret(
    endpoint: AIProviderEndpointInput,
    profile: AIProviderConfigurationProfile,
    credentialStore: any AIProviderCredentialStore
) async -> CompanionSecretResolution {
    do {
        return try await .available(resolveLearningMaterialSecret(
            endpoint: endpoint,
            profile: profile,
            credentialStore: credentialStore
        ))
    } catch {
        return .unavailable
    }
}

private func depositCompanionCandidates(
    _ request: CompanionDepositRequest,
    databaseFactory: SharedAppDatabaseFactory
) async throws -> Int {
    guard let database = try? databaseFactory.database() else {
        throw CompanionMutationFailure.unavailable
    }
    do {
        return try await GRDBCompanionRepository(writer: database.writer)
            .depositCandidates(spaceID: request.spaceID, candidateIDs: request.candidateIDs)
    } catch let failure as CompanionMutationFailure {
        throw failure
    } catch {
        throw CompanionMutationFailure.other
    }
}

private func loadCompanionDepositedCandidateIDs(
    spaceID: String,
    databaseFactory: SharedAppDatabaseFactory
) async throws -> Set<String> {
    guard let database = try? databaseFactory.database() else {
        throw CompanionMutationFailure.unavailable
    }
    do {
        return try await GRDBCompanionRepository(writer: database.writer)
            .depositedCompanionCandidateIDs(spaceID: spaceID)
    } catch {
        throw CompanionMutationFailure.other
    }
}

/// App-level feature switch for the Language Companion (default OFF, ADR-008
/// §2.6). UserDefaults-backed, mirroring the appearance / interface-language
/// preference stores.
func makeCompanionFeatureStore() -> any CompanionFeaturePreferenceStore {
    UserDefaultsCompanionFeatureStore()
}

/// Assembles the companion conversation seam: per-space thread persistence
/// (`GRDBCompanionRepository`) + the multi-turn engine, with the difficulty
/// baseline read straight from `LanguageSpace.level` and **no** Memory / FTS
/// injection (S1 zero system-auto-injection). Persists the user + assistant turns
/// only on success; honest failure keeps the user's input.
func makeCompanionChatActions(
    databaseFactory: SharedAppDatabaseFactory,
    credentialStore: any AIProviderCredentialStore
) -> CompanionChatActions {
    let detector = NaturalLanguageDetector()
    let detectLanguage: @Sendable (String) -> String? = { detector.detect($0)?.language }
    let mutationGate = CompanionMutationGate()
    // Same UserDefaults keys the UI consent stores read/write — the App send path
    // and the one-time preview decisions stay in sync (LM03-S2b-1 / S2b-2).
    let consentStore = UserDefaultsCompanionMemoryConsentStore()
    let topicConsentStore = UserDefaultsCompanionTopicSourcingConsentStore()

    return CompanionChatActions(
        loadThread: { spaceID, sourceEntryID in
            guard let database = try? databaseFactory.database() else {
                throw CompanionLoadFailure.unavailable
            }
            let repository = GRDBCompanionRepository(writer: database.writer)
            do {
                let thread = try repository.loadOrCreateThread(spaceID: spaceID, sourceEntryID: sourceEntryID)
                let page = try repository.messagePage(threadID: thread.id)
                // Carry out the persona correction posture so the gentle-recast toggle
                // reflects persisted state on load (LM03-S3a) — persona is otherwise
                // only read inside send.
                let persona = try repository.loadPersona(spaceID: spaceID)
                return CompanionLoadedThread(
                    threadID: thread.id,
                    messages: page.messages,
                    usesLearnerProfile: thread.usesLearnerProfile,
                    correction: persona.correction,
                    hasEarlierMessages: page.hasEarlierMessages
                )
            } catch {
                throw CompanionLoadFailure.other
            }
        },
        send: { context, userInput, onPartial in
            await companionSend(
                context: context,
                userInput: userInput,
                onPartial: onPartial,
                dependencies: CompanionSendDependencies(
                    mutationGate: mutationGate,
                    databaseFactory: databaseFactory,
                    credentialStore: credentialStore,
                    detectLanguage: detectLanguage,
                    readConsents: {
                        CompanionInjectionConsents(memory: consentStore.consent, topic: topicConsentStore.consent)
                    }
                )
            )
        },
        deleteFrom: { deletion in
            let snapshot = deletion.snapshot
            try await applyCompanionDeletion(databaseFactory, mutationGate) { repository in
                try repository.deleteMessageAndSubsequent(
                    messageID: deletion.messageID, threadID: snapshot.threadID, in: snapshot.spaceID,
                    expectingLastMessageID: snapshot.lastMessageID
                )
            }
        },
        clear: { snapshot in
            try await applyCompanionDeletion(databaseFactory, mutationGate) { repository in
                try repository.clearThread(
                    threadID: snapshot.threadID, in: snapshot.spaceID, expectingLastMessageID: snapshot.lastMessageID
                )
            }
        },
        extract: { context in
            await companionExtract(
                context: context,
                mutationGate: mutationGate,
                databaseFactory: databaseFactory,
                credentialStore: credentialStore
            )
        },
        loadEarlierMessages: { threadID, beforeSequence, limit in
            guard let database = try? databaseFactory.database() else {
                throw CompanionLoadFailure.unavailable
            }
            do {
                return try GRDBCompanionRepository(writer: database.writer)
                    .messagePage(threadID: threadID, beforeSequence: beforeSequence, limit: limit)
            } catch {
                throw CompanionLoadFailure.other
            }
        },
        setUsesLearnerProfile: { threadID, enabled in
            try persistCompanionLearnerProfileToggle(
                threadID: threadID, enabled: enabled, databaseFactory: databaseFactory
            )
        },
        setGentleRecast: { spaceID, enabled in
            // Read-modify-write: savePersona is a full-field upsert, so load the
            // current persona and change ONLY the correction posture — otherwise we
            // would clobber the user's tone / formality (LM03-S3a).
            try persistCompanionGentleRecast(
                spaceID: spaceID, enabled: enabled, databaseFactory: databaseFactory
            )
        },
        memoryPreviewProjection: { _ in
            // The "will-send-with-injection" disclosure for the one-time learner-
            // profile preview. The single profile consent now covers BOTH curated
            // Memory facts and the writing-style register (LM03-S4a), so the
            // disclosure names both.
            guard let database = try? databaseFactory.database() else { return nil }
            let configurationRepository = GRDBAIProviderConfigurationRepository(database: database)
            guard
                let profile = try? await configurationRepository.loadDefaultProfile(),
                let endpoint = profile.textGenerationEndpointInput
            else { return nil }
            return AIRequestPreviewProjection.companionConversation(
                endpoint: endpoint, lengthBucket: .medium,
                hasMemoryInjection: true, hasStyleInjection: true
            )
        },
        recordTopicPreviewProjection: { _ in
            // The "will-send-with-a-record" disclosure for the one-time topic
            // sourcing preview (LM03-S2b-2).
            guard let database = try? databaseFactory.database() else { return nil }
            let configurationRepository = GRDBAIProviderConfigurationRepository(database: database)
            guard
                let profile = try? await configurationRepository.loadDefaultProfile(),
                let endpoint = profile.textGenerationEndpointInput
            else { return nil }
            return AIRequestPreviewProjection.companionConversation(
                endpoint: endpoint, lengthBucket: .medium, hasMemoryInjection: false, hasBroughtInRecords: true
            )
        },
        loadCandidates: { spaceID in
            let database = try databaseFactory.database()
            return try GRDBCompanionRepository(writer: database.writer).companionCandidateSnapshot(spaceID: spaceID)
        },
        depositAllCandidates: { request in
            try await depositCompanionCandidates(request, databaseFactory: databaseFactory)
        },
        depositedCandidateIDs: { spaceID in
            try await loadCompanionDepositedCandidateIDs(spaceID: spaceID, databaseFactory: databaseFactory)
        }
    )
}

/// One explicit chat-reflux extraction (LM03-S2a): resolve space + endpoint, run
/// the extraction engine over the persisted conversation, persist the candidates
/// anchored to the latest user message, and return the space's full candidate list
/// (newest first, carrying the source-deleted state). Reuses the S1 streaming
/// transport — same provider path, no system-auto-injection.
private func companionExtract(
    context: CompanionExtractionContext,
    mutationGate: CompanionMutationGate,
    databaseFactory: SharedAppDatabaseFactory,
    credentialStore: any AIProviderCredentialStore
) async -> CompanionExtractionOutcome {
    let threadID = context.threadID
    let isCancelled = context.isCancelled
    guard !isCancelled() else { return .failed(.cancelled) }
    guard let database = try? databaseFactory.database() else {
        return .failed(.other)
    }
    let repository = GRDBCompanionRepository(writer: database.writer)
    guard
        let space = try? repository.languageContext(spaceID: context.spaceID),
        let window = try? repository.extractionWindow(
            threadID: threadID, spaceID: context.spaceID, messageIDs: context.messageIDs
        )
    else { return .failed(.other) }
    guard !isCancelled() else { return .failed(.cancelled) }

    guard let provider = await resolveCompanionProvider(database: database, credentialStore: credentialStore) else {
        return .failed(isCancelled() || Task.isCancelled ? .cancelled : .providerUnavailable)
    }
    let engine = CompanionExtractionEngine(transport: provider.transport, scrub: PIIScrubber.scrub)
    guard !isCancelled() else { return .failed(.cancelled) }
    guard (try? repository.isCurrent(window.revision)) == true else { return .failed(.other) }
    let result = await engine.extract(
        window: window.messages,
        targetLanguageCode: space.targetLanguageCode,
        nativeLanguageCode: space.nativeLanguageCode,
        idPrefix: "companion-candidate-\(UUID().uuidString)"
    )
    guard !isCancelled() else { return .failed(.cancelled) }
    switch result {
    case let .success(extracted):
        // Anchor the batch to the latest user message (weak link, nulled if deleted).
        let anchorMessageID = window.messages.last(where: { $0.role == .user })?.id
        let didAppend = await mutationGate.withExclusive {
            guard !isCancelled() else { return false }
            do {
                try repository.appendCompanionCandidates(
                    threadID: threadID,
                    messageID: anchorMessageID,
                    candidates: extracted,
                    expecting: window.revision
                )
                return !isCancelled()
            } catch {
                return false
            }
        }
        guard didAppend else {
            return .failed(isCancelled() ? .cancelled : .other)
        }
        guard !isCancelled() else {
            return .failed(.cancelled)
        }
        do {
            let snapshot = try repository.companionCandidateSnapshot(spaceID: context.spaceID)
            return .extracted(snapshot.candidates, addedCount: extracted.count, depositedIDs: snapshot.depositedIDs)
        } catch {
            return .failed(.other)
        }
    case let .failure(error):
        return .failed(error)
    }
}

struct CompanionSendState: Sendable {
    static let recentVerbatimWindow = 12
    let database: AppDatabase
    let repository: GRDBCompanionRepository
    let thread: CompanionThread
    let space: CompanionLanguageContext
    let persona: CompanionPersona
    let history: [CompanionMessage]
    let revision: CompanionHistoryRevision
    let existingSummary: CompanionRollingSummary?
    let needsSummaryFold: Bool
    let sourceEntryID: String?
    let seedEntryBody: String?

    /// Both reply paths retain the newest message. A stale window must refresh before
    /// the provider can see a different transcript or newly enabled profile.
    func matchesWindow(_ context: CompanionSendContext) -> Bool {
        guard context.usesLearnerProfile == thread.usesLearnerProfile else { return false }
        switch (context.lastMessageID, history.last?.id) {
        case (nil, nil): return true
        case let (visible?, stored?): return visible.utf8.elementsEqual(stored.utf8)
        default: return false
        }
    }

    /// Provider resolution and a summary fold can suspend after the initial lookup.
    func sourceIsCurrent() -> Bool {
        guard (try? repository.isCurrent(revision)) == true else { return false }
        guard let sourceEntryID else { return true }
        guard let seedEntryBody,
              let current = try? repository.entryBody(entryID: sourceEntryID, spaceID: thread.languageSpaceID)
        else { return false }
        return current.utf8.elementsEqual(seedEntryBody.utf8)
    }
}

struct CompanionProviderBinding: Sendable {
    fileprivate let target: AIProviderRequestTarget
    fileprivate let plaintextSecret: String?

    fileprivate var transport: CompanionStreamingTransport {
        CompanionStreamingTransport(
            service: AIChatStreamingService(httpClient: URLSessionAIProviderHTTPClient()),
            endpoint: target.endpoint,
            plaintextSecret: plaintextSecret
        )
    }

    func isCurrent(in database: AppDatabase) async -> Bool {
        let repository = GRDBAIProviderConfigurationRepository(database: database)
        let current = try? await repository.loadDefaultProfile()
        return target.matches(current)
    }
}

func loadCompanionSendState(
    context: CompanionSendContext,
    databaseFactory: SharedAppDatabaseFactory
) -> CompanionSendState? {
    let threadID = context.threadID
    guard let database = try? databaseFactory.database() else { return nil }
    let repository = GRDBCompanionRepository(writer: database.writer)
    guard
        let thread = try? repository.thread(id: threadID),
        thread.languageSpaceID.utf8.elementsEqual(context.spaceID.utf8),
        let space = try? repository.languageContext(spaceID: thread.languageSpaceID),
        let persona = try? repository.loadPersona(spaceID: thread.languageSpaceID),
        let history = try? repository.replyHistory(
            threadID: threadID, recentLimit: 20, shouldFold: { count, watermark in
                CompanionConversationEngine.shouldSummarize(
                    messageCount: count, watermark: watermark,
                    recentVerbatimWindow: CompanionSendState.recentVerbatimWindow
                )
            }
        ),
        history.revision.usesLearnerProfile == thread.usesLearnerProfile,
        history.revision.spaceID.utf8.elementsEqual(context.spaceID.utf8)
    else { return nil }
    let seedEntryBody: String?
    if let sourceEntryID = context.sourceEntryID {
        guard let entryBody = try? repository.entryBody(entryID: sourceEntryID, spaceID: context.spaceID) else {
            return nil
        }
        seedEntryBody = entryBody
    } else {
        seedEntryBody = nil
    }
    return CompanionSendState(
        database: database,
        repository: repository,
        thread: thread,
        space: space,
        persona: persona,
        history: history.messages,
        revision: history.revision,
        existingSummary: history.summary,
        needsSummaryFold: history.needsSummaryFold,
        sourceEntryID: context.sourceEntryID,
        seedEntryBody: seedEntryBody
    )
}

/// The credential lookup may suspend while another window edits the endpoint.
/// Never retarget an in-flight user action or keep using a retired binding.
func resolveCompanionProvider(
    database: AppDatabase,
    credentialStore: any AIProviderCredentialStore
) async -> CompanionProviderBinding? {
    let repository = GRDBAIProviderConfigurationRepository(database: database)
    guard !Task.isCancelled,
          let profile = try? await repository.loadDefaultProfile(),
          let target = AIProviderRequestTarget(defaultProfile: profile, purpose: .textGeneration),
          !Task.isCancelled,
          case let .available(plaintextSecret) = await resolveCompanionSecret(
              endpoint: target.endpoint, profile: profile, credentialStore: credentialStore
          ) else { return nil }
    let binding = CompanionProviderBinding(target: target, plaintextSecret: plaintextSecret)
    guard !Task.isCancelled, await binding.isCurrent(in: database), !Task.isCancelled else { return nil }
    return binding
}

private func foldCompanionSummaryIfNeeded(
    state: CompanionSendState,
    engine: CompanionConversationEngine,
    threadID: String,
    dependencies: CompanionSendDependencies,
    isCancelled: @escaping @Sendable () -> Bool
) async -> CompanionReplyFailure? {
    guard state.needsSummaryFold else { return nil }
    // The snapshot already excludes every message covered by its summary.
    let toFold = state.history.dropLast(CompanionSendState.recentVerbatimWindow)
    guard let newWatermark = toFold.last?.sequence else { return nil }
    guard !isCancelled() else { return .cancelled }
    guard state.sourceIsCurrent() else { return .other }
    let summaryOutcome = await engine.summarize(
        messagesToFold: Array(toFold),
        existingSummary: state.existingSummary?.text,
        targetLanguageCode: state.space.targetLanguageCode,
        nativeLanguageCode: state.space.nativeLanguageCode
    )
    guard !isCancelled() else { return .cancelled }
    if case let .summary(text) = summaryOutcome {
        await dependencies.mutationGate.withExclusive {
            guard !isCancelled() else { return }
            try? state.repository.updateRollingSummary(
                threadID: threadID, text: text, coversThroughSequence: newWatermark, expecting: state.revision
            )
        }
    }
    return nil
}

private func persistCompanionReply(
    _ outcome: CompanionReplyOutcome,
    state: CompanionSendState,
    userInput: String,
    dependencies: CompanionSendDependencies,
    isCancelled: @escaping @Sendable () -> Bool
) async -> CompanionSendOutcome {
    guard !isCancelled() else { return .failed(.cancelled) }
    switch outcome {
    case let .reply(text, detected):
        let gate = dependencies.mutationGate
        let turn: (user: CompanionMessage, assistant: CompanionMessage)? = await gate.withExclusive {
            guard !isCancelled() else { return nil }
            return try? state.repository.appendTurn(
                threadID: state.thread.id,
                userInput: userInput,
                assistantText: text,
                detectedLanguage: detected,
                targetLanguageCode: state.space.targetLanguageCode,
                expecting: state.revision
            )
        }
        guard let turn else {
            return .failed(isCancelled() ? .cancelled : .other)
        }
        guard !isCancelled() else { return .failed(.cancelled) }
        return .appended(user: turn.user, assistant: turn.assistant)
    case let .failure(reason):
        return .failed(reason)
    }
}

/// One companion turn: resolve space + persona + endpoint, run the engine, and
/// persist both turns on success.
private func companionSend(
    context: CompanionSendContext,
    userInput: String,
    onPartial: @escaping @Sendable (String) -> Void,
    dependencies: CompanionSendDependencies
) async -> CompanionSendOutcome {
    let isCancelled = context.isCancelled
    let consents = dependencies.readConsents()
    let threadID = context.threadID
    guard !isCancelled() else { return .failed(.cancelled) }
    guard let state = loadCompanionSendState(
        context: context,
        databaseFactory: dependencies.databaseFactory
    ) else {
        return .failed(.other)
    }
    guard state.matchesWindow(context) else { return .contextChanged }
    guard let provider = await resolveCompanionProvider(
        database: state.database,
        credentialStore: dependencies.credentialStore
    ) else {
        return .failed(isCancelled() || Task.isCancelled ? .cancelled : .providerUnavailable)
    }
    guard !isCancelled() else { return .failed(.cancelled) }
    guard consents == dependencies.readConsents() else { return .failed(.other) }

    let engine = CompanionConversationEngine(
        transport: provider.transport,
        detectLanguage: dependencies.detectLanguage,
        scrub: PIIScrubber.scrub
    )
    if let failure = await foldCompanionSummaryIfNeeded(
        state: state,
        engine: engine,
        threadID: threadID,
        dependencies: dependencies,
        isCancelled: isCancelled
    ) {
        return .failed(failure)
    }
    guard !isCancelled() else { return .failed(.cancelled) }
    if state.needsSummaryFold {
        guard await provider.isCurrent(in: state.database) else { return .failed(.providerUnavailable) }
    }
    let reply = CompanionPendingReply(state: state, engine: engine, dependencies: dependencies, consents: consents)
    return await reply.send(userInput, onPartial: onPartial, isCancelled: isCancelled)
}

private struct CompanionPendingReply {
    let state: CompanionSendState
    let engine: CompanionConversationEngine
    let dependencies: CompanionSendDependencies
    let consents: CompanionInjectionConsents

    func send(
        _ userInput: String,
        onPartial: @escaping @Sendable (String) -> Void,
        isCancelled: @escaping @Sendable () -> Bool
    ) async -> CompanionSendOutcome {
        guard !Task.isCancelled, !isCancelled() else { return .failed(.cancelled) }
        guard consents == dependencies.readConsents() else { return .failed(.other) }
        let summary: CompanionRollingSummary?
        let enrichment: CompanionReplyEnrichment
        do {
            summary = try state.repository.loadRollingSummary(threadID: state.thread.id)
            enrichment = try companionReplyEnrichment(state: state, consents: consents)
        } catch {
            return .failed(.other)
        }
        let replyHistory = summary.map { current in
            state.history.filter { $0.sequence > current.coversThroughSequence }
        } ?? state.history
        guard !isCancelled() else { return .failed(.cancelled) }
        guard state.sourceIsCurrent(), consents == dependencies.readConsents() else { return .failed(.other) }
        let outcome = await engine.reply(
            userInput: userInput,
            history: replyHistory,
            persona: state.persona,
            targetLanguageCode: state.space.targetLanguageCode,
            nativeLanguageCode: state.space.nativeLanguageCode,
            proficiencyLevel: state.space.level,
            seedEntryBody: state.seedEntryBody,
            memoryContext: enrichment.memoryContext,
            broughtInRecords: enrichment.broughtInRecords,
            conversationMemory: summary?.text,
            styleDescriptor: enrichment.styleDescriptor,
            onPartial: onPartial
        )
        return await persistCompanionReply(
            outcome,
            state: state,
            userInput: userInput,
            dependencies: dependencies,
            isCancelled: isCancelled
        )
    }
}

private func companionReplyEnrichment(
    state: CompanionSendState,
    consents: CompanionInjectionConsents
) throws -> CompanionReplyEnrichment {
    let profileEnabled = CompanionInjectionGate.shouldInject(
        consent: consents.memory,
        threadUsesProfile: state.thread.usesLearnerProfile
    )
    let memoryContext = profileEnabled ? try companionMemoryContext(database: state.database) : []
    let styleDescriptor = profileEnabled
        ? try companionStyleDescriptor(database: state.database, space: state.space)
        : nil
    let broughtInRecords = try companionBroughtInRecords(
        repository: state.repository,
        thread: state.thread,
        seedEntryBody: state.seedEntryBody,
        topicConsent: consents.topic
    )
    return CompanionReplyEnrichment(
        memoryContext: memoryContext,
        styleDescriptor: styleDescriptor,
        broughtInRecords: broughtInRecords
    )
}

private func companionMemoryContext(database: AppDatabase) throws -> [String] {
    let contextProvider = GRDBLearnerContextProvider(reader: database.reader)
    let facts = try contextProvider.memoryFacts(visibility: .global)
    return CompanionMemorySelection.select(facts: facts).map(\.text)
}

private func companionStyleDescriptor(
    database: AppDatabase,
    space: CompanionLanguageContext
) throws -> CompanionStyleDescriptor? {
    let styleProvider = GRDBLearnerStyleProvider(reader: database.reader)
    let bandProvider = GRDBLearnerBandProvider(
        reader: database.reader,
        blindSpotProvider: GRDBLearnerBlindSpotProvider(reader: database.reader)
    )
    let seedLevel = LanguageLevel(rawValue: space.level) ?? .a1
    let imprint = try styleProvider.styleImprint()
    let band = try bandProvider.band(languageCode: space.targetLanguageCode, seedLevel: seedLevel)
    return CompanionStyleProjection.project(
        imprint: imprint,
        nativeLanguageCode: space.nativeLanguageCode,
        band: band
    )
}

private func companionBroughtInRecords(
    repository: GRDBCompanionRepository,
    thread: CompanionThread,
    seedEntryBody: String?,
    topicConsent: CompanionTopicSourcingConsent
) throws -> [String] {
    guard
        seedEntryBody == nil,
        CompanionInjectionGate.shouldSourceTopic(
            consent: topicConsent,
            threadUsesProfile: thread.usesLearnerProfile
        )
    else {
        return []
    }
    let candidates = try repository.recentTopicCandidates(spaceID: thread.languageSpaceID, limit: 1)
    return CompanionTopicSelection.select(candidates: candidates).map(\.body)
}
