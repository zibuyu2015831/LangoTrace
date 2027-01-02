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

public enum PortableReadingDocumentSnapshotError: Error, Equatable, Sendable {
    case invalidIdentifier
    case emptyBody
    case unsupportedSourceFormat
    case invalidRevision
    case invalidProgress
}

/// Inline reading-document main data included in a portable transfer. Managed
/// files and derived reading objects stay outside this snapshot.
public struct PortableReadingDocumentSnapshot: Codable, Equatable, Sendable {
    public var id: String
    public var spaceID: String
    public var title: String
    public var body: String
    public var sourceFormat: String
    public var targetLanguageCode: String
    public var contentRevision: Int
    public var structureVersion: Int
    public var readingProgressPercent: Int?
    public var lastReadBlockIndex: Int?
    public var lastReadCharacterOffset: Int?
    public var lastReadStructureVersion: Int?
    public var lastReadContentRevision: Int?
    public var readCompletedAt: Date?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        spaceID: String,
        title: String,
        body: String,
        sourceFormat: String,
        targetLanguageCode: String,
        contentRevision: Int,
        structureVersion: Int,
        readingProgressPercent: Int?,
        lastReadBlockIndex: Int?,
        lastReadCharacterOffset: Int?,
        lastReadStructureVersion: Int?,
        lastReadContentRevision: Int?,
        readCompletedAt: Date?,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.spaceID = spaceID
        self.title = title
        self.body = body
        self.sourceFormat = sourceFormat
        self.targetLanguageCode = targetLanguageCode
        self.contentRevision = contentRevision
        self.structureVersion = structureVersion
        self.readingProgressPercent = readingProgressPercent
        self.lastReadBlockIndex = lastReadBlockIndex
        self.lastReadCharacterOffset = lastReadCharacterOffset
        self.lastReadStructureVersion = lastReadStructureVersion
        self.lastReadContentRevision = lastReadContentRevision
        self.readCompletedAt = readCompletedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public func validated() throws -> Self {
        guard !id.utf8.contains(0), !spaceID.utf8.contains(0),
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !spaceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw PortableReadingDocumentSnapshotError.invalidIdentifier }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PortableReadingDocumentSnapshotError.emptyBody
        }
        guard ["pastedText", "plainText", "markdown"].contains(sourceFormat) else {
            throw PortableReadingDocumentSnapshotError.unsupportedSourceFormat
        }
        guard (1 ..< Int.max).contains(contentRevision), (1 ..< Int.max).contains(structureVersion) else {
            throw PortableReadingDocumentSnapshotError.invalidRevision
        }
        if let percent = readingProgressPercent, !(0 ... 100).contains(percent) {
            throw PortableReadingDocumentSnapshotError.invalidProgress
        }
        switch (lastReadBlockIndex, lastReadCharacterOffset, lastReadStructureVersion, lastReadContentRevision) {
        case (nil, nil, nil, nil):
            break // Older documents can carry only a percentage.
        case let (block?, offset?, structure?, revision?):
            guard readingProgressPercent != nil, block >= 0, offset >= 0,
                  (1 ... structureVersion).contains(structure), (1 ... contentRevision).contains(revision)
            else { throw PortableReadingDocumentSnapshotError.invalidProgress }
        default:
            throw PortableReadingDocumentSnapshotError.invalidProgress
        }
        return self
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
    public var readingDocumentCount: Int
    public var payloadChecksum: String
    public var languages: TransferLanguages?

    public init(
        formatVersion: Int, schemaVersion: String, spaceID: String, entryCount: Int, memoryCount: Int,
        payloadChecksum: String, languages: TransferLanguages? = nil, readingDocumentCount: Int = 0
    ) {
        self.formatVersion = formatVersion
        self.schemaVersion = schemaVersion
        self.spaceID = spaceID
        self.entryCount = entryCount
        self.memoryCount = memoryCount
        self.readingDocumentCount = readingDocumentCount
        self.payloadChecksum = payloadChecksum
        self.languages = languages
    }

    private enum CodingKeys: String, CodingKey {
        case formatVersion, schemaVersion, spaceID, entryCount, memoryCount, readingDocumentCount
        case payloadChecksum, languages
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = try values.decode(Int.self, forKey: .formatVersion)
        schemaVersion = try values.decode(String.self, forKey: .schemaVersion)
        spaceID = try values.decode(String.self, forKey: .spaceID)
        entryCount = try values.decode(Int.self, forKey: .entryCount)
        memoryCount = try values.decode(Int.self, forKey: .memoryCount)
        readingDocumentCount = try values.decodeIfPresent(Int.self, forKey: .readingDocumentCount) ?? 0
        payloadChecksum = try values.decode(String.self, forKey: .payloadChecksum)
        languages = try values.decodeIfPresent(TransferLanguages.self, forKey: .languages)
    }
}

/// A complete portable export package: manifest + private main-data
/// snapshots. Secrets (Keychain), derived indexes (FTS/vector), diagnostic logs,
/// and device-local state are deliberately absent (核心决策 9/12; spec 007 §4).
public struct PortableExportPackage: Codable, Equatable, Sendable {
    public var manifest: ExportManifest
    public var entries: [PortableEntrySnapshot]
    public var memories: [PortableMemorySnapshot]
    public var readingDocuments: [PortableReadingDocumentSnapshot]

