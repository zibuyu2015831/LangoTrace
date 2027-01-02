import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Media artifact attachment exporter")
struct MediaArtifactAttachmentExporterTests {
    @Test("Exports active original photos and practice recordings only")
    func exportsOnlyEligibleAttachments() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        try await MediaArtifactTestFixtures.seedPracticeSession(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let repository = GRDBMediaArtifactRepository(database: database, idGenerator: MediaArtifactIDGenerator().next)

        try addManagedFile(
            data: Data("photo".utf8), relativePath: "entryPhotoOriginal/space-1/photo-original.jpg",
            fileStore: fileStore
        )
        try await database.databaseQueue.write { db in
            try db.execute(
                sql: """
                INSERT INTO language_spaces (
                    id, native_language_code, target_language_code, level,
                    display_name, display_name_normalized, created_at, updated_at, last_opened_at, deleted_at
                ) VALUES ('space-2', 'zh-Hans', 'ja', 'b1', 'Japanese', 'japanese', 1, 1, 1, NULL)
                """
            )
            try db.execute(
                sql: """
                INSERT INTO entries (
                    id, space_id, title, body, source, scene, created_at, updated_at, deleted_at
                ) VALUES ('entry-2', 'space-2', 'Other', 'Body', 'typedText', 'other', 1, 1, NULL)
                """
            )
            try insertArtifact(
                id: "photo-original", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/photo-original.jpg",
                mimeType: "image/jpeg", byteSize: 5, contentHash: StableHashing.sha256Hex(Data("photo".utf8)), db: db
            )
            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES ('attachment-1', 'entry-1', 'space-1', 'photo-original', NULL, 'ready', 10, 10, 1, 1, 0)
                """
            )
            try insertArtifact(
                id: "other-space-photo", spaceID: "space-2", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-2/other.jpg",
                mimeType: "image/jpeg", byteSize: 5, contentHash: "other-hash", db: db
            )
            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES ('attachment-other', 'entry-2', 'space-2', 'other-space-photo', NULL, 'ready', 10, 10, 1, 1, 0)
                """
            )
            try insertArtifact(
                id: "photo-thumbnail", spaceID: "space-1", type: "entryPhotoThumbnail",
                derivationKind: "photoImage", relativePath: "entryPhotoThumbnail/space-1/photo-thumbnail.jpg",
                mimeType: "image/jpeg", byteSize: 9, contentHash: "thumbnail-hash", db: db
            )
            try insertArtifact(
                id: "tts-artifact", spaceID: "space-1", type: "ttsSentenceAudio",
                derivationKind: "ttsAudio", relativePath: "ttsSentenceAudio/en/tts-artifact.mp3",
                mimeType: "audio/mpeg", byteSize: 4, contentHash: "tts-hash", db: db
            )
        }

        let staged = try fileStore.writeStagingFile(Data("recording".utf8), operationID: "recording-1")
        let practiceStore = LocalMediaArtifactStore(
            repository: repository,
            fileStore: fileStore,
            audioFileValidator: AttachmentExportValidationStub()
        )
        _ = try await practiceStore.commitPracticeRecordingArtifact(
            MediaArtifactTestFixtures.practiceRecordingCommitInput(stagedFile: staged)
        )

        let destination = root.appendingPathComponent("export", isDirectory: true)
        let manifest = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
            .export(spaceID: "space-1", to: destination)

