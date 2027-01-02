import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Media artifact attachment exporter")
struct MediaArtifactAttachmentExporterTests {
    @Test("Exports active original photos and practice recordings only")
    func exportsOnlyEligibleAttachments() async throws {
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (database, fileStore) = try await seedExport(root: root)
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
        let stagedDirectory = root.appendingPathComponent("stagedDirectory", isDirectory: true)
        let snapshot = try await MediaArtifactAttachmentPackageStager()
            .stage(spaceID: "space-1", packageDirectory: destination, to: stagedDirectory)
        let checked = try await MediaArtifactAttachmentPackageValidator()
            .validate(spaceID: "space-1", at: stagedDirectory)
        #expect(snapshot == manifest)
        #expect(checked == manifest)
    }

    @Test("Deleted entries cannot contribute photos or recordings")
    func rejectsDeletedOwners() async throws {
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (database, fileStore) = try await seedExport(root: root)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE entries SET deleted_at = 2 WHERE id = 'entry-1'")
        }
        let result = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
            .export(spaceID: "space-1", to: root.appendingPathComponent("export"))
        #expect(result.files.isEmpty)
    }

    @Test("Deleting only the session excludes its recording but retains the entry photo")
    func excludesDeletedSession() async throws {
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (database, fileStore) = try await seedExport(root: root)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE practice_sessions SET soft_deleted_at = 2")
        }
        let result = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
            .export(spaceID: "space-1", to: root.appendingPathComponent("export"))
        #expect(result.files.map(\.artifactID) == ["photo-original"])
    }

    @Test("Inconsistent owners and invalidated recordings cannot contribute attachments")
    func rejectsInconsistentOwners() async throws {
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (database, fileStore) = try await seedExport(root: root)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE media_artifacts SET owner_id = 'entry-2' WHERE id = 'photo-original'")
            try db.execute(sql: "UPDATE practice_recordings SET status = 'invalidated', invalidated_at = 2")
        }
        let result = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
            .export(spaceID: "space-1", to: root.appendingPathComponent("export"))
        #expect(result.files.isEmpty)
    }

    @Test("Linked managed files and same-size replacements cannot be published", arguments: [true, false])
    func rejectsChangedBytes(linked: Bool) async throws {
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let (database, fileStore) = try await seedExport(root: root)
        let photo = root.appendingPathComponent("entryPhotoOriginal/space-1/photo-original.jpg")
        if linked {
            let other = root.appendingPathComponent("other.jpg")
            try FileManager.default.moveItem(at: photo, to: other)
            try FileManager.default.createSymbolicLink(at: photo, withDestinationURL: other)
        } else {
            try Data("other".utf8).write(to: photo)
        }
        let destination = root.appendingPathComponent("export")
        await #expect(throws: MediaArtifactAttachmentExportError.self) {
            _ = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
                .export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Missing eligible attachment files fail without writing a manifest")
    func missingSourceFailsAtomically() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        try await database.databaseQueue.write { db in
            try insertArtifact(ArtifactSeed(
                id: "a-valid-photo", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/valid.jpg",
                mimeType: "image/jpeg", byteSize: 5, contentHash: StableHashing.sha256Hex(Data("valid".utf8))
            ), into: db)
            try db.execute(
                sql: """
                INSERT INTO entry_photo_attachments (
                    id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                    status, width, height, exif_stripped, created_at, sort_order
                ) VALUES ('valid-attachment', 'entry-1', 'space-1', 'a-valid-photo', NULL, 'ready', 10, 10, 1, 1, 0)
                """
            )
            try insertArtifact(ArtifactSeed(
                id: "z-missing-photo", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/missing.jpg",
                mimeType: "image/jpeg", byteSize: 1, contentHash: "missing-hash"
            ), into: db)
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
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        let manifestURL = destination.appendingPathComponent("attachments-manifest.json")
        let attachmentURL = destination.appendingPathComponent("attachments/a-valid-photo.jpg")
        #expect(!FileManager.default.fileExists(atPath: manifestURL.path))
        #expect(!FileManager.default.fileExists(atPath: attachmentURL.path))
    }

    @Test("Rejects an export when the destination volume is out of space")
    func rejectsInsufficientDiskSpace() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)

        await #expect(throws: MediaArtifactAttachmentExportError.insufficientDiskSpace) {
            _ = try await MediaArtifactAttachmentExporter(
                database: database,
                fileStore: fileStore,
                diskCapacityProvider: { _ in 0 }
            ).export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Rejects an export when destination capacity is unavailable")
    func rejectsUnavailableDiskCapacity() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)

        await #expect(throws: MediaArtifactAttachmentExportError.diskCapacityUnavailable) {
            _ = try await MediaArtifactAttachmentExporter(
                database: database,
                fileStore: fileStore,
                diskCapacityProvider: { _ in nil }
            ).export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Rejects an export manifest larger than the configured limit")
    func rejectsOversizedExportManifest() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)

        await #expect(throws: MediaArtifactAttachmentExportError.manifestTooLarge) {
            _ = try await MediaArtifactAttachmentExporter(
                database: database,
                fileStore: fileStore,
                maxManifestBytes: 1
            ).export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Rejects a nonpositive export manifest limit")
    func rejectsInvalidExportManifestLimit() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)

        await #expect(throws: MediaArtifactAttachmentExportError.invalidManifestLimit) {
            _ = try await MediaArtifactAttachmentExporter(
                database: database,
                fileStore: fileStore,
                maxManifestBytes: 0
            ).export(spaceID: "space-1", to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("A destination claimed during capacity preflight belongs to the other writer")
    func preservesLateDestination() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)
        let exporter = MediaArtifactAttachmentExporter(database: database, fileStore: store) { _ in
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
            return .max
        }
        await #expect(throws: MediaArtifactAttachmentExportError.destinationExists) {
            _ = try await exporter.export(spaceID: "space-1", to: destination)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["export"])
    }

    @Test("Refuses to overwrite an existing export destination")
    func refusesExistingDestination() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        let root = temporaryAttachmentRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: root)
        let destination = root.appendingPathComponent("export", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let marker = destination.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)

        await #expect(throws: MediaArtifactAttachmentExportError.destinationExists) {
            _ = try await MediaArtifactAttachmentExporter(database: database, fileStore: fileStore)
                .export(spaceID: "space-1", to: destination)
        }
        #expect(FileManager.default.fileExists(atPath: marker.path))
        #expect(try Data(contentsOf: marker) == Data("keep".utf8))
    }

    @Test("Unsafe artifact identifiers fail before creating an export path")
    func rejectsUnsafeArtifactIdentifier() async throws {
        let database = try AppDatabase.inMemory()
        try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
        try await database.databaseQueue.write { db in
            try insertArtifact(ArtifactSeed(
                id: "unsafe/id", spaceID: "space-1", type: "entryPhotoOriginal",
                derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/photo.jpg",
                mimeType: "image/jpeg", byteSize: 1, contentHash: "unsafe-hash"
            ), into: db)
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
        let manifestURL = destination.appendingPathComponent("attachments-manifest.json")
        #expect(!FileManager.default.fileExists(atPath: manifestURL.path))
    }
}