    public init(
        manifest: ExportManifest,
        entries: [PortableEntrySnapshot],
        memories: [PortableMemorySnapshot],
        readingDocuments: [PortableReadingDocumentSnapshot] = []
    ) {
        self.manifest = manifest
        self.entries = entries
        self.memories = memories
        self.readingDocuments = readingDocuments
    }

    private enum CodingKeys: String, CodingKey { case manifest, entries, memories, readingDocuments }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        manifest = try values.decode(ExportManifest.self, forKey: .manifest)
        entries = try values.decode([PortableEntrySnapshot].self, forKey: .entries)
        memories = try values.decode([PortableMemorySnapshot].self, forKey: .memories)
        readingDocuments = try values.decodeIfPresent(
            [PortableReadingDocumentSnapshot].self, forKey: .readingDocuments
        ) ?? []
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
    public var readingDocumentCount: Int
    public var spaceID: String

    public var includesReviewProgress: Bool
    /// Available only after checking the selected destination in a read snapshot.
    public var estimate: ImportResult?
    public var languages: TransferLanguages?

    public init(
        entryCount: Int, memoryCount: Int, spaceID: String, estimate: ImportResult? = nil,
        languages: TransferLanguages? = nil, includesReviewProgress: Bool = false, readingDocumentCount: Int = 0
    ) {
        self.includesReviewProgress = includesReviewProgress
        self.languages = languages
        self.estimate = estimate
        self.entryCount = entryCount
        self.readingDocumentCount = readingDocumentCount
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
    public var importedReadingDocuments: Int
    public var skippedReadingDocuments: Int

    public init(
        importedEntries: Int,
        skippedEntries: Int,
        importedMemories: Int,
        skippedMemories: Int,
        importedReadingDocuments: Int = 0,
        skippedReadingDocuments: Int = 0
    ) {
        self.importedEntries = importedEntries
        self.skippedEntries = skippedEntries
        self.importedMemories = importedMemories
        self.skippedMemories = skippedMemories
        self.importedReadingDocuments = importedReadingDocuments
        self.skippedReadingDocuments = skippedReadingDocuments
    }
}

public enum LangoTraceExportChecksumError: Error, Equatable, Sendable {
    case entriesAfterMemories
}

/// Incremental v1 payload checksum writer.
///
/// The checksum format is intentionally identical to `payloadChecksum` below.
/// It hashes the canonical JSON array of entries followed immediately by the
/// canonical JSON array of memories, then the reading documents array only
/// when non-empty. Only one encoded snapshot is held at a time.
public struct LangoTraceExportPayloadHasher: Sendable {
    private static let comma = Data(",".utf8)
    private let encoder: JSONEncoder
    private var hasher = SHA256()
    private var entryStarted = false
    private var memoryStarted = false
    private var readingDocumentStarted = false
    private var entriesClosed = false
    private var memoriesClosed = false

    public init() {
        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        hasher.update(data: Data("[".utf8))
    }

    public mutating func appendEntry(_ entry: PortableEntrySnapshot) throws {
        guard !entriesClosed else { throw LangoTraceExportChecksumError.entriesAfterMemories }
        entryStarted = try appendCanonicalElement(entry, wasStarted: entryStarted)
    }

    public mutating func appendMemory(_ memory: PortableMemorySnapshot) throws {
        guard !readingDocumentStarted else { throw LangoTraceExportChecksumError.entriesAfterMemories }
        closeEntriesIfNeeded()
        memoryStarted = try appendCanonicalElement(memory, wasStarted: memoryStarted)
    }

    public mutating func appendReadingDocument(_ document: PortableReadingDocumentSnapshot) throws {
        closeEntriesIfNeeded()
        if !memoriesClosed {
            hasher.update(data: Data("][".utf8))
            memoriesClosed = true
        }
        readingDocumentStarted = try appendCanonicalElement(document, wasStarted: readingDocumentStarted)
    }

    public func finalize() -> String {
        var copy = self
        copy.closeEntriesIfNeeded()
        if !copy.memoriesClosed {
            copy.hasher.update(data: Data("]".utf8))
            copy.memoriesClosed = true
        }
        if copy.readingDocumentStarted {
            copy.hasher.update(data: Data("]".utf8))
        }
        return copy.hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private mutating func closeEntriesIfNeeded() {
        guard !entriesClosed else { return }
        hasher.update(data: Data("][".utf8))
        entriesClosed = true
    }

    private mutating func appendCanonicalElement(_ value: some Encodable, wasStarted: Bool) throws -> Bool {
        let encoded = try encoder.encode(value)
        if wasStarted { hasher.update(data: Self.comma) }
        hasher.update(data: encoded)
        return true
    }
}

/// Shared export-format constants + canonical checksum (used by writer + reader).
public enum LangoTraceExportFormat {
    /// Bumped only on incompatible package layout changes. Import rejects higher.
    public static let currentFormatVersion = PortableTransferMode.migrationWithReviews.rawValue

    /// Deterministic SHA-256 (hex) over the payload snapshots — sorted by id so
    /// the checksum is stable regardless of row order.
    public static func payloadChecksum(
        entries: [PortableEntrySnapshot],
        memories: [PortableMemorySnapshot],
        readingDocuments: [PortableReadingDocumentSnapshot] = []
    ) -> String {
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
        if !readingDocuments.isEmpty {
            let sortedReadingDocuments = readingDocuments.sorted { $0.id < $1.id }
            hasher.update(data: (try? encoder.encode(sortedReadingDocuments)) ?? Data())
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
