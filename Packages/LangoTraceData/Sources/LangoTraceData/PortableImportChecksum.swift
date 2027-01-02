import LangoTraceCore

/// Keep verification independent of the order in which a file lists each family.
/// The legacy array implementation remains the compatibility reference.
enum PortableImportChecksum {
    static func compute(_ package: PortableExportPackage) throws -> String {
        var hasher = LangoTraceExportPayloadHasher()
        try inOrder(package.entries, id: \.id) { try hasher.appendEntry($0) }
        try inOrder(package.memories, id: \.id) { try hasher.appendMemory($0) }
        try inOrder(package.readingDocuments, id: \.id) { try hasher.appendReadingDocument($0) }
        return hasher.finalize()
    }

    /// A reading export is already ordered. Other inputs only need a permutation
    /// of array indices, never a second array of full snapshots.
    static func inOrder<Row>(_ rows: [Row], id: (Row) -> String, _ consume: (Row) throws -> Void) throws {
        try Task.checkCancellation()
        let unordered = try rows.indices.dropFirst().contains { index in
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            return id(rows[index]) < id(rows[index - 1])
        }
        if unordered {
            var comparisons = 0
            let order = try rows.indices.sorted { left, right in
                comparisons += 1
                if comparisons.isMultiple(of: 256) { try Task.checkCancellation() }
                return id(rows[left]) < id(rows[right])
            }
            for index in order {
                try Task.checkCancellation()
                try consume(rows[index])
            }
        } else {
            for row in rows {
                try Task.checkCancellation()
                try consume(row)
            }
        }
        try Task.checkCancellation()
    }
}
