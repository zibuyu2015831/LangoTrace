import Foundation

public struct MediaArtifactExportFile: Codable, Equatable, Hashable, Sendable {
    public let artifactID: String
    public let artifactType: String
    public let relativePath: String
    public let mimeType: String
    public let byteSize: Int64
    public let contentHash: String

    public init(
        artifactID: String,
        artifactType: String,
        relativePath: String,
        mimeType: String,
        byteSize: Int64,
        contentHash: String
    ) {
        self.artifactID = artifactID
        self.artifactType = artifactType
        self.relativePath = relativePath
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.contentHash = contentHash
    }
}

public struct MediaArtifactExportManifest: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let formatVersion: Int
    public let spaceID: String
    public let files: [MediaArtifactExportFile]

    public init(
        formatVersion: Int = MediaArtifactExportManifest.currentVersion,
        spaceID: String,
        files: [MediaArtifactExportFile]
    ) {
        self.formatVersion = formatVersion
        self.spaceID = spaceID
        self.files = files
    }
}
