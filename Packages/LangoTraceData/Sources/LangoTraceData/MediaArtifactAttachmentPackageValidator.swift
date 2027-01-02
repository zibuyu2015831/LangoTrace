import CryptoKit
import Darwin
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
    let maxManifestBytes: Int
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
        let source = try AttachmentPackageSource(packageDirectory)
        let manifest = try checkedManifest(spaceID: spaceID, source: source)
        try verifyFiles(manifest.files, source: source)
        return manifest
    }

    func checkedManifest(spaceID: String?, source: AttachmentPackageSource) throws -> MediaArtifactExportManifest {
        try Task.checkCancellation()
        let handle = try source.openManifest()
        defer { try? handle.close() }
        let data = try manifestData(from: handle)
        guard let manifest = try? JSONDecoder().decode(MediaArtifactExportManifest.self, from: data) else {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
        try validateManifestHeader(manifest, expectedSpaceID: spaceID)
        try validateManifestEntries(manifest.files)
        return manifest
    }

    func verifyFiles(
        _ files: [MediaArtifactExportFile], source: AttachmentPackageSource, copyingTo root: URL? = nil
    ) throws {
        for file in files {
            try Task.checkCancellation()
            let handle = try source.openAttachment(file.relativePath)
            defer { try? handle.close() }
            try Self.verify(file, input: handle, copyingTo: root?.appendingPathComponent(file.relativePath))
        }
    }
}

extension MediaArtifactAttachmentPackageValidator {
    static func isSafeIdentifier(_ value: String) -> Bool {
        StorageText.isBindable(value) && StorageText.hasContent(value) &&
            !value.unicodeScalars.contains(where: { $0 == "/" || $0 == "\\" || $0 == "." })
    }

    private func validateManifestHeader(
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

    private func validateManifestEntries(_ files: [MediaArtifactExportFile]) throws {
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
                  file.contentHash.allSatisfy(\.isHexDigit),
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
                  !file.relativePath.unicodeScalars.dropFirst("attachments/".count).contains("/"),
                  !file.relativePath.unicodeScalars.contains("\\"),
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

    static func verify(_ file: MediaArtifactExportFile, input: FileHandle, copyingTo destination: URL?) throws {
        let output = try destination.map { url -> FileHandle in
            try Data().write(to: url, options: .withoutOverwriting)
            return try FileHandle(forWritingTo: url)
        }
        do {
            try verifyBytes(file, input: input, output: output)
            try output?.close()
        } catch {
            try? output?.close()
            throw error
        }
    }

    private static func verifyBytes(_ file: MediaArtifactExportFile, input: FileHandle, output: FileHandle?) throws {
        var remaining = file.byteSize
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            // Probe at most one byte beyond the declared size, even on a growing file.
            let count = remaining == 0 ? 1 : Int(min(remaining, 1024 * 1024))
            let data: Data?
            do {
                data = try input.read(upToCount: count)
            } catch {
                throw MediaArtifactPackageValidationError.readFailed
            }
            guard let data, !data.isEmpty else { break }
            guard remaining >= data.count else { throw MediaArtifactPackageValidationError.byteSizeMismatch }
            remaining -= Int64(data.count)
            hasher.update(data: data)
            try output?.write(contentsOf: data)
        }
        guard remaining == 0 else { throw MediaArtifactPackageValidationError.byteSizeMismatch }
        let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard hash.caseInsensitiveCompare(file.contentHash) == .orderedSame else {
            throw MediaArtifactPackageValidationError.checksumMismatch
        }
    }

    private func manifestData(from handle: FileHandle) throws -> Data {
        guard maxManifestBytes > 0 else {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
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
}

/// Open each component relative to an already open directory. Never follow a
/// package link or block on a FIFO before checking the descriptor type.
struct AttachmentPackageSource {
    private let root: FileHandle

    init(_ directory: URL) throws {
        guard directory.isFileURL, !directory.path.utf8.contains(0) else {
            throw MediaArtifactPackageValidationError.unsafePath
        }
        let descriptor = Darwin.open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw MediaArtifactPackageValidationError.unsafePath }
        root = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    func openManifest() throws -> FileHandle {
        do {
            return try openRegular("attachments-manifest.json", in: root)
        } catch MediaArtifactPackageValidationError.missingFile {
            throw MediaArtifactPackageValidationError.invalidManifest
        }
    }

    func openAttachment(_ path: String) throws -> FileHandle {
        let name = String(path.dropFirst("attachments/".count))
        guard !name.isEmpty, !name.unicodeScalars.contains("/"), !name.utf8.contains(0) else {
            throw MediaArtifactPackageValidationError.unsafePath
        }
        return try openRelativeFile(path)
    }

    func openRelativeFile(_ path: String) throws -> FileHandle {
        let components = path.components(separatedBy: "/")
        guard !path.utf8.contains(0), let name = components.last,
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.unicodeScalars.contains("/") })
        else { throw MediaArtifactPackageValidationError.unsafePath }
        var directory = root
        for component in components.dropLast() {
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let descriptor = openat(directory.fileDescriptor, component, flags)
            guard descriptor >= 0 else {
                if errno == ENOENT { throw MediaArtifactPackageValidationError.missingFile }
                throw MediaArtifactPackageValidationError.unsafePath
            }
            directory = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
        return try openRegular(name, in: directory)
    }

    private func openRegular(_ name: String, in directory: FileHandle) throws -> FileHandle {
        let descriptor = openat(directory.fileDescriptor, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            switch errno {
            case ENOENT: throw MediaArtifactPackageValidationError.missingFile
            case ELOOP: throw MediaArtifactPackageValidationError.unsafePath
            default: throw MediaArtifactPackageValidationError.readFailed
            }
        }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else {
            Darwin.close(descriptor)
            throw MediaArtifactPackageValidationError.notRegularFile
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }
}
