import Foundation
import GRDB
import LangoTraceCore

extension GRDBReadingLibraryRepository {
    func escapedLikePattern(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }
}

extension GRDBReadingLibraryRepository {
    struct ReadingLibraryQueryParts {
        var conditions: [String]
        var arguments: StatementArguments
    }

    func readingLibraryQueryParts(spaceID: String, request: ReadingLibraryPageRequest) -> ReadingLibraryQueryParts {
        var conditions = ["d.space_id = ?", "d.library_status = 'active'"]
        var arguments: StatementArguments = [spaceID]
        if request.filter == .favoritesOnly {
            conditions.append("d.is_favorite = 1")
        }
        if let search = request.search {
            conditions.append("""
            (
                LOWER(d.title) LIKE ? ESCAPE '\\'
                OR LOWER(COALESCE(si.indexed_body_excerpt, '')) LIKE ? ESCAPE '\\'
            )
            """)
            let pattern = "%\(escapedLikePattern(search.normalized.lowercased()))%"
            arguments += [pattern, pattern]
        }
        if let collectionTitle = request.collectionTitle {
            conditions.append("""
            EXISTS (
                SELECT 1
                FROM reading_document_collections dc
                JOIN reading_collections c ON c.id = dc.collection_id
                WHERE dc.document_id = d.id
                  AND dc.space_id = d.space_id
                  AND c.space_id = d.space_id
                  AND c.deleted_at IS NULL
                  AND c.title_normalized = ?
            )
            """)
            arguments += [collectionTitle.lowercased()]
        }
        if let tagName = request.tagName {
            conditions.append("""
            EXISTS (
                SELECT 1
                FROM reading_document_tags dt
                JOIN reading_tags t ON t.id = dt.tag_id
                WHERE dt.document_id = d.id
                  AND dt.space_id = d.space_id
                  AND t.space_id = d.space_id
                  AND t.deleted_at IS NULL
                  AND t.name_normalized = ?
            )
            """)
            arguments += [tagName.lowercased()]
        }
        if let cursor = request.cursor {
            let updatedAt = cursor.updatedAt.timeIntervalSince1970
            if let lastOpenedAt = cursor.lastOpenedAt {
                let openedAt = lastOpenedAt.timeIntervalSince1970
                conditions.append("""
                (
                    d.last_opened_at IS NULL
                    OR d.last_opened_at < ?
                    OR (
                        d.last_opened_at = ? AND (
                            d.updated_at < ?
                            OR (d.updated_at = ? AND (
                                d.title > ?
                                OR (d.title = ? AND d.id > ?)
                            ))
                        )
                    )
                )
                """)
                arguments += [openedAt, openedAt, updatedAt, updatedAt, cursor.title, cursor.title, cursor.id]
            } else {
                conditions.append("""
                d.last_opened_at IS NULL AND (
                    d.updated_at < ?
                    OR (d.updated_at = ? AND (
                        d.title > ?
                        OR (d.title = ? AND d.id > ?)
                    ))
                )
                """)
                arguments += [updatedAt, updatedAt, cursor.title, cursor.title, cursor.id]
            }
        }
        return ReadingLibraryQueryParts(conditions: conditions, arguments: arguments)
    }

    func readingLibraryPageCursor(from row: Row) -> ReadingLibraryPageCursor {
        ReadingLibraryPageCursor(
            lastOpenedAt: (row["last_opened_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"] as Double),
            title: row["title"],
            id: row["id"]
        )
    }

    func deletedLibraryPageCursor(from row: Row) -> ReadingDeletedLibraryPageCursor {
        ReadingDeletedLibraryPageCursor(
            deletedAt: (row["deleted_at"] as Double?).map(Date.init(timeIntervalSince1970:)),
            updatedAt: Date(timeIntervalSince1970: row["updated_at"] as Double),
            title: row["title"],
            id: row["id"]
        )
    }

    func readingLibraryFacets(spaceID: String, db: Database) throws -> (collections: [String], tags: [String]) {
        let collections = try String.fetchAll(
            db,
            sql: """
            SELECT DISTINCT c.title
            FROM reading_collections c
            JOIN reading_document_collections dc ON dc.collection_id = c.id AND dc.space_id = c.space_id
            JOIN reading_documents d ON d.id = dc.document_id AND d.space_id = dc.space_id
            WHERE c.space_id = ? AND c.deleted_at IS NULL AND d.library_status = 'active'
            ORDER BY c.title COLLATE NOCASE ASC
            """,
            arguments: [spaceID]
        )
        let tags = try String.fetchAll(
            db,
            sql: """
            SELECT DISTINCT t.name
            FROM reading_tags t
            JOIN reading_document_tags dt ON dt.tag_id = t.id AND dt.space_id = t.space_id
            JOIN reading_documents d ON d.id = dt.document_id AND d.space_id = dt.space_id
            WHERE t.space_id = ? AND t.deleted_at IS NULL AND d.library_status = 'active'
            ORDER BY t.name COLLATE NOCASE ASC
            """,
            arguments: [spaceID]
        )
        return (collections, tags)
    }
}
