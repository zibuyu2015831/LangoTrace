import Foundation
import XCTest

final class AppEnvironmentGenerationLogPrivacyTests: XCTestCase {
    func testGenerationAndAnalysisFailureLogsUseStableCategories() throws {
        let root = try repositoryRoot()
        let sourceURL = root.appendingPathComponent("LangoTraceApp/AppEnvironment.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertFalse(
            source.contains("String(describing: error), privacy: .public"),
            "App generation logs must not publish raw error descriptions"
        )
        for expectedLog in [
            "generationLogger.error(\"generate failed: credentialMissing\")",
            "generationLogger.error(\"generate failed: unknown\")",
            "generationLogger.error(\"analyze failed: credentialMissing\")",
            "generationLogger.error(\"analyze failed: unknown\")",
        ] {
            XCTAssertTrue(source.contains(expectedLog), "Missing stable log category: \(expectedLog)")
        }
    }

    private func repositoryRoot() throws -> URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("project.yml").path) {
                return url
            }
            url.deleteLastPathComponent()
        }
        throw CocoaError(.fileNoSuchFile)
    }
}
