import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Prompt Preset preference repository")
struct PromptPresetPreferenceRepositoryTests {
    @Test("migration creates a space-scoped preference table without prompt bodies")
    func migrationCreatesSpaceScopedTable() async throws {
        let database = try AppDatabase.inMemory()
        let columns = try await database.databaseQueue.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(prompt_preset_preferences)")
                .map { $0["name"] as String }
        }

        #expect(columns == ["space_id", "task", "prompt_preset_id", "updated_at"])
        #expect(!columns.contains("prompt_body"))
        #expect(!columns.contains("system_prompt"))
        #expect(!columns.contains("api_key"))
    }

    @Test("v40 migration can apply to an existing v39 language-space table")
    func v40MigrationAppliesToExistingSchema() throws {
        let queue = try DatabaseQueue()
        try queue.write { db in
            try db.execute(sql: """
            CREATE TABLE language_spaces (
              id TEXT PRIMARY KEY,
              deleted_at REAL
            )
            """)
            try db.execute(
                sql: "INSERT INTO language_spaces (id, deleted_at) VALUES ('space-legacy', NULL)"
            )

            try AppDatabase.createPromptPresetPreferenceInfrastructure(db)

            #expect(try db.tableExists("prompt_preset_preferences"))
            #expect(try String.fetchOne(
                db,
                sql: "SELECT id FROM language_spaces WHERE id = 'space-legacy'"
            ) == "space-legacy")
        }
    }

    @Test("schema rejects blank task and preset identifiers")
    func schemaRejectsBlankIdentifiers() throws {
        let database = try AppDatabase.inMemory()
        _ = try makeSpaces(in: database)

        _ = try database.writer.write { db in
            #expect(throws: DatabaseError.self) {
                try db.execute(
                    sql: """
                    INSERT INTO prompt_preset_preferences (space_id, task, prompt_preset_id, updated_at)
                    VALUES ('space-a', 'learningMaterialGeneration', '  ', 100)
                    """
                )
            }
        }
    }

    @Test("save and load are isolated by space and task")
    func saveAndLoadAreScoped() async throws {
        let database = try AppDatabase.inMemory()
        let spaces = try makeSpaces(in: database)
        let repository = GRDBPromptPresetPreferenceRepository(database: database)
        let preference = PromptPresetPreference(
            spaceID: spaces.first.id,
            task: .learningMaterialGeneration,
            promptPresetID: "builtin.learning_material.generate.v1",
            updatedAt: Date(timeIntervalSince1970: 100)
        )

        try await repository.save(preference)

        #expect(try await repository.load(spaceID: spaces.first.id, task: .learningMaterialGeneration) == preference)
        #expect(try await repository.load(spaceID: spaces.second.id, task: .learningMaterialGeneration) == nil)
    }

    @Test("saving the same space and task replaces the current preference")
    func saveUpsertsCurrentPreference() async throws {
        let database = try AppDatabase.inMemory()
        let spaces = try makeSpaces(in: database)
        let repository = GRDBPromptPresetPreferenceRepository(database: database)
        let first = PromptPresetPreference(
            spaceID: spaces.first.id,
            task: .learningMaterialGeneration,
            promptPresetID: "builtin.learning_material.generate.v1",
            updatedAt: Date(timeIntervalSince1970: 100)
        )
        let second = PromptPresetPreference(
            spaceID: spaces.first.id,
            task: .learningMaterialGeneration,
            promptPresetID: "builtin.learning_material.generate.v2",
            updatedAt: Date(timeIntervalSince1970: 200)
        )

        try await repository.save(first)
        try await repository.save(second)

        #expect(try await repository.load(spaceID: spaces.first.id, task: .learningMaterialGeneration) == second)
    }

    @Test("clear removes a preference and deleting its space cascades")
    func clearAndSpaceDeletionRemovePreference() async throws {
        let database = try AppDatabase.inMemory()
        let spaces = try makeSpaces(in: database)
        let repository = GRDBPromptPresetPreferenceRepository(database: database)
        let preference = PromptPresetPreference(
            spaceID: spaces.first.id,
            task: .learningMaterialGeneration,
            promptPresetID: "builtin.learning_material.generate.v1",
            updatedAt: Date(timeIntervalSince1970: 100)
        )

        try await repository.save(preference)
        try await repository.clear(spaceID: spaces.first.id, task: .learningMaterialGeneration)
        #expect(try await repository.load(spaceID: spaces.first.id, task: .learningMaterialGeneration) == nil)

        try await repository.save(preference)
        let languageSpaces = GRDBLanguageSpaceRepository(database: database)
        _ = try languageSpaces.deleteLanguageSpace(id: spaces.first.id)
        // Language spaces use soft delete, so a future restore keeps its
        // configuration. A physical purge is where the FK cascade applies.
        #expect(try await repository.load(spaceID: spaces.first.id, task: .learningMaterialGeneration) == preference)
        try await database.writer.write { db in
            try db.execute(
                sql: "DELETE FROM language_spaces WHERE id = ?",
                arguments: [spaces.first.id]
            )
        }
        #expect(try await repository.load(spaceID: spaces.first.id, task: .learningMaterialGeneration) == nil)
    }

    private func makeSpaces(in database: AppDatabase) throws -> (first: LanguageSpace, second: LanguageSpace) {
        let firstRepository = GRDBLanguageSpaceRepository(database: database, idGenerator: { "space-a" })
        let secondRepository = GRDBLanguageSpaceRepository(database: database, idGenerator: { "space-b" })
        let input = CreateLanguageSpaceInput(
            nativeLanguageCode: "zh-Hans",
            targetLanguageCode: "en",
            level: .a2,
            displayName: "English"
        )
        let first = try firstRepository.createLanguageSpace(input: input)
        let second = try secondRepository.createLanguageSpace(input: input)
        return (first, second)
    }
}
