import Foundation
import GRDB
import LangoTraceCore

public struct ExportStreamResult: Equatable, Sendable {
    public let entryCount: Int
    public let memoryCount: Int
    public let readingDocumentCount: Int
    public let payloadChecksum: String
    public let byteCount: Int

    public init(
        entryCount: Int,
        memoryCount: Int,
        payloadChecksum: String,
        byteCount: Int,
        readingDocumentCount: Int = 0
    ) {
        self.entryCount = entryCount
        self.memoryCount = memoryCount
        self.readingDocumentCount = readingDocumentCount
        self.payloadChecksum = payloadChecksum
        self.byteCount = byteCount
    }
}

public enum ExportStreamError: Error, Equatable, Sendable {
    case invalidChunkSize
}

/// The immutable import plan belongs to the file panel, never to a shared cache.
/// Only aggregate counts cross the presentation boundary. Consuming or dropping
/// this handle releases the validated rows, even on failure or cancellation.
public actor PreparedLocalImport {
    public nonisolated let preview: ImportPreview
    private var apply: (@Sendable () async throws -> ImportResult)?

    fileprivate init(preview: ImportPreview, apply: (@Sendable () async throws -> ImportResult)? = nil) {
        self.preview = preview
        self.apply = apply
    }

    public func confirm() async throws -> ImportResult {
        guard let operation = apply else { throw ImportError(reason: .previewChanged) }
        apply = nil
        try Task.checkCancellation()
        return try await operation()
    }
}

