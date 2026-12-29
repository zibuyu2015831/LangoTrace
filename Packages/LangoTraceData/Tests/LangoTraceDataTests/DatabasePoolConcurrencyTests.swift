import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

@Test("Persistent AppDatabase uses a DatabasePool while in-memory stays a DatabaseQueue")
func appDatabaseChoosesPoolForPersistentStorageAndQueueForInMemoryStorage() throws {
    let databaseURL = makeDatabasePoolTestURL()
    defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }

    let persistent = try AppDatabase.persistent(at: databaseURL)
    let inMemory = try AppDatabase.inMemory()

    #expect(persistent.databaseQueue is DatabasePool)
    #expect(inMemory.databaseQueue is DatabaseQueue)
}

@Test("Persistent DatabasePool supports concurrent readers and serialized writers")
func persistentDatabasePoolSupportsConcurrentReadersAndSerializedWriters() async throws {
    let databaseURL = makeDatabasePoolTestURL()
    defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }

    let database = try AppDatabase.persistent(at: databaseURL)
    try await database.writer.write { db in
        try db.execute(sql: "CREATE TABLE pool_probe (id INTEGER PRIMARY KEY, value INTEGER NOT NULL)")
        try db.execute(sql: "INSERT INTO pool_probe (id, value) VALUES (1, 0)")
    }

    let writer = Task {
        for value in 1 ... 100 {
            try await database.writer.write { db in
                try db.execute(
                    sql: "UPDATE pool_probe SET value = ? WHERE id = 1",
                    arguments: [value]
                )
            }
        }
    }

    let observations = try await withThrowingTaskGroup(of: [Int].self, returning: [Int].self) { group in
        for _ in 0 ..< 8 {
            group.addTask {
                var values: [Int] = []
                for _ in 0 ..< 100 {
                    let value = try await database.reader.read { db in
                        try Int.fetchOne(db, sql: "SELECT value FROM pool_probe WHERE id = 1") ?? -1
                    }
                    values.append(value)
                }
                return values
            }
        }

        var allValues: [Int] = []
        for try await values in group {
            allValues.append(contentsOf: values)
        }
        return allValues
    }

    try await writer.value

    #expect(observations.count == 800)
    #expect(observations.allSatisfy { (0 ... 100).contains($0) })
    let finalValue = try await database.reader.read { db in
        try Int.fetchOne(db, sql: "SELECT value FROM pool_probe WHERE id = 1")
    }
    #expect(finalValue == 100)
}

@Test("DatabasePool readers never observe a half-written transaction")
func databasePoolReadersNeverObserveHalfWrittenTransaction() async throws {
    let databaseURL = makeDatabasePoolTestURL()
    defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }

    let database = try AppDatabase.persistent(at: databaseURL)
    try await database.writer.write { db in
        try db.execute(sql: "CREATE TABLE pool_pair_probe (id INTEGER PRIMARY KEY, value INTEGER NOT NULL)")
        try db.execute(sql: "INSERT INTO pool_pair_probe (id, value) VALUES (1, 0), (2, 0)")
    }

    let writer = Task {
        for value in 1 ... 100 {
            try await database.writer.write { db in
                try db.execute(
                    sql: "UPDATE pool_pair_probe SET value = ? WHERE id = 1",
                    arguments: [value]
                )
                try db.execute(
                    sql: "UPDATE pool_pair_probe SET value = ? WHERE id = 2",
                    arguments: [value]
                )
            }
        }
    }

    let reader = Task { () throws -> [(Int, Int)] in
        var pairs: [(Int, Int)] = []
        for _ in 0 ..< 400 {
            let pair = try database.reader.read { db in
                let values = try Int.fetchAll(
                    db,
                    sql: "SELECT value FROM pool_pair_probe ORDER BY id"
                )
                return (values[0], values[1])
            }
            pairs.append(pair)
        }
        return pairs
    }

    let pairs = try await reader.value
    try await writer.value

    #expect(pairs.count == 400)
    #expect(pairs.allSatisfy { $0.0 == $0.1 })
}

@Test("Existing language space repository accepts a persistent DatabasePool")
func languageSpaceRepositoryAcceptsPersistentDatabasePool() throws {
    let databaseURL = makeDatabasePoolTestURL()
    defer { try? FileManager.default.removeItem(at: databaseURL.deletingLastPathComponent()) }

    let database = try AppDatabase.persistent(at: databaseURL)
    let repository = GRDBLanguageSpaceRepository(
        database: database,
        clock: { Date(timeIntervalSince1970: 100) },
        idGenerator: { "pool-space" }
    )

    let space = try repository.createLanguageSpace(
        input: CreateLanguageSpaceInput(
            nativeLanguageCode: "zh-Hans",
            targetLanguageCode: "en",
            level: .a2,
            displayName: "English"
        )
    )

    #expect(space.id == "pool-space")
    #expect(try repository.currentLanguageSpace()?.id == "pool-space")
}

private func makeDatabasePoolTestURL() -> URL {
    FileManager.default.temporaryDirectory
        .appendingPathComponent("LangoTraceDatabasePoolTests", isDirectory: true)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
        .appendingPathComponent("LangoTrace.sqlite")
}
