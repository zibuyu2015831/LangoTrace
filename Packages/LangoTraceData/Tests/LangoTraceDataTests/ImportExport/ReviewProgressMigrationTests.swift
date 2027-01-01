import Foundation
import GRDB
import LangoTraceCore
@testable import LangoTraceData
import Testing

extension LocalExportServiceTests {
    private func file(
        _ database: AppDatabase, mode: PortableTransferMode, space: String = "space-1"
    ) async throws -> Data {
        let collector = ChunkCollector()
        let report = try await GRDBLocalExportService(database: database).writeExportPackage(
            spaceID: space, mode: mode, chunkSize: 43
        ) { collector.append($0) }
        let data = collector.values().reduce(into: Data()) { $0.append($1) }
        #expect(report.byteCount == data.count)
        #expect(collector.values().allSatisfy { $0.count <= 43 })
        return data
    }

    @Test("Moving review progress is explicit and preserves due, mastered, resumed and fresh cards")
    func moveReviewProgress() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let repo = GRDBMemoryItemRepository(database: source)
        let now = Date(timeIntervalSince1970: 1_900_000_000.125)
        for name in ["mastered", "resumed", "scheduled"] {
            let card = try await repo.deposit(MemoryDepositInput(
                spaceID: "space-1", entryID: "e1", sourceCandidateID: name, kind: .sentence,
                text: name, note: "", exampleTarget: "", exampleNative: "", difficulty: .easy
            ))
            if name == "scheduled" {
                _ = try await repo.recordReviewOutcome(item: card, outcome: .remembered, now: now)
            } else {
                try await repo.markMastered(item: card, now: now)
            }
        }
        let items = try await repo.listMemoryItems(spaceID: "space-1")
        let resumed = try #require(items.first { $0.text == "resumed" })
        _ = try await repo.resumeReview(item: resumed, now: now)
        let original = try await repo.listMemoryItems(spaceID: "space-1")
        for mode in [PortableTransferMode.deviceMigration, .migrationWithReviews] {
            let data = try await file(source, mode: mode)
            let hasReviews = mode == .migrationWithReviews
            let json = try #require(String(data: data, encoding: .utf8))
            #expect(json.contains("\"review\"") == hasReviews)
            #expect(!json.contains("sourceCandidateID"))
            let target = try makeDatabase(space: "target")
            let service = GRDBLocalExportService(database: target)
            let preview = try await service.preview(packageData: data, expectedSpaceID: "target", mode: mode)
            #expect(preview.includesReviewProgress == hasReviews)
            _ = try await service.importPackage(
                packageData: data, expectedSpaceID: "target", expectedResult: preview.estimate, mode: mode
            )
            let imported = GRDBMemoryItemRepository(database: target)
            let restored = try await imported.listMemoryItems(spaceID: "target")
            #expect(restored.count == 4)
            let due = try await imported.dueItems(spaceID: "target", limit: 10, now: now)
            #expect(due.count == (hasReviews ? 1 : 4))
            if hasReviews {
                for var expected in original {
                    expected.sourceCandidateID = nil
                    expected.spaceID = "target"
                    #expect(restored.contains(expected))
                }
                let tomorrow = now.addingTimeInterval(86400)
                #expect(try await imported.dueItems(spaceID: "target", limit: 10, now: tomorrow).count == 3)
            } else {
                #expect(restored.allSatisfy { $0.reviewState == .new && $0.reviewCount == 0 })
            }
        }
    }
}

