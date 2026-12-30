import Foundation
@testable import LangoTraceCore
import Testing

@Suite("Reading library page contract")
struct ReadingLibraryPageTests {
    @Test("page request clamps page size and keeps filter state")
    func pageRequestClampsPageSize() {
        let request = ReadingLibraryPageRequest(
            filter: .favoritesOnly,
            search: ReadingLibrarySearchQuery(rawValue: "travel"),
            collectionTitle: "Essays",
            tagName: "trip",
            cursor: nil,
            limit: 10000
        )

        #expect(request.limit == ReadingLibraryPageRequest.maximumPageSize)
        #expect(request.filter == .favoritesOnly)
        #expect(request.search?.normalized == "travel")
        #expect(request.collectionTitle == "Essays")
        #expect(request.tagName == "trip")
    }

    @Test("page cursor preserves nullable opened date and stable tie breakers")
    func pageCursorPreservesStableOrderingFields() {
        let cursor = ReadingLibraryPageCursor(
            lastOpenedAt: nil,
            updatedAt: Date(timeIntervalSince1970: 200),
            title: "A title",
            id: "doc-1"
        )
        let copy = ReadingLibraryPageCursor(
            lastOpenedAt: nil,
            updatedAt: Date(timeIntervalSince1970: 200),
            title: "A title",
            id: "doc-1"
        )

        #expect(cursor == copy)
        #expect(cursor.lastOpenedAt == nil)
        #expect(cursor.updatedAt.timeIntervalSince1970 == 200)
    }
}
