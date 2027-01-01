import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

/// Covers the E8 review session state machine: empty/non-empty load, reveal,
/// two-option feedback advancing through the batch, and the finished summary.
@Suite("Memory review session view model")
@MainActor
struct MemoryReviewSessionTests {
    private func makeViewModel(
        batch: [DepositedMemoryItem], recorder: Recorder = Recorder()
    ) -> MemoryReviewSessionViewModel {
        MemoryReviewSessionViewModel(
            spaceID: "s",
            actions: MemoryReviewActions(
                loadDueBatch: { _, _ in batch },
                recordOutcome: { item, outcome in await recorder.record(item.id, outcome) },
                markMastered: { item in await recorder.master(item.id) },
                statistics: { _ in .zero }
            )
        )
    }

    @Test("an empty due batch lands in the empty state")
    func emptyBatch() async {
        let vm = makeViewModel(batch: [])
        await vm.load()
        #expect(vm.phase == .empty)
    }

    @Test("a non-empty batch starts reviewing the first item, hidden until revealed")
    func nonEmptyStarts() async {
        let vm = makeViewModel(batch: [makeMemoryItem("a"), makeMemoryItem("b")])
        await vm.load()
        #expect(vm.phase == .reviewing)
        #expect(vm.currentItem?.id == "a")
        #expect(!vm.isRevealed)
        vm.reveal()
        #expect(vm.isRevealed)
    }

    @Test("feedback advances through the batch and finishes after the last item")
    func feedbackAdvancesAndFinishes() async {
        let recorder = Recorder()
        let vm = makeViewModel(batch: [makeMemoryItem("a"), makeMemoryItem("b")], recorder: recorder)
        await vm.load()
        await vm.submit(.remembered, for: makeMemoryItem("a"))
        #expect(vm.currentItem?.id == "b")
        #expect(!vm.isRevealed)
        await vm.submit(.needsAnotherLook, for: makeMemoryItem("b"))
        #expect(vm.phase == .finished)
        #expect(vm.reviewedCount == 2)
        #expect(await recorder.outcomes == ["a:remembered", "b:needsAnotherLook"])
    }

    @Test("mastering the current item advances and records mastery")
    func masterAdvances() async {
        let recorder = Recorder()
        let vm = makeViewModel(batch: [makeMemoryItem("a")], recorder: recorder)
        await vm.load()
        await vm.master(makeMemoryItem("a"))
        #expect(vm.phase == .finished)
        #expect(await recorder.mastered == ["a"])
    }

    @Test("persistence failure keeps the current card and exposes failure")
    func persistenceFailureKeepsCurrentCardAndExposesFailure() async {
        let vm = MemoryReviewSessionViewModel(
            spaceID: "s",
            actions: MemoryReviewActions(
                loadDueBatch: { _, _ in [makeMemoryItem("a")] },
                recordOutcome: { _, _ in throw TestFailure.persistence },
                markMastered: { _ in throw TestFailure.persistence },
                statistics: { _ in .zero }
            )
        )
        await vm.load()

        await vm.submit(.remembered, for: makeMemoryItem("a"))

        #expect(vm.phase == .reviewing)
        #expect(vm.currentItem?.id == "a")
        #expect(vm.reviewedCount == 0)
        #expect(vm.failure == .save)
    }

    @Test("Changed cards reload instead of replaying feedback or counting a phantom review")
    func changedCard() async {
        for finish in [false, true] {
            let recorder = Recorder()
            let vm = MemoryReviewSessionViewModel(
                spaceID: "s",
                actions: MemoryReviewActions(
                    loadDueBatch: { _, _ in [makeMemoryItem("a")] },
                    recordOutcome: { item, outcome in
                        await recorder.record(item.id, outcome)
                        throw MemoryReviewError.changed
                    },
                    markMastered: { item in
                        await recorder.master(item.id)
                        throw MemoryReviewError.changed
                    },
                    statistics: { _ in .zero }
                )
            )
            await vm.load()
            if finish {
                await vm.master(makeMemoryItem("a"))
            } else {
                await vm.submit(.remembered, for: makeMemoryItem("a"))
            }
            #expect(vm.failure == .changed)
            #expect(vm.phase == .failed)
            #expect(vm.currentItem == nil)
            #expect(vm.reviewedCount == 0)
            await vm.retry()
            #expect(vm.phase == .reviewing)
            #expect(vm.failure == nil)
            #expect(await recorder.mastered.count == (finish ? 1 : 0))
            #expect(await recorder.outcomes.count == (finish ? 0 : 1))
        }
    }

    @Test("Queued feedback for a previous card never applies to its successor")
    func staleButton() async {
        let recorder = Recorder()
        let card = makeMemoryItem("a")
        let vm = makeViewModel(batch: [card, makeMemoryItem("b")], recorder: recorder)
        await vm.load()
        await vm.submit(.remembered, for: card)
        await vm.submit(.needsAnotherLook, for: card)
        await vm.master(card)
        #expect(vm.currentItem?.id == "b")
        #expect(vm.reviewedCount == 1)
        #expect(await recorder.outcomes == ["a:remembered"])
        #expect(await recorder.mastered.isEmpty)
    }