extension LocalExportServiceTests {
    private func reencode(
        _ original: Data, as mode: PortableTransferMode,
        change: (inout PortableMemorySnapshot) -> Void
    ) throws -> Data {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var package = try decoder.decode(PortableExportPackage.self, from: original)
        change(&package.memories[0])
        let payload = LangoTraceExportFormat.payloadChecksum(entries: package.entries, memories: package.memories)
        let pair = try #require(package.manifest.languages)
        package.manifest.formatVersion = mode.rawValue
        package.manifest.payloadChecksum = try pair.migrationChecksum(
            spaceID: package.manifest.spaceID, payload: payload, includesReviewProgress: mode.includesReviewProgress
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(package)
    }

    @Test("A valid checksum cannot authorize missing or contradictory progress, even for legacy migration")
    func rejectMalformedReviewProgress() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let data = try await file(source, mode: .migrationWithReviews)
        let target = try GRDBLocalExportService(database: makeDatabase(space: "target"))
        let summary = try await target.preview(
            packageData: data, expectedSpaceID: "target", mode: .migrationWithReviews
        )
        let bad: [(PortableTransferMode, Data)] = try [
            (.migrationWithReviews, reencode(data, as: .migrationWithReviews) { $0.review = nil }),
            (.migrationWithReviews, reencode(data, as: .migrationWithReviews) { $0.review?.count = -1 }),
            (.migrationWithReviews, reencode(data, as: .migrationWithReviews) { $0.review?.state = .scheduled }),
            (.migrationWithReviews, reencode(data, as: .migrationWithReviews) { $0.review?.rung = .max }),
            (.deviceMigration, reencode(data, as: .deviceMigration) { _ in }),
        ]
        for (mode, bytes) in bad {
            await #expect(throws: ImportError(reason: .malformed)) {
                try await target.preview(packageData: bytes, expectedSpaceID: "target", mode: mode)
            }
            await #expect(throws: ImportError(reason: .malformed)) {
                try await target.importPackage(
                    packageData: bytes, expectedSpaceID: "target", expectedResult: summary.estimate, mode: mode
                )
            }
        }
        await #expect(throws: ImportError(reason: .wrongTransferMode)) {
            try await target.preview(packageData: data, expectedSpaceID: "target", mode: .deviceMigration)
        }
        let text = try #require(String(data: data, encoding: .utf8))
        let edited = Data(text.replacingOccurrences(of: "\"count\":0", with: "\"count\":1").utf8)
        await #expect(throws: ImportError(reason: .checksumMismatch)) {
            try await target.preview(packageData: edited, expectedSpaceID: "target", mode: .migrationWithReviews)
        }
        let after = try await target.exportPackage(spaceID: "target")
        #expect(after.entries.isEmpty && after.memories.isEmpty)
    }

    @Test("A stale review preview rolls back new cards, and repeating migration keeps local progress")
    func reviewConflict() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let data = try await file(source, mode: .migrationWithReviews)
        let database = try makeDatabase(space: "target")
        let service = GRDBLocalExportService(database: database)
        let repo = GRDBMemoryItemRepository(database: database)
        let mode = PortableTransferMode.migrationWithReviews
        let preview = try await service.preview(packageData: data, expectedSpaceID: "target", mode: mode)
        try await database.databaseQueue.write { db in try seedEntry(db, id: "e1", space: "target") }
        await #expect(throws: ImportError(reason: .previewChanged)) {
            try await service.importPackage(
                packageData: data, expectedSpaceID: "target", expectedResult: preview.estimate, mode: mode
            )
        }
        #expect(try await repo.listMemoryItems(spaceID: "target").isEmpty)
        let fresh = try await service.preview(packageData: data, expectedSpaceID: "target", mode: mode)
        _ = try await service.importPackage(
            packageData: data, expectedSpaceID: "target", expectedResult: fresh.estimate, mode: mode
        )
        let cards = try await repo.listMemoryItems(spaceID: "target")
        let first = try #require(cards.first)
        try await repo.markMastered(item: first, now: Date())
        let retry = try await service.preview(packageData: data, expectedSpaceID: "target", mode: mode)
        let result = try await service.importPackage(
            packageData: data, expectedSpaceID: "target", expectedResult: retry.estimate, mode: mode
        )
        #expect(result.skippedMemories == 1)
        #expect(try await repo.listMemoryItems(spaceID: "target").first?.reviewState == .mastered)
    }

    @Test("An invalid source schedule aborts before any bytes are emitted but v1 and v2 stay usable")
    func corruptSourceProgress() async throws {
        let database = try makeDatabase()
        try await seedDeposit(in: database)
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE memory_items SET review_state = 'scheduled'")
        }
        let collector = ChunkCollector()
        await #expect(throws: ImportError(reason: .malformed)) {
            try await GRDBLocalExportService(database: database).writeExportPackage(
                spaceID: "space-1", mode: .migrationWithReviews, chunkSize: 1
            ) { collector.append($0) }
        }
        #expect(collector.values().isEmpty)
        for mode in [PortableTransferMode.sameSpace, .deviceMigration] {
            let bytes = try await file(database, mode: mode)
            let text = try #require(String(data: bytes, encoding: .utf8))
            #expect(!text.contains("\"review\""))
        }
    }
}

extension LocalExportServiceTests {
    @Test("The last interval survives migration, can graduate normally and can move again")
    func migrateFinalReviewRung() async throws {
        let source = try makeDatabase()
        try await seedDeposit(in: source)
        let origin = GRDBMemoryItemRepository(database: source)
        let list = try await origin.listMemoryItems(spaceID: "space-1")
        var card = try #require(list.first)
        for _ in MemoryReviewScheduler.rungIntervalDays {
            card = try await origin.recordReviewOutcome(
                item: card, outcome: .remembered, now: card.reviewDueAt ?? card.createdAt
            )
        }
        let next = try #require(card.reviewDueAt)
        let mode = PortableTransferMode.migrationWithReviews
        let bytes = try await file(source, mode: mode)
        let destination = try makeDatabase(space: "new")
        let service = GRDBLocalExportService(database: destination)
        let preview = try await service.preview(packageData: bytes, expectedSpaceID: "new", mode: mode)
        await #expect(throws: ImportError(reason: .malformed)) {
            try await service.importPackage(packageData: bytes, expectedSpaceID: "new", mode: mode)
        }
        _ = try await service.importPackage(
            packageData: bytes, expectedSpaceID: "new", expectedResult: preview.estimate, mode: mode
        )
        let target = GRDBMemoryItemRepository(database: destination)
        let queue = try await target.dueItems(spaceID: "new", limit: 5, now: next)
        let restored = try #require(queue.first)
        let result = try await target.recordReviewOutcome(item: restored, outcome: .remembered, now: next)
        #expect(result.reviewState == .mastered && result.reviewCount == card.reviewCount + 1)
        let updated = try await file(destination, mode: mode, space: "new")
        let onward = try await service.preview(packageData: updated, expectedSpaceID: "new", mode: mode)
        #expect(onward.estimate?.skippedMemories == 1)
    }

    @Test("Even a file without memory cards cannot be relabeled as a different migration mode")
    func emptyReviewMigration() async throws {
        let database = try makeDatabase()
        let mode = PortableTransferMode.migrationWithReviews
        let data = try await file(database, mode: mode)
        let json = try #require(String(data: data, encoding: .utf8))
        let changed = Data(json.replacingOccurrences(of: "\"formatVersion\":3", with: "\"formatVersion\":2").utf8)
        let service = GRDBLocalExportService(database: database)
        await #expect(throws: ImportError(reason: .checksumMismatch)) {
            try await service.preview(packageData: changed, expectedSpaceID: "space-1", mode: .deviceMigration)
        }
        try await database.databaseQueue.write { db in
            try db.execute(sql: "UPDATE language_spaces SET target_language_code = 'ja'")
        }
        await #expect(throws: ImportError(reason: .languageMismatch)) {
            try await service.preview(packageData: data, expectedSpaceID: "space-1", mode: mode)
        }
    }
}
