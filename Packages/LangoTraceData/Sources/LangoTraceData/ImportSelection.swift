import GRDB
import LangoTraceCore

/// Retain only the rows to insert and the IDs already occupied at preview.
/// Direct imports have no prepared selection and still attempt every row.
struct ImportSelection: Sendable {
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

    private static let batchSize = 400

    /// Include deleted and cross-space keys. Only IDs bound from the verified
    /// package can be returned. SQLite applies BINARY equality before Swift.
    func partition<Row>(
        in db: Database, rows: [Row], id: KeyPath<Row, String>
    ) throws -> ([Row], [String]) {
        try Task.checkCancellation()
        // Only a globally empty table is safe to skip. Check inside the same
        // snapshot as the preview, and still validate the insert count on commit.
        if rows.count > Self.batchSize {
            let occupied = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(rawValue))")
            if occupied == false { return (rows, []) }
        }
        var skipped = [String]()
        try batches(rows, id: id, in: db) { ids, query in
            let arguments = StatementArguments(ids)
            let count = try Int.fetchOne(query.count, arguments: arguments)
            if count == ids.count {
                skipped.append(contentsOf: ids)
            } else if count != 0 {
                skipped += try String.fetchAll(query.matching(in: db), arguments: arguments)
            }
        }
        if skipped.isEmpty { return (rows, []) }
        if skipped.count == rows.count { return ([], skipped) }
        // Validated packages reject Swift-equivalent duplicate IDs within each table.
        let occupied = Set(skipped)
        return (rows.filter { !occupied.contains($0[keyPath: id]) }, skipped)
    }

    func requireOccupied(_ skipped: [String], in db: Database) throws {
        try batches(skipped, id: \.self, in: db) { ids, query in
            let count = try Int.fetchOne(query.count, arguments: StatementArguments(ids))
            guard count == ids.count else { throw ImportError(reason: .previewChanged) }
        }
    }

    private func batches<Row>(
        _ rows: [Row], id: KeyPath<Row, String>, in db: Database, check: ([String], Query) throws -> Void
    ) throws {
        guard !rows.isEmpty else { return }
        try Task.checkCancellation()
        let width = min(rows.count, Self.batchSize)
        let full = try Query(self, width: width, in: db)
        for start in stride(from: 0, to: rows.count, by: width) {
            try Task.checkCancellation()
            let ids = rows[start ..< min(rows.count, start + width)].map { $0[keyPath: id] }
            let query = try ids.count == width ? full : Query(self, width: ids.count, in: db)
            try check(ids, query)
        }
    }

    /// Statements and bound IDs live only for this pass on this connection.
    private final class Query {
        let count: Statement
        private let predicate: String
        private var matches: Statement?

        init(_ table: ImportTable, width: Int, in db: Database) throws {
            let placeholders = Array(repeating: "?", count: width).joined(separator: ",")
            predicate = "FROM \(table.rawValue) WHERE id IN (\(placeholders))"
            count = try db.makeStatement(sql: "SELECT COUNT(*) \(predicate)")
        }

        func matching(in db: Database) throws -> Statement {
            if let matches { return matches }
            let statement = try db.makeStatement(sql: "SELECT id \(predicate)")
            matches = statement
            return statement
        }
    }
}
