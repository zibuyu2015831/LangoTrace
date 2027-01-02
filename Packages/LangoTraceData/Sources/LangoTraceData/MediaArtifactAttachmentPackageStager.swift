import Darwin
import Foundation
import LangoTraceCore

public enum MediaArtifactPackageStagingError: Error, Equatable, Sendable {
    case destinationExists
    case unsupportedArtifact
}

/// Creates a verified, local snapshot in a caller-owned private parent directory.
/// The caller must remove a successful snapshot when done. No database changes.
public struct MediaArtifactAttachmentPackageStager: Sendable {
    private let validator: MediaArtifactAttachmentPackageValidator

    public init(validator: MediaArtifactAttachmentPackageValidator = .init()) {
        self.validator = validator
    }

    public func stage(
        spaceID: String,
        packageDirectory: URL,
        to destinationDirectory: URL
    ) async throws -> MediaArtifactExportManifest {
        try Task.checkCancellation()
        guard !FileManager.default.fileExists(atPath: destinationDirectory.path) else {
            throw MediaArtifactPackageStagingError.destinationExists
        }
        let source = try AttachmentPackageSource(packageDirectory)
        var relationship = FileManager.URLRelationship.other
        try FileManager.default.getRelationship(
            &relationship,
            ofDirectoryAt: packageDirectory,
            toItemAt: destinationDirectory.deletingLastPathComponent().resolvingSymlinksInPath()
        )
        guard relationship == .other else { throw MediaArtifactPackageValidationError.unsafePath }
        let manifest = try validator.checkedManifest(spaceID: spaceID, source: source)
        for file in manifest.files {
            switch file.artifactType {
            case "entryPhotoOriginal", "shadowingRecording", "dictationRecording": break
            default: throw MediaArtifactPackageStagingError.unsupportedArtifact
            }
        }
        return try AttachmentDirectory.publish(
            to: destinationDirectory,
            conflict: MediaArtifactPackageStagingError.destinationExists
        ) { directory in
            var privateDirectory = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try privateDirectory.setResourceValues(values)
            try validator.verifyFiles(manifest.files, source: source, copyingTo: directory)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(manifest)
            guard data.count <= validator.maxManifestBytes else {
                throw MediaArtifactPackageValidationError.manifestTooLarge
            }
            let url = directory.appendingPathComponent("attachments-manifest.json")
            try data.write(to: url, options: .withoutOverwriting)
            return manifest
        }
    }
}

/// Only the private sibling belongs to us until the exclusive rename succeeds.
enum AttachmentDirectory {
    static func publish<Result>(
        to destination: URL, conflict: any Error, populate: (URL) throws -> Result
    ) throws -> Result {
        try Task.checkCancellation()
        guard destination.isFileURL, !destination.path.utf8.contains(0) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let scratch = destination.deletingLastPathComponent()
            .appendingPathComponent(".attachments-\(UUID().uuidString)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(
            at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        do {
            try manager.createDirectory(
                at: scratch.appendingPathComponent("attachments", isDirectory: true),
                withIntermediateDirectories: false
            )
            let result = try populate(scratch)
            try Task.checkCancellation()
            guard renamex_np(scratch.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
                let code = errno
                if code == EEXIST || code == ENOTEMPTY { throw conflict }
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            return result
        } catch {
            try manager.removeItem(at: scratch)
            throw error
        }
    }
}
