import LangoTraceCore
import SwiftUI

/// A loaded companion thread: its id plus the persisted messages, oldest-first.
public struct CompanionLoadedThread: Equatable, Sendable {
    public var threadID: String
    public var messages: [CompanionMessage]
    /// Per-conversation learner-profile injection toggle (LM03-S2b-1 second
    /// privacy layer). Defaults true (follow global consent).
    public var usesLearnerProfile: Bool
    /// The space persona's correction posture (LM03-S3a). Carried out on load so
    /// the gentle-recast toggle reflects the persisted state instead of stale UI.
    /// A struct default keeps every existing `CompanionLoadedThread(...)`
    /// construction source-compatible.
    public var correction: CompanionCorrection
    /// Whether messages older than the initial recent page remain available.
    public var hasEarlierMessages: Bool

    public init(
        threadID: String,
        messages: [CompanionMessage],
        usesLearnerProfile: Bool = true,
        correction: CompanionCorrection = .ifNeeded,
        hasEarlierMessages: Bool = false
    ) {
        self.threadID = threadID
        self.messages = messages
        self.usesLearnerProfile = usesLearnerProfile
        self.correction = correction
        self.hasEarlierMessages = hasEarlierMessages
    }
}

/// Result of one send: either the user + assistant turns were both persisted, or
/// the request failed and nothing was persisted (so the user's input is never lost
/// and no reply is faked — ADR-008 §7).
public enum CompanionSendOutcome: Equatable, Sendable {
    case appended(user: CompanionMessage, assistant: CompanionMessage)
    case failed(CompanionReplyFailure)
    case contextChanged
}

/// Result of one explicit "extract vocabulary / expressions" action (LM03-S2a).
/// On success it carries the space's current candidate list (empty = the model
/// found nothing this run — a success, not a failure); on failure the conversation
/// is untouched and the error is reported honestly.
public enum CompanionExtractionOutcome: Equatable, Sendable {
    case extracted([CompanionMemoryCandidate], addedCount: Int? = nil, depositedIDs: Set<String> = [])
    case failed(CompanionExtractionError)
}

/// Only the ordered IDs of the selected bubbles can be resolved for extraction.
public struct CompanionExtractionContext: Sendable {
    public let threadID: String
    public let spaceID: String
    public let messageIDs: [String]
    public let isCancelled: @Sendable () -> Bool
}

/// Scoped to one send from one window. A thread's historical origin is not
/// authorization to send a record on subsequent visits.
public struct CompanionSendContext: Sendable {
    public let threadID: String
    public let spaceID: String
    public let sourceEntryID: String?
    /// Nil is an observed empty conversation, never a wildcard.
    public let lastMessageID: String?
    public let usesLearnerProfile: Bool
    public let isCancelled: @Sendable () -> Bool

    public init(
        threadID: String, spaceID: String, sourceEntryID: String?,
        lastMessageID: String?, usesLearnerProfile: Bool, isCancelled: @escaping @Sendable () -> Bool
    ) {
        self.threadID = threadID
        self.spaceID = spaceID
        self.sourceEntryID = sourceEntryID
        self.lastMessageID = lastMessageID
        self.usesLearnerProfile = usesLearnerProfile
        self.isCancelled = isCancelled
    }
}

/// The visible end of a transcript at confirmation time, even when only a page is loaded.
public struct CompanionTranscriptSnapshot: Equatable, Sendable {
    public let spaceID: String
    public let threadID: String
    public let lastMessageID: String
}

public struct CompanionSuffixDeletion: Sendable {
    public let snapshot: CompanionTranscriptSnapshot
    public let messageID: String
}

/// The operation did not delete anything. Reload and let the user make a new choice.
public struct CompanionTranscriptChanged: Error, Sendable {
    public init() {}
}

/// Only IDs from the current results, never candidate text or a blanket space request.
public struct CompanionDepositRequest: Sendable {
    public let spaceID: String
    public let candidateIDs: [String]

    public init(spaceID: String, candidateIDs: [String]) {
        self.spaceID = spaceID
        self.candidateIDs = candidateIDs
    }
}

