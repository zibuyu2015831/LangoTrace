import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

struct RecordingCommitTests {
    private struct Fixture {
        let db: AppDatabase
        let media: GRDBMediaArtifactRepository
        let practice: GRDBPracticeRepository
        let input = MediaArtifactTestFixtures.practiceRecordingCommitInput()

        init() async throws {
            let database = try AppDatabase.inMemory()
            try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
            try await MediaArtifactTestFixtures.seedPracticeSession(in: database)
            db = database
            media = GRDBMediaArtifactRepository(database: database)
            practice = GRDBPracticeRepository(database: database)
        }

        func states() async throws -> [String] {
            try await db.writer.read { db in
                try String.fetchAll(db, sql: """
                SELECT file_state FROM media_artifacts UNION ALL SELECT status FROM practice_recordings
                """)
            }
        }
    }

    @Test("Recording and file readiness appear together, or neither does", arguments: ["ABORT, 'failed'", "IGNORE"])
    func publicationFailure(action: String) async throws {
        let fixture = try await Fixture()
        let input = fixture.input
        let media = fixture.media
        let artifact = try await media.reservePracticeRecordingArtifact(input).artifact
        try await fixture.db.writer.write { db in
            try db.execute(sql: """
            CREATE TRIGGER fail_publication BEFORE UPDATE OF status ON practice_recordings
            WHEN NEW.status = 'ready' BEGIN SELECT RAISE(\(action)); END
            """)
        }
        await #expect(throws: (any Error).self) { try await media.commitPracticeRecordingArtifact(input) }
        #expect(try await fixture.states() == ["pending", "pending"])
        #expect(try await media.practiceRecordingArtifactMetadata(for: input.key) == .miss)
        try await fixture.db.writer.write { db in try db.execute(sql: "DROP TRIGGER fail_publication") }
        let retry = try await media.commitPracticeRecordingArtifact(input)
        #expect(retry.id == artifact.id)
        #expect(try await fixture.states() == ["ready", "ready"])
        #expect(try await fixture.practice.session(id: input.sessionID)?.latestReadyRecordingID == input.recordingID)
    }