private struct AttachmentExportValidationStub: TTSAudioFileValidating {
    func validateTTSAudioFile(_: TTSAudioFileValidationInput) async -> TTSAudioFileValidationResult {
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

private struct ArtifactSeed {
    let id: String
    let spaceID: String
    let type: String
    let derivationKind: String
    let relativePath: String
    let mimeType: String
    let byteSize: Int64
    let contentHash: String
}

private func insertArtifact(_ artifact: ArtifactSeed, into db: Database) throws {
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
        arguments: [
            artifact.id, artifact.spaceID, artifact.type, artifact.derivationKind, "key-\(artifact.id)",
            artifact.relativePath, artifact.mimeType, artifact.byteSize, artifact.contentHash,
        ]
    )
}

// swiftlint:disable:next function_body_length
private func seedExport(root: URL) async throws -> (AppDatabase, LocalMediaArtifactFileStore) {
    let database = try AppDatabase.inMemory()
    try await MediaArtifactTestFixtures.seedPrerequisites(in: database)
    try await MediaArtifactTestFixtures.seedPracticeSession(in: database)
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
        try insertArtifact(ArtifactSeed(
            id: "photo-original", spaceID: "space-1", type: "entryPhotoOriginal",
            derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-1/photo-original.jpg",
            mimeType: "image/jpeg", byteSize: 5, contentHash: StableHashing.sha256Hex(Data("photo".utf8))
        ), into: db)
        try db.execute(
            sql: """
            INSERT INTO entry_photo_attachments (
                id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                status, width, height, exif_stripped, created_at, sort_order
            ) VALUES ('attachment-1', 'entry-1', 'space-1', 'photo-original', NULL, 'ready', 10, 10, 1, 1, 0)
            """
        )
        try insertArtifact(ArtifactSeed(
            id: "other-space-photo", spaceID: "space-2", type: "entryPhotoOriginal",
            derivationKind: "photoImage", relativePath: "entryPhotoOriginal/space-2/other.jpg",
            mimeType: "image/jpeg", byteSize: 5, contentHash: "other-hash"
        ), into: db)
        try db.execute(
            sql: """
            INSERT INTO entry_photo_attachments (
                id, entry_id, language_space_id, original_artifact_id, thumbnail_artifact_id,
                status, width, height, exif_stripped, created_at, sort_order
            ) VALUES ('attachment-other', 'entry-2', 'space-2', 'other-space-photo', NULL, 'ready', 10, 10, 1, 1, 0)
            """
        )
        try insertArtifact(ArtifactSeed(
            id: "photo-thumbnail", spaceID: "space-1", type: "entryPhotoThumbnail",
            derivationKind: "photoImage", relativePath: "entryPhotoThumbnail/space-1/photo-thumbnail.jpg",
            mimeType: "image/jpeg", byteSize: 9, contentHash: "thumbnail-hash"
        ), into: db)
        try insertArtifact(ArtifactSeed(
            id: "tts-artifact", spaceID: "space-1", type: "ttsSentenceAudio",
            derivationKind: "ttsAudio", relativePath: "ttsSentenceAudio/en/tts-artifact.mp3",
            mimeType: "audio/mpeg", byteSize: 4, contentHash: "tts-hash"
        ), into: db)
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

    return (database, fileStore)
}
