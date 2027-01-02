import CryptoKit
import Foundation
@testable import LangoTrace
import LangoTraceCore
import LangoTraceData
import LangoTraceSpeech
import LangoTraceUI
import XCTest

final class AppEnvironmentPracticeBootstrapTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("logs", isDirectory: true)
            .appendingPathComponent("AppEnvironmentPracticeBootstrapTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
        temporaryDirectory = nil
    }

    func testBootstrapDoesNotFallBackToDisabledPracticeActions() async throws {
        let environment = AppEnvironment.bootstrap(
            databaseURL: temporaryDirectory
                .appendingPathComponent("LangoTrace.sqlite", isDirectory: false)
        )
        let languageRepository = try environment.makeLanguageSpaceRepository()
        let languageSpace = try languageRepository.createLanguageSpace(
            input: CreateLanguageSpaceInput(
                nativeLanguageCode: "zh-Hans",
                targetLanguageCode: "en",
                level: .a1,
                displayName: "Bootstrap Practice Test \(UUID().uuidString)"
            )
        )
        do {
            _ = try await environment.practiceActions.createOrRestoreSession(
                languageSpace.id,
                PracticeSentenceSnapshot(
                    entryID: "missing-entry",
                    learningMaterialID: "missing-material",
                    sentenceID: "missing-sentence",
                    sentenceIndex: 0,
                    targetTextSnapshot: "I booked the train this morning.",
                    targetTextHash: String(repeating: "a", count: 64),
                    targetLanguageCode: "en",
                    translationSnapshot: "我今天早上订了火车票。",
                    noteSnapshot: nil,
                    sourceEntryBodyHash: nil,
                    materialAnalysisSourceHash: nil,
                    exerciseType: .shadowing,
                    capturedAt: Date(timeIntervalSince1970: 1)
                )
            )
            XCTFail("Practice actions unexpectedly used the disabled fallback.")
        } catch {
            XCTAssertFalse(String(describing: error).contains("disabled-"))
        }
    }

    func testDisabledPracticeActionsExposeRecordingPlaybackFailure() async {
        let actions = PracticeActions.disabled
        await XCTAssertThrowsErrorAsync {
            try await actions.playRecording(
                PracticeSession(
                    id: "session-1",
                    languageSpaceID: "space-1",
                    snapshot: PracticeSentenceSnapshot(
                        entryID: "entry-1",
                        learningMaterialID: "material-1",
                        sentenceID: "sentence-1",
                        sentenceIndex: 0,
                        targetTextSnapshot: "I booked the train this morning.",
                        targetTextHash: String(repeating: "a", count: 64),
                        targetLanguageCode: "en",
                        translationSnapshot: nil,
                        noteSnapshot: nil,
                        sourceEntryBodyHash: nil,
                        materialAnalysisSourceHash: nil,
                        exerciseType: .shadowing,
                        capturedAt: Date(timeIntervalSince1970: 1)
                    ),
                    createdAt: Date(timeIntervalSince1970: 1)
                ),
                "recording-1"
            )
        }
    }

    func testReviewChecksActiveSpaceBeforeProviderLookup() async throws {
        let database = try AppDatabase.inMemory()
        _ = try seedPracticeSessionPrerequisites(in: database)
        let actions = try PracticeActionsAssembly.makeActions(
            database: database,
            mediaArtifactsRoot: temporaryDirectory.appendingPathComponent("MediaArtifacts")
        )
        let submission = PracticeBacktranslationReviewSubmission(
            nativeSentence: "原意", userAttempt: "Attempt", referenceSentence: "Reference"
        )
        for id in ["missing", "space-1"] {
            if id == "space-1" {
                _ = try GRDBLanguageSpaceRepository(database: database).deleteLanguageSpace(id: id)
            }
            do {
                _ = try await actions.reviewBacktranslation(id, submission)
                XCTFail("Expected unavailable language context")
            } catch let failure as PracticeBacktranslationReviewFailure {
                XCTAssertEqual(failure.category, .languageContextUnavailable)
            }
        }
    }

    func testReopeningPracticeRestoresInterruptedRecording() async throws {
        let database = try AppDatabase.inMemory()
        let material = try seedPracticeSessionPrerequisites(in: database)
        let mediaRoot = temporaryDirectory.appendingPathComponent("MediaArtifacts")
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: mediaRoot)
        let snapshot = practiceSnapshot(entryID: material.entryID, materialID: material.id)
        let session = try await GRDBPracticeRepository(database: database).createOrRestoreSession(
            languageSpaceID: "space-1", snapshot: snapshot
        )
        let id = UUID().uuidString
        let bytes = Data("interrupted".utf8)
        let path = "staging/\(id).m4a"
        let url = try fileStore.absoluteURLForInternalUse(relativePath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bytes.write(to: url)
        let input = PracticeRecordingArtifactCommitInput(
            key: PracticeRecordingArtifactKey(
                sessionID: session.id, recordingID: id, attemptNumber: 1,
                targetTextHash: snapshot.targetTextHash, targetLanguageCode: snapshot.targetLanguageCode,
                recordingFormat: .m4a, createdAtBucket: "2026-01-01T00"
            ),
            languageSpaceID: "space-1", sessionID: session.id, recordingID: id, attemptNumber: 1,
            stagedFile: MediaArtifactStagedFileReference(
                relativeStagingPath: path, byteSize: Int64(bytes.count), contentHash: StableHashing.sha256Hex(bytes)
            ),
            mimeType: "audio/mp4", durationSeconds: 1, sampleRate: 44100, channelCount: 1,
            createdAt: Date(timeIntervalSince1970: 400)
        )
        let media = GRDBMediaArtifactRepository(database: database)
        let reserved = try await media.reservePracticeRecordingArtifact(input)
        let actions = try PracticeActionsAssembly.makeActions(
            database: database, mediaArtifactsRoot: mediaRoot, recordingEngine: FailingAppPracticeRecordingEngine()
        )
        let restored = try await actions.createOrRestoreSession("space-1", snapshot)
        XCTAssertEqual(restored.latestReadyRecordingID, id)
        XCTAssertNil(restored.completedRecordingID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        let file = try fileStore.fileInfo(relativePath: reserved.artifact.relativeFilePath)
        XCTAssertEqual(file?.contentHash, input.stagedFile.contentHash)
    }

    func testPracticeActionsAssemblyRefreshesSessionAfterRecordingStop() async throws {
        let database = try AppDatabase.inMemory()
        let material = try seedPracticeSessionPrerequisites(in: database)
        let mediaRoot = temporaryDirectory.appendingPathComponent("MediaArtifacts")
        let fileStore = try LocalMediaArtifactFileStore(rootDirectory: mediaRoot)
        let actions = try PracticeActionsAssembly.makeActions(
            database: database,
            mediaArtifactsRoot: mediaRoot,
            recordingEngine: FakeAppPracticeRecordingEngine(fileStore: fileStore)
        )
        let session = try await actions.createOrRestoreSession(
            "space-1",
            practiceSnapshot(entryID: material.entryID, materialID: material.id)
        )

        let start = try await actions.startRecording(session)
        let stopped = try await actions.stopRecording(start.session, start.recordingID)

        XCTAssertEqual(stopped.latestReadyRecordingID, start.recordingID)

        let practice = GRDBPracticeRepository(database: database)
        let recording = try await practice.readyRecordingArtifact(sessionID: session.id, recordingID: start.recordingID)
        let artifact = try XCTUnwrap(recording)
        try await GRDBMediaArtifactRepository(database: database).invalidateArtifact(
            artifactID: artifact.id, at: Date()
        )
        let restored = try await practice.session(id: session.id)
        let remaining = try XCTUnwrap(restored)
        XCTAssertNil(remaining.latestReadyRecordingID)

        let retry = try await actions.startRecording(remaining)
        let retried = try await actions.stopRecording(retry.session, retry.recordingID)
        XCTAssertEqual(retried.readyRecordings.map(\.id), [retry.recordingID])
    }

    func testPracticeActionsAssemblyRecordsFailureDiagnosticsWhenRecordingStopFails() async throws {
        let database = try AppDatabase.inMemory()
        let material = try seedPracticeSessionPrerequisites(in: database)
        let mediaRoot = temporaryDirectory.appendingPathComponent("MediaArtifacts")
        let logger = InMemoryDiagnosticLogger()
        let actions = try PracticeActionsAssembly.makeActions(
            database: database,
            mediaArtifactsRoot: mediaRoot,
            recordingEngine: FailingAppPracticeRecordingEngine(),
            diagnosticLogger: logger
        )
        let session = try await actions.createOrRestoreSession(
            "space-1",
            practiceSnapshot(entryID: material.entryID, materialID: material.id)
        )

        let start = try await actions.startRecording(session)
        do {
            _ = try await actions.stopRecording(start.session, start.recordingID)
            XCTFail("Expected stop recording to fail")
        } catch {}

        let events = await logger.events()
        let failureEvent = events.first { $0.name == .practiceRecordingFailed }
        XCTAssertEqual(failureEvent?.domain, .practiceRecording)
        XCTAssertEqual(failureEvent?.outcome, .failed)
        XCTAssertEqual(failureEvent?.attributes.contains(.failurePhase("recording_stop")), true)
        XCTAssertEqual(failureEvent?.attributes.contains(.errorCategory("stop_failed")), true)
        XCTAssertFalse(String(describing: events).contains("I booked the train this morning."))
        XCTAssertFalse(String(describing: events).contains(mediaRoot.path))
    }
}

