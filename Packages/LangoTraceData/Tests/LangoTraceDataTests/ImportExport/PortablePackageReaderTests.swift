import Foundation
import LangoTraceCore
@testable import LangoTraceData
import Synchronization
import Testing

@Suite("Incremental package input")
struct PortablePackageReaderTests {
    private enum Failure: Error { case read }

    private final class Source: Sendable {
        let data: Data
        let width: Int
        let cursor = Mutex(0)
        init(_ data: Data, width: Int = 65536) {
            self.data = data
            self.width = width
        }

        func next(_ requested: Int) throws -> Data? {
            cursor.withLock { index in
                guard index < data.endIndex else { return nil }
                let end = min(data.endIndex, index + min(width, requested))
                defer { index = end }
                return data[index ..< end]
            }
        }
    }

    private func decode(_ bytes: Data, width: Int = 65536, limit: Int? = nil) throws -> PortableExportPackage {
        let source = Source(bytes, width: width)
        let reader = PortablePackageReader(byteLimit: limit ?? bytes.count, read: source.next)
        return try reader.decode()
    }

    private func reference(_ data: Data) throws -> PortableExportPackage {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(PortableExportPackage.self, from: data)
    }

    private var manifest: String {
        #"{"formatVersion":1,"schemaVersion":"v41","spaceID":"s","entryCount":0,"#
            + #""memoryCount":0,"payloadChecksum":"unused"}"#
    }

    private var legacy: String {
        #"{"memories":[],"manifest":\#(manifest),"entries":[]}"#
    }

    @Test("Reject malformed prefixes before consuming the next chunk and propagate cancellation")
    func rejectsEarly() {
        let reads = Mutex(0)
        let reader = PortablePackageReader(byteLimit: 1000) { _ in
            let first = reads.withLock { count in
                count += 1
                return count == 1
            }
            guard first else { throw Failure.read }
            return Data("INVALID!".utf8)
        }
        #expect(throws: ImportError(reason: .malformed)) { try reader.decode() }
        #expect(reads.withLock { $0 } == 1)
    }

