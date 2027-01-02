import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Suite("Memory snapshot boundaries")
struct MemorySnapshotBoundaryTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func fixture() throws -> (AppDatabase, GRDBMemoryItemRepository, MemoryDepositInput) {
        let database = try AppDatabase.inMemory()
        try database.writer.write { db in
            try db.execute(sql: """
            INSERT INTO language_spaces (
                id, native_language_code, target_language_code, level, display_name,
                display_name_normalized, created_at, updated_at
            ) VALUES ('s', 'zh', 'en', 'b1', 'English', 'english', 0, 0),
                     ('t', 'zh', 'ja', 'b1', 'Japanese', 'japanese', 0, 0);
            INSERT INTO entries (id, space_id, title, body, source, scene, created_at, updated_at)
            VALUES ('e', 's', 'Title', 'Body', 'typedText', '', 1, 1),
                   ('other', 't', 'Other', 'Body', 'typedText', '', 2, 2);
            """)
        }
        let repository = GRDBMemoryItemRepository(database: database, clock: { now }, makeID: { "card" })
        let input = MemoryDepositInput(
            spaceID: "s", entryID: "e", sourceCandidateID: "candidate",
            kind: .wordPhrase, text: "text", note: "note", exampleTarget: "example",
            exampleNative: "translation", difficulty: .medium
        )
        return (database, repository, input)
    }

    @Test("Memory reads never resolve a valid space prefix or return a removed library", arguments: [false, true])
    func inactiveLibrary(removed: Bool) async throws {
        let (database, repository, input) = try fixture()
        let item = try await repository.deposit(input)
        let space = removed ? "s" : "s\0another"
        if removed {
            try await database.writer.write { db in
                try db.execute(sql: "UPDATE language_spaces SET deleted_at = 1 WHERE id = 's'")
            }
        }
        #expect(try await repository.listMemoryItems(spaceID: space).isEmpty)
        #expect(try await repository.depositedEntryIDs(spaceID: space).isEmpty)
        #expect(try await repository.depositedCandidateIDs(spaceID: space).isEmpty)
        #expect(try await repository.memoryPage(.init(spaceID: space)) == .empty)
        #expect(try await repository.dueItems(spaceID: space, limit: 1, now: now).isEmpty)
        #expect(try await repository.memoryStatistics(spaceID: space, now: now) == .zero)
        if removed {
            await #expect(throws: LanguageSpaceError.notFound) { try await repository.deposit(input) }
            try await repository.softDelete(id: item.id)
            try await database.writer.write { db in
                try db.execute(sql: "UPDATE language_spaces SET deleted_at = NULL WHERE id = 's'")
            }
        }
        #expect(try await repository.listMemoryItems(spaceID: "s") == [item])
    }

    @Test("Malformed pin and continuation identifiers cannot match or skip the real card")
    func pageIdentifiers() async throws {
        let (_, repository, input) = try fixture()
        let item = try await repository.deposit(input)
        let pin = MemoryPageRequest(spaceID: "s", focusedItemID: item.id + "\0suffix")
        #expect(try await repository.memoryPage(pin) == .empty)
        let page = MemoryPageRequest(spaceID: "s").continuing(after: now.timeIntervalSince1970 + 1, id: "card\0bad")
        #expect(try await repository.memoryPage(page) == .empty)
        #expect(try await repository.memoryPage(.init(spaceID: "s")).items == [item])
    }

    @Test("Review updates must compare the complete card snapshot", arguments: [
        "id", "space", "entry", "candidate", "text", "note", "native", "target", "kind", "difficulty",
    ])
    func snapshotMismatch(_ field: String) async throws {
        let (_, repository, input) = try fixture()
        let item = try await repository.deposit(input)
        var edited = item
        switch field {
        case "id": edited.id += "\0bad"
        case "space": edited.spaceID += "\0bad"
        case "entry": edited.entryID = "other"
        case "candidate": edited.sourceCandidateID = nil
        case "text": edited.text += "\0bad"
        case "note": edited.note += "\0bad"
        case "native": edited.exampleNative += "\0bad"
        case "target": edited.exampleTarget += "\0bad"
        case "kind": edited.kind = .sentence
        default: edited.difficulty = .easy
        }
        await #expect(throws: MemoryReviewError.changed) {
            try await repository.recordReviewOutcome(item: edited, outcome: .remembered, now: now)
        }
        #expect(try await repository.listMemoryItems(spaceID: "s") == [item])
    }

    @Test("Only a live same-space entry can own a new memory snapshot")
    func invalidSource() async throws {
        let (database, repository, input) = try fixture()
        var foreign = input
        foreign.entryID = "other"
        await #expect(throws: LearningContentRepositoryError.entryNotFound) { try await repository.deposit(foreign) }
        try await database.writer.write { db in try db.execute(sql: "UPDATE entries SET deleted_at = 2") }
        await #expect(throws: LearningContentRepositoryError.entryNotFound) { try await repository.deposit(input) }
        #expect(try await repository.listMemoryItems(spaceID: "s").isEmpty)
    }

    @Test("A duplicate lookup never returns a card for an invalid payload")
    func invalidDuplicate() async throws {
        let (_, repository, input) = try fixture()
        _ = try await repository.deposit(input)
        var malformed = input
        malformed.text += "\0lost"
        await #expect(throws: StorageTextError.embeddedNUL) { try await repository.deposit(malformed) }
    }
}
