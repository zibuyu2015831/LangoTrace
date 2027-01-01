import Foundation
import Testing
@testable import LangoTraceCore

@Suite("Portable reading document snapshots")
struct PortableReadingDocumentSnapshotTests {
    @Test("Snapshot round trips the inline document and reading position")
    func roundTripsInlineDocument() throws {
        let snapshot = PortableReadingDocumentSnapshot(
            id: "reading-1",
            spaceID: "space-1",
            title: "A short story",
            body: "First paragraph.\n\nSecond paragraph.",
            sourceFormat: "markdown",
            targetLanguageCode: "en",
            contentRevision: 2,
            structureVersion: 3,
            readingProgressPercent: 42,
            lastReadBlockIndex: 1,
            lastReadCharacterOffset: 8,
            lastReadStructureVersion: 3,
            lastReadContentRevision: 2,
            readCompletedAt: nil,
            createdAt: Date(timeIntervalSince1970: 10),
            updatedAt: Date(timeIntervalSince1970: 20)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        let decoded = try decoder.decode(
            PortableReadingDocumentSnapshot.self,
            from: encoder.encode(snapshot)
        )

        #expect(decoded == snapshot)
        #expect(try snapshot.validated() == snapshot)
    }

    @Test("Snapshot validation rejects managed files and invalid progress")
    func validationRejectsUnsupportedSnapshots() throws {
        let managed = PortableReadingDocumentSnapshot(
            id: "reading-1", spaceID: "space-1", title: "Title", body: "Body",
            sourceFormat: "pdf", targetLanguageCode: "en", contentRevision: 1, structureVersion: 1,
            readingProgressPercent: nil, lastReadBlockIndex: nil, lastReadCharacterOffset: nil,
            lastReadStructureVersion: nil, lastReadContentRevision: nil, readCompletedAt: nil,
            createdAt: Date(), updatedAt: Date()
        )
        #expect(throws: PortableReadingDocumentSnapshotError.unsupportedSourceFormat) {
            try managed.validated()
        }

        var invalidProgress = managed
        invalidProgress.sourceFormat = "markdown"
        invalidProgress.readingProgressPercent = 101
        #expect(throws: PortableReadingDocumentSnapshotError.invalidProgress) {
            try invalidProgress.validated()
        }
    }
}
