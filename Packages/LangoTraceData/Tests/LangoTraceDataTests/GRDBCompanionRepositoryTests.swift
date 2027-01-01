import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

/// Covers LM03-S1 Phase 2: the v30 companion migration (three tables, per-space
/// FK cascade, source_entry_id SET NULL, voice seam columns, explicit export
/// policy) and the repository (single active thread, linear sequence, delete-and-
/// subsequent, clear, persona round-trip).
@Suite("GRDB companion repository")
struct GRDBCompanionRepositoryTests {
    private func makeDatabase() throws -> (AppDatabase, DatabaseQueue) {
        let queue = try DatabaseQueue()
        let database = try AppDatabase(databaseQueue: queue)
        return (database, queue)
    }

    private func seedSpace(_ db: Database, id: String = "s1") throws {
        try db.execute(
            sql: """
            INSERT INTO language_spaces
            (id, native_language_code, target_language_code, level,
             display_name, display_name_normalized, created_at, updated_at)
            VALUES (?, 'zh-Hans', 'en', 'b1', ?, ?, 0, 0)
            """,
            arguments: [id, id, id]
        )
    }

    private func seedEntry(_ db: Database, id: String = "e1", space: String = "s1") throws {
        try db.execute(
            sql: """
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at, deleted_at)
            VALUES (?, ?, 'title', 'body text', 'typedText', 'general', 0, 0, NULL)
            """,
            arguments: [id, space]
        )
    }

    // MARK: - Migration structure

    @Test("v30 creates the three companion tables with the documented columns")
    func migrationCreatesCompanionTables() throws {
        let (_, queue) = try makeDatabase()
        try queue.read { db in
            let companionExists = try db.tableExists("conversation_companions")
            let threadExists = try db.tableExists("companion_threads")
            let messageExists = try db.tableExists("companion_messages")
            #expect(companionExists)
            #expect(threadExists)
            #expect(messageExists)
        }
    }

    @Test("companionMessageSchemaReservesVoiceSeam — input_modality + audio_artifact_id columns exist")
    func companionMessageSchemaReservesVoiceSeam() throws {
        let (_, queue) = try makeDatabase()
        try queue.read { db in
            let columns = try db.columns(in: "companion_messages").map(\.name)
            #expect(columns.contains("input_modality"))
            #expect(columns.contains("audio_artifact_id"))
        }
    }

    @Test("companionTablesIncludedInExportNotExcluded — policy columns mark recoverable main data")
    func companionTablesIncludedInExportNotExcluded() throws {
        let (database, queue) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        try repository.appendMessage(threadID: thread.id, role: .user, content: "hi", targetLanguageCode: "en", id: "m1")
        let row = try queue.read { db in
            try Row.fetchOne(db, sql: "SELECT sync_policy, backup_policy, export_policy FROM companion_messages WHERE id = 'm1'")
        }
        #expect(row?["sync_policy"] == "localOnly")
        #expect(row?["backup_policy"] == "includedInSystemBackup")
        #expect(row?["export_policy"] == "includedByDefault")
    }

    // MARK: - Thread

