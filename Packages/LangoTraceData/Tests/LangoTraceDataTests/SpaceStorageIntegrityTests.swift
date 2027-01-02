import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Language space storage integrity")
struct SpaceStorageIntegrityTests {
    private func input(_ name: String) -> CreateLanguageSpaceInput {
        CreateLanguageSpaceInput(
            nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .a1, displayName: name
        )
    }

    @Test("Invalid names and generated IDs cannot change the current language space")
    func spaceIdentity() throws {
        let db = try AppDatabase.inMemory()
        let repository = GRDBLanguageSpaceRepository(database: db)
        let name = "Cafe\u{301} 🌱\\0"
        let space = try repository.createLanguageSpace(input: input(name))
        #expect(throws: LanguageSpaceError.invalidInput) {
            try repository.createLanguageSpace(input: input("English\0suffix"))
        }
        for id in ["other\0suffix", "  "] {
            let broken = GRDBLanguageSpaceRepository(database: db, idGenerator: { id })
            #expect(throws: LanguageSpaceError.invalidInput) { try broken.createLanguageSpace(input: input("Other")) }
        }
        let change = UpdateLanguageSpaceInput(
            nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b2, displayName: "Moved\0other"
        )
        #expect(throws: LanguageSpaceError.invalidInput) {
            try repository.updateLanguageSpace(id: space.id, input: change)
        }
        #expect(throws: LanguageSpaceError.invalidInput) {
            try repository.duplicateNameExists(displayName: name + "\0suffix", excludingID: nil)
        }
        #expect(throws: LanguageSpaceError.invalidInput) {
            try repository.duplicateNameExists(displayName: name, excludingID: space.id + "\0suffix")
        }
        #expect(try repository.listActiveLanguageSpaces().map(\.id) == [space.id])
        let current = try #require(try repository.currentLanguageSpace())
        #expect(current.id == space.id)
        #expect(current.displayName.utf8.elementsEqual(name.utf8))
        #expect(current.level == .a1)
        #expect(try repository.duplicateNameExists(displayName: "Café 🌱\\0", excludingID: nil))
    }

    @Test("Malformed space IDs cannot read entries or touch the local search index")
    func queryIsolation() async throws {
        let db = try AppDatabase.inMemory()
        let space = try GRDBLanguageSpaceRepository(database: db).createLanguageSpace(input: input("English"))
        let content = GRDBLearningContentRepository(database: db)
        let entry = try content.createEntry(
            NewLearningEntryDraft(title: "Daily", body: "coffee", source: .typedText, scene: ""), in: space.id
        )
        let invalid = space.id + "\0other"
        #expect(throws: LanguageSpaceError.notFound) { try content.entries(for: invalid) }
        #expect(throws: LanguageSpaceError.notFound) { try content.memoryItems(for: invalid) }
        let search = GRDBLocalSearchRepository(database: db)
        await #expect(throws: LanguageSpaceError.notFound) { try await search.ensureSearchIndex(spaceID: invalid) }
        await #expect(throws: LanguageSpaceError.notFound) { try await search.rebuildSearchIndex(spaceID: invalid) }
        for term in ["co", "coffee"] {
            await #expect(throws: LanguageSpaceError.notFound) {
                try await search.search(query: term, spaceID: invalid, perGroupLimit: 10)
            }
        }
        let indexed = try await db.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM search_index")
        }
        #expect(indexed == 0)
        #expect(try content.entries(for: space.id).map(\.id) == [entry.id])
        let results = try await search.search(query: "coffee", spaceID: space.id, perGroupLimit: 10)
        #expect(!results.groups.isEmpty)
        await #expect(throws: LanguageSpaceError.notFound) {
            try await search.search(query: "coffee", spaceID: invalid, perGroupLimit: 10)
        }
    }

    @Test("Unknown or deleted spaces cannot change a saved style")
    func preferenceIsolation() async throws {
        let db = try AppDatabase.inMemory()
        let spaces = GRDBLanguageSpaceRepository(database: db)
        let space = try spaces.createLanguageSpace(input: input("English"))
        let repository = GRDBPromptPresetPreferenceRepository(database: db)
        let task = PromptPresetPreferenceTask.learningMaterialGeneration
        func preference(_ id: String, _ preset: String) -> PromptPresetPreference {
            PromptPresetPreference(
                spaceID: id, task: task, promptPresetID: preset, updatedAt: Date(timeIntervalSince1970: 5)
            )
        }
        let original = preference(space.id, "initial")
        try await repository.save(original)
        for invalid in [space.id + "\0suffix", " "] {
            await #expect(throws: PromptPresetPreferenceError.invalidInput) {
                try await repository.load(spaceID: invalid, task: task)
            }
            await #expect(throws: PromptPresetPreferenceError.invalidInput) {
                try await repository.save(preference(invalid, "other"))
            }
            await #expect(throws: PromptPresetPreferenceError.invalidInput) {
                try await repository.clear(spaceID: invalid, task: task)
            }
        }
        await #expect(throws: PromptPresetPreferenceError.invalidInput) {
            try await repository.save(preference(space.id, "other\0hidden"))
        }
        #expect(try await repository.load(spaceID: space.id, task: task) == original)
        _ = try spaces.deleteLanguageSpace(id: space.id)
        await #expect(throws: LanguageSpaceError.deleted) { try await repository.save(preference(space.id, "late")) }
        await #expect(throws: LanguageSpaceError.deleted) { try await repository.clear(spaceID: space.id, task: task) }
        #expect(try await repository.load(spaceID: space.id, task: task) == original)
        await #expect(throws: LanguageSpaceError.notFound) {
            try await repository.save(preference("missing", "late"))
        }
        await #expect(throws: LanguageSpaceError.notFound) {
            try await repository.clear(spaceID: "missing", task: task)
        }
        #expect(try await repository.load(spaceID: "missing", task: task) == nil)
    }

    @Test("An embedded NUL already stored in SQLite cannot become a valid preset on read")
    func malformedStoredPreset() async throws {
        let db = try AppDatabase.inMemory()
        let space = try GRDBLanguageSpaceRepository(database: db).createLanguageSpace(input: input("English"))
        let repository = GRDBPromptPresetPreferenceRepository(database: db)
        let original = PromptPresetPreference(
            spaceID: space.id, task: .learningMaterialGeneration,
            promptPresetID: "builtin.learning_material.generate.v1", updatedAt: Date(timeIntervalSince1970: 5)
        )
        try await repository.save(original)
        try await db.writer.write { db in
            try db.execute(sql: """
            UPDATE prompt_preset_preferences SET prompt_preset_id = prompt_preset_id || char(0) || 'hidden'
            """)
        }
        await #expect(throws: PromptPresetPreferenceError.invalidInput) {
            try await repository.load(spaceID: space.id, task: original.task)
        }
        try await repository.save(original)
        #expect(try await repository.load(spaceID: space.id, task: original.task) == original)
    }
}
