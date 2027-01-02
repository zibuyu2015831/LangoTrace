import CryptoKit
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
        guard StorageText.isBindable(spaceID), StorageText.hasContent(spaceID) else {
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

        let attachmentDirectory = destinationDirectory.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachmentDirectory, withIntermediateDirectories: true)
        var files: [MediaArtifactExportFile] = []
        files.reserveCapacity(candidates.count)
        let manifestURL = destinationDirectory.appendingPathComponent("attachments-manifest.json")
        do {
            for candidate in candidates {
                try Task.checkCancellation()
                let exported = try Self.writeCandidate(candidate, to: destinationDirectory, fileStore: fileStore)
                files.append(exported.file)
            }
            try writeManifest(spaceID: spaceID, files: files, to: manifestURL)
        } catch {
            try? FileManager.default.removeItem(at: destinationDirectory)
            throw error
        }
        return MediaArtifactExportManifest(spaceID: spaceID, files: files)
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

    struct CandidateExport {
        let file: MediaArtifactExportFile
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
                try writer.write(try encoder.encode(file))
            }
            try writer.write(Data("],\"formatVersion\":".utf8))
            try writer.write(try encoder.encode(MediaArtifactExportManifest.currentVersion))
            try writer.write(Data(",\"spaceID\":".utf8))
            try writer.write(try encoder.encode(spaceID))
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
    }

    static func writeCandidate(
        _ candidate: Candidate,
        to destinationDirectory: URL,
        fileStore: LocalMediaArtifactFileStore
    ) throws -> CandidateExport {
        guard isSafeArtifactID(candidate.id) else {
            throw MediaArtifactAttachmentExportError.invalidArtifactID
        }
        let extensionName = fileExtension(for: candidate.mimeType, artifactType: candidate.type)
        let relativePath = "attachments/\(candidate.id).\(extensionName)"
        let destination = destinationDirectory.appendingPathComponent(relativePath)
        let temporary = destination.appendingPathExtension("partial")
        try? FileManager.default.removeItem(at: temporary)
        do {
            try fileStore.copyManagedFile(relativePath: candidate.sourcePath, to: temporary)
            let info = try fileInfo(at: temporary)
            guard info.byteSize == candidate.byteSize else {
                throw MediaArtifactAttachmentExportError.copyFailed
            }
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: temporary, to: destination)
            return CandidateExport(
                file: MediaArtifactExportFile(
                    artifactID: candidate.id,
                    artifactType: candidate.type,
                    relativePath: relativePath,
                    mimeType: candidate.mimeType,
                    byteSize: info.byteSize,
                    contentHash: info.contentHash
                )
            )
        } catch let error as MediaArtifactAttachmentExportError {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error is LocalMediaArtifactFileStoreError
                ? MediaArtifactAttachmentExportError.missingSourceFile
                : MediaArtifactAttachmentExportError.copyFailed
        }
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

    static func isSafeArtifactID(_ value: String) -> Bool {
        StorageText.isBindable(value) && StorageText.hasContent(value) &&
            !value.contains(where: { $0 == "/" || $0 == "\\" || $0 == "." })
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
            try Task.checkCancellation()
            hasher.update(data: chunk)
            size += Int64(chunk.count)
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return FileInfo(byteSize: size, contentHash: hash)
    }
}