    @Test("oneActiveThreadPerSpace — load-or-create returns the same thread")
    func oneActiveThreadPerSpace() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let first = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        let second = try repository.loadOrCreateThread(spaceID: "s1", id: "t2-should-not-be-used")
        #expect(first.id == "t1")
        #expect(second.id == "t1")
    }

    @Test("A foreign record cannot seed a new or existing conversation")
    func foreignSource() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { db in
            try seedSpace(db)
            try seedSpace(db, id: "s2")
            try seedEntry(db, space: "s2")
        }
        let repository = GRDBCompanionRepository(writer: database.writer)
        #expect(throws: CompanionLoadFailure.unavailable) {
            try repository.loadOrCreateThread(spaceID: "s1", sourceEntryID: "e1")
        }
        #expect(try repository.entryBody(entryID: "e1", spaceID: "s1") == nil)
        #expect(try repository.entryBody(entryID: "e1", spaceID: "s2") == "body text")
        let thread = try repository.loadOrCreateThread(spaceID: "s1")
        #expect(thread.sourceEntryID == nil)
        #expect(throws: CompanionLoadFailure.unavailable) {
            try repository.loadOrCreateThread(spaceID: "s1", sourceEntryID: "e1")
        }
    }

    @Test("Soft deletion revokes a record or space before the next request")
    func deletedSource() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { db in
            try seedSpace(db)
            try seedEntry(db)
        }
        let repository = GRDBCompanionRepository(writer: database.writer)
        _ = try repository.loadOrCreateThread(spaceID: "s1", sourceEntryID: "e1")
        try database.writer.write { db in
            try db.execute(sql: "UPDATE entries SET deleted_at = 1 WHERE id = 'e1'")
        }
        #expect(throws: CompanionLoadFailure.unavailable) {
            try repository.loadOrCreateThread(spaceID: "s1", sourceEntryID: "e1")
        }
        #expect(try repository.entryBody(entryID: "e1", spaceID: "s1") == nil)
        #expect(try repository.languageContext(spaceID: "s1") != nil)
        try database.writer.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 's1'")
        }
        #expect(try repository.languageContext(spaceID: "s1") == nil)
        #expect(throws: CompanionLoadFailure.unavailable) {
            try repository.loadOrCreateThread(spaceID: "s1")
        }
    }

    // MARK: - Messages

    @Test("Messages persist with linear sequence, ordered on read")
    func messagesPersistInSequence() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        try repository.appendMessage(threadID: thread.id, role: .user, content: "a", targetLanguageCode: "en", id: "m0")
        try repository.appendMessage(threadID: thread.id, role: .assistant, content: "b", targetLanguageCode: "en", id: "m1")
        let messages = try repository.messages(threadID: thread.id)
        #expect(messages.map(\.id) == ["m0", "m1"])
        #expect(messages.map(\.sequence) == [0, 1])
    }

    @Test("appendTurn writes user and assistant rows together")
    func appendTurnPersistsBothMessagesInOneTransaction() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")

        let turn = try repository.appendTurn(
            threadID: thread.id,
            userInput: "hello",
            assistantText: "hi there",
            targetLanguageCode: "en"
        )

        #expect(turn.user.role == .user)
        #expect(turn.assistant.role == .assistant)
        #expect(turn.assistant.sequence == turn.user.sequence + 1)
        #expect(try repository.messages(threadID: thread.id).map(\.content) == ["hello", "hi there"])
    }

    @Test("recentMessages returns the ordered tail without changing total count")
    func recentMessagesReturnsOrderedTailWithoutChangingTotalCount() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        for index in 0 ..< 6 {
            try repository.appendMessage(
                threadID: thread.id,
                role: .user,
                content: "m\(index)",
                targetLanguageCode: "en",
                id: "m\(index)"
            )
        }

        let recent = try repository.recentMessages(threadID: thread.id, limit: 3)

        #expect(try repository.messageCount(threadID: thread.id) == 6)
        #expect(recent.map(\.id) == ["m3", "m4", "m5"])
        #expect(recent.map(\.sequence) == [3, 4, 5])
    }

    @Test("olderMessages returns one ordered page and whether more history remains")
    func olderMessagesReturnsOrderedPageAndBoundary() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        for index in 0 ..< 6 {
            try repository.appendMessage(
                threadID: thread.id,
                role: .user,
                content: "m\(index)",
                targetLanguageCode: "en",
                id: "m\(index)"
            )
        }

        let first = try repository.messagePage(threadID: thread.id, limit: 2)
        #expect(first.messages.map(\.sequence) == [4, 5])
        #expect(first.hasEarlierMessages)
        // Appending a new message must not shift the previous page boundary.
        try repository.appendMessage(threadID: thread.id, role: .user, content: "new", targetLanguageCode: "en")
        let middle = try repository.messagePage(threadID: thread.id, beforeSequence: 4, limit: 2)
        let last = try repository.messagePage(threadID: thread.id, beforeSequence: 2, limit: 2)
        #expect(middle.messages.map(\.sequence) == [2, 3])
        #expect(middle.hasEarlierMessages)
        #expect(last.messages.map(\.sequence) == [0, 1])
        #expect(!last.hasEarlierMessages)
        let empty = try repository.messagePage(threadID: thread.id, beforeSequence: 0, limit: 2)
        #expect(empty.messages.isEmpty && !empty.hasEarlierMessages)
        #expect(try repository.messagePage(threadID: thread.id, limit: 0).messages.isEmpty)
        #expect(try repository.messagePage(threadID: thread.id, limit: .max).messages.count == 7)
    }

    @Test("A long transcript reads a bounded tail and keeps other threads out")
    func longTranscript() throws {
        let (database, _) = try makeDatabase()
        let repository = GRDBCompanionRepository(writer: database.writer)
        try database.writer.write { db in
            try seedSpace(db)
            try seedSpace(db, id: "s2")
        }
        _ = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        _ = try repository.loadOrCreateThread(spaceID: "s2", id: "t2")
        try repository.appendMessage(threadID: "t2", role: .user, content: "other", targetLanguageCode: "en")
        try database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(0) UNION ALL SELECT n+1 FROM series WHERE n < 9999)
            INSERT INTO companion_messages
            (id, thread_id, sequence, role, content, target_language_code,
             sync_policy, backup_policy, export_policy, created_at)
            SELECT 'm' || n, 't1', n, 'user', 'message ' || n, 'en', 'localOnly',
                   'includedInSystemBackup', 'includedByDefault', 0 FROM series
            """)
        }
        let page = try repository.messagePage(threadID: "t1")
        #expect(page.messages.map(\.sequence) == Array(9950 ..< 10000))
        #expect(page.hasEarlierMessages)
        let other = try repository.messagePage(threadID: "t2", beforeSequence: 1)
        #expect(other.messages.map(\.content) == ["other"])
        #expect(!other.hasEarlierMessages)
        let beforeSummary = try repository.replyHistory(threadID: "t1", recentLimit: 20) { _, _ in false }
        #expect(beforeSummary.summary == nil)
        #expect(beforeSummary.messages.map(\.sequence) == Array(9980 ..< 10000))
        for watermark in [9985, 9987, 9988, 9999] {
            try repository.updateRollingSummary(threadID: "t1", text: "past", coversThroughSequence: watermark)
            let tail = try repository.replyHistory(threadID: "t1", recentLimit: 20) { count, covered in
                #expect(count == 10000)
                #expect(covered == watermark)
                return true
            }
            #expect(tail.summary?.coversThroughSequence == watermark)
            #expect(tail.messages.map(\.sequence) == Array((watermark + 1) ..< 10000))
            #expect(tail.messages.dropLast(12).map(\.sequence) == Array((watermark + 1) ..< max(9988, watermark + 1)))
        }
        let otherHistory = try repository.replyHistory(threadID: "t2", recentLimit: 20) { _, _ in true }
        #expect(otherHistory.summary == nil)
        #expect(otherHistory.messages.map(\.content) == ["other"])
        try repository.updateRollingSummary(threadID: "t1", text: "past", coversThroughSequence: 9985)
        guard ProcessInfo.processInfo.environment["LANGOTRACE_CHAT_BENCHMARK"] == "1" else { return }
        let clock = ContinuousClock()
        var full: [Duration] = []
        var paged: [Duration] = []
        var incremental: [Duration] = []
        for _ in 0 ..< 7 {
            try full.append(clock.measure { _ = try repository.messages(threadID: "t1") })
            try paged.append(clock.measure { _ = try repository.messagePage(threadID: "t1") })
            try incremental.append(clock.measure {
                _ = try repository.replyHistory(threadID: "t1", recentLimit: 20) { _, _ in true }
            })
        }
        print("benchmark: incremental summary read with 14 uncovered rows=\(incremental.sorted()[3])")
        print("benchmark: 10000 messages, median full=\(full.sorted()[3]), page=\(paged.sorted()[3])")
    }

    @Test("deleteMessageCascadesSubsequent — removes the target and everything after it")
    func deleteMessageCascadesSubsequent() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        for index in 0 ..< 4 {
            try repository.appendMessage(threadID: thread.id, role: .user, content: "m\(index)", targetLanguageCode: "en", id: "m\(index)")
        }
        try repository.deleteMessageAndSubsequent(messageID: "m1")
        let messages = try repository.messages(threadID: thread.id)
        #expect(messages.map(\.id) == ["m0"])
    }

    @Test("clearThreadRemovesAllMessages — keeps the thread, drops messages")
    func clearThreadRemovesAllMessages() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        try repository.appendMessage(threadID: thread.id, role: .user, content: "a", targetLanguageCode: "en", id: "m0")
        try repository.clearThread(threadID: thread.id)
        #expect(try repository.messages(threadID: thread.id).isEmpty)
        // Thread survives.
        let reloaded = try repository.loadOrCreateThread(spaceID: "s1", id: "t-other")
        #expect(reloaded.id == "t1")
    }

    // MARK: - Cascade / weak link

    @Test("deletingSpaceCascadesCompanionThreadAndMessages")
    func deletingSpaceCascadesCompanionThreadAndMessages() throws {
        let (database, queue) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let thread = try repository.loadOrCreateThread(spaceID: "s1", id: "t1")
        try repository.appendMessage(threadID: thread.id, role: .user, content: "a", targetLanguageCode: "en", id: "m0")
        try database.writer.write { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "DELETE FROM language_spaces WHERE id = 's1'")
        }
        try queue.read { db in
            let threads = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM companion_threads") ?? -1
            let messages = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM companion_messages") ?? -1
            #expect(threads == 0)
            #expect(messages == 0)
        }
    }

    @Test("source_entry_id is a weak link — deleting the entry nulls it, thread survives")
    func sourceEntryIsWeakLink() throws {
        let (database, queue) = try makeDatabase()
        try database.writer.write {
            try seedSpace($0)
            try seedEntry($0)
        }
        let repository = GRDBCompanionRepository(writer: database.writer)
        _ = try repository.loadOrCreateThread(spaceID: "s1", sourceEntryID: "e1", id: "t1")
        try database.writer.write { db in
            try db.execute(sql: "PRAGMA foreign_keys = ON")
            try db.execute(sql: "DELETE FROM entries WHERE id = 'e1'")
        }
        try queue.read { db in
            let threadCount = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM companion_threads WHERE id = 't1'") ?? -1
            let origin = try String.fetchOne(db, sql: "SELECT source_entry_id FROM companion_threads WHERE id = 't1'")
            #expect(threadCount == 1)
            #expect(origin == nil)
        }
    }

    // MARK: - Persona

    @Test("loadPersona returns the recommended default when none is stored")
    func loadPersonaDefault() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        #expect(try repository.loadPersona(spaceID: "s1") == .default)
    }

    @Test("savePersona round-trips through upsert")
    func savePersonaRoundTrips() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        let persona = CompanionPersona(tone: .humorous, formality: .formal, correction: .warmRecast)
        try repository.savePersona(persona, spaceID: "s1")
        #expect(try repository.loadPersona(spaceID: "s1") == persona)
        // Upsert again to a new value.
        try repository.savePersona(.default, spaceID: "s1")
        #expect(try repository.loadPersona(spaceID: "s1") == .default)
    }

    @Test("Gentle-recast read-modify-write preserves tone / formality (S3a)")
    func gentleRecastReadModifyWritePreservesTone() throws {
        let (database, _) = try makeDatabase()
        try database.writer.write { try seedSpace($0) }
        let repository = GRDBCompanionRepository(writer: database.writer)
        // The user has a non-default persona (humorous / formal).
        try repository.savePersona(
            CompanionPersona(tone: .humorous, formality: .formal, correction: .ifNeeded), spaceID: "s1"
        )
        // Mirror the App's setGentleRecast read-modify-write: load, change ONLY the
        // correction, save. Because savePersona is a full-field upsert, skipping the
        // read would clobber tone / formality.
        let current = try repository.loadPersona(spaceID: "s1")
        try repository.savePersona(
            CompanionPersona(tone: current.tone, formality: current.formality, correction: .warmRecast),
            spaceID: "s1"
        )
        let updated = try repository.loadPersona(spaceID: "s1")
        #expect(updated.correction == .warmRecast)
        #expect(updated.tone == .humorous) // preserved
        #expect(updated.formality == .formal) // preserved
    }
}
