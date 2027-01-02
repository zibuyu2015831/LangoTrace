import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

struct PracticeRecordingRecoveryTests {
    private struct Pending {
        let id: String
        let path: String
        let artifact: MediaArtifact
    }

    private final class Fixture: Sendable {
        let db: AppDatabase
        let files: LocalMediaArtifactFileStore
        let media: GRDBMediaArtifactRepository
        let snapshot: PracticeSentenceSnapshot
        let root: URL

        init(persistent: Bool = false) async throws {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("logs/recording-recovery-\(UUID().uuidString)", isDirectory: true)
            self.root = root
            files = try LocalMediaArtifactFileStore(rootDirectory: root.appendingPathComponent("MediaArtifacts"))
            let database = try persistent
                ? AppDatabase.persistent(at: root.appendingPathComponent("practice.sqlite"))
                : AppDatabase.inMemory()
            db = database
            media = GRDBMediaArtifactRepository(database: database)
            try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
            try await MediaArtifactTestFixtures.seedPracticeSession(in: database)
            let session = try await GRDBPracticeRepository(database: database).session(id: "session-1")
            snapshot = try #require(session?.snapshot)
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func reserve(attempt: Int = 1, moved: Bool = false) async throws -> Pending {
            let id = UUID().uuidString
            let path = "staging/\(id).m4a"
            let url = try files.absoluteURLForInternalUse(relativePath: path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let bytes = Data("audio".utf8)
            try bytes.write(to: url)
            let input = MediaArtifactTestFixtures.practiceRecordingCommitInput(
                key: MediaArtifactTestFixtures.practiceRecordingKey(recordingID: id, attemptNumber: attempt),
                stagedFile: .init(relativeStagingPath: path, byteSize: 5, contentHash: StableHashing.sha256Hex(bytes))
            )
            let artifact = try await media.reservePracticeRecordingArtifact(input).artifact
            if moved { try files.moveStagedFile(input.stagedFile, to: artifact.relativeFilePath) }
            return Pending(id: id, path: path, artifact: artifact)
        }

        func reopen(
            before: Double = 500, limit: Int64 = 100, database: AppDatabase? = nil
        ) async throws -> PracticeSession {
            let repo = GRDBPracticeRepository(
                database: database ?? db,
                recordingRecovery: PracticeRecordingRecovery(
                    fileStore: files, before: Date(timeIntervalSince1970: before), maxByteSize: limit
                )
            )
            return try await repo.createOrRestoreSession(languageSpaceID: "space-1", snapshot: snapshot)
        }
    }

    @Test("Opening the same sentence restores the exact recording on either side of move", arguments: [true, false])
    func interruptedMove(moved: Bool) async throws {
        let fixture = try await Fixture()
        let pending = try await fixture.reserve(moved: moved)
        let (id, staging) = (pending.id, pending.path)
        let artifact = pending.artifact
        let restored = try await fixture.reopen()
        #expect(restored.latestReadyRecordingID == id)
        #expect(restored.status == .inProgress)
        #expect(restored.completedRecordingID == nil)
        #expect(try fixture.files.fileInfo(relativePath: staging) == nil)
        let info = try fixture.files.fileInfo(relativePath: artifact.relativeFilePath)
        #expect(info?.contentHash == artifact.contentHash)
        #expect(try await fixture.reopen().readyRecordings.map(\.id) == [id])
    }

    @Test("Old split publication can recover without changing an existing completion")
    func oldSplit() async throws {
        let fixture = try await Fixture()
        let original = try await fixture.reserve(moved: true)
        let first = original.id
        try await fixture.media.markArtifactFileReady(artifactID: original.artifact.id, at: Date())
        let practice = GRDBPracticeRepository(database: fixture.db)
        let completed = try await practice.completeSession(id: "session-1", recordingID: first)
        let second = try await fixture.reserve(attempt: 2, moved: true).id
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE media_artifacts SET file_state = 'ready'")
        }
        let reopened = try await fixture.reopen()
        #expect(reopened.readyRecordings.map(\.id) == [first, second])
        #expect(reopened.completedRecordingID == first)
        #expect(reopened.completedAt == completed.completedAt)
    }