/// Plain JSON can contain private writing and deposited memories. Credentials,
/// generated caches, attachments and practice evidence stay out of this format.
/// Preview and import both validate the package before any data is applied.
public struct GRDBLocalExportService: @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter
    /// Informational DB schema version stamped into the manifest. Keep this
    /// tied to the migration head so export diagnostics cannot drift.
    public static let schemaVersion = AppDatabase.currentSchemaVersion

    public init(database: AppDatabase) {
        databaseQueue = database.databaseQueue
    }

    public func exportPackage(spaceID: String) async throws -> PortableExportPackage {
        try await databaseQueue.read { db in
            try Self.requireActiveSpace(spaceID, in: db)
            let entries = try Row.fetchAll(
                db, sql: Self.entryExportSQL(orderByID: false), arguments: [spaceID]
            ).map(Self.entrySnapshot)
            let rows = PortableMemoryRows(mode: .sameSpace)
            let memories = try Row.fetchAll(
                db, sql: rows.select(orderByID: false), arguments: [spaceID]
            ).map(rows.snapshot)
            let readingDocuments = try Row.fetchAll(
                db, sql: Self.readingDocumentExportSQL, arguments: [spaceID]
            ).map(Self.readingDocumentSnapshot)
            let manifest = ExportManifest(
                formatVersion: PortableTransferMode.sameSpace.rawValue,
                schemaVersion: Self.schemaVersion,
                spaceID: spaceID,
                entryCount: entries.count,
                memoryCount: memories.count,
                payloadChecksum: LangoTraceExportFormat.payloadChecksum(
                    entries: entries, memories: memories, readingDocuments: readingDocuments
                ),
                readingDocumentCount: readingDocuments.count
            )
            return PortableExportPackage(
                manifest: manifest, entries: entries, memories: memories, readingDocuments: readingDocuments
            )
        }
    }

    public func exportPackageData(spaceID: String) async throws -> Data {
        let package = try await exportPackage(spaceID: spaceID)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(package)
    }

    /// Writes a same-space file by default. Device migration requires explicit selection.
    ///
    /// Both cursor passes run inside one database read snapshot. The first pass
    /// computes the legacy canonical checksum and counts, while the second pass
    /// emits the user-facing order without retaining all snapshots in memory.
    public func writeExportPackage(
        spaceID: String,
        mode: PortableTransferMode = .sameSpace,
        chunkSize: Int = 64 * 1024,
        write: @escaping @Sendable (Data) throws -> Void
    ) async throws -> ExportStreamResult {
        guard chunkSize > 0 else { throw ExportStreamError.invalidChunkSize }

        return try await databaseQueue.read { db in
            let origin = try Self.requireActiveSpace(spaceID, in: db)
            let languages = mode.isMigration ? origin : nil
            guard mode == .sameSpace || languages != nil else { throw ImportError(reason: .languageMismatch) }
            let rows = PortableMemoryRows(mode: mode)
            let scan = try Self.scanExportPayload(in: db, spaceID: spaceID, rows: rows)
            let manifest = try ExportManifest(
                formatVersion: mode.rawValue,
                schemaVersion: Self.schemaVersion,
                spaceID: spaceID,
                entryCount: scan.entryCount,
                memoryCount: scan.memoryCount,
                payloadChecksum: languages?.migrationChecksum(
                    spaceID: spaceID, payload: scan.payloadChecksum, includesReviewProgress: mode.includesReviewProgress
                ) ?? scan.payloadChecksum,
                languages: languages,
                readingDocumentCount: scan.readingDocumentCount
            )
            var writer = ExportChunkWriter(chunkSize: chunkSize, write: write)
            try Self.writeExportPayload(in: db, spaceID: spaceID, manifest: manifest, rows: rows, to: &writer)
            try writer.finish()
            return ExportStreamResult(
                entryCount: scan.entryCount,
                memoryCount: scan.memoryCount,
                payloadChecksum: manifest.payloadChecksum,
                byteCount: writer.byteCount,
                readingDocumentCount: scan.readingDocumentCount
            )
        }
    }

    /// Parses + verifies a package (format version, checksum) without writing.
    public func preview(packageData: Data) throws -> ImportPreview {
        let package = try Self.decodeAndVerify(packageData)
        return ImportPreview(
            entryCount: package.entries.count,
            memoryCount: package.memories.count,
            spaceID: package.manifest.spaceID,
            readingDocumentCount: package.readingDocuments.count
        )
    }

    /// Check only the space selected by the user, never a destination chosen by the file.
    public func preview(
        packageData: Data, expectedSpaceID: String, mode: PortableTransferMode = .sameSpace
    ) async throws -> ImportPreview {
        try await prepareImport(packageData: packageData, expectedSpaceID: expectedSpaceID, mode: mode).preview
    }

    /// Bind verified rows to this database and destination without holding a read
    /// transaction while the user decides. Do not retain a payload with no additions.
    public func prepareImport(
        packageData: Data, expectedSpaceID: String, mode: PortableTransferMode = .sameSpace
    ) async throws -> PreparedLocalImport {
        let package = try Self.decodeAndVerify(packageData, mode: mode)
        var preview = ImportPreview(
            entryCount: package.entries.count, memoryCount: package.memories.count,
            spaceID: package.manifest.spaceID,
            languages: package.manifest.languages,
            includesReviewProgress: mode.includesReviewProgress,
            readingDocumentCount: package.readingDocuments.count
        )
        if mode == .sameSpace, !preview.spaceID.utf8.elementsEqual(expectedSpaceID.utf8) {
            return PreparedLocalImport(preview: preview)
        }
        let selection = try await databaseQueue.read { db in
            try Self.checkDestination(expectedSpaceID, for: package.manifest, in: db)
            return try ImportSelection(package, checking: db)
        }
        let estimate = selection.estimate
        preview.estimate = estimate
        guard estimate.importedEntries > 0 || estimate.importedMemories > 0 || estimate.importedReadingDocuments > 0 else {
            return PreparedLocalImport(preview: preview)
        }
        return PreparedLocalImport(preview: preview) {
            try await applyVerified(selection, destination: expectedSpaceID, expectedResult: estimate)
        }
    }

    /// Object IDs stay stable across installations. Only space ownership is remapped.
    public func importPackage(
        packageData: Data, expectedSpaceID: String? = nil, expectedResult: ImportResult? = nil,
        mode: PortableTransferMode = .sameSpace
    ) async throws -> ImportResult {
        let package = try Self.decodeAndVerify(packageData, mode: mode)
        let destination = expectedSpaceID ?? package.manifest.spaceID
        switch mode {
        case .sameSpace:
            guard package.manifest.spaceID.utf8.elementsEqual(destination.utf8) else {
                throw ImportError(reason: .malformed)
            }
        case .deviceMigration, .migrationWithReviews:
            guard expectedSpaceID != nil, expectedResult != nil else { throw ImportError(reason: .malformed) }
        }
        let selection = ImportSelection(package)
        return try await applyVerified(selection, destination: destination, expectedResult: expectedResult)
    }

    private func applyVerified(
        _ selection: ImportSelection, destination: String, expectedResult: ImportResult?
    ) async throws -> ImportResult {
        try await databaseQueue.write { db in
            try Self.checkDestination(destination, for: selection.manifest, in: db)
            try selection.recheckSkipped(in: db)
            let destinationTarget = try Self.requireActiveSpace(destination, in: db)?.target
            guard selection.readingDocuments.allSatisfy({ $0.targetLanguageCode == destinationTarget }) else {
                throw ImportError(reason: .languageMismatch)
            }
            let readingRepository = GRDBReadingLibraryRepository(
                databaseWriter: databaseQueue,
                idGenerator: { "portable-\(UUID().uuidString)" }
            )
            var importedEntries = 0
            if !selection.entries.isEmpty {
                let statement = try db.makeStatement(sql: Self.insertEntrySQL)
                for entry in selection.entries {
                    try Task.checkCancellation()
                    try Self.insertEntry(entry, into: destination, using: statement)
                    importedEntries += db.changesCount
                }
            }
            var importedMemories = 0
            if !selection.memories.isEmpty {
                let statement = try db.makeStatement(sql: PortableMemoryRows.insertSQL)
                for memory in selection.memories {
                    try Task.checkCancellation()
                    try PortableMemoryRows.insert(memory, into: destination, using: statement)
                    importedMemories += db.changesCount
                }
            }
            var importedReadingDocuments = 0
            if !selection.readingDocuments.isEmpty {
                for document in selection.readingDocuments {
                    try Task.checkCancellation()
                    try readingRepository.insertPortableDocument(document, into: destination, db: db)
                    importedReadingDocuments += db.changesCount
                }
            }
            try Task.checkCancellation()
            let result = ImportResult(
                importedEntries: importedEntries,
                skippedEntries: selection.manifest.entryCount - importedEntries,
                importedMemories: importedMemories,
                skippedMemories: selection.manifest.memoryCount - importedMemories,
                importedReadingDocuments: importedReadingDocuments,
                skippedReadingDocuments: selection.manifest.readingDocumentCount - importedReadingDocuments
            )
            guard expectedResult == nil || expectedResult == result else {
                throw ImportError(reason: .previewChanged)
            }
            return result
        }
    }
}

