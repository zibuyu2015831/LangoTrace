import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Companion deletion is bound to the confirmed transcript")
struct CompanionDeletionTests {
    private struct Fixture {
        let database: AppDatabase
        let repository: GRDBCompanionRepository

        init() throws {
            let database = try AppDatabase.inMemory()
            try database.writer.write { db in
                try db.execute(sql: """
                INSERT INTO language_spaces
                (id, native_language_code, target_language_code, level,
                 display_name, display_name_normalized, created_at, updated_at)
                VALUES ('s1', 'zh-Hans', 'en', 'b1', 's1', 's1', 0, 0),
                       ('s2', 'zh-Hans', 'ja', 'b1', 's2', 's2', 0, 0)
                """)
            }
            self.database = database
            repository = GRDBCompanionRepository(writer: database.writer)
            for index in 1 ... 2 {
                let thread = try repository.loadOrCreateThread(spaceID: "s\(index)", id: "t\(index)")
                for suffix in ["a", "b", "c"] {
                    try repository.appendMessage(
                        threadID: thread.id, role: .user, content: suffix,
                        targetLanguageCode: "en", id: "\(index)\(suffix)"
                    )
                }
            }
            try repository.updateRollingSummary(threadID: "t1", text: "earlier", coversThroughSequence: 1)
        }

        func delete(clear: Bool, space: String = "s1", anchor: String = "1b", tail: String = "1c") throws {
            if clear {
                try repository.clearThread(threadID: "t1", in: space, expectingLastMessageID: tail)
            } else {
                try repository.deleteMessageAndSubsequent(
                    messageID: anchor, threadID: "t1", in: space, expectingLastMessageID: tail
                )
            }
        }
    }

    @Test("Append and same-length replacement invalidate both confirmations", arguments: [true, false], [true, false])
    func changedTail(clear: Bool, replace: Bool) throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        if replace { try repository.deleteMessageAndSubsequent(messageID: "1c") }
        try repository.appendMessage(threadID: "t1", role: .user, content: "new", targetLanguageCode: "en", id: "new")
        let before = try repository.messages(threadID: "t1")
        #expect(throws: CompanionDeletionConflict.self) { try fixture.delete(clear: clear) }
        #expect(try repository.messages(threadID: "t1") == before)
        #expect(try repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
    }

    @Test("Wrong space, wrong anchor and inactive space fail closed", arguments: [true, false])
    func invalidScope(clear: Bool) throws {
        let fixture = try Fixture()
        #expect(throws: CompanionDeletionConflict.self) { try fixture.delete(clear: clear, space: "s2") }
        #expect(throws: CompanionDeletionConflict.self) { try fixture.delete(clear: false, anchor: "2a") }
        try fixture.database.writer.write { try $0.execute(sql: "UPDATE language_spaces SET deleted_at = 1") }
        #expect(throws: CompanionDeletionConflict.self) { try fixture.delete(clear: clear) }
        #expect(try fixture.repository.messages(threadID: "t1").count == 3)
        #expect(try fixture.repository.messages(threadID: "t2").count == 3)
    }

    @Test("Only the confirmed suffix is deleted and a covered summary is invalidated", arguments: [true, false])
    func confirmed(clear: Bool) throws {
        let fixture = try Fixture()
        try fixture.delete(clear: clear)
        #expect(try fixture.repository.messages(threadID: "t1").map(\.id) == (clear ? [] : ["1a"]))
        #expect(try fixture.repository.loadRollingSummary(threadID: "t1") == nil)
        #expect(try fixture.repository.messages(threadID: "t2").count == 3)
    }

    @Test("Canonically equivalent IDs cannot substitute for the actual tail")
    func byteExactTail() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.appendMessage(
            threadID: "t1", role: .user, content: "new", targetLanguageCode: "en", id: "caf\u{E9}"
        )
        #expect(throws: CompanionDeletionConflict.self) {
            try fixture.delete(clear: true, tail: "cafe\u{301}")
        }
        try fixture.delete(clear: false, anchor: "1c", tail: "caf\u{E9}")
        #expect(try repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
        #expect(try repository.messages(threadID: "t1").map(\.id) == ["1a", "1b"])
    }

    @Test("Failure invalidating a summary rolls back the entire deletion", arguments: [true, false])
    func rollback(clear: Bool) throws {
        let fixture = try Fixture()
        try fixture.database.writer.write { db in
            try db.execute(sql: """
            CREATE TRIGGER fail_summary BEFORE UPDATE OF rolling_summary ON companion_threads
            BEGIN SELECT RAISE(ABORT, 'simulated failure'); END
            """)
        }
        #expect(throws: DatabaseError.self) { try fixture.delete(clear: clear) }
        #expect(try fixture.repository.messages(threadID: "t1").count == 3)
        #expect(try fixture.repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
    }
}

