import GRDB

extension AppDatabase {
    /// v40 stores non-sensitive Prompt Preset selection per language space.
    /// Prompt bodies, rendered user content and credentials stay outside this
    /// configuration table. The composite key leaves room for additional
    /// selectable Prompt Preset tasks without creating a global preference.
    static func createPromptPresetPreferenceInfrastructure(_ db: Database) throws {
        try db.execute(sql: """
        CREATE TABLE prompt_preset_preferences (
          space_id TEXT NOT NULL REFERENCES language_spaces(id) ON DELETE CASCADE,
          task TEXT NOT NULL CHECK (length(trim(task)) > 0),
          prompt_preset_id TEXT NOT NULL CHECK (length(trim(prompt_preset_id)) > 0),
          updated_at REAL NOT NULL,
          PRIMARY KEY (space_id, task)
        )
        """)
        try db.execute(sql: """
        CREATE INDEX idx_prompt_preset_preferences_updated
        ON prompt_preset_preferences(space_id, updated_at DESC)
        """)
    }
}
