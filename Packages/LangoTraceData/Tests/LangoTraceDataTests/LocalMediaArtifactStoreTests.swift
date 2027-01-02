import Foundation
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Local media artifact store facade")
struct LocalMediaArtifactStoreTests {
    @Test("Facade validates moves and commits staged TTS audio artifact")
    func facadeValidatesMovesAndCommitsStagedTTSAudioArtifact() async throws {
        let harness = try await FacadeHarness()
        let staged = try harness.fileStore.writeStagingFile(Data("audio".utf8), operationID: "op-1")
        let input = MediaArtifactTestFixtures.commitInput(stagedFile: staged)

        let artifact = try await harness.store.commitTTSAudioArtifact(input)
        let lookup = try await harness.store.ttsAudioArtifact(for: input.key)

        #expect(artifact.relativeFilePath == "ttsSentenceAudio/en/artifact-1.mp3")
        #expect(try harness.fileStore.fileInfo(relativePath: artifact.relativeFilePath)?.byteSize == 5)
        guard case let .hit(hit) = lookup else {
            Issue.record("Expected facade hit after commit")
            return
        }
        #expect(hit.id == artifact.id)
    }

    @Test("Facade deletes staging and skips metadata when validation fails")
    func facadeDeletesStagingWhenValidationFails() async throws {
        let harness = try await FacadeHarness(validatorResult: .failed(.audioDecodeFailed))
        let staged = try harness.fileStore.writeStagingFile(Data("bad".utf8), operationID: "op-1")
        let input = MediaArtifactTestFixtures.commitInput(stagedFile: staged)

        do {
            _ = try await harness.store.commitTTSAudioArtifact(input)
            Issue.record("Expected validation failure")
        } catch let error as LocalMediaArtifactStoreError {
            #expect(error == .validationFailed(.audioDecodeFailed))
        }

        #expect(try harness.fileStore.fileInfo(relativePath: staged.relativeStagingPath) == nil)
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: harness.database) == 0)
    }

    @Test("Facade invalidates stale metadata when committed file is missing")
    func facadeInvalidatesStaleMetadataWhenFileMissing() async throws {
        let harness = try await FacadeHarness()
        let staged = try harness.fileStore.writeStagingFile(Data("audio".utf8), operationID: "op-1")
        let input = MediaArtifactTestFixtures.commitInput(stagedFile: staged)
        let artifact = try await harness.store.commitTTSAudioArtifact(input)
        _ = try harness.fileStore.deleteFile(relativePath: artifact.relativeFilePath)

        let lookup = try await harness.store.ttsAudioArtifact(for: input.key)

        #expect(lookup == .invalidated(.fileMissing))
    }

    @Test("Facade commits practice recording artifact and repository session exposes it as latest ready recording")
    func facadeCommitsPracticeRecordingAndSessionExposesLatestReadyRecording() async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        let practiceRepository = GRDBPracticeRepository(database: harness.database)
        let staged = try harness.fileStore.writeStagingFile(Data("recording".utf8), operationID: "recording-1")
        let input = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: staged)

        let artifact = try await harness.store.commitPracticeRecordingArtifact(input)
        let session = try await practiceRepository.session(id: input.sessionID)
        let resolved = try await practiceRepository.readyRecordingArtifact(
            sessionID: input.sessionID,
            recordingID: input.recordingID
        )

        #expect(try harness.fileStore.fileInfo(relativePath: staged.relativeStagingPath) == nil)
        #expect(try harness.fileStore.fileInfo(relativePath: artifact.relativeFilePath)?.byteSize == 9)
        #expect(session?.latestReadyRecordingID == input.recordingID)
        #expect(resolved?.id == artifact.id)
    }

    @Test("Facade rolls back practice recording reservation without foreign key errors when staging is missing")
    func facadeRollsBackPracticeRecordingReservationWhenStagingIsMissing() async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        let input = MediaArtifactTestFixtures.practiceRecordingCommitInput(
            stagedFile: MediaArtifactStagedFileReference(
                relativeStagingPath: "staging/never-written.tmp",
                byteSize: 512,
                contentHash: "practice-content-hash"
            )
        )

        await #expect(throws: LocalMediaArtifactFileStoreError.missingStagedFile) {
            _ = try await harness.store.commitPracticeRecordingArtifact(input)
        }

        let recordingCount = try await harness.database.databaseQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM practice_recordings") ?? -1
        }
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: harness.database) == 0)
        #expect(recordingCount == 0)
    }

    @Test("Facade invalidates metadata when committed file size no longer matches")
    func facadeInvalidatesMetadataWhenCommittedFileSizeNoLongerMatches() async throws {
        let harness = try await FacadeHarness()
        let staged = try harness.fileStore.writeStagingFile(Data("audio".utf8), operationID: "op-1")
        let input = MediaArtifactTestFixtures.commitInput(stagedFile: staged)
        let artifact = try await harness.store.commitTTSAudioArtifact(input)
        let replacement = try harness.fileStore.writeStagingFile(Data("longer audio".utf8), operationID: "op-2")
        try harness.fileStore.moveStagedFile(replacement, to: artifact.relativeFilePath)

        let lookup = try await harness.store.ttsAudioArtifact(for: input.key)

        #expect(lookup == .invalidated(.contentMismatch))
    }

    @Test("Facade invalidates only the stale artifact when sibling files remain valid")
    func facadeInvalidatesOnlyStaleArtifactWhenSiblingFilesRemainValid() async throws {
        let harness = try await FacadeHarness()
        let firstStaged = try harness.fileStore.writeStagingFile(Data("first".utf8), operationID: "op-1")
        let firstInput = MediaArtifactTestFixtures.commitInput(
            key: MediaArtifactTestFixtures.key(sentenceTextHash: "sentence-hash-1"),
            stagedFile: firstStaged
        )
        let secondStaged = try harness.fileStore.writeStagingFile(Data("second".utf8), operationID: "op-2")
        let secondInput = MediaArtifactTestFixtures.commitInput(
            key: MediaArtifactTestFixtures.key(sentenceTextHash: "sentence-hash-2"),
            stagedFile: secondStaged
        )
        let first = try await harness.store.commitTTSAudioArtifact(firstInput)
        let second = try await harness.store.commitTTSAudioArtifact(secondInput)
        _ = try harness.fileStore.deleteFile(relativePath: first.relativeFilePath)

        let firstLookup = try await harness.store.ttsAudioArtifact(for: firstInput.key)
        let secondLookup = try await harness.store.ttsAudioArtifact(for: secondInput.key)

        #expect(firstLookup == .invalidated(.fileMissing))
        guard case let .hit(sibling) = secondLookup else {
            Issue.record("Expected sibling artifact to remain valid")
            return
        }
        #expect(sibling.id == second.id)
    }

    @Test("Facade cleanup removes files and metadata")
    func facadeCleanupRemovesFilesAndMetadata() async throws {
        let harness = try await FacadeHarness()
        let staged = try harness.fileStore.writeStagingFile(Data("audio".utf8), operationID: "op-1")
        let input = MediaArtifactTestFixtures.commitInput(stagedFile: staged)
        _ = try await harness.store.commitTTSAudioArtifact(input)
        try await harness.repository.invalidateArtifacts(
            MediaArtifactInvalidationRequest(
                languageSpaceID: "space-1",
                artifactType: .ttsSentenceAudio,
                invalidatedAt: Date(timeIntervalSince1970: 600)
            )
        )

        let result = try await harness.store.cleanupArtifacts(
            MediaArtifactCleanupRequest(
                languageSpaceID: "space-1",
                artifactType: .ttsSentenceAudio,
                now: Date(timeIntervalSince1970: 700)
            )
        )

        #expect(result.deletedArtifactCount == 1)
        #expect(result.deletedFileCount == 1)
        #expect(result.reclaimedBytes == 5)
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: harness.database) == 0)
    }
}

