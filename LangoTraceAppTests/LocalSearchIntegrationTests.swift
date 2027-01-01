@testable import LangoTrace
import LangoTraceCore
import LangoTraceData
import LangoTraceUI
import XCTest

final class LocalSearchIntegrationTests: XCTestCase {
    func testOpenSearchRefreshesEditedContentAndSurfacesSpaceDeletion() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let spaces = try environment.makeLanguageSpaceRepository()
        let space = try spaces.createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "English"
            )
        )
        let content = GRDBLearningContentRepository(database: database)
        let entry = try content.createEntry(
            NewLearningEntryDraft(title: "Food", body: "orange", source: .typedText, scene: "Daily"), in: space.id
        )
        let actions = environment.localSearchActions
        try await actions.rebuildIndex(space.id)
        let before = try await actions.search("orange", space.id, 5)
        XCTAssertEqual(before.groups.flatMap(\.hits).map(\.objectID), [entry.id])

        _ = try content.updateEntryBody(entryID: entry.id, spaceID: space.id, body: "lemon")
        let stale = try await actions.search("orange", space.id, 5)
        XCTAssertTrue(stale.isEmpty)
        let current = try await actions.search("lemon", space.id, 5)
        XCTAssertEqual(current.groups.flatMap(\.hits).map(\.objectID), [entry.id])

        _ = try spaces.deleteLanguageSpace(id: space.id)
        do {
            _ = try await actions.search("lemon", space.id, 5)
            XCTFail("Search should reject the deleted space")
        } catch let error as LanguageSpaceError {
            XCTAssertEqual(error, .deleted)
        }
        do {
            try await actions.rebuildIndex(space.id)
            XCTFail("Index preparation should reject the deleted space")
        } catch let error as LanguageSpaceError {
            XCTAssertEqual(error, .deleted)
        }
    }
}
