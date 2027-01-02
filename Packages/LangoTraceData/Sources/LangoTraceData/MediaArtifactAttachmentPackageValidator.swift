import CryptoKit
import Foundation
import LangoTraceCore

public enum MediaArtifactPackageValidationError: Error, Equatable, Sendable {
    case invalidManifest
    case manifestTooLarge
    case totalBytesTooLarge
    case fileBytesTooLarge
    case unsupportedManifestVersion
    case invalidSpace
    case unsafePath
    case missingFile
    case notRegularFile
    case byteSizeMismatch
    case checksumMismatch
    case readFailed
}

/// Read-only validation for an attachment directory produced by
/// `MediaArtifactAttachmentExporter`.
public struct MediaArtifactAttachmentPackageValidator: Sendable {
    private let maxManifestBytes: Int
    private let maxTotalBytes: Int64?
    private let maxFileBytes: Int64?

    public init(
        maxManifestBytes: Int = 1024 * 1024,
        maxTotalBytes: Int64? = nil,
        maxFileBytes: Int64? = nil
    ) {
        self.maxManifestBytes = maxManifestBytes
        self.maxTotalBytes = maxTotalBytes
        self.maxFileBytes = maxFileBytes
    }

    public func validate(spaceID: String? = nil, at packageDirectory: URL) async throws -> MediaArtifactExportManifest {
        try Task.checkCancellation()
        let manifestURL = packageDirectory.appendingPathComponent("attachments-manifest.json")
        let manifest = try readManifest(at: manifestURL)

        try validateManifestHeader(manifest, expectedSpaceID: spaceID)
        try validateManifestEntries(manifest.files)
        try validateFiles(manifest.files, in: packageDirectory)
        return manifest
    }
}

private extension MediaArtifactAttachmentPackageValidator {
    struct FileInfo {
        let byteSize: Int64
        let contentHash: String
    }

    static func isSafeIdentifier(_ value: String) -> Bool {
        StorageText.isBindable(value) && StorageText.hasContent(value) &&
            !value.contains(where: { $0 == "/" || $0 == "\\" || $0 == "." })
    }

