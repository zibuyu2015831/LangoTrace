import Foundation
import LangoTraceCore
import SwiftUI

/// Drives the three-platform Language Companion chat. Loads the single per-space
/// thread, sends a turn (persisting user + assistant only on success), supports
/// delete-this-and-after / clear, and shows a local cold-start greeting with zero
/// outbound. Mid-exit safe — every persisted action goes through the repository
/// immediately. On failure the draft text is preserved and no reply is faked
/// (ADR-008 §7).
@MainActor
final class CompanionChatStore: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case unavailable
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var loadFailure: CompanionLoadFailure?
    @Published private(set) var messages: [CompanionMessagePresentation] = []
    @Published private(set) var hasEarlierMessages = false
    @Published private(set) var isLoadingEarlier = false
    @Published private(set) var olderMessagesFailure: CompanionLoadFailure?
    @Published var draftText: String = "" {
        didSet { draftRevision &+= 1 }
    }

    private var draftRevision = 0
    @Published private(set) var isSending = false
    @Published private(set) var failure: CompanionReplyFailure?
    @Published private var mutationIssue: MutationIssue?
    private(set) var mutationFailure: CompanionMutationFailure? {
        get { mutationIssue?.failure }
        set { mutationIssue = newValue.map { MutationIssue(failure: $0, retry: nil) } }
    }

    @Published private(set) var isMutating = false
    /// True when the thread has no messages yet — the view shows the local
    /// greeting (idea-03 §3.10), produced without any outbound request.
    @Published private(set) var showsColdStartGreeting = false
    /// The cumulative in-flight assistant reply while a send streams (LM03-S3a).
    /// UI-only — the view renders a transient bubble from it; it is NEVER persisted
    /// (only the success outcome's full text is stored) and is cleared on every
    /// completion path (success / failure / cancel).
    @Published private(set) var inFlightReply: String = ""
    /// Whether the space persona uses the gentle-recast correction posture
    /// (`.warmRecast`). Derived from the loaded thread's persona; the toolbar
    /// toggle flips it (LM03-S3a).
    @Published private(set) var gentleRecastEnabled = false

    // MARK: - Chat reflux extraction (LM03-S2a)

    @Published private(set) var isExtracting = false
    /// Candidates surfaced after extraction, newest first. Carries the
    /// "source message deleted" display state per candidate (round-1 P2-2).
    @Published private(set) var candidates: [CompanionCandidatePresentation] = []
    /// Count of the last successful extraction read-back (nil before any run; 0 =
    /// the model found nothing — the view shows the "no vocabulary" copy).
    @Published private(set) var lastExtractionCount: Int?
    @Published private(set) var extractionFailure: CompanionExtractionError?

    // MARK: - Session summary deposit (LM03-S3b-2)

    /// Source-candidate ids already deposited into the memory review system. Drives
    /// the per-candidate "added" badge; refreshed on load and after a deposit. The
    /// presentation stays unchanged — `isDeposited` is a dynamic, store-owned state
    /// (not a static presentation field), so the view queries it reactively.
    @Published private(set) var depositedCandidateIDs: Set<String> = []
    @Published private(set) var isDepositing = false

    // MARK: - Memory injection two-layer privacy (LM03-S2b-1)

    /// Global, three-state consent for injecting the learner's life facts. The
    /// authorization UX is a one-time preview (not per-send): `notDecided` surfaces
    /// the preview once, then never again.
    @Published private(set) var memoryConsent: CompanionMemoryConsent = .notDecided
    /// Per-conversation toggle (the second privacy layer), from the loaded thread.
    /// Shared by Memory injection (S2b-1) and record topic-sourcing (S2b-2):
    /// off → both disabled.
    @Published private(set) var usesLearnerProfile = true
    /// Global, three-state consent for the companion to draw a topic from the
    /// user's records (S2b-2). One-time preview, like Memory consent.
    @Published private(set) var topicConsent: CompanionTopicSourcingConsent = .notDecided

    private let spaceID: String
    private var sourceEntryID: String?
    private var actions: CompanionChatActions
    private let consentStore: any CompanionMemoryConsentStore
    private let topicConsentStore: any CompanionTopicSourcingConsentStore
    private var threadID: String?
    /// Monotonic token for async loads. Companion pages can reload after clear or
    /// delete while an earlier read is still in flight. Only the newest load may
    /// commit UI state, even when the underlying action cannot be cancelled.
    private var loadGeneration = 0
    private var operationGeneration = 0
    private var activeCancellation: CompanionOperationCancellation?

    enum ChangeNotice: Equatable {
        case send
        case deletion

        var key: String {
            switch self {
            case .send: "companion.send.changed"
            case .deletion: "companion.deletion.changed"
            }
        }
    }

    @Published private(set) var changeNotice: ChangeNotice?

    enum DeletionTarget: Equatable {
        case from(String)
        case clear

        var actionKey: String {
            switch self {
            case .from: "companion.action.deleteFrom"
            case .clear: CompanionChatCopy.clearKey
            }
        }
    }

    struct DeletionConfirmation: Equatable {
        let target: DeletionTarget
        fileprivate let snapshot: CompanionTranscriptSnapshot
        fileprivate let generation: Int
        fileprivate let issueID: UUID?
    }

    private struct MutationIssue {
        let id = UUID()
        let failure: CompanionMutationFailure
        let retry: DeletionTarget?
    }

    init(
        spaceID: String,
        sourceEntryID: String?,
        actions: CompanionChatActions,
        consentStore: any CompanionMemoryConsentStore = UserDefaultsCompanionMemoryConsentStore(),
        topicConsentStore: any CompanionTopicSourcingConsentStore = UserDefaultsCompanionTopicSourcingConsentStore()
    ) {
        self.spaceID = spaceID
        self.sourceEntryID = sourceEntryID
        self.actions = actions
        self.consentStore = consentStore
        self.topicConsentStore = topicConsentStore
    }

    /// UI-only derived state: would a send inject Memory right now? Authoritative
    /// egress gating happens in the App send path, never here.
    var canInjectMemory: Bool {
        memoryConsent == .enabled && usesLearnerProfile
    }

    /// True when the one-time injection preview must be shown (consent undecided).
    /// Not a per-send check — it stops surfacing once the user decides.
    var needsMemoryConsentPreview: Bool {
        memoryConsent == .notDecided
    }

    /// Records the user's one-time decision from the preview.
    func setMemoryConsent(_ consent: CompanionMemoryConsent) {
        consentStore.consent = consent
        memoryConsent = consent
    }

    /// UI-only: would a send auto-source a topic from records right now?
    /// Authoritative egress gating happens in the App send path, never here.
    var canSourceTopic: Bool {
        topicConsent == .enabled && usesLearnerProfile
    }

    /// True when the one-time topic-sourcing preview must be shown (undecided).
    var needsTopicSourcingPreview: Bool {
        topicConsent == .notDecided
    }

    /// Records the user's one-time topic-sourcing decision.
    func setTopicConsent(_ consent: CompanionTopicSourcingConsent) {
        topicConsentStore.consent = consent
        topicConsent = consent
    }

    private var pendingConsent: CompanionConsentPreview.Kind? {
        guard phase == .ready, usesLearnerProfile, !isMutating else { return nil }
        if needsMemoryConsentPreview {
            return consentStore.consent == .notDecided ? .memory : nil
        }
        guard consentStore.consent == memoryConsent, needsTopicSourcingPreview,
              topicConsentStore.consent == .notDecided else { return nil }
        return .topic
    }

    func consentPreview() async -> CompanionConsentPreview? {
        guard !Task.isCancelled, let threadID, let kind = pendingConsent else { return nil }
        let generation = loadGeneration
        let project = kind == .memory ? actions.memoryPreviewProjection : actions.recordTopicPreviewProjection
        guard let projection = await project(threadID), generation == loadGeneration,
              !Task.isCancelled, pendingConsent == kind else { return nil }
        return CompanionConsentPreview(kind: kind, generation: generation, projection: projection)
    }

    func decide(_ preview: CompanionConsentPreview, enabled: Bool) {
        guard preview.generation == loadGeneration, preview.kind == pendingConsent else { return }
        switch preview.kind {
        case .memory: setMemoryConsent(enabled ? .enabled : .disabled)
        case .topic: setTopicConsent(enabled ? .enabled : .disabled)
        }
    }

    var canChangePreferences: Bool {
        phase == .ready && threadID != nil && !isMutating && !isDepositing
    }

    func setUsesLearnerProfile(_ enabled: Bool) async {
        guard let threadID else { return }
        await savePreference {
            try await actions.setUsesLearnerProfile(threadID, enabled)
        } commit: {
            usesLearnerProfile = enabled
        }
    }

    func setGentleRecast(_ enabled: Bool) async {
        await savePreference {
            try await actions.setGentleRecast(spaceID, enabled)
        } commit: {
            gentleRecastEnabled = enabled
        }
    }

    /// Do not start a new turn with the previous preference while a save is pending.
    private func savePreference(_ write: () async throws -> Void, commit: () -> Void) async {
        guard canChangePreferences else { return }
        let generation = loadGeneration
        mutationFailure = nil
        isMutating = true
        do {
            try await write()
            guard generation == loadGeneration else { return }
            commit()
        } catch {
            guard generation == loadGeneration else { return }
            mutationFailure = error as? CompanionMutationFailure ?? .other
        }
        isMutating = false
    }

    /// Swaps in the environment-injected actions (created `.disabled` before the
    /// SwiftUI environment is available).
    func reconnect(_ actions: CompanionChatActions) {
        invalidateActiveOperation()
        self.actions = actions
    }

    var canSend: Bool {
        phase == .ready
            && !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !isSending
            && !isExtracting
            && !isMutating
    }

    /// True when the transcript has an older page that can be requested.
    var canLoadEarlierMessages: Bool {
        hasEarlierMessages && !isLoadingEarlier && !isMutating && phase == .ready
    }

    /// True when the previous older-page request failed and can be retried.
    var canRetryEarlierMessages: Bool {
        olderMessagesFailure != nil && canLoadEarlierMessages
    }

    func load() async {
        await load(notice: nil)
    }

    private func load(notice: ChangeNotice?) async {
        invalidateActiveOperation()
        let generation = loadGeneration
        phase = .loading
        changeNotice = notice
        candidates = []
        extractionFailure = nil
        lastExtractionCount = nil
        loadFailure = nil
        olderMessagesFailure = nil
        hasEarlierMessages = false
        let loaded: CompanionLoadedThread?
        do {
            loaded = try await actions.loadThread(spaceID, sourceEntryID)
        } catch let failure as CompanionLoadFailure {
            guard generation == loadGeneration else { return }
            phase = .unavailable
            loadFailure = failure
            return
        } catch {
            guard generation == loadGeneration else { return }
            phase = .unavailable
            loadFailure = .other
            return
        }
        guard let loaded else {
            guard generation == loadGeneration else { return }
            phase = .unavailable
            loadFailure = .other
            return
        }
        guard generation == loadGeneration else { return }
        threadID = loaded.threadID
        messages = loaded.messages.map(CompanionMessagePresentation.init)
        hasEarlierMessages = loaded.hasEarlierMessages
        showsColdStartGreeting = loaded.messages.isEmpty
        usesLearnerProfile = loaded.usesLearnerProfile
        gentleRecastEnabled = loaded.correction == .warmRecast
        memoryConsent = consentStore.consent
        topicConsent = topicConsentStore.consent
        let depositedCandidateIDs: Set<String>
        let depositedCandidateIDsFailure: CompanionMutationFailure?
        do {
            depositedCandidateIDs = try await actions.depositedCandidateIDs(spaceID)
            depositedCandidateIDsFailure = nil
        } catch let failure as CompanionMutationFailure {
            depositedCandidateIDs = []
            depositedCandidateIDsFailure = failure
        } catch {
            depositedCandidateIDs = []
            depositedCandidateIDsFailure = .other
        }
        guard generation == loadGeneration else { return }
        self.depositedCandidateIDs = depositedCandidateIDs
        mutationFailure = depositedCandidateIDsFailure
        failure = nil
        phase = .ready
    }

    /// Prepends one older transcript page. The page is explicitly requested by
    /// the user so a long conversation does not inflate the initial UI state.
    func loadEarlierMessages() async {
        guard !Task.isCancelled, canLoadEarlierMessages, let threadID, let firstMessage = messages.first else { return }
        let generation = loadGeneration
        isLoadingEarlier = true
        olderMessagesFailure = nil
        defer {
            if generation == loadGeneration {
                isLoadingEarlier = false
            }
        }
        do {
            let page = try await actions.loadEarlierMessages(threadID, firstMessage.sequence, CompanionMessagePage.size)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            guard page.messages.count <= CompanionMessagePage.size,
                  !page.hasEarlierMessages || !page.messages.isEmpty
            else { throw CompanionLoadFailure.other }
            var boundary = firstMessage.sequence
            for message in page.messages.reversed() {
                guard message.threadID == threadID, message.sequence < boundary else {
                    throw CompanionLoadFailure.other
                }
                boundary = message.sequence
            }
            messages.insert(contentsOf: page.messages.map(CompanionMessagePresentation.init), at: 0)
            hasEarlierMessages = page.hasEarlierMessages
        } catch let failure as CompanionLoadFailure {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            olderMessagesFailure = failure
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            olderMessagesFailure = .other
        }
    }

    func retryEarlierMessages() async {
        guard canRetryEarlierMessages else { return }
        await loadEarlierMessages()
    }
}

