import CryptoKit
import Foundation
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Media artifact attachment package stager")
struct MediaArtifactPackageStagerTests {
    @Test("Stages a validated attachment package without writing a database")
    func stagesValidatedPackage() async throws {
        let package = try makePackage(content: Data("photo-content".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }

        let manifest = try await MediaArtifactAttachmentPackageStager()
            .stage(spaceID: "space-1", packageDirectory: package, to: destination)

        #expect(manifest.spaceID == "space-1")
        #expect(manifest.files.count == 1)
        let photoURL = destination.appendingPathComponent("attachments/file-1.jpg")
        #expect(try Data(contentsOf: photoURL) == Data("photo-content".utf8))
        let stagedManifest = try Data(contentsOf: destination.appendingPathComponent("attachments-manifest.json"))
        #expect(try JSONDecoder().decode(MediaArtifactExportManifest.self, from: stagedManifest) == manifest)
    }

    @Test("Manifest symlinks cannot redirect reads")
    func rejectsLinkedManifest() async throws {
        let package = try makePackage(content: Data("photo".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let manifest = package.appendingPathComponent("attachments-manifest.json")
        let other = package.appendingPathComponent("other.json")
        try FileManager.default.moveItem(at: manifest, to: other)
        try FileManager.default.createSymbolicLink(at: manifest, withDestinationURL: other)
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        await #expect(throws: MediaArtifactPackageValidationError.unsafePath) {
            _ = try await MediaArtifactAttachmentPackageStager()
                .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Staged manifests fit the validated byte budget and exclude unlisted data")
    func preservesManifestBudget() async throws {
        let package = try makePackage(content: Data("photo".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let manifest = package.appendingPathComponent("attachments-manifest.json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: manifest)) as? [String: Any])
        object["extra"] = "omit"
        let compact = try JSONSerialization.data(withJSONObject: object)
        try compact.write(to: manifest)
        try Data("omit".utf8).write(to: package.appendingPathComponent("attachments/extra.jpg"))
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        let validator = MediaArtifactAttachmentPackageValidator(maxManifestBytes: compact.count)
        let snapshot = try await MediaArtifactAttachmentPackageStager(validator: validator)
            .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        let staged = try Data(contentsOf: destination.appendingPathComponent("attachments-manifest.json"))
        #expect(staged.count <= compact.count)
        let text = try #require(String(data: staged, encoding: .utf8))
        #expect(!text.contains("omit"))
        let extra = destination.appendingPathComponent("attachments/extra.jpg")
        #expect(!FileManager.default.fileExists(atPath: extra.path))
        try FileManager.default.removeItem(at: package)
        let validated = try await validator.validate(spaceID: "space-1", at: destination)
        #expect(validated == snapshot)
    }

    @Test("Mismatched spaces and files larger than declared leave no snapshot")
    func rejectsInvalidSource() async throws {
        let package = try makePackage(content: Data("photo".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        let stager = MediaArtifactAttachmentPackageStager()
        await #expect(throws: MediaArtifactPackageValidationError.invalidSpace) {
            _ = try await stager.stage(spaceID: "other", packageDirectory: package, to: destination)
        }
        try Data("larger".utf8).write(to: package.appendingPathComponent("attachments/file-1.jpg"))
        await #expect(throws: MediaArtifactPackageValidationError.byteSizeMismatch) {
            _ = try await stager.stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Rejects an existing staging destination without changing it")
    func rejectsExistingDestination() async throws {
        let package = try makePackage(content: Data("content".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let marker = destination.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: marker)

        await #expect(throws: MediaArtifactPackageStagingError.destinationExists) {
            _ = try await MediaArtifactAttachmentPackageStager()
                .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(try Data(contentsOf: marker) == Data("keep".utf8))
    }

    @Test("A snapshot must not be published inside its source")
    func refusesNestedDestination() async throws {
        let package = try makePackage(content: Data("source".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let destination = package.appendingPathComponent("attachments/snapshot", isDirectory: true)
        await #expect(throws: MediaArtifactPackageValidationError.unsafePath) {
            _ = try await MediaArtifactAttachmentPackageStager()
                .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("A missing manifest keeps its invalidManifest error")
    func missingManifest() async throws {
        let package = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: package) }
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        await #expect(throws: MediaArtifactPackageValidationError.invalidManifest) {
            _ = try await MediaArtifactAttachmentPackageValidator().validate(at: package)
        }
    }

    @Test("The staging directory excludes backup")
    func excludesBackup() async throws {
        let package = try makePackage(content: Data())
        defer { try? FileManager.default.removeItem(at: package) }
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        _ = try await MediaArtifactAttachmentPackageStager()
            .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        let values = try destination.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }

    @Test("A symlink in place of the attachment directory cannot redirect staging")
    func rejectsLinkedDirectory() async throws {
        let package = try makePackage(content: Data("original".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let folder = package.appendingPathComponent("attachments")
        let moved = package.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: moved)
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        await #expect(throws: MediaArtifactPackageValidationError.unsafePath) {
            _ = try await MediaArtifactAttachmentPackageStager()
                .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Derived audio cannot be staged as a primary attachment")
    func rejectsOtherArtifactTypes() async throws {
        let package = try makePackage(content: Data("original".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        let manifest = package.appendingPathComponent("attachments-manifest.json")
        let json = try String(contentsOf: manifest, encoding: .utf8)
        try Data(json.replacingOccurrences(of: "entryPhotoOriginal", with: "ttsSentenceAudio").utf8)
            .write(to: manifest)
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }
        await #expect(throws: MediaArtifactPackageStagingError.unsupportedArtifact) {
            _ = try await MediaArtifactAttachmentPackageStager()
                .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }

    @Test("Cancellation after populating a private directory removes only that directory")
    func cancelsBeforePublication() async throws {
        let root = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let destination = root.appendingPathComponent("snapshot")
        let task = Task {
            try AttachmentDirectory.publish(to: destination, conflict: CocoaError(.fileWriteFileExists)) { directory in
                try Data("partial".utf8).write(to: directory.appendingPathComponent("item"))
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test("A checksum failure leaves the destination unpublished")
    func rejectsTamperedPackageBeforeWriting() async throws {
        let package = try makePackage(content: Data("original".utf8))
        defer { try? FileManager.default.removeItem(at: package) }
        try Data("tampered".utf8).write(to: package.appendingPathComponent("attachments/file-1.jpg"))
        let destination = temporaryStagerRoot()
        defer { try? FileManager.default.removeItem(at: destination) }

        await #expect(throws: MediaArtifactPackageValidationError.checksumMismatch) {
            _ = try await MediaArtifactAttachmentPackageStager()
                .stage(spaceID: "space-1", packageDirectory: package, to: destination)
        }
        #expect(!FileManager.default.fileExists(atPath: destination.path))
    }
}

private func makePackage(content: Data) throws -> URL {
    let root = temporaryStagerRoot()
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
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
    try encoder.encode(manifest).write(to: root.appendingPathComponent("attachments-manifest.json"), options: .atomic)
    return root
}

private func sha256(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func temporaryStagerRoot() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("logs", isDirectory: true)
        .appendingPathComponent("attachment-stager-\(UUID().uuidString)", isDirectory: true)
}
