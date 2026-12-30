import LangoTraceCore
import LangoTraceLearnerModel
import SwiftUI

/// Drives the three-platform learner-profile overview page: loads the
/// compute-on-read snapshot for the active space, exposes the never-downgrading
/// presentation, and mediates the unified-governance actions (explicit-remember
/// add, single delete, system reset). Mid-exit safe — every governance action
/// persists immediately.
@MainActor
final class LearnerProfileStore: ObservableObject {
    enum Phase: Equatable {
        case loading
        case ready
        case unavailable
        case failed
    }

    enum Failure: Equatable, Sendable {
        case load
        case save
    }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var presentation: LearnerProfilePresentation?
    @Published private(set) var failure: Failure?
    @Published private(set) var isMutating = false
    /// Add-fact draft state (the explicit-remember form).
    @Published var draftKind: MemoryFactKind = .lifeFact
    @Published var draftText: String = ""

    private var spaceID: String
    private var languageCode: String
    private var level: LanguageLevel
    private var actions: LearnerProfileActions
    private let now: @Sendable () -> Date
    private var loadGeneration = 0
    private enum PendingMutation {
        case add(kind: MemoryFactKind, text: String)
        case delete(id: String)
        case reset
    }

    private var pendingMutation: PendingMutation?

    init(
        spaceID: String,
        languageCode: String,
        level: LanguageLevel,
        actions: LearnerProfileActions,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.spaceID = spaceID
        self.languageCode = languageCode
        self.level = level
        self.actions = actions
        self.now = now
    }

    /// Swaps in the environment-injected actions (created with `.disabled` before
    /// the SwiftUI environment is available).
    func reconnect(_ actions: LearnerProfileActions) {
        self.actions = actions
    }

    func updateContext(spaceID: String, languageCode: String, level: LanguageLevel) {
        guard self.spaceID != spaceID || self.languageCode != languageCode || self.level != level else { return }
        self.spaceID = spaceID
        self.languageCode = languageCode
        self.level = level
        loadGeneration += 1
        presentation = nil
        failure = nil
        pendingMutation = nil
        phase = .loading
    }

    /// Whether the add-fact draft is submittable (non-blank after trimming).
    var canSubmitDraft: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        phase = .loading
        failure = nil
        do {
            guard let snapshot = try await actions.loadSnapshot(spaceID, languageCode, level) else {
                guard generation == loadGeneration else { return }
                presentation = nil
                phase = .unavailable
                return
            }
            guard generation == loadGeneration else { return }
            presentation = LearnerProfilePresentation(snapshot: snapshot, level: level)
            phase = .ready
        } catch {
            guard generation == loadGeneration else { return }
            presentation = nil
            phase = .failed
            failure = .load
        }
    }

    func addDraftFact() async {
        let trimmed = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isMutating else { return }
        pendingMutation = .add(kind: draftKind, text: trimmed)
        await applyPendingMutation()
    }

    func deleteFact(id: String) async {
        guard !isMutating else { return }
        pendingMutation = .delete(id: id)
        await applyPendingMutation()
    }

    /// System-level "reset what the App knows about me" (§12.3). The confirmation
    /// flow is the view's responsibility; this performs the reset and reloads.
    func resetAllFacts() async {
        guard !isMutating else { return }
        pendingMutation = .reset
        await applyPendingMutation()
    }

    func retryLastMutation() async {
        guard !isMutating else { return }
        if pendingMutation == nil {
            await load()
        } else {
            await applyPendingMutation()
        }
    }

    private func applyPendingMutation() async {
        guard let pendingMutation, !isMutating else { return }
        let contextGeneration = loadGeneration
        isMutating = true
        defer { isMutating = false }
        do {
            switch pendingMutation {
            case let .add(kind, text):
                try await actions.addFact(kind, text)
            case let .delete(id):
                try await actions.deleteFact(id)
            case .reset:
                try await actions.resetAllFacts()
            }
            self.pendingMutation = nil
            await load()
            if failure == nil, loadGeneration == contextGeneration + 1, case .add = pendingMutation {
                draftText = ""
            }
        } catch {
            failure = .save
            phase = .ready
        }
    }
}