private final class FacadeHarness: Sendable {
    let database: AppDatabase
    let repository: GRDBMediaArtifactRepository
    let fileStore: LocalMediaArtifactFileStore
    let store: LocalMediaArtifactStore

    deinit {
        try? FileManager.default.removeItem(at: fileStore.rootDirectory)
    }

    init(validatorResult: TTSAudioValidationStatus = .succeeded) async throws {
        database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let idGenerator = MediaArtifactIDGenerator()
        repository = GRDBMediaArtifactRepository(
            database: database,
            clock: { Date(timeIntervalSince1970: 500) },
            idGenerator: idGenerator.next
        )
        fileStore = try LocalMediaArtifactFileStore(rootDirectory: temporaryRoot())
        store = LocalMediaArtifactStore(
            repository: repository,
            fileStore: fileStore,
            audioFileValidator: FakeTTSAudioFileValidator(status: validatorResult)
        )
    }
}

private func temporaryRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("logs", isDirectory: true)
        .appendingPathComponent("recording-\(UUID().uuidString)", isDirectory: true)
}

struct FakeTTSAudioFileValidator: TTSAudioFileValidating {
    var status: TTSAudioValidationStatus

    func validateTTSAudioFile(_ input: TTSAudioFileValidationInput) async -> TTSAudioFileValidationResult {
        switch status {
        case .succeeded:
            TTSAudioFileValidationResult(
                status: .succeeded,
                metadata: TTSAudioMetadata(
                    format: input.declaredFormat,
                    byteCount: Int(input.stagedFile.byteSize),
                    durationSeconds: 1.5,
                    sampleRate: nil
                )
            )
        case let .failed(category):
            TTSAudioFileValidationResult(status: .failed(category), metadata: nil)
        }
    }
}

