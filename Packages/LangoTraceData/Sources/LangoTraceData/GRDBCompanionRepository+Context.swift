import Foundation
import GRDB
import LangoTraceCore

public extension GRDBCompanionRepository {
    internal static func validateRoute(_ db: Database, spaceID: String, sourceEntryID: String?) throws {
        // Validate the route even when this space already owns a conversation.
        guard StorageText.isBindable(spaceID, sourceEntryID), try Bool.fetchOne(
            db,
            sql: """
            SELECT EXISTS (
                SELECT 1 FROM language_spaces s
                WHERE s.id = ? AND s.deleted_at IS NULL
                  AND (? IS NULL OR EXISTS (
                      SELECT 1 FROM entries e
                      WHERE e.id = ? AND e.space_id = s.id AND e.deleted_at IS NULL
                  ))
            )
            """,
            arguments: [spaceID, sourceEntryID, sourceEntryID]
        ) == true else { throw CompanionLoadFailure.unavailable }
    }

    /// Language-space context the companion engine needs at send time (target /
    /// native language + the static onboarding level baseline). Kept in the Data
    /// layer so the App never touches GRDB directly.
    func languageContext(spaceID: String) throws -> CompanionLanguageContext? {
        guard StorageText.isBindable(spaceID) else { return nil }
        return try writer.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: """
                SELECT target_language_code, native_language_code, level FROM language_spaces
                WHERE id = ? AND deleted_at IS NULL
                """,
                arguments: [spaceID]
            ) else { return nil }
            return CompanionLanguageContext(
                targetLanguageCode: row["target_language_code"],
                nativeLanguageCode: row["native_language_code"],
                level: row["level"]
            )
        }
    }

    /// Plan-B (LM03-S2b-2): the most recent records in this space, as topic
    /// candidates for the companion to auto-source a conversation topic. Reads the
    /// raw `entries.body` (the user's own text — never FTS-folded text that mixes in
    /// AI `learning_text`), excludes soft-deleted rows, and is **space-scoped**
    /// (decision #10: never draws from other language spaces). Newest first; rides
    /// the `idx_entries_space_created_at` index.
    func recentTopicCandidates(spaceID: String, limit: Int) throws -> [CompanionTopicCandidate] {
        guard limit > 0, StorageText.isBindable(spaceID) else { return [] }
        return try writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT id, title, body, created_at FROM entries
                WHERE space_id = ? AND deleted_at IS NULL
                ORDER BY created_at DESC, id DESC
                LIMIT ?
                """,
                arguments: [spaceID, limit]
            ).map { row in
                CompanionTopicCandidate(
                    id: row["id"],
                    title: row["title"],
                    body: row["body"],
                    createdAt: Date(timeIntervalSince1970: row["created_at"])
                )
            }
        }
    }

    /// Plan-A: the body of an explicitly brought-in entry (nil if deleted).
    func entryBody(entryID: String, spaceID: String) throws -> String? {
        guard StorageText.isBindable(spaceID, entryID) else { return nil }
        return try writer.read { db in
            try String.fetchOne(
                db,
                sql: """
                SELECT e.body FROM entries e JOIN language_spaces s ON s.id = e.space_id
                WHERE e.id = ? AND s.id = ? AND e.deleted_at IS NULL AND s.deleted_at IS NULL
                """,
                arguments: [entryID, spaceID]
            )
        }
    }
}
