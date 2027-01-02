import Foundation
@testable import LangoTrace
import LangoTraceAI
import LangoTraceCore
import LangoTraceData
import LangoTraceUI
import XCTest

final class AppEnvironmentGenerationTests: XCTestCase {
    func testEarlyExitsUseTheConfirmedPromptAndRejectUnknownMetadata() async throws {
        let database = try AppDatabase.inMemory()
        let environment = AppEnvironment.bootstrap(preopenedDatabase: database)
        let actions = environment.learningMaterialGenerationActions
        let space = try environment.makeLanguageSpaceRepository().createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans", targetLanguageCode: "en", level: .b1, displayName: "English"
            )
        )
        let repository = GRDBLearningContentRepository(database: database)
        let entry = try repository.createEntry(
            NewLearningEntryDraft(title: "A", body: "Journal", source: .typedText, scene: "Daily"), in: space.id
        )
        let spoken = LearningMaterialGenerationStyle.spoken.rawValue
        let formal = LearningMaterialGenerationStyle.formal.rawValue
        await actions.recordBlockedOperation(
            .init(rawValue: "blocked"), entry.id, .generation(presetID: formal), .contentTooLong, .tooLong
        )
        await actions.cancelOperation(.init(rawValue: "cancel"), entry.id, nil, .generation(presetID: spoken), .short)
        await actions.cancelOperation(.init(rawValue: "analyze"), entry.id, nil, .analysis, .short)
        await actions.recordBlockedOperation(
            .init(rawValue: "invalid"), entry.id, .generation(presetID: "private text"), .contentEmpty, .short
        )
        await actions.cancelOperation(.init(rawValue: "default"), entry.id, nil, .generation(presetID: nil), .short)
        await actions.cancelOperation(
            .init(rawValue: "wrong-kind"), entry.id, nil,
            .generation(presetID: LearningMaterialPromptRegistry.analysisPromptID), .short
        )
        let records = try repository.operations(for: entry.id)
        XCTAssertEqual(records.count, 4)
        XCTAssertEqual(
            records.first { $0.operationID.rawValue == "default" }?.promptID,
            LearningMaterialPromptRegistry.generationPromptID
        )
        let blocked = try XCTUnwrap(records.first { $0.operationID.rawValue == "blocked" })
        XCTAssertEqual(blocked.status, .failed)
        XCTAssertEqual(blocked.failureCategory, .contentTooLong)
        XCTAssertEqual(blocked.promptID, formal)
        let cancelled = try XCTUnwrap(records.first { $0.operationID.rawValue == "cancel" })
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertEqual(cancelled.promptID, spoken)
        let analysis = try XCTUnwrap(records.first { $0.operationID.rawValue == "analyze" })
        XCTAssertEqual(analysis.kind, .analyze)
        XCTAssertEqual(analysis.promptID, LearningMaterialPromptRegistry.analysisPromptID)
    }
}