    @Test("A foreign space batch cannot surface or be answered")
    func wrongSpace() async {
        var card = makeMemoryItem("a")
        card.spaceID = "other"
        let vm = makeViewModel(batch: [card])
        await vm.load()
        #expect(vm.failure == .load)
        #expect(vm.currentItem == nil)
    }

    @Test("Review reload and conflict messages are available in every interface language")
    func recoveryCopy() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        for key in [
            MemoryReviewSessionViewModel.Failure.load.messageKey,
            MemoryReviewSessionViewModel.Failure.changed.messageKey,
            "memory.review.reload", MemoryReviewSessionViewModel.Failure.save.messageKey,
            "memory.review.title", "memory.review.done", "memory.review.reveal", "memory.review.remembered",
            "memory.review.needsAnotherLook", "memory.review.markMastered", "memory.review.start",
            "memory.review.empty.title", "memory.review.empty.body",
            "memory.review.finished.title", "memory.review.finished.body",
            "memory.stats.deposited", "memory.stats.due", "memory.stats.mastered", "common.close",
        ] {
            let localized = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                let unit = try #require(localized[code]?["stringUnit"] as? [String: String])
                #expect(unit["value"]?.isEmpty == false)
            }
        }
    }

    @Test("Equal revisions in separate workspaces do not share a SwiftUI refresh task")
    func taskIdentity() {
        let first = MemoryWorkspace(spaceID: "a")
        let other = MemoryWorkspace(spaceID: "b")
        let fresh = MemoryWorkspace(spaceID: "a")
        let request = first.entries.request
        #expect(request == first.entries.request)
        #expect(request != fresh.entries.request)
        #expect(request != other.entries.request)
        first.entries.invalidate()
        #expect(request != first.entries.request)
    }

    @Test("Older loads cannot replace a fresh batch", .timeLimit(.minutes(1)))
    func lateLoad() async {
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        var delayed = MemoryReviewActions.disabled
        delayed.loadDueBatch = { _, _ in
            started.continuation.finish()
            for await _ in release.stream {}
            return [makeMemoryItem("old")]
        }
        let vm = MemoryReviewSessionViewModel(spaceID: "s", actions: delayed)
        let first = Task { await vm.load() }
        for await _ in started.stream {}
        var fresh = MemoryReviewActions.disabled
        fresh.loadDueBatch = { _, _ in [makeMemoryItem("new")] }
        vm.reconnect(fresh)
        await vm.load()
        release.continuation.finish()
        await first.value
        #expect(vm.currentItem?.id == "new")
    }

    @Test("duplicate submit while saving is ignored", .timeLimit(.minutes(1)))
    func duplicateSubmitWhileSavingIsIgnored() async {
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let vm = MemoryReviewSessionViewModel(
            spaceID: "s",
            actions: MemoryReviewActions(
                loadDueBatch: { _, _ in [makeMemoryItem("a"), makeMemoryItem("b")] },
                recordOutcome: { _, _ in
                    started.continuation.finish()
                    for await _ in release.stream {}
                },
                markMastered: { _ in },
                statistics: { _ in .zero }
            )
        )
        await vm.load()

        let first = Task { await vm.submit(.remembered, for: makeMemoryItem("a")) }
        for await _ in started.stream {}
        await vm.load()
        await vm.submit(.needsAnotherLook, for: makeMemoryItem("a"))
        release.continuation.finish()
        await first.value

        #expect(vm.reviewedCount == 1)
        #expect(vm.currentItem?.id == "b")
    }

    @Test("retry replays a failed persistence operation")
    func retryReplaysFailedPersistenceOperation() async {
        let toggle = FailureToggle()
        let vm = MemoryReviewSessionViewModel(
            spaceID: "s",
            actions: MemoryReviewActions(
                loadDueBatch: { _, _ in [makeMemoryItem("a")] },
                recordOutcome: { _, _ in try await toggle.record() },
                markMastered: { _ in },
                statistics: { _ in .zero }
            )
        )
        await vm.load()
        await vm.submit(.remembered, for: makeMemoryItem("a"))
        #expect(vm.failure == .save)

        await toggle.allow()
        await vm.retry()

        #expect(vm.phase == .finished)
        #expect(vm.reviewedCount == 1)
    }
}

private func makeMemoryItem(_ id: String) -> DepositedMemoryItem {
    DepositedMemoryItem(
        id: id, spaceID: "s", entryID: "e", sourceKind: .candidate, sourceCandidateID: "c-\(id)",
        kind: .wordPhrase, text: id, note: "note", exampleTarget: "t", exampleNative: "n",
        difficulty: .medium, createdAt: Date(timeIntervalSince1970: 0)
    )
}

private enum TestFailure: Error {
    case persistence
}

private actor Recorder {
    private(set) var outcomes: [String] = []
    private(set) var mastered: [String] = []
    func record(_ id: String, _ outcome: MemoryReviewOutcome) {
        outcomes.append("\(id):\(outcome.rawValue)")
    }

    func master(_ id: String) {
        mastered.append(id)
    }
}

private actor FailureToggle {
    private var shouldFail = true

    func record() throws {
        if shouldFail {
            throw TestFailure.persistence
        }
    }

    func allow() {
        shouldFail = false
    }
}
