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
        try await databaseQueue.read { db in
            try Row.fetchOne(
                db,
                sql: """
                SELECT space_id, task, prompt_preset_id, updated_at
                FROM prompt_preset_preferences
                WHERE space_id = ? AND task = ?
                """,
                arguments: [spaceID, task.rawValue]
            ).flatMap(Self.preference(from:))
        }
    }

    public func save(_ preference: PromptPresetPreference) async throws {
        let preference = try preference.validated()
        try await databaseQueue.write { db in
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
        try await databaseQueue.write { db in
            try db.execute(
                sql: "DELETE FROM prompt_preset_preferences WHERE space_id = ? AND task = ?",
                arguments: [spaceID, task.rawValue]
            )
        }
    }
}

private extension GRDBPromptPresetPreferenceRepository {
    static func preference(from row: Row) -> PromptPresetPreference? {
        guard let task = PromptPresetPreferenceTask(rawValue: row["task"] as String) else {
            return nil
        }
        return PromptPresetPreference(
            spaceID: row["space_id"],
            task: task,
            promptPresetID: row["prompt_preset_id"],
            updatedAt: Date(timeIntervalSince1970: row["updated_at"])
        )
    }
}
