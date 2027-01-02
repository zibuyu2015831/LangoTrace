import Foundation
import GRDB
import LangoTraceCore

public struct GRDBPromptPresetPreferenceRepository: PromptPresetPreferenceRepository, @unchecked Sendable {
    private let databaseQueue: any DatabaseWriter

    public init(database: AppDatabase) {
        databaseQueue = database.databaseQueue
    }

    public func load(
        spaceID: String,
        task: PromptPresetPreferenceTask
    ) async throws -> PromptPresetPreference? {
        try PromptPresetPreference.validateSpaceID(spaceID)
        return try await databaseQueue.read { db in
            // Check the full stored value before GRDB decodes a C string.
            guard let row = try Row.fetchOne(
                db,
                sql: """
                SELECT prompt_preset_id, updated_at, instr(prompt_preset_id, char(0)) AS nul_position
                FROM prompt_preset_preferences
                WHERE space_id = ? AND task = ?
                """,
                arguments: [spaceID, task.rawValue]
            ) else { return nil }
            guard row["nul_position"] as Int == 0 else { throw PromptPresetPreferenceError.invalidInput }
            return try PromptPresetPreference(
                spaceID: spaceID, task: task, promptPresetID: row["prompt_preset_id"],
                updatedAt: Date(timeIntervalSince1970: row["updated_at"])
            ).validated()
        }
    }

    public func save(_ preference: PromptPresetPreference) async throws {
        let preference = try preference.validated()
        try await databaseQueue.write { db in
            try Self.requireActiveSpace(preference.spaceID, in: db)
            try db.execute(
                sql: """
                INSERT INTO prompt_preset_preferences (space_id, task, prompt_preset_id, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT(space_id, task) DO UPDATE SET
                  prompt_preset_id = excluded.prompt_preset_id,
                  updated_at = excluded.updated_at
                """,
                arguments: [
                    preference.spaceID,
                    preference.task.rawValue,
                    preference.promptPresetID,
                    preference.updatedAt.timeIntervalSince1970,
                ]
            )
        }
    }

    public func clear(
        spaceID: String,
        task: PromptPresetPreferenceTask
    ) async throws {
        try PromptPresetPreference.validateSpaceID(spaceID)
        try await databaseQueue.write { db in
            try Self.requireActiveSpace(spaceID, in: db)
            try db.execute(
                sql: "DELETE FROM prompt_preset_preferences WHERE space_id = ? AND task = ?",
                arguments: [spaceID, task.rawValue]
            )
        }
    }
}

private extension GRDBPromptPresetPreferenceRepository {
    /// Soft deletion keeps preferences for restoration, but an old window must
    /// not overwrite or clear them. Check on the same writer as the mutation.
    static func requireActiveSpace(_ id: String, in db: Database) throws {
        guard let active = try Bool.fetchOne(
            db, sql: "SELECT deleted_at IS NULL FROM language_spaces WHERE id = ?", arguments: [id]
        ) else { throw LanguageSpaceError.notFound }
        guard active else { throw LanguageSpaceError.deleted }
    }
}
