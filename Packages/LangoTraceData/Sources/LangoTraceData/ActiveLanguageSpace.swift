import GRDB

extension Database {
    /// Check on the same connection and in the same transaction as the scoped read or write.
    func hasActiveLanguageSpace(_ id: String) throws -> Bool {
        guard StorageText.isBindable(id) else { return false }
        return try Bool.fetchOne(
            cachedStatement(sql: "SELECT 1 FROM language_spaces WHERE id = ? AND deleted_at IS NULL"),
            arguments: [id]
        ) == true
    }
}