private extension GRDBLocalExportService {
    static func scanExportPayload(
        in db: Database, spaceID: String, rows: PortableMemoryRows
    ) throws -> ExportScanResult {
        var payloadHasher = LangoTraceExportPayloadHasher()
        let arguments: StatementArguments = [spaceID]
        var entryCount = 0
        var memoryCount = 0
        var readingDocumentCount = 0

        let entryCursor = try Row.fetchCursor(db, sql: entryExportSQL(orderByID: true), arguments: arguments)
        while let row = try entryCursor.next() {
            try Task<Never, Never>.checkCancellation()
            try payloadHasher.appendEntry(entrySnapshot(from: row))
            entryCount += 1
        }

        let memoryCursor = try Row.fetchCursor(db, sql: rows.select(orderByID: true), arguments: arguments)
        while let row = try memoryCursor.next() {
            try Task<Never, Never>.checkCancellation()
            try payloadHasher.appendMemory(rows.snapshot(row))
            memoryCount += 1
        }

        let readingCursor = try Row.fetchCursor(db, sql: readingDocumentExportSQL, arguments: arguments)
        while let row = try readingCursor.next() {
            try Task<Never, Never>.checkCancellation()
            try payloadHasher.appendReadingDocument(readingDocumentSnapshot(from: row))
            readingDocumentCount += 1
        }

        return ExportScanResult(
            entryCount: entryCount,
            memoryCount: memoryCount,
            readingDocumentCount: readingDocumentCount,
            payloadChecksum: payloadHasher.finalize()
        )
    }