/// Companion conversation seam, injected from App Shell and backed by
/// `GRDBCompanionRepository` + `CompanionConversationEngine`. The `send` closure
/// runs the engine against the persisted history and persists the user + assistant
/// turns **only on success** — local-first, no system-auto-injection in S1.
public struct CompanionChatActions: Sendable {
    public var loadThread: @Sendable (
        _ spaceID: String, _ sourceEntryID: String?
    ) async throws -> CompanionLoadedThread?
    /// Loads one page older than `beforeSequence`, oldest-first. The page seam
    /// keeps long local transcripts out of the initial view state.
    public var loadEarlierMessages: @Sendable (
        _ threadID: String, _ beforeSequence: Int, _ limit: Int
    ) async throws -> CompanionMessagePage
    /// The UI renders partials transiently. The App checks cancellation before persisting a complete turn.
    public var send: @Sendable (
        _ context: CompanionSendContext, _ userInput: String, _ onPartial: @escaping @Sendable (String) -> Void
    ) async -> CompanionSendOutcome
    public var deleteFrom: @Sendable (CompanionSuffixDeletion) async throws -> Void
    public var clear: @Sendable (CompanionTranscriptSnapshot) async throws -> Void
    /// Explicit chat reflux: extract vocabulary / expressions from the thread's
    /// conversation and persist them as review candidates (LM03-S2a deliverable A).
    /// A user-triggered action — same shape as generate / re-analyse learning
    /// material (re-send already-stored user content), not a system auto-injection.
    public var extract: @Sendable (CompanionExtractionContext) async -> CompanionExtractionOutcome
    /// Sets the per-conversation learner-profile injection toggle (LM03-S2b-1).
    public var setUsesLearnerProfile: @Sendable (_ threadID: String, _ usesLearnerProfile: Bool) async throws -> Void
    /// Toggles the space persona's gentle-recast correction posture (LM03-S3a):
    /// on → `.warmRecast`, off → `.ifNeeded`. Keyed by spaceID because the persona
    /// is per-space (`conversation_companions`), not per-conversation. The App
    /// implements this read-modify-write to preserve tone / formality.
    public var setGentleRecast: @Sendable (_ spaceID: String, _ enabled: Bool) async throws -> Void
    /// The "will-send" projection for a companion send *with* Memory injection —
    /// backs the one-time consent preview (discloses the curated subset that is
    /// sent and the full memory store that is not). nil when no provider is
    /// configured (the preview falls back to local-only copy).
    public var memoryPreviewProjection: @Sendable (_ threadID: String) async -> AIRequestPreviewProjection?
    /// The "will-send" projection for a companion send that auto-sources a topic
    /// from records (LM03-S2b-2) — backs the one-time topic-sourcing preview
    /// (discloses that a record body is sent). nil when no provider is configured.
    public var recordTopicPreviewProjection: @Sendable (_ threadID: String) async -> AIRequestPreviewProjection?
    /// Explicit local read, including after the source chat has been cleared.
    public var loadCandidates: @Sendable (String) async throws -> (
        candidates: [CompanionMemoryCandidate], depositedIDs: Set<String>
    )
    /// Atomically deposits the displayed selection and returns the number of new items.
    public var depositAllCandidates: @Sendable (CompanionDepositRequest) async throws -> Int
    /// Refresh live companion badges after a deposit.
    public var depositedCandidateIDs: @Sendable (_ spaceID: String) async throws -> Set<String>

    public init(
        loadThread: @escaping @Sendable (String, String?) async throws -> CompanionLoadedThread?,
        send: @escaping @Sendable (
            CompanionSendContext, String, @escaping @Sendable (String) -> Void
        ) async -> CompanionSendOutcome,
        deleteFrom: @escaping @Sendable (CompanionSuffixDeletion) async throws -> Void,
        clear: @escaping @Sendable (CompanionTranscriptSnapshot) async throws -> Void,
        extract: @escaping @Sendable (CompanionExtractionContext) async -> CompanionExtractionOutcome,
        loadEarlierMessages: @escaping @Sendable (String, Int, Int) async throws -> CompanionMessagePage = { _, _, _ in
            throw CompanionLoadFailure.unavailable
        },
        setUsesLearnerProfile: @escaping @Sendable (String, Bool) async throws -> Void = { _, _ in },
        setGentleRecast: @escaping @Sendable (String, Bool) async throws -> Void = { _, _ in },
        memoryPreviewProjection: @escaping @Sendable (String) async -> AIRequestPreviewProjection? = { _ in nil },
        recordTopicPreviewProjection: @escaping @Sendable (String) async -> AIRequestPreviewProjection? = { _ in nil },
        loadCandidates: @escaping @Sendable (String) async throws -> (
            candidates: [CompanionMemoryCandidate], depositedIDs: Set<String>
        ) = { _ in throw CompanionLoadFailure.unavailable },
        depositAllCandidates: @escaping @Sendable (CompanionDepositRequest) async throws -> Int = { _ in 0 },
        depositedCandidateIDs: @escaping @Sendable (String) async throws -> Set<String> = { _ in [] }
    ) {
        self.loadThread = loadThread
        self.loadEarlierMessages = loadEarlierMessages
        self.send = send
        self.deleteFrom = deleteFrom
        self.clear = clear
        self.extract = extract
        self.setUsesLearnerProfile = setUsesLearnerProfile
        self.setGentleRecast = setGentleRecast
        self.memoryPreviewProjection = memoryPreviewProjection
        self.recordTopicPreviewProjection = recordTopicPreviewProjection
        self.loadCandidates = loadCandidates
        self.depositAllCandidates = depositAllCandidates
        self.depositedCandidateIDs = depositedCandidateIDs
    }

    /// Invalidate this window's local projections after the write commits, even
    /// if the user leaves the conversation while it is saving.
    func refreshingMemory(in workspace: MemoryWorkspace) -> Self {
        var bound = self
        let write = depositAllCandidates
        bound.depositAllCandidates = { request in
            let inserted = try await write(request)
            if inserted > 0 {
                await workspace.didDepositCompanionItems(spaceID: request.spaceID)
            }
            return inserted
        }
        return bound
    }

    public static let disabled = CompanionChatActions(
        loadThread: { _, _ in nil },
        send: { _, _, _ in .failed(.providerUnavailable) },
        deleteFrom: { _ in },
        clear: { _ in },
        extract: { _ in .failed(.providerUnavailable) },
        setUsesLearnerProfile: { _, _ in },
        setGentleRecast: { _, _ in },
        memoryPreviewProjection: { _ in nil },
        recordTopicPreviewProjection: { _ in nil },
        depositAllCandidates: { _ in 0 },
        depositedCandidateIDs: { _ in [] }
    )
}

public extension EnvironmentValues {
    @Entry var companionChatActions = CompanionChatActions.disabled
    /// App-level feature flag; gates whether the companion entries appear at all.
    @Entry var companionFeatureEnabled = false
    /// Persists the feature flag (default OFF). Injected by App Shell. Main-actor
    /// (EnvironmentValues is main-actor isolated), so it can update view state.
    @Entry var setCompanionFeatureEnabled: (Bool) -> Void = { _ in }
}

final class CompanionOperationCancellation: @unchecked Sendable {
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
