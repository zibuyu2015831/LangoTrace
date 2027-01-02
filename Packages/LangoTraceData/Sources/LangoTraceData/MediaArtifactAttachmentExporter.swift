import CryptoKit
import Foundation
import GRDB
import LangoTraceCore

public enum MediaArtifactAttachmentExportError: Error, Equatable, Sendable {
    case invalidSpace
    case missingSourceFile
    case copyFailed
}

public struct MediaArtifactAttachmentExporter: Sendable {
    private let databaseQueue: any DatabaseWriter
    private let fileStore: LocalMediaArtifactFileStore

    public init(database: AppDatabase, fileStore: LocalMediaArtifactFileStore) {
        databaseQueue = database.databaseQueue
        self.fileStore = fileStore
    }

    public func export(spaceID: String, to destinationDirectory: URL) async throws -> MediaArtifactExportManifest {
        guard StorageText.isBindable(spaceID), StorageText.hasContent(spaceID) else {
            throw MediaArtifactAttachmentExportError.invalidSpace
        }
        let candidates = try await databaseQueue.read { db -> [Candidate] in
            guard try db.hasActiveLanguageSpace(spaceID) else {
                throw MediaArtifactAttachmentExportError.invalidSpace
            }
            return try Row.fetchAll(
                db,
                sql: """
                SELECT media_artifacts.*
                FROM media_artifacts
                JOIN language_spaces space
                  ON space.id = media_artifacts.language_space_id
                 AND space.deleted_at IS NULL
                WHERE media_artifacts.language_space_id = ?
                  AND media_artifacts.file_state = 'ready'
                  AND media_artifacts.invalidated_at IS NULL
                  AND (
                    (
                      media_artifacts.artifact_type = 'entryPhotoOriginal'
                      AND EXISTS (
                        SELECT 1 FROM entry_photo_attachments attachment
                        WHERE attachment.original_artifact_id = media_artifacts.id
                          AND attachment.language_space_id = media_artifacts.language_space_id
                          AND attachment.status = 'ready'
                      )
                    )
                    OR (
                      media_artifacts.artifact_type IN ('shadowingRecording', 'dictationRecording')
                      AND EXISTS (
                        SELECT 1 FROM practice_recording_artifacts recording
                        WHERE recording.artifact_id = media_artifacts.id
                      )
                    )
                  )
                ORDER BY media_artifacts.id COLLATE swiftCompare ASC
                """,
                arguments: [spaceID]
            ).map {
                Candidate(
                    id: $0["id"], type: $0["artifact_type"], mimeType: $0["mime_type"],
                    sourcePath: $0["relative_file_path"], byteSize: $0["byte_size"]
                )
            }
        }

        let attachmentDirectory = destinationDirectory.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentDirectory, withIntermediateDirectories: true)
        var files: [MediaArtifactExportFile] = []
        var writtenFiles: [URL] = []
        files.reserveCapacity(candidates.count)
        for candidate in candidates {
            try Task.checkCancellation()
            let artifactID = candidate.id
            let artifactType = candidate.type
            let mimeType = candidate.mimeType
            let sourcePath = candidate.sourcePath
            let extensionName = Self.fileExtension(for: mimeType, artifactType: artifactType)
            let relativePath = "attachments/\(artifactID).\(extensionName)"
            let destination = destinationDirectory.appendingPathComponent(relativePath)
            let temporary = destination.appendingPathExtension("partial")
            try? FileManager.default.removeItem(at: temporary)
            do {
                try fileStore.copyManagedFile(relativePath: sourcePath, to: temporary)
                let info = try Self.fileInfo(at: temporary)
                guard info.byteSize == candidate.byteSize else {
                    throw MediaArtifactAttachmentExportError.copyFailed
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: temporary, to: destination)
                writtenFiles.append(destination)
                files.append(
                    MediaArtifactExportFile(
                        artifactID: artifactID,
                        artifactType: artifactType,
                        relativePath: relativePath,
                        mimeType: mimeType,
                        byteSize: info.byteSize,
                        contentHash: info.contentHash
                    )
                )
            } catch let error as MediaArtifactAttachmentExportError {
                try? FileManager.default.removeItem(at: temporary)
                for file in writtenFiles { try? FileManager.default.removeItem(at: file) }
                throw error
            } catch {
                try? FileManager.default.removeItem(at: temporary)
                for file in writtenFiles { try? FileManager.default.removeItem(at: file) }
                throw error is LocalMediaArtifactFileStoreError
                    ? MediaArtifactAttachmentExportError.missingSourceFile
                    : MediaArtifactAttachmentExportError.copyFailed
            }
        }

        let manifest = MediaArtifactExportManifest(spaceID: spaceID, files: files)
        let manifestURL = destinationDirectory.appendingPathComponent("attachments-manifest.json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        do {
            let data = try encoder.encode(manifest)
            try data.write(to: manifestURL, options: .atomic)
        } catch {
            for file in writtenFiles { try? FileManager.default.removeItem(at: file) }
            throw error
        }
        return manifest
    }
}

private extension MediaArtifactAttachmentExporter {
    struct Candidate: Sendable {
        let id: String
        let type: String
        let mimeType: String
        let sourcePath: String
        let byteSize: Int64
    }

    struct FileInfo {
        let byteSize: Int64
        let contentHash: String
    }

    static func fileExtension(for mimeType: String, artifactType: String) -> String {
        switch mimeType.lowercased() {
        case "image/jpeg": return "jpg"
        case "image/png": return "png"
        case "image/heic": return "heic"
        case "audio/mp4": return "m4a"
        case "audio/mpeg": return "mp3"
        default: return artifactType == "entryPhotoOriginal" ? "image" : "bin"
        }
    }

    static func fileInfo(at url: URL) throws -> FileInfo {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MediaArtifactAttachmentExportError.missingSourceFile
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var size: Int64 = 0
        while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
            size += Int64(chunk.count)
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return FileInfo(byteSize: size, contentHash: hash)
    }
}
