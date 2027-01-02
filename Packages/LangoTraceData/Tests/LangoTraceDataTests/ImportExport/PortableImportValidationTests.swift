import Darwin
import Foundation
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
import Testing

@Suite("Portable import validation")
struct PortableImportValidationTests {
    @Test("Opt-in preview memory and duration",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_IMPORT_SAMPLE"] != nil))
    func measurePreview() throws {
        let sample = try #require(ProcessInfo.processInfo.environment["LANGOTRACE_IMPORT_SAMPLE"])
        let long = sample == "long"
        let count = long ? 120 : 20000
        let input = try makeSample(count: count, long: long)
        let service = try GRDBLocalExportService(database: LocalExportServiceTests().makeDatabase())
        let clock = ContinuousClock()
        var times = [Duration]()
        let initial = peakRSS()
        for _ in 0 ..< 6 {
            let start = clock.now
            let preview = try service.preview(packageData: input)
            times.append(start.duration(to: clock.now))
            #expect(preview.entryCount + preview.readingDocumentCount == count)
        }
        print("IMPORT_PREVIEW kind=\(sample) bytes=\(input.count) before=\(initial) peak=\(peakRSS())"
            + " median=\(times.dropFirst().sorted()[2])")
    }

    private func peakRSS() -> Int {
        var usage = rusage()
        return getrusage(RUSAGE_SELF, &usage) == 0 ? usage.ru_maxrss : -1
    }

    /// Build directly into one buffer so the fixture never creates a full encoded
    /// copy of the input array before the measured preview.
    private func makeSample(count: Int, long: Bool) throws -> Data {
        let body = String(repeating: "a", count: long ? 256 * 1024 : 32)
        let date = Date(timeIntervalSince1970: 1)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var data = Data()
        data.reserveCapacity(count * (body.utf8.count + 350))
        data.append(contentsOf: (long ? #"{"entries":[],"readingDocuments":["# : #"{"entries":["#).utf8)
        var hasher = LangoTraceExportPayloadHasher()
        for index in 0 ..< count {
            if index > 0 { data.append(44) }
            let id = String(format: "%08d", index)
            if long {
                let doc = PortableReadingDocumentSnapshot(
                    id: id, spaceID: "space-1", title: "Story", body: body, sourceFormat: "markdown",
                    targetLanguageCode: "en", contentRevision: 1, structureVersion: 1,
                    readingProgressPercent: nil, lastReadBlockIndex: nil, lastReadCharacterOffset: nil,
                    lastReadStructureVersion: nil, lastReadContentRevision: nil, readCompletedAt: nil,
                    createdAt: date, updatedAt: date
                )
                try data.append(encoder.encode(doc))
                try hasher.appendReadingDocument(doc)
            } else {
                var entry = PortableEntrySnapshot(
                    id: id, spaceID: "space-1", title: "Journal", body: body, source: "typedText",
                    scene: "everyday", createdAt: date, updatedAt: date
                )
                try hasher.appendEntry(entry)
                entry.id = String(format: "%08d", count - index - 1)
                try data.append(encoder.encode(entry))
            }
        }
        let manifest = ExportManifest(
            formatVersion: 1, schemaVersion: "v41", spaceID: "space-1", entryCount: long ? 0 : count,
            memoryCount: 0, payloadChecksum: hasher.finalize(), readingDocumentCount: long ? count : 0
        )
        data.append(contentsOf: #"],"memories":[],"manifest":"#.utf8)
        try data.append(encoder.encode(manifest))
        data.append(125)
        return data
    }
}

extension PortableImportValidationTests {
    @Test("Verification must propagate cancellation while visiting sorted and unordered rows",
          arguments: [["a", "b", "c"], ["c", "a", "b"]])
    func cancelDuringValidation(ids: [String]) async throws {
        let operation = Task {
            var seen = [String]()
            do {
                try PortableImportChecksum.inOrder(ids, id: \.self) { value in
                    seen.append(value)
                    withUnsafeCurrentTask { $0?.cancel() }
                }
                Issue.record("Validation continued after cancellation")
            } catch is CancellationError {
                return seen
            }
            return seen
        }
        #expect(try await operation.value == ["a"])
    }

    @Test("Cancellation can stop the ordered check and sorting before the first snapshot",
          arguments: [true, false])
    func cancelDuringOrdering(sorted: Bool) async throws {
        let task = Task {
            var visits = 0
            let rows = (0 ..< 4096).map { String(format: "%04d", sorted ? $0 : 4095 - $0) }
            func readID(_ row: String) -> String {
                visits += 1
                if visits == 6 { withUnsafeCurrentTask { $0?.cancel() } }
                return row
            }
            do {
                try PortableImportChecksum.inOrder(rows, id: readID) { _ in
                    Issue.record("No snapshot should be encoded after cancellation")
                }
                Issue.record("Expected the ordering operation to stop")
            } catch is CancellationError {
                #expect(visits < rows.count)
            }
        }
        try await task.value
    }

    @Test("Mixed input uses the same canonical bytes as the legacy array implementation")
    func mixedOrder() async throws {
        var package = try await LocalExportServiceTests().makeBatch(count: 257)
        package.entries.reverse()
        package.entries[5].id = "e\u{301}té"
        package.entries[4].body = "🇯🇵 \"/\" \\ \r\n \t"
        package.memories[1].review = .fresh
        package.memories[3].note = "日本語\nSecond line"
        let date = Date(timeIntervalSince1970: 1_789_000_000.125)
        package.readingDocuments = ["🐈", "a", "e\u{301}", "z"].map {
            PortableReadingDocumentSnapshot(
                id: $0, spaceID: "space-1", title: $0, body: "🌏\n\($0)", sourceFormat: "markdown",
                targetLanguageCode: "en", contentRevision: 7, structureVersion: 2,
                readingProgressPercent: 100, lastReadBlockIndex: 2, lastReadCharacterOffset: 4,
                lastReadStructureVersion: 2, lastReadContentRevision: 7, readCompletedAt: date,
                createdAt: date, updatedAt: date
            )
        }
        for families in 0 ..< 8 {
            var input = package
            if families & 1 == 0 { input.entries = [] }
            if families & 2 == 0 { input.memories = [] }
            if families & 4 == 0 { input.readingDocuments = [] }
            let expected = LangoTraceExportFormat.payloadChecksum(
                entries: input.entries, memories: input.memories, readingDocuments: input.readingDocuments
            )
            #expect(try PortableImportChecksum.compute(input) == expected)
        }
    }

    @Test("Invalid dates fail verification instead of hashing an empty encoded family")
    func invalidDate() async throws {
        var package = try await LocalExportServiceTests().makeBatch(count: 2)
        package.entries[1].updatedAt = Date(timeIntervalSince1970: .infinity)
        #expect(throws: EncodingError.self) { try PortableImportChecksum.compute(package) }
    }
}

extension PortableImportValidationTests {
    @Test("NUL detection obeys exact UTF-8 bounds, even across embedded zeros")
    func byteSearch() {
        #expect(StorageText.isBindable(nil, "", "🧑🏽‍💻", "\\0", "a\u{301}", "\u{1}"))
        for count in [0, 1, 7, 15, 16, 31, 128, 4095, 65537] {
            let prefix = String(repeating: "a", count: count)
            for suffix in ["", "🌏", "\0after", "e\u{301}\0", "\0"] {
                let subject = prefix + suffix
                #expect(StorageText.isBindable(subject) == !subject.utf8.contains(0))
            }
        }
        let padded = NSString(string: "long bridged \(String(repeating: "你好", count: 1024))\0tail")
        #expect(!StorageText.isBindable(padded as String))
    }
}

extension PortableImportValidationTests {
    @Test("Opt-in file-to-confirmation preparation and memory",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_INPUT_SAMPLE"] != nil))
    func measurePreparation() async throws {
        let sample = try #require(ProcessInfo.processInfo.environment["LANGOTRACE_INPUT_SAMPLE"])
        let long = sample.hasSuffix("-long")
        let count = long ? 120 : 20000
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let file = directory.appendingPathComponent("reader-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try autoreleasepool { try makeSample(count: count, long: long).write(to: file) }
        let service = try GRDBLocalExportService(database: LocalExportServiceTests().makeDatabase())
        let clock = ContinuousClock()
        var times = [Duration]()
        let initial = peakRSS()
        for _ in 0 ..< 4 {
            let start = clock.now
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            let read: @Sendable (Int) throws -> Data? = { size in
                try autoreleasepool { try handle.read(upToCount: size) }
            }
            let plan: PreparedLocalImport
            if sample.hasPrefix("old-") {
                var bytes = Data()
                while let chunk = try read(65536), !chunk.isEmpty { bytes.append(chunk) }
                plan = try await service.prepareImport(packageData: bytes, expectedSpaceID: "space-1")
            } else {
                plan = try await service.prepareImport(
                    byteLimit: 32 * 1024 * 1024, expectedSpaceID: "space-1", read: read
                )
            }
            times.append(start.duration(to: clock.now))
            #expect(plan.preview.entryCount + plan.preview.readingDocumentCount == count)
        }
        print("INPUT_SAMPLE kind=\(sample) before=\(initial) peak=\(peakRSS()) median=\(times.dropFirst().sorted()[1])")
    }
}

extension PortableImportValidationTests {
    @Test("Opt-in short record phase comparison",
          .enabled(if: ProcessInfo.processInfo.environment["LANGOTRACE_SHORT_PHASES"] == "1"))
    func measureShortPhases() async throws {
        let count = 20000
        let input = try makeSample(count: count, long: false)
        let service = try GRDBLocalExportService(database: LocalExportServiceTests().makeDatabase())
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let package = try decoder.decode(PortableExportPackage.self, from: input)
        let clock = ContinuousClock()
        func measure(_ name: String, _ operation: () async throws -> Void) async rethrows {
            var times = [Duration]()
            for _ in 0 ..< 6 {
                let start = clock.now
                try await operation()
                times.append(start.duration(to: clock.now))
            }
            print("PHASE \(name) median=\(times.dropFirst().sorted()[2])")
        }
        @Sendable func source() -> @Sendable (Int) -> Data? {
            let offset = Mutex(0)
            return { size in
                offset.withLock { position in
                    guard position < input.count else { return nil }
                    let end = min(input.count, position + size)
                    defer { position = end }
                    return input[position ..< end]
                }
            }
        }
        try await measure("whole-decode") {
            _ = try decoder.decode(PortableExportPackage.self, from: input)
        }
        try await measure("batch-decode") {
            _ = try PortablePackageReader(byteLimit: input.count, read: source()).decode()
        }
        try await measure("checksum") { _ = try PortableImportChecksum.compute(package) }
        await measure("trim") {
            var nonempty = 0
            for row in package.entries {
                if !row.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !row.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { nonempty += 1 }
            }
            #expect(nonempty == count)
        }
        await measure("content") {
            var nonempty = 0
            for row in package.entries where StorageText.hasContent(row.id) && StorageText.hasContent(row.body) {
                nonempty += 1
            }
            #expect(nonempty == count)
        }
        try await measure("no-database") { _ = try service.preview(packageData: input) }
        for occupied in [false, true] {
            if occupied { _ = try await service.importPackage(packageData: input) }
            try await measure(occupied ? "occupied" : "empty") {
                let plan = try await service.prepareImport(
                    byteLimit: input.count, expectedSpaceID: "space-1", read: source()
                )
                #expect(plan.preview.estimate?.skippedEntries == (occupied ? count : 0))
            }
        }
    }
}