    @Test("Finalization uses the reserved identity, keeps its first ready timestamp and checks the active session")
    func markReady() async throws {
        let fixture = try await Fixture()
        let id = try await fixture.media.reservePracticeRecordingArtifact(fixture.input).artifact.id
        let date = Date(timeIntervalSince1970: 700)
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE practice_sessions SET soft_deleted_at = 1")
        }
        await #expect(throws: MediaArtifactRepositoryError.fileReadyUpdateFailed) {
            try await fixture.media.markArtifactFileReady(artifactID: id, at: date)
        }
        #expect(try await fixture.states() == ["pending", "pending"])
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE practice_sessions SET soft_deleted_at = NULL")
        }
        await #expect(throws: MediaArtifactRepositoryError.fileReadyUpdateFailed) {
            try await fixture.media.markArtifactFileReady(artifactID: id + "\0suffix", at: date)
        }
        try await fixture.media.markArtifactFileReady(artifactID: id, at: date)
        #expect(try await fixture.states() == ["ready", "ready"])
        try await fixture.media.markArtifactFileReady(artifactID: id, at: date.addingTimeInterval(20))
        let ready = try await fixture.db.writer.read { db in
            try Double.fetchOne(db, sql: "SELECT ready_at FROM practice_recordings")
        }
        #expect(ready == 700)
    }

    @Test("Mismatched recording ownership or truncated text cannot reserve any rows")
    func identity() async throws {
        let fixture = try await Fixture()
        try await fixture.db.writer.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces (
                id, native_language_code, target_language_code, level,
                display_name, display_name_normalized, created_at, updated_at
            ) VALUES ('other-space', 'zh-Hans', 'en', 'b1', 'Other', 'other', 1, 1)
            """)
        }
        let mutations: [(inout PracticeRecordingArtifactCommitInput) -> Void] = [
            { $0.languageSpaceID = "other-space" },
            { $0.key.sessionID = "wrong" }, { $0.key.recordingID = "other" },
            { $0.key.attemptNumber = 2 }, { $0.key.targetTextHash = "different" },
            { $0.key.targetLanguageCode = "ja" }, { $0.mimeType += "\0suffix" },
            { $0.languageSpaceID += "\0suffix" }, { $0.stagedFile.contentHash += "\0suffix" },
            {
                $0.recordingID += "\0x"
                $0.key.recordingID = $0.recordingID
            },
        ]
        for mutate in mutations {
            var input = fixture.input
            mutate(&input)
            await #expect(throws: MediaArtifactRepositoryError.commitFailed) {
                try await fixture.media.reservePracticeRecordingArtifact(input)
            }
        }
        #expect(try await fixture.states().isEmpty)
    }

    @Test("Old split readiness never produces a recording hit")
    func splitState() async throws {
        let fixture = try await Fixture()
        _ = try await fixture.media.reservePracticeRecordingArtifact(fixture.input)
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE media_artifacts SET file_state = 'ready'")
        }
        #expect(try await fixture.media.practiceRecordingArtifactMetadata(for: fixture.input.key) == .miss)
    }
}

extension RecordingCommitTests {
    @Test("The latest ready recording must also have a ready, active file")
    func fileState() async throws {
        let fixture = try await Fixture()
        let artifact = try await fixture.media.commitPracticeRecordingArtifact(fixture.input)
        let practice = fixture.practice
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE media_artifacts SET file_state = 'pending'")
        }
        #expect(try await practice.session(id: "session-1")?.latestReadyRecordingID == nil)
        try await fixture.media.markArtifactFileReady(artifactID: artifact.id, at: Date())
        _ = try await practice.completeSession(id: "session-1", recordingID: "recording-1")
        try await fixture.media.invalidateArtifact(artifactID: artifact.id, at: Date())
        let completed = try await practice.session(id: "session-1")
        #expect(completed?.status == .completed)
        #expect(completed?.completedRecordingID == "recording-1")
        #expect(completed?.latestReadyRecordingID == nil)
    }
}

extension RecordingCommitTests {
    @Test("A changed target cannot be published after reservation")
    func targetChanged() async throws {
        let fixture = try await Fixture()
        let artifact = try await fixture.media.reservePracticeRecordingArtifact(fixture.input).artifact
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE practice_sessions SET target_text_hash = 'changed'")
        }
        await #expect(throws: MediaArtifactRepositoryError.fileReadyUpdateFailed) {
            try await fixture.media.markArtifactFileReady(artifactID: artifact.id, at: Date())
        }
        #expect(try await fixture.states() == ["pending", "pending"])
    }

    @Test("A recording with an unrelated media owner cannot play or complete practice")
    func unrelatedOwner() async throws {
        let fixture = try await Fixture()
        let input = fixture.input
        _ = try await fixture.media.commitPracticeRecordingArtifact(input)
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE media_artifacts SET owner_id = 'other'")
        }
        #expect(try await fixture.media.practiceRecordingArtifactMetadata(for: input.key) == .miss)
        let practice = fixture.practice
        #expect(try await practice.session(id: input.sessionID)?.latestReadyRecordingID == nil)
        let resolved = try await practice.readyRecordingArtifact(
            sessionID: input.sessionID, recordingID: input.recordingID
        )
        #expect(resolved == nil)
        await #expect(throws: PracticeRepositoryError.recordingNotReady) {
            try await practice.completeSession(id: input.sessionID, recordingID: input.recordingID)
        }
    }
}

extension RecordingCommitTests {
    @Test("Attempt numbers skip hidden reservations and gaps, and reject malformed session IDs")
    func nextAttempt() async throws {
        let fixture = try await Fixture()
        let practice = fixture.practice
        let sessionID = fixture.input.sessionID
        #expect(try await practice.nextRecordingAttemptNumber(sessionID: sessionID) == 1)
        var input = fixture.input
        input.attemptNumber = 7
        input.key.attemptNumber = 7
        _ = try await fixture.media.reservePracticeRecordingArtifact(input)
        #expect(try await practice.nextRecordingAttemptNumber(sessionID: sessionID) == 8)
        for invalid in ["missing", sessionID + "\0suffix"] {
            await #expect(throws: PracticeRepositoryError.sessionNotFound) {
                try await practice.nextRecordingAttemptNumber(sessionID: invalid)
            }
        }
    }
}