    static func writeExportPayload(
        in db: Database,
        spaceID: String,
        manifest: ExportManifest,
        rows: PortableMemoryRows,
        to writer: inout ExportChunkWriter
    ) throws {
        let arguments: StatementArguments = [spaceID]
        try writer.appendUTF8("{\"entries\":[")
        try appendEntries(in: db, arguments: arguments, to: &writer)
        try writer.appendUTF8("],\"manifest\":")
        try writer.append(encodeCompact(manifest))
        try writer.appendUTF8(",\"memories\":[")
        try appendMemories(in: db, rows: rows, arguments: arguments, to: &writer)
        try writer.appendUTF8("],\"readingDocuments\":[")
        try appendReadingDocuments(in: db, arguments: arguments, to: &writer)
        try writer.appendUTF8("]}")
    }

    static func appendEntries(
        in db: Database,
        arguments: StatementArguments,
        to writer: inout ExportChunkWriter
    ) throws {
        var first = true
        let cursor = try Row.fetchCursor(db, sql: entryExportSQL(orderByID: false), arguments: arguments)
        while let row = try cursor.next() {
            try Task<Never, Never>.checkCancellation()
            if !first {
                try writer.appendUTF8(",")
            }
            first = false
            try writer.append(encodeCompact(entrySnapshot(from: row)))
        }
    }

    static func appendMemories(
        in db: Database,
        rows: PortableMemoryRows,
        arguments: StatementArguments,
        to writer: inout ExportChunkWriter
    ) throws {
        var first = true
        let cursor = try Row.fetchCursor(db, sql: rows.select(orderByID: false), arguments: arguments)
        while let row = try cursor.next() {
            try Task<Never, Never>.checkCancellation()
            if !first {
                try writer.appendUTF8(",")
            }
            first = false
            try writer.append(encodeCompact(rows.snapshot(row)))
        }
    }

    static func appendReadingDocuments(
        in db: Database,
        arguments: StatementArguments,
        to writer: inout ExportChunkWriter
    ) throws {
        var first = true
        let cursor = try Row.fetchCursor(db, sql: readingDocumentExportSQL, arguments: arguments)
        while let row = try cursor.next() {
            try Task<Never, Never>.checkCancellation()
            if !first { try writer.appendUTF8(",") }
            first = false
            try writer.append(encodeCompact(readingDocumentSnapshot(from: row)))
        }
    }

    /// The v1 scan must match Swift String ordering, including decomposed Unicode IDs.
    /// The output pass retains chronological order for both tables.
    static let readingDocumentExportSQL = """
        SELECT id, space_id, title, body, source_format, target_language_code,
               content_revision, structure_version, reading_progress_percent,
               last_read_block_index, last_read_character_offset,
               last_read_structure_version, last_read_content_revision,
               read_completed_at, created_at, updated_at
        FROM reading_documents
        WHERE space_id = ? AND library_status = 'active'
          AND body_storage_kind = 'inline' AND body IS NOT NULL
          AND source_format IN ('pastedText', 'plainText', 'markdown')
        ORDER BY id COLLATE swiftCompare ASC
        """

