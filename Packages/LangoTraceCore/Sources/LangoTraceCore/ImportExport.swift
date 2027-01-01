import CryptoKit
import Foundation

/// Portable snapshot of one entry (E10 export). Plaintext private user
/// main data — no credentials, no derived/diagnostic fields. Decoding tolerates
/// unknown future fields (JSONDecoder ignores extras), so older readers survive
/// newer packages on the same format version.
public struct PortableEntrySnapshot: Codable, Equatable, Sendable {
    public var id: String
    public var spaceID: String
    public var title: String
    public var body: String
    public var source: String
    public var scene: String
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String, spaceID: String, title: String, body: String, source: String, scene: String,
        createdAt: Date, updatedAt: Date
    ) {
        self.id = id
        self.spaceID = spaceID
        self.title = title
        self.body = body
        self.source = source
        self.scene = scene
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Portable snapshot of one deposited memory item (E10 export).
public struct PortableMemorySnapshot: Codable, Equatable, Sendable {
    public var id: String
    public var spaceID: String
    public var entryID: String?
    public var kind: String
    public var text: String
    public var note: String
    public var exampleTarget: String
    public var exampleNative: String
    public var difficulty: String
    public var review: PortableReviewProgress?
    public var createdAt: Date

    public init(
        id: String, spaceID: String, entryID: String?, kind: String, text: String, note: String,
        exampleTarget: String, exampleNative: String, difficulty: String, createdAt: Date,
        review: PortableReviewProgress? = nil
    ) {
        self.id = id
        self.spaceID = spaceID
        self.entryID = entryID
        self.kind = kind
        self.text = text
        self.note = note
        self.exampleTarget = exampleTarget
        self.exampleNative = exampleNative
        self.review = review
        self.difficulty = difficulty
        self.createdAt = createdAt
    }
}

/// Only the user-selected migration mode may map a file to a different space.
public enum PortableTransferMode: Int, Sendable {
    case sameSpace = 1
    case deviceMigration = 2
    case migrationWithReviews = 3

    public var isMigration: Bool { self != .sameSpace }
    public var includesReviewProgress: Bool { self == .migrationWithReviews }
}

public struct TransferLanguages: Codable, Equatable, Sendable {
    public let native: String
    public let target: String

    public init?(native: String, target: String) {
        guard LearningLanguage.supportedNativeLanguages.contains(where: { $0.code == native }),
              LearningLanguage.targetLanguages(excludingNativeCode: native).contains(where: { $0.code == target })
        else { return nil }
        self.native = native
        self.target = target
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let pair = try Self(
            native: values.decode(String.self, forKey: .native), target: values.decode(String.self, forKey: .target)
        ) else {
            throw DecodingError.dataCorruptedError(
                forKey: .target, in: values, debugDescription: "Unsupported transfer language pair"
            )
        }
        self = pair
    }

    /// Detect accidental metadata changes. A plaintext file has no authenticity guarantee.
    public func migrationChecksum(
        spaceID: String, payload: String, includesReviewProgress: Bool = false
    ) throws -> String {
        let format = includesReviewProgress ? "LangoTrace-v3" : "LangoTrace-v2"
        let bytes = try JSONEncoder().encode([format, spaceID, native, target, payload])
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }
}

/// Export package manifest: format version (gates import compatibility), the
/// DB schema version it was taken from (informational), the source space, object
/// counts, and a SHA-256 over the canonical payload for tamper/corruption checks.
public struct ExportManifest: Codable, Equatable, Sendable {
    public var formatVersion: Int
    public var schemaVersion: String
    public var spaceID: String
    public var entryCount: Int
    public var memoryCount: Int
    public var payloadChecksum: String
    public var languages: TransferLanguages?

    public init(
        formatVersion: Int, schemaVersion: String, spaceID: String, entryCount: Int, memoryCount: Int,
        payloadChecksum: String, languages: TransferLanguages? = nil
    ) {
        self.formatVersion = formatVersion
        self.schemaVersion = schemaVersion
        self.spaceID = spaceID
        self.entryCount = entryCount
        self.memoryCount = memoryCount
        self.payloadChecksum = payloadChecksum
        self.languages = languages
    }
}

/// A complete portable export package: manifest + private main-data
/// snapshots. Secrets (Keychain), derived indexes (FTS/vector), diagnostic logs,
/// and device-local state are deliberately absent (核心决策 9/12; spec 007 §4).
public struct PortableExportPackage: Codable, Equatable, Sendable {
    public var manifest: ExportManifest
    public var entries: [PortableEntrySnapshot]
    public var memories: [PortableMemorySnapshot]

    public init(manifest: ExportManifest, entries: [PortableEntrySnapshot], memories: [PortableMemorySnapshot]) {
        self.manifest = manifest
        self.entries = entries
        self.memories = memories
    }
}

/// Why the import was rejected without committing any changes.
public enum ImportRejectionReason: String, Equatable, Sendable {
    case malformed
    case checksumMismatch
    case unsupportedFormatVersion
    case previewChanged
    case destinationUnavailable
    case languageMismatch
    case wrongTransferMode
}

/// Preview of what an import would do, shown before the user confirms.
public struct ImportPreview: Equatable, Sendable {
    public var entryCount: Int
    public var memoryCount: Int
    public var spaceID: String

    public var includesReviewProgress: Bool
    /// Available only after checking the selected destination in a read snapshot.
    public var estimate: ImportResult?
    public var languages: TransferLanguages?

    public init(
        entryCount: Int, memoryCount: Int, spaceID: String, estimate: ImportResult? = nil,
        languages: TransferLanguages? = nil, includesReviewProgress: Bool = false
    ) {
        self.includesReviewProgress = includesReviewProgress
        self.languages = languages
        self.estimate = estimate
        self.entryCount = entryCount
        self.memoryCount = memoryCount
        self.spaceID = spaceID
    }
}

/// Outcome of a merge import (same-id rows are skipped, not overwritten).
public struct ImportResult: Equatable, Sendable {
    public var importedEntries: Int
    public var skippedEntries: Int
    public var importedMemories: Int
    public var skippedMemories: Int

    public init(importedEntries: Int, skippedEntries: Int, importedMemories: Int, skippedMemories: Int) {
        self.importedEntries = importedEntries
        self.skippedEntries = skippedEntries
        self.importedMemories = importedMemories
        self.skippedMemories = skippedMemories
    }
}

public enum LangoTraceExportChecksumError: Error, Equatable, Sendable {
    case entriesAfterMemories
}

/// Incremental v1 payload checksum writer.
///
/// The checksum format is intentionally identical to `payloadChecksum` below.
/// It hashes the canonical JSON array of entries followed immediately by the
/// canonical JSON array of memories, while keeping only one encoded snapshot in
/// memory at a time.
public struct LangoTraceExportPayloadHasher: Sendable {
    private var hasher = SHA256()
    private var entryStarted = false
    private var memoryStarted = false
    private var entriesClosed = false

    public init() {
        hasher.update(data: Data("[".utf8))
    }

    public mutating func appendEntry(_ entry: PortableEntrySnapshot) throws {
        guard !entriesClosed else { throw LangoTraceExportChecksumError.entriesAfterMemories }
        entryStarted = try appendCanonicalElement(entry, wasStarted: entryStarted)
    }

    public mutating func appendMemory(_ memory: PortableMemorySnapshot) throws {
        if !entriesClosed {
            hasher.update(data: Data("][".utf8))
            entriesClosed = true
        }
        memoryStarted = try appendCanonicalElement(memory, wasStarted: memoryStarted)
    }

    public func finalize() -> String {
        var copy = self
        if !copy.entriesClosed {
            copy.hasher.update(data: Data("][".utf8))
            copy.entriesClosed = true
        }
        copy.hasher.update(data: Data("]".utf8))
        return copy.hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private mutating func appendCanonicalElement(_ value: some Encodable, wasStarted: Bool) throws -> Bool {
        if wasStarted {
            hasher.update(data: Data(",".utf8))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let wrapped = try encoder.encode([value])
        hasher.update(data: Data(wrapped.dropFirst().dropLast()))
        return true
    }
}

/// Shared export-format constants + canonical checksum (used by writer + reader).
public enum LangoTraceExportFormat {
    /// Bumped only on incompatible package layout changes. Import rejects higher.
    public static let currentFormatVersion = PortableTransferMode.migrationWithReviews.rawValue

    /// Deterministic SHA-256 (hex) over the payload snapshots — sorted by id so
    /// the checksum is stable regardless of row order.
    public static func payloadChecksum(entries: [PortableEntrySnapshot], memories: [PortableMemorySnapshot]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        let sortedEntries = entries.sorted { $0.id < $1.id }
        let sortedMemories = memories.sorted { $0.id < $1.id }
        let entryData = (try? encoder.encode(sortedEntries)) ?? Data()
        let memoryData = (try? encoder.encode(sortedMemories)) ?? Data()
        var hasher = SHA256()
        hasher.update(data: entryData)
        hasher.update(data: memoryData)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