        #expect(manifest.files.count == 2)
        #expect(Set(manifest.files.map(\.artifactType)) == ["entryPhotoOriginal", "shadowingRecording"])
        #expect(manifest.files.allSatisfy { $0.relativePath.hasPrefix("attachments/") })
        for file in manifest.files {
            #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent(file.relativePath).path))
            #expect(file.byteSize > 0)
            #expect(file.contentHash.count == 64)
        }
        let manifestData = try Data(contentsOf: destination.appendingPathComponent("attachments-manifest.json"))
        let decoded = try JSONDecoder().decode(MediaArtifactExportManifest.self, from: manifestData)
        #expect(decoded == manifest)
    }

    @Test("Missing eligible attachment files fail without writing a manifest")
    func missingSourceFailsAtomically() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        try await database.databaseQueue.write { db in
            try insertArtifact(
                id: "a-valid-photo", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/valid.jpg",
                mimeType: "image/jpeg", byteSize: 5, contentHash: "valid-hash", db: db
            )
            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES ('valid-attachment', 'entry-1', 'space-1', 'a-valid-photo', NULL, 'ready', 10, 10, 1, 1, 0)
                """
            )
            try insertArtifact(
                id: "z-missing-photo", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/missing.jpg",
                mimeType: "image/jpeg", byteSize: 1, contentHash: "missing-hash", db: db
            )
            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES ('missing-attachment', 'entry-1', 'space-1', 'z-missing-photo', NULL, 'ready', 10, 10, 1, 1, 1)
                """
            )
        }
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        try addManagedFile(
            data: Data("valid".utf8), relativePath: "entryPhotoOriginal/space-1/valid.jpg",
            fileStore: fileStore
        )
        let destination = root.appendingPathComponent("export", isDirectory: true)

        await #expect(throws: MediaArtifactAttachmentExportError.missingSourceFile) {
            _ = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
                .export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("attachments-manifest.json").path))
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("attachments/a-valid-photo.jpg").path))
    }

    @Test("Unsafe artifact identifiers fail before creating an export path")
    func rejectsUnsafeArtifactIdentifier() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        try await database.databaseQueue.write { db in
            try insertArtifact(
                id: "unsafe/id", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/photo.jpg",
                mimeType: "image/jpeg", byteSize: 1, contentHash: "unsafe-hash", db: db
            )
            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES ('unsafe-attachment', 'entry-1', 'space-1', 'unsafe/id', NULL, 'ready', 1, 1, 1, 1, 0)
                """
            )
        }
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)

        await #expect(throws: MediaArtifactAttachmentExportError.invalidArtifactID) {
            _ = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
                .export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("attachments-manifest.json").path))
    }
}

private struct AttachmentExportValidationStub: TTSAudioFileValidating {
    func validateTTSAudioFile(_ input: TTSAudioFileValidationInput) async -> TTSAudioFileValidationResult {
        TTSAudioFileValidationResult(status: .succeeded, metadata: nil)
    }
}

private func temporaryAttachmentRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("logs", isDirectory: true)
        .appendingPathComponent("attachment-export-\(UUID().uuidString)", isDirectory: true)
}

private func addManagedFile(
    data: Data, relativePath: String, fileStore: LocalMediaArtifactFileStore
) throws {
    let staged = try fileStore.writeStagingFile(data, operationID: UUID().uuidString)
    try fileStore.moveStagedFile(staged, to: relativePath)
}

private func insertArtifact(
    id: String,
    spaceID: String,
    type: String,
    derivationKind: String,
    relativePath: String,
    mimeType: String,
    byteSize: Int64,
    contentHash: String,
    db: Database
) throws {
    try db.execute(
        sql: """
        INSERT INTO media_artifacts (
            id, language_space_id, owner_type, owner_id, owner_sub_id,
            artifact_type, derivation_kind, derivation_key_hash, relative_file_path,
            mime_type, byte_size, duration_seconds, content_hash, created_at,
            last_accessed_at, invalidated_at, delete_after, backup_policy,
            sync_policy, export_policy, file_state
        ) VALUES (?, ?, 'entry', 'entry-1', NULL, ?, ?, ?, ?, ?, ?, NULL, ?, 1, 1, NULL, NULL,
                  'excludedFromSystemBackup', 'localOnly', 'excludedByDefault', 'ready')
        """,
        arguments: [id, spaceID, type, derivationKind, "key-\(id)", relativePath, mimeType, byteSize, contentHash]
    )
}