private func XCTAssertThrowsErrorAsync(
    _ expression: () async throws -> some Any,
    file: StaticString = #filePath,
    line: UInt = #line
) async {
    do {
        _ = try await expression()
        XCTFail("Expected expression to throw", file: file, line: line)
    } catch {}
}

private actor FakeAppPracticeRecordingEngine: PracticeRecordingEngine {
    private let fileStore: LocalMediaArtifactFileStore
    private var activeRequest: PracticeRecordingStartRequest?

    init(fileStore: LocalMediaArtifactFileStore) {
        self.fileStore = fileStore
    }

    func requestPermission() async -> PracticeMicrophonePermission {
        .authorized
    }

    func start(_ request: PracticeRecordingStartRequest) async throws {
        activeRequest = request
        let url = try fileStore.absoluteURLForInternalUse(relativePath: request.stagingRelativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("recording".utf8).write(to: url)
    }

    func stop(recordingID: String) async throws -> PracticeRecordingEngineStopResult {
        guard let activeRequest, activeRequest.recordingID == recordingID else {
            throw PracticeRecordingFailure.noActiveRecording
        }
        let url = try fileStore.absoluteURLForInternalUse(relativePath: activeRequest.stagingRelativePath)
        let data = try Data(contentsOf: url)
        self.activeRequest = nil
        return PracticeRecordingEngineStopResult(
            stagedFile: MediaArtifactStagedFileReference(
                relativeStagingPath: activeRequest.stagingRelativePath,
                byteSize: Int64(data.count),
                contentHash: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            ),
            durationSeconds: 1.2,
            byteSize: Int64(data.count),
            contentHash: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        )
    }

    func cancel(recordingID _: String) async {}
}

private actor FailingAppPracticeRecordingEngine: PracticeRecordingEngine {
    func requestPermission() async -> PracticeMicrophonePermission {
        .authorized
    }

    func start(_: PracticeRecordingStartRequest) async throws {}

    func stop(recordingID _: String) async throws -> PracticeRecordingEngineStopResult {
        throw PracticeRecordingFailure.stopFailed
    }

    func cancel(recordingID _: String) async {}
}

private func practiceSnapshot(entryID: String, materialID: String) -> PracticeSentenceSnapshot {
    PracticeSentenceSnapshot(
        entryID: entryID,
        learningMaterialID: materialID,
        sentenceID: "\(materialID)-sentence-1",
        sentenceIndex: 0,
        targetTextSnapshot: "I booked the train this morning.",
        targetTextHash: "target-hash-1",
        targetLanguageCode: "en",
        translationSnapshot: "我今天早上订了火车票。",
        noteSnapshot: "booked 表示已经完成预订。",
        sourceEntryBodyHash: "source-hash",
        materialAnalysisSourceHash: "analysis-hash",
        exerciseType: .shadowing,
        capturedAt: Date(timeIntervalSince1970: 100)
    )
}

private func seedPracticeSessionPrerequisites(in database: AppDatabase) throws -> LearningMaterial {
    let languageRepository = GRDBLanguageSpaceRepository(
        database: database,
        clock: { Date(timeIntervalSince1970: 1) },
        idGenerator: { "space-1" }
    )
    _ = try languageRepository.createLanguageSpace(
        input: CreateLanguageSpaceInput(
            nativeLanguageCode: "zh-Hans",
            targetLanguageCode: "en",
            level: .b1,
            displayName: "English"
        )
    )
    let ids = LockedIDGenerator(["entry-1", "material-1"])
    let contentRepository = GRDBLearningContentRepository(
        database: database,
        clock: { Date(timeIntervalSince1970: 2) },
        idGenerator: { ids.next() }
    )
    let entry = try contentRepository.createEntry(
        NewLearningEntryDraft(
            title: "Morning commute",
            body: "我今天早上订了火车票。",
            source: .typedText,
            scene: "生活记录"
        ),
        in: "space-1"
    )
    return try contentRepository.saveGeneratedMaterial(
        LearningMaterialGenerationResult(
            entryID: entry.id,
            spaceID: entry.spaceID,
            inputKind: .nativeRecord,
            promptMode: .automaticLearningMaterial,
            learningText: "I booked the train this morning.",
            revisionSummary: [],
            analysis: LearningMaterialAnalysis(
                status: .fresh,
                sourceTextHash: "analysis-hash",
                sentences: [
                    LearningSentenceAnalysis(
                        id: "sentence-1",
                        nativeSentence: "我今天早上订了火车票。",
                        targetSentence: "I booked the train this morning.",
                        literalTranslation: "I booked the train this morning.",
                        naturalTranslation: "我今天早上订了火车票。",
                        grammarNotes: [],
                        keyPoints: [],
                        position: 0
                    ),
                ],
                memoryCandidates: [],
                practiceCandidates: []
            ),
            metadata: LearningMaterialGenerationMetadata(
                promptID: "prompt",
                promptVersion: "1",
                providerProfileID: "profile-1",
                providerEndpointID: "endpoint-tts",
                providerPresetID: "openai",
                modelName: "gpt-4o-mini",
                generatedAt: Date(timeIntervalSince1970: 2)
            )
        ),
        for: entry.id
    )
}

private final class LockedIDGenerator: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [String]

    init(_ ids: [String]) {
        self.ids = ids
    }

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard !ids.isEmpty else {
            return UUID().uuidString
        }
        return ids.removeFirst()
    }
}
