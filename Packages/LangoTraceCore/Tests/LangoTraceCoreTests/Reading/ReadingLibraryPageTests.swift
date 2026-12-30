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

    @Test("deleted page request clamps page size and keeps nullable deletion cursor")
    func deletedPageRequestClampsPageSizeAndNormalizesCursorInputs() {
        let cursor = ReadingDeletedLibraryPageCursor(
            deletedAt: nil,
            updatedAt: Date(timeIntervalSince1970: 300),
            title: "Deleted title",
            id: "deleted-1"
        )
        let request = ReadingDeletedLibraryPageRequest(
            cursor: cursor,
            limit: 10000
        )

        #expect(request.limit == ReadingDeletedLibraryPageRequest.maximumPageSize)
        #expect(request.cursor == cursor)
        #expect(request.cursor?.deletedAt == nil)
    }

    @Test("deleted page contract has an independent nullable deleted-at cursor")
    func deletedPageCursorPreservesNullableDeletedAt() {
        let cursor = ReadingDeletedLibraryPageCursor(
            deletedAt: Date(timeIntervalSince1970: 100),
            updatedAt: Date(timeIntervalSince1970: 200),
            title: "Deleted",
            id: "doc-1"
        )
        let page = ReadingDeletedLibraryPage(
            documents: [],
            nextCursor: cursor
        )

        #expect(page.nextCursor == cursor)
        #expect(page.nextCursor?.deletedAt?.timeIntervalSince1970 == 100)
    }
}