extension LocalMediaArtifactStoreTests {
    @Test("A competing commit cannot take a pending recording reservation or overwrite its bytes")
    func competingRecording() async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        let file = try harness.fileStore.writeStagingFile(Data("first".utf8), operationID: "one")
        let input = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: file)
        let reservation = try await harness.repository.reservePracticeRecordingArtifact(input)
        await #expect(throws: MediaArtifactRepositoryError.commitFailed) {
            try await harness.store.commitPracticeRecordingArtifact(input)
        }
        let rival = try harness.fileStore.writeStagingFile(Data("other".utf8), operationID: "two")
        let second = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: rival)
        await #expect(throws: MediaArtifactRepositoryError.commitFailed) {
            try await harness.store.commitPracticeRecordingArtifact(second)
        }
        #expect(try harness.fileStore.fileInfo(relativePath: reservation.artifact.relativeFilePath) == nil)
        #expect(try harness.fileStore.fileInfo(relativePath: file.relativeStagingPath)?.contentHash == file.contentHash)
        #expect(try await harness.repository.practiceRecordingArtifactMetadata(for: input.key) == .miss)
    }

    @Test("Replaying an identical recording commit reuses the file, but a different owner or payload is rejected")
    func duplicateRecording() async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        let file = try harness.fileStore.writeStagingFile(Data("first".utf8), operationID: "one")
        let input = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: file)
        let artifact = try await harness.store.commitPracticeRecordingArtifact(input)
        #expect(try await harness.store.commitPracticeRecordingArtifact(input).id == artifact.id)
        let rival = try harness.fileStore.writeStagingFile(Data("other".utf8), operationID: "two")
        var second = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: rival)
        await #expect(throws: MediaArtifactRepositoryError.commitFailed) {
            try await harness.store.commitPracticeRecordingArtifact(second)
        }
        second = input
        second.languageSpaceID = "different"
        await #expect(throws: MediaArtifactRepositoryError.commitFailed) {
            try await harness.store.commitPracticeRecordingArtifact(second)
        }
        let saved = try harness.fileStore.fileInfo(relativePath: artifact.relativeFilePath)
        #expect(saved?.contentHash == file.contentHash)
    }
}

