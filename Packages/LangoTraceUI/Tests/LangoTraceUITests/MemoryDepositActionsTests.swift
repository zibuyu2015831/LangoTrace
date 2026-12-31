import LangoTraceCore
@testable import LangoTraceUI
import Testing

@Suite("Memory deposit actions")
struct MemoryDepositActionsTests {
    @Test("deposit action preserves local write failures")
    func depositFailurePropagates() async {
        let actions = MemoryDepositActions(
            depositCandidate: { _, _ in throw MemoryDepositFailure.other },
            listDeposited: { _ in [] },
            depositedCandidateIDs: { _ in [] }
        )

        await #expect(throws: MemoryDepositFailure.other) {
            _ = try await actions.depositCandidate("candidate", "space")
        }
    }
}
