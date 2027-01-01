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
