import Foundation
@testable import LangoTrace
import LangoTraceCore
import LangoTraceData
import LangoTraceUI
import XCTest

final class CompanionRequestBoundaryTests: XCTestCase {
    func testEquivalentUnicodeEditInvalidatesPendingRecord() throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let space = try makeSpace(environment, target: "en")
        let content = GRDBLearningContentRepository(database: database)
        let original = "caf\u{E9}"
        let replacement = "cafe\u{301}"
        XCTAssertEqual(original, replacement)
        XCTAssertFalse(original.utf8.elementsEqual(replacement.utf8))
        let entry = try content.createEntry(
            NewLearningEntryDraft(title: "Coffee", body: original, source: .typedText, scene: "Daily"), in: space.id
        )
        let thread = try GRDBCompanionRepository(writer: database.writer).loadOrCreateThread(spaceID: space.id)
        let context = CompanionSendContext(
            threadID: thread.id, spaceID: space.id, sourceEntryID: entry.id,
            lastMessageID: nil, usesLearnerProfile: true, isCancelled: { false }
        )
        let factory = SharedAppDatabaseFactory(preopenedDatabase: database)
        let pending = try XCTUnwrap(loadCompanionSendState(context: context, databaseFactory: factory))
        XCTAssertTrue(pending.sourceIsCurrent())
        XCTAssertTrue(try XCTUnwrap(pending.seedEntryBody).utf8.elementsEqual(original.utf8))

        _ = try content.updateEntryBody(entryID: entry.id, spaceID: space.id, body: replacement)
        XCTAssertFalse(pending.sourceIsCurrent())
        let fresh = try XCTUnwrap(loadCompanionSendState(context: context, databaseFactory: factory))
        XCTAssertTrue(fresh.sourceIsCurrent())
        XCTAssertTrue(try XCTUnwrap(fresh.seedEntryBody).utf8.elementsEqual(replacement.utf8))
    }

    func testCancellationAndCrossSpaceRequestsFailBeforeProviderLookup() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let space = try makeSpace(environment, target: "en")
        let other = try makeSpace(environment, target: "ja")
        let entry = try GRDBLearningContentRepository(database: database).createEntry(
            NewLearningEntryDraft(title: "Test", body: "Private", source: .typedText, scene: "Daily"), in: other.id
        )
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: space.id)
        let actions = environment.companionChatActions
        func send(_ spaceID: String, entryID: String? = nil, cancelled: Bool = false) async -> CompanionSendOutcome {
            let context = CompanionSendContext(
                threadID: thread.id, spaceID: spaceID, sourceEntryID: entryID,
                lastMessageID: nil, usesLearnerProfile: true, isCancelled: { cancelled }
            )
            return await actions.send(context, "Hello") { _ in XCTFail("Unexpected partial reply") }
        }

        let ordinary = await send(space.id)
        XCTAssertEqual(ordinary, .failed(.providerUnavailable))
        let cancelled = await send(space.id, cancelled: true)
        XCTAssertEqual(cancelled, .failed(.cancelled))
        let wrongThread = await send(other.id, entryID: entry.id)
        XCTAssertEqual(wrongThread, .failed(.other))
        let wrongRecord = await send(space.id, entryID: entry.id)
        XCTAssertEqual(wrongRecord, .failed(.other))
        XCTAssertTrue(try repository.messagePage(threadID: thread.id).messages.isEmpty)
    }

    func testUnseenHistoryOrProfileChangeStopsBeforeProviderResolution() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let space = try makeSpace(environment, target: "en")
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: space.id)
        let actions = environment.companionChatActions
        func send(tail: String?, profile: Bool) async -> CompanionSendOutcome {
            let context = CompanionSendContext(
                threadID: thread.id, spaceID: space.id, sourceEntryID: nil,
                lastMessageID: tail, usesLearnerProfile: profile, isCancelled: { false }
            )
            return await actions.send(context, "Hello") { _ in XCTFail("Unexpected reply") }
        }

        let message = try repository.appendMessage(
            threadID: thread.id, role: .user, content: "other window", targetLanguageCode: "en", id: "caf\u{E9}"
        )
        let unseen = await send(tail: nil, profile: true)
        XCTAssertEqual(unseen, .contextChanged)
        let differentBytes = await send(tail: "cafe\u{301}", profile: true)
        XCTAssertEqual(differentBytes, .contextChanged)
        let wrongToggle = await send(tail: message.id, profile: false)
        XCTAssertEqual(wrongToggle, .contextChanged)
        let current = await send(tail: message.id, profile: true)
        XCTAssertEqual(current, .failed(.providerUnavailable))
        try repository.clearThread(threadID: thread.id, in: space.id, expectingLastMessageID: message.id)
        let cleared = await send(tail: message.id, profile: true)
        XCTAssertEqual(cleared, .contextChanged)
        XCTAssertTrue(try repository.messagePage(threadID: thread.id).messages.isEmpty)
    }

    func testDepositDoesNotIncludeLaterExtractionsFromAnotherWindow() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let space = try makeSpace(environment, target: "en")
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: space.id)
        let source = try repository.appendMessage(
            threadID: thread.id, role: .user, content: "hello", targetLanguageCode: "en"
        )
        func extract(_ id: String) throws {
            let item = CompanionMemoryCandidate(
                id: id, kind: .word, text: id, explanationNative: "meaning", exampleTarget: "t",
                exampleNative: "n", createdAt: Date(timeIntervalSince1970: 0)
            )
            try repository.appendCompanionCandidates(threadID: thread.id, messageID: source.id, candidates: [item])
        }

        try extract("visible")
        let actions = environment.companionChatActions
        let visible = try await actions.loadCandidates(space.id)
        XCTAssertEqual(visible.candidates.map(\.id), ["visible"])
        let request = CompanionDepositRequest(spaceID: space.id, candidateIDs: visible.candidates.map(\.id))
        try extract("elsewhere")
        try repository.clearThread(threadID: thread.id, in: space.id, expectingLastMessageID: source.id)
        let added = try await actions.depositAllCandidates(request)
        let repeated = try await actions.depositAllCandidates(request)
        let deposited = try await actions.depositedCandidateIDs(space.id)
        XCTAssertEqual(added, 1)
        XCTAssertEqual(repeated, 0)
        XCTAssertEqual(deposited, ["visible"])
        let reopened = try await actions.loadCandidates(space.id)
        XCTAssertEqual(reopened.depositedIDs, ["visible"])
        XCTAssertEqual(Set(reopened.candidates.map(\.id)), ["visible", "elsewhere"])
        XCTAssertTrue(reopened.candidates.allSatisfy { $0.messageID == nil })
    }

    private func makeSpace(_ environment: AppEnvironment, target: String) throws -> LanguageSpace {
        try environment.makeLanguageSpaceRepository().createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans", targetLanguageCode: target, level: .b1, displayName: target
            )
        )
    }
}