extension LocalMediaArtifactStoreTests {
    @Test("A failed publish removes only the moved file and pending rows, then the same attempt can retry")
    func recordingRetry() async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        try await harness.database.writer.write { db in
            try db.execute(sql: """
            CREATE TRIGGER fail_ready BEFORE UPDATE OF status ON practice_recordings
            BEGIN SELECT RAISE(IGNORE); END
            """)
        }
        let file = try harness.fileStore.writeStagingFile(Data("first".utf8), operationID: "one")
        let input = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: file)
        await #expect(throws: MediaArtifactRepositoryError.fileReadyUpdateFailed) {
            try await harness.store.commitPracticeRecordingArtifact(input)
        }
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: harness.database) == 0)
        #expect(try harness.fileStore.fileInfo(relativePath: "shadowingRecording/en/artifact-1.m4a") == nil)
        try await harness.database.writer.write { db in try db.execute(sql: "DROP TRIGGER fail_ready") }
        let next = try harness.fileStore.writeStagingFile(Data("first".utf8), operationID: "next")
        let retry = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: next)
        let artifact = try await harness.store.commitPracticeRecordingArtifact(retry)
        var unsafe = retry
        unsafe.stagedFile.relativeStagingPath = artifact.relativeFilePath
        await #expect(throws: MediaArtifactRepositoryError.commitFailed) {
            try await harness.store.commitPracticeRecordingArtifact(unsafe)
        }
        let saved = try harness.fileStore.fileInfo(relativePath: artifact.relativeFilePath)
        #expect(saved?.contentHash == next.contentHash)
    }

    @Test("A recording cannot claim an existing destination or publish a truncated file", arguments: [true, false])
    func recordingFileMismatch(collision: Bool) async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        let file = try harness.fileStore.writeStagingFile(Data("first".utf8), operationID: "one")
        var input = MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: file)
        let path = "shadowingRecording/en/artifact-1.m4a"
        if collision {
            let other = try harness.fileStore.writeStagingFile(Data("other".utf8), operationID: "two")
            try harness.fileStore.moveStagedFile(other, to: path)
        } else {
            input.stagedFile.byteSize += 1
        }
        await #expect(throws: (any Error).self) { try await harness.store.commitPracticeRecordingArtifact(input) }
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: harness.database) == 0)
        let expected = collision ? StableHashing.sha256Hex(Data("other".utf8)) : nil
        #expect(try harness.fileStore.fileInfo(relativePath: path)?.contentHash == expected)
    }
}

extension LocalMediaArtifactStoreTests {
    @Test("Global cleanup removes stale staging files from deleted language spaces")
    func globalCleanupRemovesDeletedSpacePendingRecordingStaging() async throws {
        let harness = try await FacadeHarness()
        try await MediaArtifactTestFixtures.seedPracticeSession(in: harness.database)
        let staged = try harness.fileStore.writeStagingFile(Data("waiting".utf8), operationID: "recording-1")
        let stagedURL = try harness.fileStore.absoluteURLForInternalUse(relativePath: staged.relativeStagingPath)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(-7200)], ofItemAtPath: stagedURL.path
        )
        _ = try await harness.repository.reservePracticeRecordingArtifact(
            MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: staged)
        )
        try await harness.database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET deleted_at = 2 WHERE id = 'space-1'")
        }

        let result = try await harness.store.cleanupArtifacts(.init(now: Date()))

        #expect(result.deletedFileCount == 1)
        #expect(try harness.fileStore.fileInfo(relativePath: staged.relativeStagingPath) == nil)
    }

    @Test("Scoped cleanup never sweeps staging files with unknown ownership")
    func scopedCleanupPreservesStaging() async throws {
        let harness = try await FacadeHarness()
        let staged = try harness.fileStore.writeStagingFile(Data("waiting".utf8), operationID: "stale")
        let url = try harness.fileStore.absoluteURLForInternalUse(relativePath: staged.relativeStagingPath)
        let now = Date()
        try FileManager.default.setAttributes(
            [.modificationDate: now.addingTimeInterval(-7200)], ofItemAtPath: url.path
        )
        let scoped: [MediaArtifactCleanupRequest] = [
            .init(languageSpaceID: "space-1\0bad", now: now),
            .init(languageSpaceID: "space-1", now: now),
            .init(owner: .entry(id: "entry-1"), now: now),
            .init(artifactType: .ttsSentenceAudio, now: now),
        ]
        for request in scoped {
            if request.languageSpaceID?.contains("\0") == true {
                await #expect(throws: StorageTextError.embeddedNUL) {
                    try await harness.store.cleanupArtifacts(request)
                }
            } else {
                let result = try await harness.store.cleanupArtifacts(request)
                #expect(result.deletedFileCount == 0)
            }
            let remaining = try harness.fileStore.fileInfo(relativePath: staged.relativeStagingPath)
            #expect(remaining?.contentHash == staged.contentHash)
        }
        let result = try await harness.store.cleanupArtifacts(.init(now: now))
        #expect(result.deletedFileCount == 1)
    }
}
