@testable import LangoTrace
import XCTest

final class PracticeRecordingConfigurationTests: XCTestCase {
    func testInfoPlistsDeclareMicrophoneUsageDescription() throws {
        let root = try repositoryRoot()
        for relativePath in [
            "LangoTraceApp/Supporting/Info-iOS.plist",
            "LangoTraceApp/Supporting/Info-macOS.plist",
        ] {
            let url = root.appendingPathComponent(relativePath)
            let data = try Data(contentsOf: url)
            let plist = try XCTUnwrap(
                PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            )
            let value = try XCTUnwrap(plist["NSMicrophoneUsageDescription"] as? String)
            XCTAssertTrue(value.contains("local"))
            XCTAssertTrue(value.contains("AI"))
        }
    }

    func testMacOSEntitlementsAllowAudioInput() throws {
        let root = try repositoryRoot()
        let entitlementsURL = root.appendingPathComponent("LangoTraceApp/Supporting/LangoTrace-macOS.entitlements")
        let data = try Data(contentsOf: entitlementsURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        XCTAssertEqual(plist["com.apple.security.app-sandbox"] as? Bool, true)
        XCTAssertEqual(plist["com.apple.security.device.audio-input"] as? Bool, true)

        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(
            project.contains("CODE_SIGN_ENTITLEMENTS: LangoTraceApp/Supporting/LangoTrace-macOS.entitlements")
        )
    }

    func testMacOSEntitlementsAllowOutboundNetworkClient() throws {
        let root = try repositoryRoot()
        let entitlementsURL = root.appendingPathComponent("LangoTraceApp/Supporting/LangoTrace-macOS.entitlements")
        let data = try Data(contentsOf: entitlementsURL)
        let plist = try XCTUnwrap(
            PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        )

        // The sandboxed macOS app needs outbound network access for user-triggered
        // AI provider and TTS requests; without this key, signed builds block all requests.
        XCTAssertEqual(plist["com.apple.security.network.client"] as? Bool, true)
    }

    func testRecordingEngineDoesNotUseBluetoothHFP() throws {
        let root = try repositoryRoot()
        let sourceURL = root.appendingPathComponent("LangoTraceApp/AppPracticeRecordingEngine.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        XCTAssertFalse(
            source.contains("allowBluetoothHFP"),
            "AppPracticeRecordingEngine.swift 不应包含 .allowBluetoothHFP，会激活 HFP 双向通道影响 TTS 播放"
        )
    }

    func testRecordingEngineHashesStagedAudioWithoutLoadingWholeFile() throws {
        let root = try repositoryRoot()
        let sourceURL = root.appendingPathComponent("LangoTraceApp/AppPracticeRecordingEngine.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("fileStore.fileInfo(relativePath:"))
        XCTAssertFalse(source.contains("Data(contentsOf: activeURL)"))
    }

    func testCompanionEnrichmentReadFailuresStayVisibleToSendPath() throws {
        let root = try repositoryRoot()
        let sourceURL = root.appendingPathComponent("LangoTraceApp/AppEnvironment+Companion.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)

        XCTAssertTrue(source.contains("private func companionReplyEnrichment("))
        XCTAssertTrue(source.contains(") throws -> CompanionReplyEnrichment"))
        XCTAssertTrue(source.contains("enrichment = try companionReplyEnrichment("))
        XCTAssertTrue(source.contains("return .failed(.other)"))

        for helper in ["companionMemoryContext", "companionStyleDescriptor", "companionBroughtInRecords"] {
            let start = try XCTUnwrap(source.range(of: "private func \(helper)"))
            let remainder = source[start.upperBound...]
            let end = remainder.range(of: "\nprivate func ")?.lowerBound ?? remainder.endIndex
            let body = remainder[..<end]
            XCTAssertFalse(body.contains("try?"), "\(helper) must not silently drop repository failures")
        }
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
