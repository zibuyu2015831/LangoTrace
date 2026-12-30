import Foundation
@testable import LangoTrace
import LangoTraceData
import XCTest

@MainActor
final class AppBootstrapStateTests: XCTestCase {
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
