import LangoTraceCore
@testable import LangoTraceUI
import Testing

@Suite("Memory deposit actions")
struct MemoryDepositActionsTests {
    @Test("deposit action preserves local write failures")
    func depositFailurePropagates() async {
        let actions = MemoryDepositActions(
            depositCandidate: { _, _ in throw MemoryDepositFailure.other },
            listDeposited: { _ in .empty },
            depositedCandidateIDs: { _ in [] }
        )

        await #expect(throws: MemoryDepositFailure.other) {
            _ = try await actions.depositCandidate("candidate", "space")
        }
    }

    @Test("deposited list read preserves local read failures")
    func listFailurePropagates() async {
        let actions = MemoryDepositActions(
            depositCandidate: { _, _ in true },
            listDeposited: { _ in throw MemoryDepositFailure.other },
            depositedCandidateIDs: { _ in [] }
        )

        await #expect(throws: MemoryDepositFailure.other) {
            _ = try await actions.listDeposited(.init(spaceID: "space"))
        }
    }

    @Test("deposited candidate ID read preserves local read failures")
    func depositedCandidateIDsFailurePropagates() async {
        let actions = MemoryDepositActions(
            depositCandidate: { _, _ in true },
            listDeposited: { _ in .empty },
            depositedCandidateIDs: { _ in throw MemoryDepositFailure.other }
        )

        await #expect(throws: MemoryDepositFailure.other) {
            _ = try await actions.depositedCandidateIDs("space")
        }
    }

    @Test("deposited entry ID read preserves local read failures")
    func depositedEntryIDsFailurePropagates() async {
        let actions = MemoryDepositActions(
            depositCandidate: { _, _ in true },
            listDeposited: { _ in .empty },
            depositedCandidateIDs: { _ in [] },
            depositedEntryIDs: { _ in throw MemoryDepositFailure.other }
        )

        await #expect(throws: MemoryDepositFailure.other) {
            _ = try await actions.depositedEntryIDs("space")
        }
    }

    @Test("memory statistics read preserves local read failures")
    func statisticsFailurePropagates() async {
        let actions = MemoryReviewActions(
            loadDueBatch: { _, _ in [] },
            recordOutcome: { _, _ in },
            markMastered: { _ in },
            statistics: { _ in throw MemoryDepositFailure.other }
        )

        await #expect(throws: MemoryDepositFailure.other) {
            _ = try await actions.statistics("space")
        }
    }
}
