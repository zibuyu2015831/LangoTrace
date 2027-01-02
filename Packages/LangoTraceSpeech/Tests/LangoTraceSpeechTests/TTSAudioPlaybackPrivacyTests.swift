import Foundation
import Testing

@Suite("TTS audio playback privacy")
struct TTSAudioPlaybackPrivacyTests {
    @Test("audio session failure logs use a stable category")
    func audioSessionLogDoesNotPublishRawErrorDescription() throws {
        let root = try repositoryRoot()
        let source = try String(
            contentsOf: root.appendingPathComponent("Packages/LangoTraceSpeech/Sources/LangoTraceSpeech/TTSAudioPlaybackService.swift"),
            encoding: .utf8
        )
        #expect(!source.contains("error.localizedDescription, privacy: .public"))
        #expect(source.contains("TTS session activation failed: sessionActivationFailed"))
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
