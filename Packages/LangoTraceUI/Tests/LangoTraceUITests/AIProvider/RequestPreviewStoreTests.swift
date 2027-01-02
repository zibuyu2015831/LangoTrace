import Foundation
import LangoTraceCore
import LangoTraceData
@testable import LangoTraceUI
import Observation
import Synchronization
import Testing

@MainActor
struct RequestPreviewStoreTests {
    private enum Failure: Error { case save, read }

    private static func preview(_ model: String) -> AIRequestPreviewProjection {
        AIRequestPreviewProjection(
            capability: .learningMaterialGeneration, providerPresetID: "service", modelName: model,
            promptID: nil, promptVersion: nil, lengthBucket: .short,
            includedContent: [.currentEntryBody], excludedContent: []
        )
    }

    @Test("The synchronous card action observes its store and skips sizing while unavailable")
    func actionBoundary() async {
        let new = Self.preview("ready")
        let store = AIRequestPreviewStore { new }
        let sized = Mutex(0)
        let actions = AIRequestPreviewActions { entry, _ in
            store.projection(length: sized.withLock { count in
                count += 1
                return AIRequestLengthBucket(characterCount: entry.body.count)
            })
        }
        let entry = LearningEntry(
            id: "e", spaceID: "s", title: "", body: String(repeating: "字", count: 400),
            source: .typedText, scene: "", createdAt: Date()
        )
        let changed = Mutex(false)
        let initial = withObservationTracking {
            actions.projection(entry)
        } onChange: {
            changed.withLock { $0 = true }
        }
        #expect(initial == nil)
        #expect(sized.withLock { $0 } == 0)
        await store.refresh()
        #expect(changed.withLock { $0 })
        #expect(actions.projection(entry)?.lengthBucket == .medium)
        #expect(sized.withLock { $0 } == 1)
    }

    @Test("A delayed bootstrap cannot overwrite a new recipient or keep a window stale")
    func lateBootstrap() async {
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let reads = Mutex(0)
        let old = Self.preview("old")
        let new = Self.preview("new")
        let store = AIRequestPreviewStore {
            let first = reads.withLock { $0 += 1; return $0 == 1 }
            guard first else { return new }
            started.continuation.finish()
            for await _ in release.stream {}
            return old
        }
        let startup = Task { await store.refresh() }
        for await _ in started.stream {}
        let changed = Mutex(false)
        let initial = withObservationTracking {
            store.projection(length: .short)
        } onChange: {
            changed.withLock { $0 = true }
        }
        #expect(initial == nil)
        await store.withProfileSave {}
        #expect(changed.withLock { $0 })
        release.continuation.finish()
        await startup.value
        #expect(store.projection(length: .short) == new)
        #expect(store.projection(length: .long)?.lengthBucket == .long)
        #expect(store.projection(length: .short)?.lengthBucket == .short)
    }

    @Test("Concurrent settings windows hide the old recipient until the last write completes")
    func concurrentSaves() async {
        let saved = Mutex(Self.preview("old"))
        let store = AIRequestPreviewStore { saved.withLock { $0 } }
        await store.refresh()
        #expect(store.projection(length: .short)?.modelName == "old")
        let started = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        let first = Task {
            await store.withProfileSave {
                started.continuation.finish()
                for await _ in release.stream {}
                return "first"
            }
        }
        for await _ in started.stream {}
        #expect(store.projection(length: .short) == nil)
        let new = Self.preview("committed")
        await store.withProfileSave { saved.withLock { $0 = new } }
        await store.refresh()
        #expect(store.projection(length: .short) == nil)
        release.continuation.finish()
        #expect(await first.value == "first")
        #expect(store.projection(length: .short) == new)
    }

    @Test("Save errors survive a re-read and unreadable or disabled endpoints stay unavailable")
    func failedSaveAndReload() async {
        let saved = Mutex<Result<AIRequestPreviewProjection?, Failure>>(.success(Self.preview("old")))
        let store = AIRequestPreviewStore { try saved.withLock { $0 }.get() }
        await store.refresh()
        do {
            try await store.withProfileSave { throw Failure.save }
            Issue.record("The original failure must reach settings")
        } catch {
            #expect(error as? Failure == .save)
        }
        #expect(store.projection(length: .medium)?.modelName == "old")
        let result = await store.withProfileSave {
            saved.withLock { $0 = .failure(.read) }
            return 42
        }
        #expect(result == 42)
        #expect(store.projection(length: .medium) == nil)
        await store.withProfileSave { saved.withLock { $0 = .success(nil) } }
        #expect(store.projection(length: .short) == nil)
    }
}
