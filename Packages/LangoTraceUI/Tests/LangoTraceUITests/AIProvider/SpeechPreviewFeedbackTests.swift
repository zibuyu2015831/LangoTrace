import Foundation
import LangoTraceCore
@testable import LangoTraceUI
import Testing

@MainActor
@Suite("Provider test voice feedback")
struct SpeechPreviewFeedbackTests {
    let sample = TTSAudioPreviewResource(id: "example", storage: .memory, byteCount: 10)

    @Test("A local playback failure offers a retry without running a provider test")
    func retry() async {
        let feedback = SpeechPreviewFeedback()
        let actions = AIProviderSettingsActions(playSpeechPreview: { _ in
            throw TTSAudioPreviewPlaybackError.playbackFailed
        })
        await feedback.start(sample, using: actions.playSpeechPreview)?.value
        #expect(feedback.phase == .failed)
        #expect(feedback.canPlay)
        let expected = sample
        await feedback.start(sample) { resource in #expect(resource == expected) }?.value
        #expect(feedback.phase == .started)
        feedback.reset()
        #expect(feedback.phase == .idle)
    }

    @Test("A missing clip requires a fresh test, not another attempt to play the same clip")
    func expired() async {
        let feedback = SpeechPreviewFeedback()
        await feedback.start(sample) { _ in throw TTSAudioPreviewPlaybackError.missingPreviewAudio }?.value
        #expect(feedback.phase == .expired)
        #expect(!feedback.canPlay)
        #expect(feedback.start(sample) { _ in Issue.record("stale clip played") } == nil)
        feedback.reset()
        #expect(feedback.canPlay)
    }

    @Test("Cancellation is silent and a default action cannot claim playback")
    func cancellation() async {
        let feedback = SpeechPreviewFeedback()
        await feedback.start(sample) { _ in throw CancellationError() }?.value
        #expect(feedback.phase == .idle)
        await feedback.start(sample, using: AIProviderSettingsActions().playSpeechPreview)?.value
        #expect(feedback.phase != .started)
    }

    @Test("A dismissed request cannot change a later preview", .timeLimit(.minutes(1)))
    func staleCompletion() async throws {
        let feedback = SpeechPreviewFeedback()
        let (stream, signal) = AsyncStream<CheckedContinuation<Void, Never>>.makeStream()
        let first = feedback.start(sample) { _ in
            await withCheckedContinuation { continuation in
                signal.yield(continuation)
            }
            throw TTSAudioPreviewPlaybackError.playbackFailed
        }
        var iterator = stream.makeAsyncIterator()
        let waiting = try #require(await iterator.next())
        #expect(feedback.phase == .starting)
        #expect(feedback.start(sample) { _ in Issue.record("duplicate") } == nil)
        feedback.reset()
        await feedback.start(sample) { _ in }?.value
        waiting.resume()
        await first?.value
        #expect(feedback.phase == .started)
    }
}

extension SpeechPreviewFeedbackTests {
    @Test("Playback actions and recovery copy exist in every interface language")
    func translations() throws {
        let url = langoTraceUISourceFileURL(named: "Resources/Localizable.xcstrings")
        let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(root["strings"] as? [String: [String: Any]])
        let controls = ["", "Starting", "Playing", "Failed", "Expired"].map {
            "aiProviderSettings.probeCapability.speechPreview" + $0
        }
        for key in controls + [
            "aiProviderSettings.probeCapability.speechSynthesis", "aiProviderSettings.probeCapabilityStatus.succeeded",
        ] {
            let localized = try #require(strings[key]?["localizations"] as? [String: [String: Any]])
            let missing = InterfaceLanguagePreference.supportedLanguageCodes.filter { code in
                let unit = localized[code]?["stringUnit"] as? [String: String]
                return unit?["value"]?.isEmpty != false
            }
            #expect(missing.isEmpty, "Missing translations for \(key)")
        }
    }
}
