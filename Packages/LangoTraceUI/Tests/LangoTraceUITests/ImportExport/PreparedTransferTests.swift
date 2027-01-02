#if os(macOS)
    import Foundation
    import LangoTraceCore
    @testable import LangoTraceUI
    import Synchronization
    import Testing

    extension PortableTransferStore {
        func preview(using actions: PortableTransferActions, read: @Sendable () async throws -> Data) async {
            await preview { target in
                let data = try await read()
                try Task.checkCancellation()
                let offset = Mutex(data.startIndex)
                return try await actions.prepare({ requested in
                    offset.withLock { start in
                        guard start < data.endIndex else { return nil }
                        let end = min(start + requested, data.endIndex)
                        defer { start = end }
                        return data[start ..< end]
                    }
                }, target)
            }
        }
    }

    extension PortableTransferFile {
        static func readSelection(_ urls: [URL], limit: Int = byteLimit) async throws -> Data {
            try await withSelection(urls, limit: limit) { read in
                var result = Data()
                while let bytes = try read(257) { result.append(bytes) }
                return result
            }
        }
    }

    extension PortableTransferActions {
        /// Fixtures can independently inject preview and write failures without a database.
        static func stub(
            export: @escaping Export,
            preview: @escaping @Sendable (Data, PortableTransferTarget) async throws -> ImportPreview,
            merge: @escaping @Sendable (Data, PortableTransferTarget, ImportResult) async throws -> ImportResult
        ) -> Self {
            Self(export: export) { read, target in
                let data = try read(65536) ?? Data()
                let summary = try await preview(data, target)
                return PortableTransferPlan(preview: summary) {
                    guard let estimate = summary.estimate else { throw PortableTransferFailure.unavailable }
                    return try await merge(data, target, estimate)
                }
            }
        }
    }

    @MainActor
    struct PreparedTransferTests {
        private final class Lifetime: Sendable {
            let onRelease: @Sendable () -> Void
            init(_ onRelease: @escaping @Sendable () -> Void) { self.onRelease = onRelease }
            deinit { onRelease() }
        }

        @Test("Only the selected preview may commit, and clearing the screen releases its data")
        func preparationLifetime() async {
            let writes = Mutex(0)
            let releases = Mutex(0)
            let store = PortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions(export: { _, _ in }, prepare: { read, target in
                let data = try read(65536) ?? Data()
                let estimate = ImportResult(
                    importedEntries: data.isEmpty ? 0 : 1, skippedEntries: 0, importedMemories: 0, skippedMemories: 0
                )
                let preview = ImportPreview(
                    entryCount: estimate.importedEntries, memoryCount: 0, spaceID: target.spaceID, estimate: estimate
                )
                let witness = Lifetime { releases.withLock { $0 += 1 } }
                return PortableTransferPlan(preview: preview) {
                    withExtendedLifetime(witness) { writes.withLock { $0 += 1 } }
                    return estimate
                }
            })
            await store.preview(using: actions) { Data() }
            #expect(releases.withLock { $0 } == 1)
            await store.preview(using: actions) { Data([1]) }
            #expect(releases.withLock { $0 } == 1)
            store.reset()
            #expect(releases.withLock { $0 } == 2)
            #expect(await !store.confirm())
            await store.preview(using: actions) { Data([2]) }
            #expect(await store.confirm())
            #expect(await !store.confirm())
            #expect(releases.withLock { $0 } == 3)
            #expect(writes.withLock { $0 } == 1)
        }
    }
#endif