    @Test("Untrusted or incomplete bytes never replace a file or make the session unusable")
    func damaged() async throws {
        let fixture = try await Fixture()
        let pending = try await fixture.reserve()
        let (staging, artifact) = (pending.path, pending.artifact)
        let conflicting = try fixture.files.writeStagingFile(Data("wrong".utf8), operationID: "other")
        try fixture.files.moveStagedFile(conflicting, to: artifact.relativeFilePath)
        let second = try await fixture.reserve(attempt: 2, moved: true).id
        #expect(try await fixture.reopen().readyRecordings.map(\.id) == [second])
        let saved = try fixture.files.fileInfo(relativePath: artifact.relativeFilePath)
        #expect(saved?.contentHash == conflicting.contentHash)
        #expect(try fixture.files.fileInfo(relativePath: staging)?.contentHash == artifact.contentHash)
    }

    @Test("Do not recover a current writer, oversized recording or invalidated reservation")
    func exclusions() async throws {
        let fixture = try await Fixture()
        let pending = try await fixture.reserve()
        let (staging, artifact) = (pending.path, pending.artifact)
        #expect(try await fixture.reopen(before: 400).readyRecordings.isEmpty)
        #expect(try await fixture.reopen(limit: 4).readyRecordings.isEmpty)
        try await fixture.media.invalidateArtifact(artifactID: artifact.id, at: Date())
        #expect(try await fixture.reopen().readyRecordings.isEmpty)
        #expect(try fixture.files.fileInfo(relativePath: staging) != nil)
    }

    @Test("Failure after moving a file preserves it for the next reopen")
    func retryAfterFailedUpdate() async throws {
        let fixture = try await Fixture()
        let pending = try await fixture.reserve()
        let (id, artifact) = (pending.id, pending.artifact)
        try await fixture.db.writer.write { db in
            try db.execute(sql: """
            CREATE TRIGGER reject_ready BEFORE UPDATE OF status ON practice_recordings
            BEGIN SELECT RAISE(IGNORE); END
            """)
        }
        #expect(try await fixture.reopen().latestReadyRecordingID == nil)
        let info = try fixture.files.fileInfo(relativePath: artifact.relativeFilePath)
        #expect(info?.contentHash == artifact.contentHash)
        try await fixture.db.writer.write { db in try db.execute(sql: "DROP TRIGGER reject_ready") }
        #expect(try await fixture.reopen().latestReadyRecordingID == id)
    }

    @Test("Global cache cleanup retains reserved recordings but removes unrelated old staging")
    func stagingProtection() async throws {
        let fixture = try await Fixture()
        let pending = try await fixture.reserve()
        let (id, path) = (pending.id, pending.path)
        let other = try fixture.files.writeStagingFile(Data("temp".utf8), operationID: "old")
        for relativePath in [path, other.relativeStagingPath] {
            let url = try fixture.files.absoluteURLForInternalUse(relativePath: relativePath)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSince1970: 10)], ofItemAtPath: url.path
            )
        }
        let store = LocalMediaArtifactStore(
            repository: fixture.media, fileStore: fixture.files,
            audioFileValidator: FakeTTSAudioFileValidator(status: .succeeded)
        )
        let result = try await store.cleanupArtifacts(.init(now: Date()))
        #expect(result.deletedFileCount == 1)
        #expect(try fixture.files.fileByteSize(relativePath: other.relativeStagingPath) == nil)
        #expect(try await fixture.reopen().latestReadyRecordingID == id)
    }
}

