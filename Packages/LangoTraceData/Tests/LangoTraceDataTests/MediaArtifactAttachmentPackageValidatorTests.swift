import CryptoKit
import Foundation
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Media artifact attachment package validator")
struct MediaArtifactPackageValidatorTests {
    @Test("Validates an exported package and its file hashes")
    func validatesExportedPackage() async throws {
        let root = temporaryValidatorRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let attachments = root.appendingPathComponent("attachments", isDirectory: true)
        try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
        let content = Data("photo-content".utf8)
        let fileURL = attachments.appendingPathComponent("photo-1.jpg")
        try content.write(to: fileURL)
        let manifest = MediaArtifactExportManifest(
            spaceID: "space-1",
            files: [MediaArtifactExportFile(
                artifactID: "photo-1", artifactType: "entryPhotoOriginal", relativePath: "attachments/photo-1.jpg",
                mimeType: "image/jpeg", byteSize: Int64(content.count), contentHash: sha256(content)
            )]
        )
        try writeManifest(manifest, to: root)

        let validated = try await MediaArtifactAttachmentPackageValidator().validate(spaceID: "space-1", at: root)
        #expect(validated == manifest)
    }

    @Test("Rejects tampered content and leaves the package untouched")
    func rejectsChecksumMismatch() async throws {
        let root = try makePackage(content: Data("original".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("tampered".utf8).write(to: root.appendingPathComponent("attachments/file-1.jpg"))

        await #expect(throws: MediaArtifactPackageValidationError.checksumMismatch) {
            _ = try await MediaArtifactAttachmentPackageValidator().validate(at: root)
        }
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("attachments/file-1.jpg").path))
    }

    @Test("Rejects unsafe manifest paths before reading files")
    func rejectsTraversalPath() async throws {
        let root = temporaryValidatorRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let manifest = MediaArtifactExportManifest(
            spaceID: "space-1",
            files: [MediaArtifactExportFile(
                artifactID: "bad", artifactType: "entryPhotoOriginal", relativePath: "attachments/../outside.jpg",
                mimeType: "image/jpeg", byteSize: 1, contentHash: String(repeating: "0", count: 64)
            )]
        )
        try writeManifest(manifest, to: root)

        await #expect(throws: MediaArtifactPackageValidationError.unsafePath) {
            _ = try await MediaArtifactAttachmentPackageValidator().validate(at: root)
        }
    }

    @Test("Rejects missing files and mismatched spaces")
    func rejectsMissingFileAndSpaceMismatch() async throws {
        let root = try makePackage(content: Data("content".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        let validator = MediaArtifactAttachmentPackageValidator()
        await #expect(throws: MediaArtifactPackageValidationError.invalidSpace) {
            _ = try await validator.validate(spaceID: "space-2", at: root)
        }
        try FileManager.default.removeItem(at: root.appendingPathComponent("attachments/file-1.jpg"))
        await #expect(throws: MediaArtifactPackageValidationError.missingFile) {
            _ = try await validator.validate(at: root)
        }
    }

    @Test("Rejects an attachment whose declared size exceeds the configured per-file limit")
    func rejectsOversizedAttachmentFile() async throws {
        let root = try makePackage(content: Data("content".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        await #expect(throws: MediaArtifactPackageValidationError.fileBytesTooLarge) {
            _ = try await MediaArtifactAttachmentPackageValidator(maxFileBytes: 6).validate(at: root)
        }
        let validated = try await MediaArtifactAttachmentPackageValidator(maxFileBytes: 7).validate(at: root)
        #expect(validated.files.count == 1)
    }

    @Test("Rejects a package whose declared attachment total exceeds the configured limit")
    func rejectsOversizedAttachmentTotal() async throws {
        let root = try makePackage(content: Data("content".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        let manifestURL = root.appendingPathComponent("attachments-manifest.json")
        var object = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        object["files"] = [
            [
                "artifactID": "file-1", "artifactType": "entryPhotoOriginal",
                "relativePath": "attachments/file-1.jpg", "mimeType": "image/jpeg",
                "byteSize": 10, "contentHash": String(repeating: "0", count: 64),
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        try data.write(to: manifestURL, options: .atomic)

        await #expect(throws: MediaArtifactPackageValidationError.totalBytesTooLarge) {
            _ = try await MediaArtifactAttachmentPackageValidator(maxTotalBytes: 9).validate(at: root)
        }
        await #expect(throws: MediaArtifactPackageValidationError.invalidManifest) {
            _ = try await MediaArtifactAttachmentPackageValidator(maxTotalBytes: -1).validate(at: root)
        }
    }

    @Test("Rejects a manifest larger than the configured limit before decoding")
    func rejectsOversizedManifest() async throws {
        let root = try makePackage(content: Data("content".utf8))
        defer { try? FileManager.default.removeItem(at: root) }
        let manifestURL = root.appendingPathComponent("attachments-manifest.json")
        var object = try #require(
            JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
        )
        object["padding"] = String(repeating: "x", count: 512)
        try JSONSerialization.data(withJSONObject: object).write(to: manifestURL, options: .atomic)

        await #expect(throws: MediaArtifactPackageValidationError.manifestTooLarge) {
            _ = try await MediaArtifactAttachmentPackageValidator(maxManifestBytes: 128).validate(at: root)
        }
    }

    @Test("Rejects unsupported versions and duplicate artifact entries")
    func rejectsUnsupportedVersionAndDuplicates() async throws {
        let root = temporaryValidatorRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = MediaArtifactExportFile(
            artifactID: "duplicate", artifactType: "entryPhotoOriginal", relativePath: "attachments/duplicate.jpg",
            mimeType: "image/jpeg", byteSize: 0, contentHash: String(repeating: "0", count: 64)
        )
        try writeManifest(MediaArtifactExportManifest(formatVersion: 99, spaceID: "space-1", files: [file]), to: root)
        await #expect(throws: MediaArtifactPackageValidationError.unsupportedManifestVersion) {
            _ = try await MediaArtifactAttachmentPackageValidator().validate(at: root)
        }
        try writeManifest(MediaArtifactExportManifest(spaceID: "space-1", files: [file, file]), to: root)
        await #expect(throws: MediaArtifactPackageValidationError.invalidManifest) {
            _ = try await MediaArtifactAttachmentPackageValidator().validate(at: root)
        }
    }
}

private func makePackage(content: Data) throws -> URL {
    let root = temporaryValidatorRoot()
    let attachments = root.appendingPathComponent("attachments", isDirectory: true)
    try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: true)
    try content.write(to: attachments.appendingPathComponent("file-1.jpg"))
    let manifest = MediaArtifactExportManifest(
        spaceID: "space-1",
        files: [MediaArtifactExportFile(
            artifactID: "file-1", artifactType: "entryPhotoOriginal", relativePath: "attachments/file-1.jpg",
            mimeType: "image/jpeg", byteSize: Int64(content.count), contentHash: sha256(content)
        )]
    )
    try writeManifest(manifest, to: root)
    return root
}

private func writeManifest(_ manifest: MediaArtifactExportManifest, to root: URL) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try encoder.encode(manifest).write(to: root.appendingPathComponent("attachments-manifest.json"), options: .atomic)
}

private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func temporaryValidatorRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("logs", isDirectory: true)
        .appendingPathComponent("attachment-validator-\(UUID().uuidString)", isDirectory: true)
}