// MARK: - Conversation operations

extension CompanionChatStore {
    func send() async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSend, let threadID else { return }
        let submittedRevision = draftRevision
        if canRetryMutation { mutationIssue = nil }
        operationGeneration &+= 1
        let generation = operationGeneration
        let cancellation = CompanionOperationCancellation()
        activeCancellation = cancellation
        isSending = true
        changeNotice = nil
        failure = nil
        inFlightReply = ""

        // Stream the partial reply through a single AsyncStream consumed by one
        // ordered MainActor loop: `onPartial` only `yield`s (Sendable, in order),
        // so the in-flight bubble updates are race-free by construction — no Task
        // fan-out, no monotonic guard needed (LM03-S3a P0-1).
        let (partials, continuation) = AsyncStream<String>.makeStream()
        let consumer = Task { @MainActor in
            for await partial in partials {
                guard generation == operationGeneration, !cancellation.isCancelled else { continue }
                inFlightReply = partial
            }
        }
        let context = CompanionSendContext(
            threadID: threadID, spaceID: spaceID, sourceEntryID: sourceEntryID,
            lastMessageID: messages.last?.id, usesLearnerProfile: usesLearnerProfile,
            isCancelled: { cancellation.isCancelled }
        )
        let outcome = await actions.send(context, text) { continuation.yield($0) }
        continuation.finish()
        await consumer.value

