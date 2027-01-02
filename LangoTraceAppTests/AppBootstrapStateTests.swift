import Combine
import Foundation
@testable import LangoTrace
import LangoTraceData
import XCTest

@MainActor
final class AppBootstrapStateTests: XCTestCase {
    func testCompleteWelcomeNotifiesBootstrapObservers() async throws {
        let state = AppBootstrapState(openDatabase: { _ in try AppDatabase.inMemory() })
        await state.start()
        let session = try XCTUnwrap(state.session)
        XCTAssertEqual(session.recoveryState, .restored)
        XCTAssertEqual(session.phase, .welcome)
        var changes = 0
        let subscription = state.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        session.completeWelcome()

        XCTAssertEqual(session.phase, .onboarding)
        XCTAssertEqual(changes, 1)
    }

    func testCancelledBootstrapStopsObservingOldSession() async throws {
        let state = AppBootstrapState(openDatabase: { _ in try AppDatabase.inMemory() })
        await state.start()
        let session = try XCTUnwrap(state.session)
        state.cancel()
        var changes = 0
        let subscription = state.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        session.completeWelcome()

        XCTAssertEqual(session.phase, .onboarding)
        XCTAssertEqual(changes, 0)
    }

    func testStartsLoadingAndPublishesEnvironmentAndSessionAtomically() async {
        let state = AppBootstrapState(openDatabase: { _ in
            try AppDatabase.inMemory()
        })

        XCTAssertEqual(state.phase, .idle)
        await state.start()

        XCTAssertEqual(state.phase, .ready)
        XCTAssertNotNil(state.environment)
        XCTAssertNotNil(state.session)
    }

    func testDatabaseFailureSurfacesRetryableFailedPhaseWithoutPartialGraph() async {
        let state = AppBootstrapState(openDatabase: { _ in
            throw BootstrapTestError.openFailed
        })

        await state.start()

        XCTAssertEqual(state.phase, .failed)
        XCTAssertNil(state.environment)
        XCTAssertNil(state.session)
    }

    func testRetryAfterFailureStartsFromCleanState() async {
        let attempts = BootstrapAttemptCounter()
        let state = AppBootstrapState(openDatabase: { _ in
            let attempt = await attempts.next()
            if attempt == 1 {
                throw BootstrapTestError.openFailed
            }
            return try AppDatabase.inMemory()
        })

        await state.start()
        XCTAssertEqual(state.phase, .failed)

        await state.retry()

        XCTAssertEqual(state.phase, .ready)
        XCTAssertNotNil(state.environment)
        XCTAssertNotNil(state.session)
        let attemptCount = await attempts.value()
        XCTAssertEqual(attemptCount, 2)
    }

    func testCancelThenRetrySerializesDatabaseOpeners() async {
        let gate = BootstrapOpenGate()
        let state = AppBootstrapState(openDatabase: { _ in
            await gate.enterAndWait()
            try Task.checkCancellation()
            return try AppDatabase.inMemory()
        })

        let firstStart = Task { await state.start() }
        await gate.waitForStartedCount(1)

        state.cancel()
        let retry = Task { await state.retry() }
        let duplicateRetry = Task { await state.retry() }
        for _ in 0 ..< 100 {
            if await gate.startedCountValue() >= 2 { break }
            await Task.yield()
        }
        let startedBeforeRelease = await gate.startedCountValue()
        XCTAssertEqual(startedBeforeRelease, 1)
        await gate.releaseAll()

        await firstStart.value
        await retry.value
        await duplicateRetry.value

        XCTAssertEqual(state.phase, .ready)
        let maximumActiveCount = await gate.maximumActiveCount()
        XCTAssertEqual(maximumActiveCount, 1)
    }
}

private enum BootstrapTestError: Error {
    case openFailed
}

private actor BootstrapAttemptCounter {
    private var count = 0

    func next() -> Int {
        count += 1
        return count
    }

    func value() -> Int {
        count
    }
}

private actor BootstrapOpenGate {
    private var startedCount = 0
    private var activeCount = 0
    private var maximumActive = 0
    private var released = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        startedCount += 1
        activeCount += 1
        maximumActive = max(maximumActive, activeCount)
        if !released {
            await withCheckedContinuation { continuation in
                continuations.append(continuation)
            }
        }
        activeCount -= 1
    }

    func waitForStartedCount(_ expected: Int) async {
        while startedCount < expected {
            await Task.yield()
        }
    }

    func releaseAll() {
        released = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }

    func maximumActiveCount() -> Int {
        maximumActive
    }

    func startedCountValue() -> Int {
        startedCount
    }
}
