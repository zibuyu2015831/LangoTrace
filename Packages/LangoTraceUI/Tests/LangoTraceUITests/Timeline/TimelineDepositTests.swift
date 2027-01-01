import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Testing

@MainActor
struct TimelineDepositTests {
    @Test("Read errors describe a refresh rather than a failed deposit")
    func readFailureCopy() {
        for code in InterfaceLanguagePreference.supportedLanguageCodes {
            let locale = Locale(identifier: code)
            let text = localizedString("memory.read.failed", locale: locale)
            #expect(text != "memory.read.failed")
            #expect(text != localizedString("memory.deposit.failed.title", locale: locale))
        }
    }

    @Test("A cancelled loader that returns normally cannot publish a stale snapshot")
    func ignoresCancelledResult() async {
        let deposits = MemoryReadState<Set<String>>(spaceID: "one")
        await deposits.refresh { _ in ["saved"] }
        await Task {
            await deposits.refresh { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return ["cancelled"]
            }
        }.value
        #expect(deposits.ids == ["saved"])
        #expect(deposits.failure == nil)
    }

    @Test("A deposit invalidates all memory reads and keeps the committed candidate visible")
    func candidateCommit() async {
        let workspace = MemoryWorkspace(spaceID: "en")
        await workspace.candidates.refresh { _ in ["first"] }
        await workspace.candidates.refresh { _ in
            await workspace.deposit("second") { _, _ in true }
            return ["first"]
        }
        #expect(workspace.candidates.ids == ["first", "second"])
        #expect(workspace.entries.revision == 1)
        #expect(workspace.items.revision == 1)
        #expect(workspace.statistics.revision == 1)
        #expect(workspace.items.value == nil)
        await workspace.items.refresh { _ in .empty }
        #expect(workspace.items.value == [])
    }

    @Test("A missing candidate surfaces a write error without invalidating data, and retry is single-flight")
    func missingCandidateAndRetry() async {
        let workspace = MemoryWorkspace(spaceID: "en")
        await workspace.candidates.refresh { _ in [] }
        await workspace.deposit("word") { _, _ in false }
        #expect(workspace.depositFailure == .other)
        #expect(workspace.items.revision == 0)
        #expect(workspace.candidates.ids.isEmpty)
        await workspace.deposit("word") { candidate, space in
            #expect(candidate == "word")
            #expect(space == "en")
            await workspace.deposit("word") { _, _ in
                Issue.record("Unexpected second write")
                return true
            }
            return true
        }
        #expect(workspace.depositFailure == nil)
        #expect(!workspace.isDepositing)
        #expect(workspace.items.revision == 1)
        await workspace.deposit("word") { _, _ in
            Issue.record("Candidate already committed")
            return true
        }
        #expect(workspace.candidates.ids == ["word"])
    }

    @Test("Closing a review refreshes items and statistics without changing membership")
    func reviewRefresh() {
        let workspace = MemoryWorkspace(spaceID: "en")
        workspace.didReview()
        #expect(workspace.items.revision == 1)
        #expect(workspace.statistics.revision == 1)
        #expect(workspace.candidates.revision == 0)
        #expect(workspace.entries.revision == 0)
    }

    @Test("Late commits affect only their original space, even with identical candidate IDs")
    func separateWorkspaces() async {
        let original = MemoryWorkspace(spaceID: "first")
        let active = MemoryWorkspace(spaceID: "second")
        await original.candidates.refresh { _ in [] }
        await active.candidates.refresh { _ in [] }
        await original.deposit("word") { _, space in
            #expect(space == "first")
            await active.items.refresh { request in
                #expect(request.spaceID == "second")
                throw MemoryDepositFailure.unavailable
            }
            return true
        }
        #expect(original.candidates.ids == ["word"])
        #expect(active.candidates.ids.isEmpty)
        #expect(active.items.revision == 0)
        #expect(active.items.failure == .unavailable)
        #expect(active.items.value == nil)
    }

    @Test("Cancelled writes and failed writes leave the candidate available")
    func cancelledWrite() async {
        let workspace = MemoryWorkspace(spaceID: "en")
        await workspace.candidates.refresh { _ in [] }
        await workspace.deposit("word") { _, _ in throw CancellationError() }
        #expect(workspace.depositFailure == nil)
        #expect(!workspace.isDepositing)
        await workspace.deposit("word") { _, _ in throw MemoryDepositFailure.unavailable }
        #expect(workspace.depositFailure == .unavailable)
        #expect(workspace.entries.revision == 0)
        #expect(workspace.candidates.ids.isEmpty)
        #expect(!workspace.isDepositing)
    }

    @Test("Import invalidates in-flight IDs even when the space and record count stay the same")
    func importInvalidatesOldRead() async {
        let store = LearningContentStore(repository: InMemoryLearningContentRepository(seedEntries: []), spaceID: "en")
        let deposits = store.memoryWorkspace.entries
        let original = deposits.revision
        await deposits.refresh { spaceID in
            #expect(spaceID == "en")
            await store.reloadAfterImport()
            return ["obsolete"]
        }
        #expect(deposits.revision != original)
        #expect(deposits.ids.isEmpty)
        #expect(store.entries.isEmpty)
        await deposits.refresh { _ in ["imported"] }
        #expect(deposits.ids == ["imported"])
    }

    @Test("Late failure or success cannot replace a newer settled filter")
    func newerRefreshWins() async {
        let deposits = MemoryReadState<Set<String>>(spaceID: "one")
        await deposits.refresh { _ in
            await deposits.refresh { _ in ["new"] }
            throw MemoryDepositFailure.other
        }
        #expect(deposits.ids == ["new"])
        #expect(deposits.failure == nil)
        await deposits.refresh { _ in
            await deposits.refresh { _ in ["newer"] }
            return ["old"]
        }
        #expect(deposits.ids == ["newer"])
    }

    @Test("Read failures preserve the snapshot, cancellation stays silent and retry clears the error")
    func preservesLastSnapshot() async {
        let deposits = MemoryReadState<Set<String>>(spaceID: "one")
        await deposits.refresh { _ in ["saved"] }
        await deposits.refresh { _ in throw CancellationError() }
        #expect(deposits.failure == nil)
        await deposits.refresh { _ in throw MemoryDepositFailure.other }
        #expect(deposits.ids == ["saved"])
        #expect(deposits.failure == .other)
        await deposits.refresh { _ in [] }
        #expect(deposits.ids.isEmpty)
        #expect(deposits.failure == nil)
    }
}