extension PracticeRecordingRecoveryTests {
    @Test("Two independent WAL connections recover one reservation exactly once")
    func concurrentReopen() async throws {
        let fixture = try await Fixture(persistent: true)
        let pending = try await fixture.reserve()
        let (id, artifact) = (pending.id, pending.artifact)
        let pool = try AppDatabase.persistent(at: fixture.root.appendingPathComponent("practice.sqlite"))
        try await fixture.db.writer.write { db in
            try db.execute(sql: """
            CREATE TABLE published(id TEXT);
            CREATE TRIGGER observe_publish AFTER UPDATE OF status ON practice_recordings
            WHEN NEW.status = 'ready' BEGIN INSERT INTO published VALUES (NEW.id); END
            """)
        }
        async let first = fixture.reopen()
        async let second = fixture.reopen(database: pool)
        let results = try await [first, second]
        #expect(results.allSatisfy { $0.readyRecordings.map(\.id) == [id] })
        let hits = try await pool.reader.read { db in try String.fetchAll(db, sql: "SELECT id FROM published") }
        #expect(hits == [id])
        let info = try fixture.files.fileInfo(relativePath: artifact.relativeFilePath)
        #expect(info?.contentHash == artifact.contentHash)
    }

    @Test("A redirected parent, a redirected file, or a mismatched digest must not yield a hit",
          arguments: ["parent", "file", "digest", "size", "path", "missing"])
    func rejectAmbiguousFiles(kind: String) async throws {
        let fixture = try await Fixture()
        let reservation = try await fixture.reserve()
        let (path, artifact) = (reservation.path, reservation.artifact)
        let staging = try fixture.files.absoluteURLForInternalUse(relativePath: path)
        let destination = try fixture.files.absoluteURLForInternalUse(relativePath: artifact.relativeFilePath)
        let manager = FileManager.default
        switch kind {
        case "parent":
            let redirect = fixture.root.appendingPathComponent("other")
            try manager.createDirectory(at: redirect, withIntermediateDirectories: true)
            let folder = destination.deletingLastPathComponent()
            try manager.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.createSymbolicLink(at: folder, withDestinationURL: redirect)
        case "file":
            try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try manager.createSymbolicLink(at: destination, withDestinationURL: staging)
        case "digest":
            try await fixture.db.writer.write { db in
                try db.execute(sql: "UPDATE practice_recording_artifacts SET content_hash = 'other'")
            }
        case "size":
            try Data("shorter".utf8).write(to: staging)
        case "path":
            try await fixture.db.writer.write { db in
                try db.execute(sql: "UPDATE media_artifacts SET relative_file_path = 'staging/wrong.m4a'")
            }
        default:
            try manager.removeItem(at: staging)
        }
        #expect(try await fixture.reopen().readyRecordings.isEmpty)
        if kind != "missing" { #expect(manager.fileExists(atPath: staging.path)) }
        if kind != "file" { #expect(!manager.fileExists(atPath: destination.path)) }
    }

    @Test("A session revoked after candidate selection does not move its file")
    func revokedBeforeWrite() async throws {
        let fixture = try await Fixture()
        let reservation = try await fixture.reserve()
        let (path, artifact) = (reservation.path, reservation.artifact)
        let recovery = PracticeRecordingRecovery(fileStore: fixture.files, before: Date(), maxByteSize: 100)
        let pending = try await fixture.db.reader.read { db in
            try recovery.candidates(for: "session-1", in: db)
        }
        #expect(pending.count == 1)
        try await fixture.db.writer.write { db in
            try db.execute(sql: "UPDATE practice_sessions SET soft_deleted_at = 5")
        }
        try await recovery.recover(pending, sessionID: "session-1", writer: fixture.db.writer, now: Date())
        #expect(try fixture.files.fileInfo(relativePath: path) != nil)
        #expect(try fixture.files.fileInfo(relativePath: artifact.relativeFilePath) == nil)
    }
}

extension PracticeRecordingRecoveryTests {
    @Test("A closed on-disk database restores its recording after reopening")
    func closedDatabase() async throws {
        let fixture = try await Fixture(persistent: true)
        let pending = try await fixture.reserve(moved: true)
        try fixture.db.writer.close()
        let reopened = try AppDatabase.persistent(at: fixture.root.appendingPathComponent("practice.sqlite"))
        let session = try await fixture.reopen(database: reopened)
        #expect(session.latestReadyRecordingID == pending.id)
        let valid = try await reopened.reader.read { db in try String.fetchOne(db, sql: "PRAGMA quick_check") }
        #expect(valid == "ok")
        try reopened.writer.close()
    }
}
