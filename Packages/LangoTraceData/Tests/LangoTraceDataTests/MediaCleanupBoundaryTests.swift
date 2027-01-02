import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

struct MediaCleanupBoundaryTests {
    @Test("Malformed media IDs cannot touch a valid prefix or partially delete a batch")
    func malformedIDs() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database)
        let first = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput())
        let nextKey = MediaArtifactTestFixtures.key(sentenceTextHash: "another")
        let second = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput(key: nextKey))
        let now = Date(timeIntervalSince1970: 600)
        let bad = second.id + "\0suffix"
        await #expect(throws: StorageTextError.embeddedNUL) { try await media.markAccessed(artifactID: bad, at: now) }
        await #expect(throws: StorageTextError.embeddedNUL) {
            try await media.invalidateArtifact(artifactID: bad, at: now)
        }
        await #expect(throws: StorageTextError.embeddedNUL) {
            try await media.deleteArtifactMetadata(artifactIDs: [first.id, bad])
        }
        let intact = try await database.writer.read { db in
            try Int.fetchOne(db, sql: """
            SELECT count(*) FROM media_artifacts WHERE invalidated_at IS NULL AND last_accessed_at = 400
            """)
        }
        #expect(intact == 2)
    }

    @Test("Malformed filters must fail before resolving cleanup or invalidation candidates")
    func malformedScope() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database)
        let owner = MediaArtifactOwner.readingDocumentSentence(documentID: "doc", sentenceID: "sentence")
        let input = MediaArtifactTestFixtures.commitInput(owner: owner)
        _ = try await media.commitTTSAudioArtifact(input)
        let now = Date(timeIntervalSince1970: 600)
        let scopes: [MediaArtifactInvalidationRequest] = [
            .init(languageSpaceID: "space-1\0bad", invalidatedAt: now),
            .init(owner: .readingDocumentSentence(documentID: "doc\0bad", sentenceID: "sentence"), invalidatedAt: now),
            .init(owner: .readingDocumentSentence(documentID: "doc", sentenceID: "sentence\0bad"), invalidatedAt: now),
            .init(providerProfileID: "profile-1\0bad", invalidatedAt: now),
            .init(ttsEndpointID: "endpoint-tts\0bad", invalidatedAt: now),
            .init(configurationFingerprint: "fingerprint-1\0bad", invalidatedAt: now),
        ]
        for scope in scopes {
            await #expect(throws: StorageTextError.embeddedNUL) { try await media.invalidateArtifacts(scope) }
            if scope.languageSpaceID != nil || scope.owner != nil {
                let cleanup = MediaArtifactCleanupRequest(
                    languageSpaceID: scope.languageSpaceID, owner: scope.owner, now: now, targetMaximumBytes: 0
                )
                await #expect(throws: StorageTextError.embeddedNUL) { try await media.artifactsForCleanup(cleanup) }
            }
        }
        guard case .hit = try await media.ttsAudioArtifactMetadata(for: input.key) else {
            Issue.record("A valid prefix was invalidated")
            return
        }
    }
}

extension MediaCleanupBoundaryTests {
    @Test("Excluding invalidated rows also applies to capacity cleanup")
    func excludeInvalidated() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database)
        let artifact = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput())
        let now = Date(timeIntervalSince1970: 700)
        try await media.invalidateArtifact(artifactID: artifact.id, at: now)
        let excluded = MediaArtifactCleanupRequest(includeInvalidated: false, now: now, targetMaximumBytes: 0)
        #expect(try await media.artifactsForCleanup(excluded).isEmpty)
        let included = MediaArtifactCleanupRequest(now: now, targetMaximumBytes: 0)
        #expect(try await media.artifactsForCleanup(included).map(\.id) == [artifact.id])
    }

    @Test("Orphaned TTS metadata still qualifies for ordinary cleanup")
    func ttsOrphan() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database)
        let artifact = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput())
        try await database.writer.write { db in try db.execute(sql: "DELETE FROM tts_audio_artifacts") }
        let request = MediaArtifactCleanupRequest(now: Date())
        #expect(try await media.artifactsForCleanup(request).map(\.id) == [artifact.id])
    }
}

extension MediaCleanupBoundaryTests {
    @Test("A malformed last ID prevents the first batch from committing, and a valid retry spans batches")
    func multipleBatches() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database)
        let protected = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput())
        let ids = (1 ... 1002).map { "cached-\($0)" }
        try await database.writer.write { db in
            try db.execute(sql: """
            WITH RECURSIVE series(n) AS (VALUES(1) UNION ALL SELECT n + 1 FROM series WHERE n < 1002)
            INSERT INTO media_artifacts (
                id, language_space_id, owner_type, owner_id, artifact_type, derivation_kind, derivation_key_hash,
                relative_file_path, mime_type, byte_size, content_hash, created_at, last_accessed_at,
                backup_policy, file_state, sync_policy, export_policy
            )
            SELECT 'cached-' || n, 'space-1', 'entry', 'entry-1', 'ttsSentenceAudio', 'ttsAudio', 'key-' || n,
                   'ttsSentenceAudio/en/' || n || '.mp3', 'audio/mpeg', 5, 'hash', 1, 1,
                   'excludedFromSystemBackup', 'ready', 'localOnly', 'excludedByDefault'
            FROM series
            """)
        }
        await #expect(throws: StorageTextError.embeddedNUL) {
            try await media.deleteArtifactMetadata(artifactIDs: ids + [protected.id + "\0tail"])
        }
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: database) == 1003)
        try await media.deleteArtifactMetadata(artifactIDs: ids)
        #expect(try await MediaArtifactTestFixtures.mediaArtifactCount(in: database) == 1)
        #expect(try await media.artifactsForCleanup(.init(now: Date())).isEmpty)
    }

    @Test("Capacity cleanup counts byte-distinct IDs independently and keeps only the newest fitting suffix")
    func distinctIDs() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database, idGenerator: { "é" })
        let sibling = GRDBMediaArtifactRepository(database: database, idGenerator: { "e\u{301}" })
        let first = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput())
        let key = MediaArtifactTestFixtures.key(sentenceTextHash: "next")
        let other = try await sibling.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput(key: key))
        let now = Date(timeIntervalSince1970: 800)
        try await media.invalidateArtifact(artifactID: first.id, at: now)
        let request = MediaArtifactCleanupRequest(now: now, targetMaximumBytes: 0)
        let candidates = try await media.artifactsForCleanup(request)
        #expect(candidates.map { Array($0.id.utf8) } == [Array(first.id.utf8), Array(other.id.utf8)])
    }
}

extension MediaCleanupBoundaryTests {
    @Test("A huge newest artifact cannot overflow the budget or allow older items to jump the queue")
    func hugeItem() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let media = GRDBMediaArtifactRepository(database: database)
        let first = try await media.commitTTSAudioArtifact(MediaArtifactTestFixtures.commitInput())
        let key = MediaArtifactTestFixtures.key(sentenceTextHash: "latest")
        var next = MediaArtifactTestFixtures.commitInput(key: key)
        next.stagedFile.byteSize = Int64.max
        next.createdAt = Date(timeIntervalSince1970: 500)
        let latest = try await media.commitTTSAudioArtifact(next)
        let request = MediaArtifactCleanupRequest(now: Date(), targetMaximumBytes: Int64.max - 1)
        #expect(try await media.artifactsForCleanup(request).map(\.id) == [first.id, latest.id])
    }
}