extension CompanionDeletionTests {
    @Test("Malformed anchors and thread IDs cannot erase a transcript or summary", arguments: 0 ... 3)
    func malformedDeletion(path: Int) throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let messages = try repository.messages(threadID: "t1")
        switch path {
        case 0:
            #expect(throws: CompanionDeletionConflict.self) { try fixture.delete(clear: false, anchor: "1b\0x") }
        case 1:
            #expect(throws: CompanionDeletionConflict.self) {
                try repository.clearThread(threadID: "t1\0x", in: "s1", expectingLastMessageID: "1c")
            }
        case 2: try repository.deleteMessageAndSubsequent(messageID: "1b\0x")
        default: try repository.clearThread(threadID: "t1\0x")
        }
        #expect(try repository.messages(threadID: "t1") == messages)
        #expect(try repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
    }

    @Test("Previews and active replies reject a canonically equivalent replacement tail")
    func exactRevision() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        try repository.appendMessage(
            threadID: "t1", role: .user, content: "old", targetLanguageCode: "en", id: "café"
        )
        let revision = try repository.replyHistory(threadID: "t1", recentLimit: 5) { _, _ in false }.revision
        try repository.deleteMessageAndSubsequent(messageID: "café")
        try repository.appendMessage(
            threadID: "t1", role: .user, content: "new", targetLanguageCode: "en", id: "cafe\u{301}"
        )
        #expect(try !repository.isCurrent(revision))
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.updateRollingSummary(
                threadID: "t1", text: "obsolete", coversThroughSequence: 3, expecting: revision
            )
        }
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.appendTurn(
                threadID: "t1", userInput: "question", assistantText: "reply",
                targetLanguageCode: "en", expecting: revision
            )
        }
        #expect(try repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
        #expect(try repository.messageCount(threadID: "t1") == 4)
    }

    @Test("Both sides of a turn, a standalone message and a summary are stored intact or rejected")
    func turnIntegrity() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let invalid = "prefix\0after"
        for (user, reply) in [(invalid, "ok"), ("ok", invalid)] {
            #expect(throws: StorageTextError.embeddedNUL) {
                try repository.appendTurn(
                    threadID: "t1", userInput: user, assistantText: reply, targetLanguageCode: "en"
                )
            }
        }
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.appendMessage(
                threadID: "t1", role: .user, content: "x", detectedLanguage: invalid, targetLanguageCode: "en"
            )
        }
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.updateRollingSummary(threadID: "t1", text: invalid, coversThroughSequence: 2)
        }
        #expect(try repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
        let text = "组合 Cafe\u{301} 🕊️\r\n\\0"
        let turn = try repository.appendTurn(
            threadID: "t1", userInput: text, assistantText: text, targetLanguageCode: "en"
        )
        #expect(turn.user.sequence == 3)
        let last = try repository.recentMessages(threadID: "t1", limit: 2)
        #expect(last.count == 2 && last.allSatisfy { $0.content.utf8.elementsEqual(text.utf8) })
    }
}