    @Test("Cancellation while fetching a chunk stops the next read")
    func cancelledRead() async {
        let task = Task {
            let reads = Mutex(0)
            defer { #expect(reads.withLock { $0 } == 1) }
            return try PortablePackageReader(byteLimit: 1000) { _ in
                let first = reads.withLock { count in
                    count += 1
                    return count == 1
                }
                guard first else { throw Failure.read }
                withUnsafeCurrentTask { $0?.cancel() }
                return Data(#"{"entries":["#.utf8)
            }.decode()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("Split strings, escapes, braces, multibyte scalars and nested unknown fields at any byte")
    func boundaries() throws {
        let entry = PortableEntrySnapshot(
            id: "entry", spaceID: "s", title: "😀", body: #"\"]},[{"\ } } , 新年"# + "\r\n\t👨‍👩‍👧‍👧",
            source: "typedText", scene: "a", createdAt: Date(timeIntervalSince1970: -10.25),
            updatedAt: Date(timeIntervalSince1970: 3.125)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let row = try #require(String(data: encoder.encode(entry), encoding: .utf8))
        let text = #"""
        {
          "unknown" : [{"nested":[true,null,{},3.5], "more":"\\\"{}]:"}],
          "readingDocuments":null, "memories" : [],
          "ent\u0072ies": [\#(row), \#(row)],
          "manifest": \#(manifest)
        }
        """#
        let bytes = Data(text.utf8)
        let expected = try reference(bytes)
        for width in [1, 2, 3, 4, 7, 19, 64, 512, 65536] {
            #expect(try decode(bytes, width: width) == expected)
        }
        #expect(try decode(Data(legacy.utf8)) == reference(Data(legacy.utf8)))
    }

    @Test("Exact limits, invalid input and duplicate keys never yield a usable package")
    func invalid() throws {
        let bytes = Data(legacy.utf8)
        #expect(try decode(bytes, width: 1) == reference(bytes))
        #expect(throws: ImportStreamError.byteLimitExceeded) {
            try decode(bytes, width: 1, limit: bytes.count - 1)
        }
        let prefix = String(legacy.dropLast())
        let invalid = [
            "", "[]", "{}", prefix, legacy + " null", prefix + #","entr\u0069es":[]}"#,
            prefix + #","manifest":\#(manifest)}"#, prefix + #","extra":[1,,2]}"#,
            prefix + #","extra":{"a": [1,2}}"#, prefix + #","readingDocuments":[,]}"#,
            prefix + #","extra":"unfinished}"#, legacy.replacingOccurrences(of: "[]", with: "[null]"),
            legacy.replacingOccurrences(of: #""entries":[]"#, with: #""other":[]"#),
        ]
        for text in invalid {
            #expect(throws: ImportError(reason: .malformed)) { try decode(Data(text.utf8), width: 2) }
        }
    }

    @Test("Preserve Foundation BOM and UTF-16/32 compatibility even with single byte reads")
    func encodings() throws {
        let encodings: [String.Encoding] = [
            .utf8, .utf16, .utf16BigEndian, .utf16LittleEndian, .utf32, .utf32BigEndian, .utf32LittleEndian,
        ]
        for encoding in encodings {
            let data = try #require(legacy.data(using: encoding))
            #expect(try decode(data, width: 1) == reference(Data(legacy.utf8)))
        }
        for encoding in [String.Encoding.utf16, .utf16LittleEndian, .utf32, .utf32BigEndian] {
            let partial = try #require(legacy.data(using: encoding)) + Data([1])
            #expect(throws: ImportError(reason: .malformed)) { try decode(partial) }
        }
        let marked = Data([239, 187, 191]) + Data(legacy.utf8)
        #expect(try decode(marked, width: 1) == reference(marked))
    }
}

extension PortablePackageReaderTests {
    @Test("Batch boundaries do not hide invalid commas, truncation, embedded byte order marks or mismatched brackets")
    func malformedBatches() throws {
        let entry = PortableEntrySnapshot(
            id: "entry", spaceID: "s", title: "Frame",
            body: String(repeating: "},]\\\"[🌷", count: 6200), source: "typedText", scene: "a",
            createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 1)
        )
        let data = try JSONEncoder().encode(entry)
        let row = try #require(String(data: data, encoding: .utf8))
        #expect(data.count > 65536)
        let head = #"{"manifest":\#(manifest),"memories":[],"entries":["# + row
        let valid = Data((head + "," + row + "]}").utf8)
        #expect(try decode(valid, width: 511) == reference(valid))
        for end in [",," + row + "]}", ",   , ]}", ",[{}]]}", ",", "}", ",{}] garbage"] {
            #expect(throws: ImportError(reason: .malformed)) { try decode(Data((head + end).utf8), width: 4093) }
        }
        let extraBOM = Data(legacy.replacingOccurrences(of: manifest, with: "\u{feff}" + manifest).utf8)
        #expect(throws: (any Error).self) { try reference(extraBOM) }
        #expect(throws: ImportError(reason: .malformed)) { try decode(extraBOM) }
    }

    @Test("Source errors stay distinguishable from file syntax errors and invalid source contracts stop")
    func readFailure() {
        #expect(throws: Failure.read) {
            try PortablePackageReader(byteLimit: 400) { _ in throw Failure.read }.decode()
        }
        #expect(throws: ImportError(reason: .malformed)) {
            try PortablePackageReader(byteLimit: 400) { _ in Data() }.decode()
        }
        #expect(throws: ImportError(reason: .malformed)) {
            try PortablePackageReader(byteLimit: 200_000) { capacity in Data(count: capacity + 1) }.decode()
        }
    }
}

extension PortablePackageReaderTests {
    @Test("Prepared streamed imports bind verified rows, destination and mode across all file versions",
          arguments: [PortableTransferMode.sameSpace, .deviceMigration, .migrationWithReviews])
    func prepared(mode: PortableTransferMode) async throws {
        let fixture = LocalExportServiceTests()
        let source = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: source)
        _ = try GRDBReadingLibraryRepository(database: source).importInlineDocument(
            ReadingInlineDocumentImportInput(
                spaceID: "space-1", title: "Story", body: "A🌷 story.\r\nNow.", sourceFormat: .markdown,
                adapterID: "markdown", adapterVersion: 1, targetLanguageCode: "en", originalFilename: nil,
                originalFileExtension: nil, originalMimeType: nil, originalUTI: nil, originalByteSize: nil
            )
        )
        let collector = ChunkCollector()
        _ = try await GRDBLocalExportService(database: source).writeExportPackage(
            spaceID: "space-1", mode: mode, chunkSize: 31
        ) { collector.append($0) }
        let data = collector.values().reduce(into: Data()) { $0.append($1) }
        let space = mode.isMigration ? "other" : "space-1"
        let target = try GRDBLocalExportService(database: fixture.makeDatabase(space: space))
        let expected = try await target.preview(packageData: data, expectedSpaceID: space, mode: mode)
        let input = Source(data, width: 17)
        let plan = try await target.prepareImport(
            byteLimit: data.count, expectedSpaceID: space, mode: mode, read: input.next
        )
        #expect(plan.preview == expected)
        #expect(try await target.exportPackage(spaceID: space).entries.isEmpty)
        // Rewinding the source after selection must have no effect on confirmation.
        input.cursor.withLock { $0 = 0 }
        let result = try await plan.confirm()
        #expect(result == expected.estimate)
        #expect(result.importedReadingDocuments == 1 && result.importedMemories == 1 && result.importedEntries == 1)
        #expect(input.cursor.withLock { $0 } == 0)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await plan.confirm() }
        let again = try await target.prepareImport(
            byteLimit: data.count, expectedSpaceID: space, mode: mode, read: input.next
        )
        #expect(again.preview.estimate?.skippedReadingDocuments == 1)
        await #expect(throws: ImportError(reason: .previewChanged)) { try await again.confirm() }
    }

    @Test("Altered or truncated input cannot yield a confirmation")
    func alteredInput() async throws {
        let fixture = LocalExportServiceTests()
        let source = try fixture.makeDatabase()
        try await fixture.seedDeposit(in: source)
        let data = try await GRDBLocalExportService(database: source).exportPackageData(spaceID: "space-1")
        let service = try GRDBLocalExportService(database: fixture.makeDatabase())
        let text = try #require(String(data: data, encoding: .utf8))
        let changed = Source(Data(text.replacingOccurrences(of: "Title e1", with: "Altered").utf8), width: 9)
        await #expect(throws: ImportError(reason: .checksumMismatch)) {
            try await service.prepareImport(byteLimit: data.count, expectedSpaceID: "space-1", read: changed.next)
        }
        let partial = Source(data.dropLast(), width: 5)
        await #expect(throws: ImportError(reason: .malformed)) {
            try await service.prepareImport(byteLimit: data.count, expectedSpaceID: "space-1", read: partial.next)
        }
        #expect(try await service.exportPackage(spaceID: "space-1").entries.isEmpty)
    }
}

extension PortablePackageReaderTests {
    @Test("Reject non-object row prefixes before indexing a large array")
    func wrongRowType() {
        for prefix in ["null", "123", "[", ",", #""quoted""#, "{},,", "{}{}"] {
            let source = Source(Data((#"{"entries":["# + prefix).utf8))
            #expect(throws: ImportError(reason: .malformed)) {
                try PortablePackageReader(byteLimit: 1000) { size in
                    guard let bytes = try source.next(size) else { throw Failure.read }
                    return bytes
                }.decode()
            }
        }
    }
}