    static func readingDocumentSnapshot(from row: Row) -> PortableReadingDocumentSnapshot {
        PortableReadingDocumentSnapshot(
            id: row["id"], spaceID: row["space_id"], title: row["title"], body: row["body"],
            sourceFormat: row["source_format"], targetLanguageCode: row["target_language_code"],
            contentRevision: row["content_revision"], structureVersion: row["structure_version"],
            readingProgressPercent: row["reading_progress_percent"],
            lastReadBlockIndex: row["last_read_block_index"],
            lastReadCharacterOffset: row["last_read_character_offset"],
            lastReadStructureVersion: row["last_read_structure_version"],
            lastReadContentRevision: row["last_read_content_revision"],
            readCompletedAt: (row["read_completed_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"])
        )
    }

    static func entryExportSQL(orderByID: Bool) -> String {
        """
        SELECT id, space_id, title, body, source, scene, created_at, updated_at
        FROM entries WHERE space_id = ? AND deleted_at IS NULL
        ORDER BY \(orderByID ? "id COLLATE swiftCompare ASC" : "created_at ASC, id ASC")
        """
    }

    static func entrySnapshot(from row: Row) -> PortableEntrySnapshot {
        PortableEntrySnapshot(
            id: row["id"], spaceID: row["space_id"], title: row["title"], body: row["body"],
            source: row["source"], scene: row["scene"],
            createdAt: Date(timeIntervalSince1970: row["created_at"]),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"])
        )
    }

    static func encodeCompact(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(value)
    }

    static func decodeAndVerify(
        _ data: Data, mode: PortableTransferMode = .sameSpace
    ) throws -> PortableExportPackage {
        try Task.checkCancellation()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let package = try? decoder.decode(PortableExportPackage.self, from: data) else {
            throw ImportError(reason: .malformed)
        }
        try Task.checkCancellation()
        let manifest = package.manifest
        guard let format = PortableTransferMode(rawValue: manifest.formatVersion) else {
            throw ImportError(reason: .unsupportedFormatVersion)
        }
        guard format == mode else { throw ImportError(reason: .wrongTransferMode) }
        guard (manifest.languages != nil) == (mode.isMigration) else {
            throw ImportError(reason: .malformed)
        }
        let payload = LangoTraceExportFormat.payloadChecksum(
            entries: package.entries, memories: package.memories, readingDocuments: package.readingDocuments
        )
        let checksum = try manifest.languages?.migrationChecksum(
            spaceID: manifest.spaceID, payload: payload, includesReviewProgress: mode.includesReviewProgress
        ) ?? payload
        try Task.checkCancellation()
        guard checksum == package.manifest.payloadChecksum else {
            throw ImportError(reason: .checksumMismatch)
        }
        return try validatedPackage(package, mode: mode)
    }

    static func checkDestination(_ id: String, for manifest: ExportManifest, in db: Database) throws {
        let languages = try requireActiveSpace(id, in: db)
        if let origin = manifest.languages, origin != languages { throw ImportError(reason: .languageMismatch) }
    }

    @discardableResult
    static func requireActiveSpace(_ spaceID: String, in db: Database) throws -> TransferLanguages? {
        try Task.checkCancellation()
        guard validIdentifier(spaceID), let row = try Row.fetchOne(
            db, sql: """
            SELECT native_language_code, target_language_code FROM language_spaces
            WHERE id = ? AND deleted_at IS NULL
            """, arguments: [spaceID]
        ) else { throw ImportError(reason: .destinationUnavailable) }
        return TransferLanguages(native: row["native_language_code"], target: row["target_language_code"])
    }