    func validateManifestHeader(
        _ manifest: MediaArtifactExportManifest,
        expectedSpaceID: String?
    ) throws {
        guard manifest.formatVersion == MediaArtifactExportManifest.currentVersion else {
            throw MediaArtifactPackageValidationError.unsupportedManifestVersion
        }
        guard Self.isSafeIdentifier(manifest.spaceID),
              expectedSpaceID == nil || expectedSpaceID == manifest.spaceID
        else {
            throw MediaArtifactPackageValidationError.invalidSpace
        }
        if let maxTotalBytes, maxTotalBytes < 0 {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
        if let maxFileBytes, maxFileBytes < 0 {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
    }

    func validateManifestEntries(_ files: [MediaArtifactExportFile]) throws {
        var artifactIDs = Set<String>()
        var relativePaths = Set<String>()
        var declaredTotalBytes: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            guard Self.isSafeIdentifier(file.artifactID),
                  StorageText.isBindable(file.artifactType, file.mimeType, file.relativePath, file.contentHash),
                  StorageText.hasContent(file.artifactType),
                  StorageText.hasContent(file.mimeType),
                  file.byteSize >= 0,
                  file.contentHash.count == 64,
                  file.contentHash.allSatisfy({ $0.isHexDigit }),
                  artifactIDs.insert(file.artifactID).inserted,
                  relativePaths.insert(file.relativePath).inserted
            else {
                throw MediaArtifactPackageValidationError.invalidManifest
            }
            if let maxFileBytes, file.byteSize > maxFileBytes {
                throw MediaArtifactPackageValidationError.fileBytesTooLarge
            }
            let (nextTotal, overflowed) = declaredTotalBytes.addingReportingOverflow(file.byteSize)
            guard !overflowed else {
                throw MediaArtifactPackageValidationError.totalBytesTooLarge
            }
            declaredTotalBytes = nextTotal
            guard file.relativePath.hasPrefix("attachments/"),
                  file.relativePath.split(separator: "/").allSatisfy({ $0 != "." && $0 != ".." }),
                  file.relativePath.last != "/",
                  URL(fileURLWithPath: file.relativePath).deletingPathExtension().lastPathComponent == file.artifactID
            else {
                throw MediaArtifactPackageValidationError.unsafePath
            }
        }
        if let maxTotalBytes, declaredTotalBytes > maxTotalBytes {
            throw MediaArtifactPackageValidationError.totalBytesTooLarge
        }
    }

    func validateFiles(_ files: [MediaArtifactExportFile], in packageDirectory: URL) throws {
        for file in files {
            try Task.checkCancellation()
            let fileURL = try Self.regularFileURL(for: file.relativePath, in: packageDirectory)
            let info = try Self.fileInfo(at: fileURL)
            guard info.byteSize == file.byteSize else {
                throw MediaArtifactPackageValidationError.byteSizeMismatch
            }
            guard info.contentHash.caseInsensitiveCompare(file.contentHash) == .orderedSame else {
                throw MediaArtifactPackageValidationError.checksumMismatch
            }
        }
    }

    func readManifest(at url: URL) throws -> MediaArtifactExportManifest {
        do {
            return try JSONDecoder().decode(
                MediaArtifactExportManifest.self,
                from: manifestData(at: url)
            )
        } catch let error as MediaArtifactPackageValidationError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
    }

    func manifestData(at url: URL) throws -> Data {
        guard maxManifestBytes > 0 else {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
        let size = try manifestFileSize(at: url)
        guard size <= Int64(maxManifestBytes) else {
            throw MediaArtifactPackageValidationError.manifestTooLarge
        }
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
        defer { try? handle.close() }
        var data = Data()
        do {
            while true {
                try Task.checkCancellation()
                let requestSize = data.count < maxManifestBytes
                    ? min(64 * 1024, maxManifestBytes - data.count)
                    : 1
                guard let chunk = try handle.read(upToCount: requestSize), !chunk.isEmpty else { break }
                data.append(chunk)
                if data.count > maxManifestBytes {
                    throw MediaArtifactPackageValidationError.manifestTooLarge
                }
            }
            return data
        } catch {
            if error is CancellationError || error is MediaArtifactPackageValidationError {
                throw error
            }
            throw MediaArtifactPackageValidationError.invalidManifest
        }
    }

    func manifestFileSize(at url: URL) throws -> Int64 {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let value = attributes[.size] as? NSNumber else {
                throw MediaArtifactPackageValidationError.invalidManifest
            }
            return value.int64Value
        } catch let error as MediaArtifactPackageValidationError {
            throw error
        } catch {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
    }

    static func regularFileURL(for relativePath: String, in root: URL) throws -> URL {
        guard !relativePath.hasPrefix("/"), !relativePath.contains("\0") else {
            throw MediaArtifactPackageValidationError.unsafePath
        }
        var url = root
        let components = relativePath.split(separator: "/")
        guard !components.isEmpty else {
            throw MediaArtifactPackageValidationError.unsafePath
        }
        for (index, component) in components.enumerated() {
            url.appendPathComponent(String(component))
            let attributes: [FileAttributeKey: Any]
            do {
                attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            } catch CocoaError.fileReadNoSuchFile {
                throw MediaArtifactPackageValidationError.missingFile
            } catch {
                throw MediaArtifactPackageValidationError.readFailed
            }
            let type = attributes[.type] as? FileAttributeType
            if index < components.count - 1 {
                guard type == .typeDirectory else {
                    throw MediaArtifactPackageValidationError.unsafePath
                }
            } else {
                guard type == .typeRegular else {
                    if type == .typeSymbolicLink {
                        throw MediaArtifactPackageValidationError.unsafePath
                    }
                    throw MediaArtifactPackageValidationError.notRegularFile
                }
            }
        }
        let rootPath = root.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedPath == rootPath || resolvedPath.hasPrefix(rootPath + "/") else {
            throw MediaArtifactPackageValidationError.unsafePath
        }
        return url
    }

    static func fileInfo(at url: URL) throws -> FileInfo {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw MediaArtifactPackageValidationError.readFailed
        }
        defer { try? handle.close() }
        var hasher = SHA256()
        var size: Int64 = 0
        do {
            while let chunk = try handle.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                try Task.checkCancellation()
                hasher.update(data: chunk)
                size += Int64(chunk.count)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw MediaArtifactPackageValidationError.readFailed
        }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        return FileInfo(byteSize: size, contentHash: hash)
    }
}
