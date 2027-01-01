import LangoTraceCore
import Observation

/// Shared across windows. Only the non-sensitive disclosure is observed;
/// neither the saved endpoint nor any entry body is retained.
@MainActor
@Observable
public final class AIRequestPreviewStore {
    private let load: @Sendable () async throws -> AIRequestPreviewProjection?
    private var template: AIRequestPreviewProjection?
    @ObservationIgnored private var revision: UInt64 = 0
    @ObservationIgnored private var pendingWrites = 0

    public nonisolated init(load: @escaping @Sendable () async throws -> AIRequestPreviewProjection?) {
        self.load = load
    }

    public func projection(length: @autoclosure () -> AIRequestLengthBucket) -> AIRequestPreviewProjection? {
        guard var value = template else { return nil }
        value.lengthBucket = length()
        return value
    }

    public func refresh() async {
        guard pendingWrites == 0 else { return }
        revision &+= 1
        let ticket = revision
        let loaded = try? await load()
        guard ticket == revision else { return }
        template = loaded
    }

    /// Do not display a previous recipient while settings can change. Read back
    /// the committed profile, even if a concurrent save finishes out of order.
    public func withProfileSave<Value: Sendable>(
        _ save: @Sendable () async throws -> Value
    ) async rethrows -> Value {
        revision &+= 1
        pendingWrites += 1
        template = nil
        let result: Value
        do {
            result = try await save()
        } catch {
            await finishWrite()
            throw error
        }
        await finishWrite()
        return result
    }

    private func finishWrite() async {
        pendingWrites -= 1
        await refresh()
    }
}
