import Foundation
import GRDB
import LangoTraceCore

public enum MediaArtifactAttachmentExportError: Error, Equatable, Sendable {
    case invalidSpace
    case destinationExists
    case invalidManifestLimit
    case manifestTooLarge
    case insufficientDiskSpace
    case diskCapacityUnavailable
    case invalidArtifactSize
    case sizeOverflow
    case invalidArtifactID
    case missingSourceFile
    case copyFailed
}

public struct MediaArtifactAttachmentExporter: Sendable {
    private let databaseQueue: any DatabaseWriter
    private let fileStore: LocalMediaArtifactFileStore
    private let maxManifestBytes: Int
    private let diskCapacityProvider: (@Sendable (URL) throws -> Int64?)?

    public init(
        database: AppDatabase,
        fileStore: LocalMediaArtifactFileStore,
        maxManifestBytes: Int = 1024 * 1024,
        diskCapacityProvider: (@Sendable (URL) throws -> Int64?)? = nil
    ) {
        databaseQueue = database.databaseQueue
        self.fileStore = fileStore
        self.maxManifestBytes = maxManifestBytes
        self.diskCapacityProvider = diskCapacityProvider
    }

    public func export(spaceID: String, to destinationDirectory: URL) async throws -> MediaArtifactExportManifest {
        guard MediaArtifactAttachmentPackageValidator.isSafeIdentifier(spaceID) else {
            throw MediaArtifactAttachmentExportError.invalidSpace
        }
        guard !FileManager.default.fileExists(atPath: destinationDirectory.path) else {
            throw MediaArtifactAttachmentExportError.destinationExists
        }
        guard maxManifestBytes > 0 else {
            throw MediaArtifactAttachmentExportError.invalidManifestLimit
        }
        let candidates = try await fetchCandidates(spaceID: spaceID)
        try preflightDiskCapacity(candidates: candidates, destinationDirectory: destinationDirectory)

        return try AttachmentDirectory.publish(
            to: destinationDirectory, conflict: MediaArtifactAttachmentExportError.destinationExists
        ) { directory in
            var files: [MediaArtifactExportFile] = []
            files.reserveCapacity(candidates.count)
            for candidate in candidates {
                try Task.checkCancellation()
                try files.append(Self.writeCandidate(candidate, to: directory, fileStore: fileStore))
            }
            let manifestURL = directory.appendingPathComponent("attachments-manifest.json")
            try writeManifest(spaceID: spaceID, files: files, to: manifestURL)
            return MediaArtifactExportManifest(spaceID: spaceID, files: files)
        }
    }
}

private extension MediaArtifactAttachmentExporter {
    struct Candidate: Sendable {
        let id: String
        let type: String
        let mimeType: String
        let sourcePath: String
        let byteSize: Int64
        let contentHash: String
    }

    struct BoundedManifestWriter {
        let handle: FileHandle
        let maxBytes: Int
        private(set) var bytesWritten = 0

        mutating func write(_ data: Data) throws {
            try Task.checkCancellation()
            guard data.count <= maxBytes - bytesWritten else {
                throw MediaArtifactAttachmentExportError.manifestTooLarge
            }
            try handle.write(contentsOf: data)
            bytesWritten += data.count
        }
    }