    static func validIdentifier(_ id: String) -> Bool {
        !id.utf8.contains(0) && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func validatedPackage(
        _ package: PortableExportPackage, mode: PortableTransferMode
    ) throws -> PortableExportPackage {
        let manifest = package.manifest
        guard validIdentifier(manifest.spaceID),
              manifest.entryCount == package.entries.count,
              manifest.memoryCount == package.memories.count,
              manifest.readingDocumentCount == package.readingDocuments.count
        else { throw ImportError(reason: .malformed) }

        var entryIDs = Set<String>()
        for entry in package.entries {
            try Task.checkCancellation()
            guard entry.spaceID.utf8.elementsEqual(manifest.spaceID.utf8), validIdentifier(entry.id),
                  entryIDs.insert(entry.id).inserted,
                  EntrySource(rawValue: entry.source) != nil,
                  !entry.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { throw ImportError(reason: .malformed) }
        }
        var result = package
        var memoryIDs = Set<String>()
        for (index, memory) in package.memories.enumerated() {
            try Task.checkCancellation()
            guard memory.spaceID.utf8.elementsEqual(manifest.spaceID.utf8), validIdentifier(memory.id),
                  memoryIDs.insert(memory.id).inserted,
                  (memory.review != nil) == mode.includesReviewProgress, memory.review?.isValid != false,
                  MemoryItemKind(rawValue: memory.kind) != nil,
                  LearningMemoryCandidate.Difficulty(rawValue: memory.difficulty) != nil
            else { throw ImportError(reason: .malformed) }
            // Earlier v1 exports could retain an ID for a soft-deleted source.
            // Keep Swift uniqueness, but a reference must match SQLite BINARY identity.
            if let entryID = memory.entryID, !entryIDs.containsExactIdentifier(entryID) {
                result.memories[index].entryID = nil
            }
        }
        var readingIDs = Set<String>()
        for document in package.readingDocuments {
            try Task.checkCancellation()
            guard document.spaceID.utf8.elementsEqual(manifest.spaceID.utf8),
                  readingIDs.insert(document.id).inserted,
                  LearningLanguage.find(code: document.targetLanguageCode) != nil
            else { throw ImportError(reason: .malformed) }
            do { _ = try document.validated() } catch { throw ImportError(reason: .malformed) }
        }
        return result
    }

    static let insertEntrySQL = """
    INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ON CONFLICT(id) DO NOTHING
    """

    static func insertEntry(_ entry: PortableEntrySnapshot, into spaceID: String, using statement: Statement) throws {
        try statement.execute(
            arguments: [
                entry.id, spaceID, entry.title, entry.body, entry.source, entry.scene,
                entry.createdAt.timeIntervalSince1970, entry.updatedAt.timeIntervalSince1970,
            ]
        )
    }
}

/// Retain only the rows to insert and the IDs already occupied at preview.
/// Direct imports have no prepared selection and still attempt every row.
private struct ImportSelection: Sendable {
    let manifest: ExportManifest
    let entries: [PortableEntrySnapshot]
    let memories: [PortableMemorySnapshot]
    let readingDocuments: [PortableReadingDocumentSnapshot]
    private let skippedEntries: [String]
    private let skippedMemories: [String]
    private let skippedReadingDocuments: [String]

    init(_ package: PortableExportPackage) {
        manifest = package.manifest
        entries = package.entries
        memories = package.memories
        readingDocuments = package.readingDocuments
        skippedEntries = []
        skippedMemories = []
        skippedReadingDocuments = []
    }

    init(_ package: PortableExportPackage, checking db: Database) throws {
        manifest = package.manifest
        (entries, skippedEntries) = try ImportTable.entries.partition(in: db, rows: package.entries, id: \.id)
        (memories, skippedMemories) = try ImportTable.memories.partition(in: db, rows: package.memories, id: \.id)
        (readingDocuments, skippedReadingDocuments) = try ImportTable.readingDocuments.partition(
            in: db, rows: package.readingDocuments, id: \.id
        )
        try Task.checkCancellation()
    }

    var estimate: ImportResult {
        ImportResult(
            importedEntries: entries.count, skippedEntries: skippedEntries.count,
            importedMemories: memories.count, skippedMemories: skippedMemories.count,
            importedReadingDocuments: readingDocuments.count,
            skippedReadingDocuments: skippedReadingDocuments.count
        )
    }

