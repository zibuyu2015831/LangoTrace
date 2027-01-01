import Foundation
@testable import LangoTraceCore
import Testing

@Suite("Import/export canonical streaming checksum")
struct ImportExportTests {
    @Test("streaming checksum matches the v1 array checksum")
    func streamingChecksumMatchesArrayChecksum() throws {
        let entries = [
            PortableEntrySnapshot(
                id: "entry-b", spaceID: "space-1", title: "B \"quote\"", body: "body-b\n二",
                source: "typedText", scene: "life",
                createdAt: Date(timeIntervalSince1970: 2), updatedAt: Date(timeIntervalSince1970: 2)
            ),
            PortableEntrySnapshot(
                id: "entry-a", spaceID: "space-1", title: "A", body: "body-a", source: "typedText", scene: "life",
                createdAt: Date(timeIntervalSince1970: 1), updatedAt: Date(timeIntervalSince1970: 1)
            ),
        ]
        let memories = [
            PortableMemorySnapshot(
                id: "memory-b", spaceID: "space-1", entryID: nil, kind: "wordPhrase", text: "b", note: "é",
                exampleTarget: "", exampleNative: "", difficulty: "easy", createdAt: Date(timeIntervalSince1970: 2)
            ),
            PortableMemorySnapshot(
                id: "memory-a", spaceID: "space-1", entryID: "entry-a", kind: "wordPhrase", text: "a", note: "",
                exampleTarget: "", exampleNative: "", difficulty: "easy", createdAt: Date(timeIntervalSince1970: 1)
            ),
        ]

        var hasher = LangoTraceExportPayloadHasher()
        for entry in entries.sorted(by: { $0.id < $1.id }) {
            try hasher.appendEntry(entry)
        }
        for memory in memories.sorted(by: { $0.id < $1.id }) {
            try hasher.appendMemory(memory)
        }

        #expect(
            hasher.finalize() == LangoTraceExportFormat.payloadChecksum(entries: entries, memories: memories)
        )
    }

    @Test("streaming checksum handles empty payload families")
    func streamingChecksumHandlesEmptyPayloadFamilies() {
        let hasher = LangoTraceExportPayloadHasher()
        #expect(hasher.finalize() == LangoTraceExportFormat.payloadChecksum(entries: [], memories: []))
    }
}

extension ImportExportTests {
    @Test("Migration integrity covers source identity, language direction and the payload")
    func migrationMetadata() throws {
        let pair = try #require(TransferLanguages(native: "zh-Hans", target: "en"))
        let reverse = try #require(TransferLanguages(native: "en", target: "zh-Hans"))
        #expect(TransferLanguages(native: "en", target: "en") == nil)
        #expect(TransferLanguages(native: "unknown", target: "en") == nil)
        let checksum = try pair.migrationChecksum(spaceID: "a", payload: "1")
        #expect(try checksum == pair.migrationChecksum(spaceID: "a", payload: "1"))
        #expect(try checksum != pair.migrationChecksum(spaceID: "b", payload: "1"))
        #expect(try checksum != pair.migrationChecksum(spaceID: "a", payload: "2"))
        #expect(try checksum != reverse.migrationChecksum(spaceID: "a", payload: "1"))
        let json = Data(#"{"native":"en","target":"unknown"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(TransferLanguages.self, from: json) }
    }
}
