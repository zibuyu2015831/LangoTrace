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
    case byteLimitExceeded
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
    private let readingRepository: GRDBReadingLibraryRepository
    /// Informational DB schema version stamped into the manifest. Keep this
    /// tied to the migration head so export diagnostics cannot drift.
    public static let schemaVersion = AppDatabase.currentSchemaVersion

    public init(database: AppDatabase) {
        databaseQueue = database.databaseQueue
        readingRepository = GRDBReadingLibraryRepository(database: database)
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
            var readingDocuments: [PortableReadingDocumentSnapshot] = []
            try PortableReadingRows(db, spaceID: spaceID).forEach { readingDocuments.append($0) }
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
    /// If a byte limit is set, no chunk crosses it. Discard any prefix on failure.
    public func writeExportPackage(
        spaceID: String,
        mode: PortableTransferMode = .sameSpace,
        chunkSize: Int = 64 * 1024,
        byteLimit: Int? = nil,
        write: @escaping @Sendable (Data) throws -> Void
    ) async throws -> ExportStreamResult {
        guard chunkSize > 0 else { throw ExportStreamError.invalidChunkSize }
        if let byteLimit, byteLimit <= 0 { throw ExportStreamError.byteLimitExceeded }

        return try await databaseQueue.read { db in
            let origin = try Self.requireActiveSpace(spaceID, in: db)
            let languages = mode.isMigration ? origin : nil
            guard mode == .sameSpace || languages != nil else { throw ImportError(reason: .languageMismatch) }
            let rows = PortableMemoryRows(mode: mode)
            let reading = try PortableReadingRows(db, spaceID: spaceID)
            if let byteLimit {
                try Self.checkTextBudget(in: db, spaceID: spaceID, reading: reading, limit: byteLimit)
            }
            let scan = try Self.scanExportPayload(in: db, spaceID: spaceID, rows: rows, reading: reading)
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
            var writer = ExportChunkWriter(chunkSize: chunkSize, byteLimit: byteLimit, write: write)
            try Self.writeExportPayload(
                in: db, manifest: manifest, rows: rows, reading: reading, to: &writer
            )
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
        return try await prepareVerified(package, expectedSpaceID: expectedSpaceID, mode: mode)
    }

    /// The reader returns up to the requested byte count, or nil at EOF.
    /// Only the selected rows and occupied IDs outlive this preparation.
    public func prepareImport(
        byteLimit: Int, expectedSpaceID: String, mode: PortableTransferMode = .sameSpace,
        read: @escaping @Sendable (Int) throws -> Data?
    ) async throws -> PreparedLocalImport {
        let package = try PortablePackageReader(byteLimit: byteLimit, read: read).decode()
        let verified = try Self.verify(package, mode: mode)
        return try await prepareVerified(verified, expectedSpaceID: expectedSpaceID, mode: mode)
    }

    private func prepareVerified(
        _ package: PortableExportPackage, expectedSpaceID: String, mode: PortableTransferMode
    ) async throws -> PreparedLocalImport {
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
            try Self.checkDestination(
                expectedSpaceID, for: package.manifest, documents: package.readingDocuments, in: db
            )
            return try ImportSelection(package, checking: db)
        }
        let estimate = selection.estimate
        preview.estimate = estimate
        guard estimate.importedEntries > 0 || estimate.importedMemories > 0 ||
            estimate.importedReadingDocuments > 0
        else {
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
            try Self.checkDestination(
                destination, for: selection.manifest, documents: selection.readingDocuments, in: db
            )
            try selection.recheckSkipped(in: db)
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
                    if try readingRepository.insertPortableDocument(document, into: destination, db: db) {
                        importedReadingDocuments += 1
                    }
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
        in db: Database, spaceID: String, rows: PortableMemoryRows, reading: PortableReadingRows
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

        try reading.forEach { document in
            try payloadHasher.appendReadingDocument(document)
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
        manifest: ExportManifest,
        rows: PortableMemoryRows,
        reading: PortableReadingRows,
        to writer: inout ExportChunkWriter
    ) throws {
        let arguments: StatementArguments = [manifest.spaceID]
        try writer.appendUTF8("{\"entries\":[")
        try appendEntries(in: db, arguments: arguments, to: &writer)
        try writer.appendUTF8("],\"manifest\":")
        try writer.append(encodeCompact(manifest))
        try writer.appendUTF8(",\"memories\":[")
        try appendMemories(in: db, rows: rows, arguments: arguments, to: &writer)
        try writer.appendUTF8("],\"readingDocuments\":[")
        var first = true
        try reading.forEach { document in
            if !first { try writer.appendUTF8(",") }
            first = false
            try writer.append(encodeCompact(document))
        }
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

    static let entryFilter = "space_id = ? AND deleted_at IS NULL"

    /// A lower bound, never the admission check. Only count text that always
    /// appears in JSON. Escaping, metadata and optional fields can add bytes.
    static func checkTextBudget(in db: Database, spaceID: String, reading: PortableReadingRows, limit: Int) throws {
        guard let readingBytes = reading.textBytes,
              try String.fetchOne(db, sql: "PRAGMA encoding") == "UTF-8" else { return }
        guard readingBytes <= limit else { throw ExportStreamError.byteLimitExceeded }
        var remaining = limit - readingBytes
        let queries = [
            """
            SELECT SUM(octet_length(title) + octet_length(body) + octet_length(scene))
            FROM entries WHERE \(entryFilter)
            """,
            """
            SELECT SUM(octet_length(m.text) + octet_length(m.note)
                       + octet_length(m.example_target) + octet_length(m.example_native))
            FROM memory_items m WHERE \(PortableMemoryRows.filter)
            """,
        ]
        for sql in queries {
            try Task.checkCancellation()
            let bytes = try Int.fetchOne(db, sql: sql, arguments: [spaceID]) ?? 0
            guard bytes <= remaining else { throw ExportStreamError.byteLimitExceeded }
            remaining -= bytes
        }
    }

    static func entryExportSQL(orderByID: Bool) -> String {
        """
        SELECT id, space_id, title, body, source, scene, created_at, updated_at
        FROM entries WHERE \(entryFilter)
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
        return try verify(package, mode: mode)
    }

    static func verify(_ package: PortableExportPackage, mode: PortableTransferMode) throws -> PortableExportPackage {
        try Task.checkCancellation()
        let manifest = package.manifest
        guard let format = PortableTransferMode(rawValue: manifest.formatVersion) else {
            throw ImportError(reason: .unsupportedFormatVersion)
        }
        guard format == mode else { throw ImportError(reason: .wrongTransferMode) }
        guard (manifest.languages != nil) == (mode.isMigration) else {
            throw ImportError(reason: .malformed)
        }
        let payload: String
        do {
            payload = try PortableImportChecksum.compute(package)
        } catch is EncodingError {
            throw ImportError(reason: .malformed)
        }
        let checksum = try manifest.languages?.migrationChecksum(
            spaceID: manifest.spaceID, payload: payload, includesReviewProgress: mode.includesReviewProgress
        ) ?? payload
        try Task.checkCancellation()
        guard checksum == package.manifest.payloadChecksum else {
            throw ImportError(reason: .checksumMismatch)
        }
        return try validatedPackage(package, mode: mode)
    }

    static func checkDestination(
        _ id: String, for manifest: ExportManifest, documents: [PortableReadingDocumentSnapshot], in db: Database
    ) throws {
        let languages = try requireActiveSpace(id, in: db)
        if let origin = manifest.languages, origin != languages { throw ImportError(reason: .languageMismatch) }
        guard documents.allSatisfy({ $0.targetLanguageCode == languages?.target }) else {
            throw ImportError(reason: .languageMismatch)
        }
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
        StorageText.isBindable(id) && !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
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
                  StorageText.isBindable(entry.title, entry.body, entry.scene),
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
                  StorageText.isBindable(
                      memory.text, memory.note, memory.exampleTarget, memory.exampleNative, memory.entryID
                  ),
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
                  StorageText.isBindable(document.title, document.body, document.targetLanguageCode),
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

/// Error carrying the import rejection reason.
public struct ImportError: Error, Equatable, Sendable {
    public var reason: ImportRejectionReason
    public init(reason: ImportRejectionReason) {
        self.reason = reason
    }
}
