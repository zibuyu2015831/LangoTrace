import Foundation
import LangoTraceCore
import Observation

/// This is feedback for starting local playback, independent of the provider test result.
@MainActor
@Observable
final class SpeechPreviewFeedback {
    enum Phase: Equatable {
        case idle, starting, started, failed, expired
    }

    private(set) var phase: Phase = .idle
    @ObservationIgnored private var operation: Task<Void, Never>?

    var canPlay: Bool { phase == .idle || phase == .failed }

    @discardableResult
    func start(
        _ resource: TTSAudioPreviewResource,
        using play: @escaping AIProviderSettingsActions.PlaySpeechPreview
    ) -> Task<Void, Never>? {
        guard canPlay else { return nil }
        phase = .starting
        let task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let outcome: Phase
            do {
                try await play(resource)
                outcome = .started
            } catch is CancellationError {
                outcome = .idle
            } catch TTSAudioPreviewPlaybackError.missingPreviewAudio {
                outcome = .expired
            } catch {
                outcome = .failed
            }
            guard !Task.isCancelled else { return }
            self?.phase = outcome
        }
        operation = task
        return task
    }

    func reset() {
        operation?.cancel()
        operation = nil
        phase = .idle
    }
}

extension SpeechPreviewFeedback {
    var messageKey: String? {
        switch phase {
        case .failed: "aiProviderSettings.probeCapability.speechPreviewFailed"
        case .expired: "aiProviderSettings.probeCapability.speechPreviewExpired"
        default: nil
        }
    }

    var labelKey: String {
        switch phase {
        case .starting: "aiProviderSettings.probeCapability.speechPreviewStarting"
        case .started: "aiProviderSettings.probeCapability.speechPreviewPlaying"
        default: "aiProviderSettings.probeCapability.speechPreview"
        }
    }
}