extension CompanionDeletionTests {
    @Test("Invalid spaces, threads and entries never supply conversation context")
    func invalidContext() throws {
        let fixture = try Fixture()
        try fixture.database.writer.write { db in
            try db.execute(sql: """
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
            VALUES ('entry', 's1', 'title', 'body', 'typedText', 'daily', 1, 1)
            """)
        }
        let repository = fixture.repository
        let space = "s1\0x"
        let thread = "t1\0x"
        #expect(try repository.languageContext(spaceID: space) == nil)
        #expect(try repository.recentTopicCandidates(spaceID: space, limit: 3).isEmpty)
        #expect(try repository.entryBody(entryID: "entry\0x", spaceID: "s1") == nil)
        #expect(throws: CompanionLoadFailure.unavailable) {
            try repository.loadOrCreateThread(spaceID: "s1", sourceEntryID: "entry\0x")
        }
        #expect(throws: CompanionLoadFailure.unavailable) { try repository.companionCandidateSnapshot(spaceID: space) }
        #expect(try repository.thread(id: thread) == nil)
        #expect(try repository.messages(threadID: thread).isEmpty)
        #expect(try repository.recentMessages(threadID: thread, limit: 2).isEmpty)
        #expect(try repository.messageCount(threadID: thread) == 0)
        #expect(try repository.messagePage(threadID: thread).messages.isEmpty)
        #expect(try repository.loadRollingSummary(threadID: thread) == nil)
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.replyHistory(threadID: thread, recentLimit: 2) { _, _ in false }
        }
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.setUsesLearnerProfile(threadID: thread, false)
        }
        #expect(try repository.thread(id: "t1")?.usesLearnerProfile == true)
    }

    @Test("A candidate batch cannot cross threads or store partial text")
    func candidateIntegrity() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let candidate = CompanionMemoryCandidate(
            id: "ok", kind: .word, text: "text", explanationNative: "n", exampleTarget: "e", exampleNative: "v",
            createdAt: Date()
        )
        for message in ["2a", "1a\0other"] {
            #expect(throws: CompanionMutationFailure.unavailable) {
                try repository.appendCompanionCandidates(threadID: "t1", messageID: message, candidates: [candidate])
            }
        }
        var invalid = candidate
        invalid.id = "second"
        invalid.exampleNative += "\0x"
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.appendCompanionCandidates(
                threadID: "t1", messageID: "1a", candidates: [candidate, invalid]
            )
        }
        #expect(try repository.companionCandidates(spaceID: "s1").isEmpty)
    }
}

extension CompanionDeletionTests {
    @Test("Malformed IDs cannot change persona, history or summary even without a revision")
    func unversionedIntegrity() throws {
        let fixture = try Fixture()
        let repository = fixture.repository
        let persona = CompanionPersona(tone: .humorous, formality: .formal, correction: .warmRecast)
        try repository.savePersona(persona, spaceID: "s1")
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.savePersona(.default, spaceID: "s1\0x")
        }
        #expect(try repository.loadPersona(spaceID: "s1") == persona)
        #expect(try repository.loadPersona(spaceID: "s1\0x") == .default)
        let thread = "t1\0x"
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.appendTurn(threadID: thread, userInput: "a", assistantText: "b", targetLanguageCode: "en")
        }
        #expect(throws: CompanionMutationFailure.unavailable) {
            try repository.updateRollingSummary(threadID: thread, text: "invalid", coversThroughSequence: 2)
        }
        #expect(throws: StorageTextError.embeddedNUL) {
            try repository.appendMessage(
                threadID: "t1", role: .user, content: "user", targetLanguageCode: "en", id: "bad\0after"
            )
        }
        #expect(try repository.loadRollingSummary(threadID: "t1")?.text == "earlier")
        #expect(try repository.messageCount(threadID: "t1") == 3)
        // Existing conversations must not evaluate an unused identifier generator.
        #expect(try repository.loadOrCreateThread(spaceID: "s1", id: "unused\0id").id == "t1")
        try repository.clearThread(threadID: "t1")
        let empty = try repository.replyHistory(threadID: "t1", recentLimit: 1) { _, _ in false }.revision
        #expect(try repository.isCurrent(empty))
        try repository.appendTurn(
            threadID: "t1", userInput: "a", assistantText: "b", targetLanguageCode: "en", expecting: empty
        )
        #expect(try !repository.isCurrent(empty))
    }
}