    /// Missing old conflicts invalidate the plan. New conflicts reduce the number
    /// inserted, which the existing post-write guard checks in the same transaction.
    func recheckSkipped(in db: Database) throws {
        try ImportTable.entries.requireOccupied(skippedEntries, in: db)
        try ImportTable.memories.requireOccupied(skippedMemories, in: db)
        try ImportTable.readingDocuments.requireOccupied(skippedReadingDocuments, in: db)
    }
}

private enum ImportTable: String {
    case entries
    case memories = "memory_items"
    case readingDocuments = "reading_documents"

    /// Include deleted and cross-space keys. Only IDs bound from the verified
    /// package can be returned. SQLite applies BINARY equality before Swift.
    func partition<Row>(
        in db: Database, rows: [Row], id: KeyPath<Row, String>
    ) throws -> ([Row], [String]) {
        var skipped = [String]()
        try batches(rows, id: id) { ids, predicate in
            let arguments = StatementArguments(ids)
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) \(predicate)", arguments: arguments)
            if count == ids.count {
                skipped.append(contentsOf: ids)
            } else if count != 0 {
                skipped += try String.fetchAll(db, sql: "SELECT id \(predicate)", arguments: arguments)
            }
        }
        if skipped.isEmpty { return (rows, []) }
        if skipped.count == rows.count { return ([], skipped) }
        // Validated packages reject Swift-equivalent duplicate IDs within each table.
        let occupied = Set(skipped)
        return (rows.filter { !occupied.contains($0[keyPath: id]) }, skipped)
    }

    func requireOccupied(_ skipped: [String], in db: Database) throws {
        try batches(skipped, id: \.self) { ids, predicate in
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) \(predicate)", arguments: StatementArguments(ids))
            guard count == ids.count else { throw ImportError(reason: .previewChanged) }
        }
    }

    private func batches<Row>(
        _ rows: [Row], id: KeyPath<Row, String>, check: ([String], String) throws -> Void
    ) throws {
        let batchSize = 400
        for start in stride(from: 0, to: rows.count, by: batchSize) {
            try Task.checkCancellation()
            let ids = rows[start ..< min(rows.count, start + batchSize)].map { $0[keyPath: id] }
            let placeholders = Array(repeating: "?", count: ids.count).joined(separator: ",")
            try check(ids, "FROM \(rawValue) WHERE id IN (\(placeholders))")
        }
    }
}

private extension Set<String> {
    func containsExactIdentifier(_ id: String) -> Bool {
        guard let index = firstIndex(of: id) else { return false }
        return self[index].utf8.elementsEqual(id.utf8)
    }
}

private struct ExportScanResult {
    let entryCount: Int
    let memoryCount: Int
    let readingDocumentCount: Int
    let payloadChecksum: String
}

private struct ExportChunkWriter {
    private let chunkSize: Int
    private let write: @Sendable (Data) throws -> Void
    private var buffer = Data()
    private(set) var byteCount = 0

    init(chunkSize: Int, write: @escaping @Sendable (Data) throws -> Void) {
        self.chunkSize = chunkSize
        self.write = write
        buffer.reserveCapacity(chunkSize)
    }

    mutating func appendUTF8(_ value: String) throws {
        try append(Data(value.utf8))
    }

    mutating func append(_ data: Data) throws {
        var offset = 0
        while offset < data.count {
            let available = chunkSize - buffer.count
            let length = min(available, data.count - offset)
            buffer.append(data.subdata(in: offset ..< offset + length))
            offset += length
            if buffer.count == chunkSize {
                try flush()
            }
        }
    }

    mutating func finish() throws {
        if !buffer.isEmpty {
            try flush()
        }
    }

    private mutating func flush() throws {
        guard !buffer.isEmpty else { return }
        let chunk = buffer
        buffer.removeAll(keepingCapacity: true)
        try write(chunk)
        byteCount += chunk.count
    }
}

/// Error carrying the import rejection reason.
public struct ImportError: Error, Equatable, Sendable {
    public var reason: ImportRejectionReason
    public init(reason: ImportRejectionReason) {
        self.reason = reason
    }
}