    func writeManifest(
        spaceID: String,
        files: [MediaArtifactExportFile],
        to manifestURL: URL
    ) throws {
        let partialURL = manifestURL.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: partialURL)
        try Data().write(to: partialURL, options: .atomic)
        let handle = try FileHandle(forWritingTo: partialURL)
        var writer = BoundedManifestWriter(handle: handle, maxBytes: maxManifestBytes)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            try writer.write(Data("{\"files\":[".utf8))
            for (index, file) in files.enumerated() {
                if index > 0 {
                    try writer.write(Data(",".utf8))
                }
                try writer.write(encoder.encode(file))
            }
            try writer.write(Data("],\"formatVersion\":".utf8))
            try writer.write(encoder.encode(MediaArtifactExportManifest.currentVersion))
            try writer.write(Data(",\"spaceID\":".utf8))
            try writer.write(encoder.encode(spaceID))
            try writer.write(Data("}".utf8))
            try handle.close()
            try FileManager.default.moveItem(at: partialURL, to: manifestURL)
        } catch {
            try? handle.close()
            try? FileManager.default.removeItem(at: partialURL)
            throw error
        }
    }

    func preflightDiskCapacity(candidates: [Candidate], destinationDirectory: URL) throws {
        var requiredBytes = Int64(maxManifestBytes)
        for candidate in candidates {
            guard candidate.byteSize >= 0 else {
                throw MediaArtifactAttachmentExportError.invalidArtifactSize
            }
            let (next, overflowed) = requiredBytes.addingReportingOverflow(candidate.byteSize)
            guard !overflowed else {
                throw MediaArtifactAttachmentExportError.sizeOverflow
            }
            requiredBytes = next
        }
        let provider = diskCapacityProvider ?? Self.systemAvailableCapacity
        guard let availableBytes = try provider(destinationDirectory.deletingLastPathComponent()) else {
            throw MediaArtifactAttachmentExportError.diskCapacityUnavailable
        }
        guard availableBytes >= requiredBytes else {
            throw MediaArtifactAttachmentExportError.insufficientDiskSpace
        }
    }

    static func systemAvailableCapacity(for url: URL) throws -> Int64? {
        try url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    func fetchCandidates(spaceID: String) async throws -> [Candidate] {
        try await databaseQueue.read { db -> [Candidate] in
            guard try db.hasActiveLanguageSpace(spaceID) else {
                throw MediaArtifactAttachmentExportError.invalidSpace
            }
            return try Row.fetchAll(
                db,
                sql: """
                SELECT media_artifacts.id, artifact_type, mime_type, relative_file_path, byte_size, content_hash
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
                        JOIN entries e ON e.id = attachment.entry_id AND e.deleted_at IS NULL
                        WHERE attachment.original_artifact_id = media_artifacts.id
                          AND e.space_id = attachment.language_space_id
                          AND media_artifacts.owner_type = 'entry' AND media_artifacts.owner_id = e.id
                          AND attachment.language_space_id = media_artifacts.language_space_id
                          AND attachment.status = 'ready'
                      )
                    )
                    OR (
                      media_artifacts.artifact_type IN ('shadowingRecording', 'dictationRecording')
                      AND EXISTS (
                        SELECT 1 FROM practice_recording_artifacts link
                        JOIN practice_recordings r ON r.id = link.recording_id
                          AND r.session_id = link.session_id AND r.attempt_number = link.attempt_number
                          AND r.media_artifact_id = link.artifact_id
                          AND r.status = 'ready' AND r.invalidated_at IS NULL
                        JOIN practice_sessions s ON s.id = r.session_id AND s.soft_deleted_at IS NULL
                          AND s.language_space_id = r.language_space_id
                        JOIN entries e ON e.id = s.entry_id AND e.space_id = s.language_space_id
                          AND e.deleted_at IS NULL
                        WHERE link.artifact_id = media_artifacts.id
                          AND r.language_space_id = media_artifacts.language_space_id
                          AND media_artifacts.owner_type = 'practiceSession' AND media_artifacts.owner_id = s.id
                      )
                    )
                  )
                ORDER BY media_artifacts.id COLLATE swiftCompare ASC
                """,
                arguments: [spaceID]
            ).map {
                Candidate(
                    id: $0["id"], type: $0["artifact_type"], mimeType: $0["mime_type"],
                    sourcePath: $0["relative_file_path"], byteSize: $0["byte_size"], contentHash: $0["content_hash"]
                )
            }
        }
    }

    static func writeCandidate(
        _ candidate: Candidate,
        to destinationDirectory: URL,
        fileStore: LocalMediaArtifactFileStore
    ) throws -> MediaArtifactExportFile {
        guard MediaArtifactAttachmentPackageValidator.isSafeIdentifier(candidate.id) else {
            throw MediaArtifactAttachmentExportError.invalidArtifactID
        }
        let extensionName = fileExtension(for: candidate.mimeType, artifactType: candidate.type)
        let relativePath = "attachments/\(candidate.id).\(extensionName)"
        let destination = destinationDirectory.appendingPathComponent(relativePath)
        guard candidate.sourcePath.hasPrefix(candidate.type + "/"),
              StorageText.isBindable(candidate.mimeType), StorageText.hasContent(candidate.mimeType)
        else { throw MediaArtifactAttachmentExportError.copyFailed }
        let file = MediaArtifactExportFile(
            artifactID: candidate.id, artifactType: candidate.type, relativePath: relativePath,
            mimeType: candidate.mimeType, byteSize: candidate.byteSize, contentHash: candidate.contentHash
        )
        do {
            let source = try AttachmentPackageSource(fileStore.rootDirectory)
            let input = try source.openRelativeFile(candidate.sourcePath)
            defer { try? input.close() }
            try MediaArtifactAttachmentPackageValidator.verify(file, input: input, copyingTo: destination)
            return file
        } catch is CancellationError {
            throw CancellationError()
        } catch MediaArtifactPackageValidationError.missingFile {
            throw MediaArtifactAttachmentExportError.missingSourceFile
        } catch {
            throw MediaArtifactAttachmentExportError.copyFailed
        }
    }

    static func fileExtension(for mimeType: String, artifactType: String) -> String {
        switch mimeType.lowercased() {
        case "image/jpeg": "jpg"
        case "image/png": "png"
        case "image/heic": "heic"
        case "audio/mp4": "m4a"
        case "audio/mpeg": "mp3"
        default: artifactType == "entryPhotoOriginal" ? "image" : "bin"
        }
    }
}