        guard generation == operationGeneration, !cancellation.isCancelled else { return }

        switch outcome {
        case let .appended(user, assistant):
            sourceEntryID = nil
            messages.append(CompanionMessagePresentation(user))
            messages.append(CompanionMessagePresentation(assistant))
            showsColdStartGreeting = false
            if submittedRevision == draftRevision { draftText = "" }
        case .contextChanged:
            sourceEntryID = nil
            await load(notice: .send)
            return
        case let .failed(reason):
            // Keep the draft so the user never loses their input; do not append a
            // faked assistant turn.
            failure = reason
        }
        // The in-flight reply is UI-only — clear it on every path (success persists
        // the full text as a real message; failure / cancel discard the partial).
        inFlightReply = ""
        isSending = false
        activeCancellation = nil
    }

    /// True when extraction can run: the thread has at least one message and no
    /// extraction is in flight.
    var canExtract: Bool {
        phase == .ready && threadID != nil && !messages.isEmpty
            && !isExtracting && !isSending && !isMutating && !isDepositing
    }

    /// Explicitly extracts vocabulary / expressions from the current conversation
    /// (LM03-S2a). Three outcomes: a count (>0), empty (count 0), or an honest
    /// failure that keeps the conversation. Mirrors `send()` — uses the internal
    /// thread id, never injects Memory / profile content.
    func extractCandidates(through messageID: String? = nil) async {
        guard canExtract, let threadID else { return }
        let end: Int
        if let messageID {
            guard let index = messages.lastIndex(where: { $0.id == messageID }) else { return }
            end = index + 1
        } else {
            end = messages.endIndex
        }
        let selection = messages[..<end].suffix(CompanionMessagePage.size).map(\.id)
        operationGeneration &+= 1
        let generation = operationGeneration
        let cancellation = CompanionOperationCancellation()
        activeCancellation = cancellation
        isExtracting = true
        extractionFailure = nil
        let context = CompanionExtractionContext(
            threadID: threadID, spaceID: spaceID, messageIDs: selection, isCancelled: { cancellation.isCancelled }
        )
        let outcome = await actions.extract(context)
        guard generation == operationGeneration, !cancellation.isCancelled else { return }
        switch outcome {
        case let .extracted(extracted, addedCount):
            candidates = extracted.map(CompanionCandidatePresentation.init)
            lastExtractionCount = addedCount ?? extracted.count
        case let .failed(error):
            extractionFailure = error
        }
        isExtracting = false
        activeCancellation = nil
    }

    // MARK: - Session summary deposit (LM03-S3b-2)

    /// Whether a candidate has already been deposited into the memory review system
    /// (drives the per-candidate "added" badge). Reactive: backed by the
    /// `@Published depositedCandidateIDs`, so the view refreshes after a deposit.
    func isCandidateDeposited(_ id: String) -> Bool {
        depositedCandidateIDs.contains(id)
    }

    var canDeposit: Bool {
        phase == .ready && !candidates.isEmpty && !isDepositing && !isMutating
            && !isExtracting && extractionFailure == nil
    }

    func depositRequest() -> CompanionDepositRequest? {
        guard canDeposit else { return nil }
        return CompanionDepositRequest(spaceID: spaceID, candidateIDs: candidates.map(\.id))
    }

    func depositAllCandidates(_ request: CompanionDepositRequest) async {
        guard canDeposit, spaceID.utf8.elementsEqual(request.spaceID.utf8),
              candidates.elementsEqual(request.candidateIDs, by: { $0.id.utf8.elementsEqual($1.utf8) })
        else { return }
        let generation = loadGeneration
        isDepositing = true
        mutationFailure = nil
        var failure: CompanionMutationFailure?
        do {
            _ = try await actions.depositAllCandidates(request)
        } catch {
            failure = error as? CompanionMutationFailure ?? .other
        }
        guard generation == loadGeneration else { return }
        do {
            let current = try await actions.depositedCandidateIDs(spaceID)
            guard generation == loadGeneration else { return }
            depositedCandidateIDs = current
        } catch {
            guard generation == loadGeneration else { return }
            failure = failure ?? (error as? CompanionMutationFailure ?? .other)
        }
        mutationFailure = failure
        isDepositing = false
    }

    func confirmation(for target: DeletionTarget) -> DeletionConfirmation? {
        guard phase == .ready, !isMutating, let threadID, let last = messages.last else { return nil }
        if case let .from(id) = target, !messages.contains(where: { $0.id.utf8.elementsEqual(id.utf8) }) {
            return nil
        }
        return DeletionConfirmation(
            target: target,
            snapshot: CompanionTranscriptSnapshot(spaceID: spaceID, threadID: threadID, lastMessageID: last.id),
            generation: operationGeneration,
            issueID: mutationIssue?.id
        )
    }

    var retryDeletion: DeletionConfirmation? {
        guard let target = mutationIssue?.retry else { return nil }
        return confirmation(for: target)
    }

    var canRetryMutation: Bool { retryDeletion != nil }

    func confirmDeletion(_ request: DeletionConfirmation) async {
        guard request == confirmation(for: request.target) else { return }
        invalidateActiveOperation()
        let generation = loadGeneration
        isMutating = true
        changeNotice = nil
        do {
            switch request.target {
            case let .from(messageID):
                try await actions.deleteFrom(CompanionSuffixDeletion(snapshot: request.snapshot, messageID: messageID))
            case .clear:
                try await actions.clear(request.snapshot)
            }
            guard generation == loadGeneration else { return }
            sourceEntryID = nil
            await load()
        } catch is CompanionTranscriptChanged {
            guard generation == loadGeneration else { return }
            sourceEntryID = nil
            await load(notice: .deletion)
        } catch {
            guard generation == loadGeneration else { return }
            isMutating = false
            mutationIssue = MutationIssue(failure: error as? CompanionMutationFailure ?? .other, retry: request.target)
        }
    }

    private func invalidateActiveOperation() {
        mutationIssue = nil
        isMutating = false
        isDepositing = false
        operationGeneration &+= 1
        loadGeneration &+= 1
        activeCancellation?.cancel()
        activeCancellation = nil
        isSending = false
        isExtracting = false
        isLoadingEarlier = false
        inFlightReply = ""
    }
}

private final class CompanionOperationCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func cancel() {
        lock.lock()
        value = true
        lock.unlock()
    }
}
