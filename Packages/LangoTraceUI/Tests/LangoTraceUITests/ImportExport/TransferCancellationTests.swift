#if os(macOS)
    import Foundation
    import LangoTraceCore
    @testable import LangoTraceUI
    import Testing

    @MainActor
    struct TransferCancellationTests {
        @Test("Working phases expose a cancel action and a keyboard shortcut")
        func panel() throws {
            let source = try String(
                contentsOf: langoTraceUISourceFileURL(named: "ImportExport/PortableTransferView.swift"), encoding: .utf8
            )
            #expect(source.contains("store.cancelOperation()"))
            #expect(source.components(separatedBy: ".keyboardShortcut(.cancelAction)").count >= 3)
            #expect(source.contains("transfer.cancelling"))
            #expect(source.contains("transfer.cancelled"))
            #expect(!source.contains("onCancellation: { store.reset() }"))
            #expect(source.contains("store.canStartTransfer"))
        }

        @Test("Every interface language distinguishes cancelling from cancelled")
        func labels() {
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                let locale = Locale(identifier: code)
                let keys = ["transfer.working", "transfer.cancelling", "transfer.cancelled"]
                let values = keys.map { localizedString($0, locale: locale) }
                #expect(Set(values).count == keys.count)
                #expect(values.allSatisfy { !$0.isEmpty && !keys.contains($0) })
            }
        }

        @Test("Cancel waits for the exporter, releases bytes and permits a fresh operation")
        func export() async throws {
            let store = PortableTransferStore(spaceID: "space")
            store.setMigration(true)
            store.setReviewProgress(true)
            let actions = PortableTransferActions(export: { _, write in
                try write(Data([1]))
                await MainActor.run {
                    #expect(store.phase == .preparing)
                    store.cancelOperation()
                    store.cancelOperation()
                    #expect(store.phase == .cancelling)
                    #expect(!store.phase.allowsNewOperation)
                    #expect(store.startOperation {} == nil)
                }
                #expect(Task.isCancelled)
            }, prepare: { _, _ in throw CancellationError() })
            let first = try #require(store.startOperation { await store.prepareExport(using: actions) })
            #expect(store.startOperation {} == nil)
            await first.value
            #expect(store.phase == .cancelled)
            #expect(store.mode == .sameSpace)
            #expect(store.exportFile == nil)
            let retry = PortableTransferActions(export: { _, write in
                try write(Data([2]))
            }, prepare: { _, _ in throw CancellationError() })
            let next = try #require(store.startOperation { await store.prepareExport(using: retry) })
            await next.value
            store.cancelOperation()
            #expect(store.phase == .saving && store.exportFile?.data == Data([2]))
        }

        @Test("A cancelled read or validation cannot leave a confirmable plan", arguments: [true, false])
        func read(cancelDuringRead: Bool) async throws {
            let store = PortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, _ in
                    #expect(!cancelDuringRead)
                    await store.cancelOperation()
                    return Self.preview
                },
                merge: { _, _, result in
                    Issue.record("Cancelled previews cannot commit")
                    return result
                }
            )
            let task = try #require(store.startOperation {
                await store.preview(using: actions) {
                    if cancelDuringRead { await store.cancelOperation() }
                    return Data([1])
                }
            })
            await task.value
            #expect(store.phase == .cancelled)
            #expect(await !store.confirm())
        }

        @Test("A late cancellation honours a committed result, but a rollback clears the plan",
              arguments: [true, false])
        func commit(committed: Bool) async throws {
            let store = PortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions.stub(
                export: { _, _ in }, preview: { _, _ in Self.preview },
                merge: { _, _, result in
                    await store.cancelOperation()
                    if !committed { try Task.checkCancellation() }
                    return result
                }
            )
            await store.preview(using: actions) { Data([1]) }
            let task = try #require(store.startOperation {
                let refresh = await store.confirm()
                #expect(refresh == committed)
            })
            await task.value
            #expect(store.phase == (committed ? .imported(added: 1, skipped: 0) : .cancelled))
            #expect(await !store.confirm())
        }

        @Test("A late save-panel cancellation cannot abandon an unrelated import preview")
        func lateExporter() async {
            let store = PortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions.stub(
                export: { _, write in try write(Data([1])) }, preview: { _, _ in Self.preview },
                merge: { _, _, result in result }
            )
            await store.prepareExport(using: actions)
            store.cancelExport()
            #expect(store.phase == .idle && store.exportFile == nil)
            await store.preview(using: actions) { Data([1]) }
            store.cancelExport()
            #expect(await store.confirm())
        }

        @Test("Leaving before launch cancels the reservation, and finishing old work cannot unlock its replacement")
        func resetAndRetry() async throws {
            let store = PortableTransferStore(spaceID: "space")
            let unstarted = try #require(store.startOperation { Issue.record("Panel already left") })
            #expect(!store.canStartTransfer)
            store.reset()
            await unstarted.value
            #expect(unstarted.isCancelled && store.canStartTransfer)

            let stream = AsyncStream<Void>.makeStream()
            defer { stream.continuation.finish() }
            var retry: Task<Void, Never>?
            let first = try #require(store.startOperation {
                store.reset()
                retry = store.startOperation {
                    for await _ in stream.stream { break }
                }
            })
            await first.value
            let replacement = try #require(retry)
            #expect(!store.canStartTransfer)
            store.reset()
            #expect(replacement.isCancelled)
            stream.continuation.finish()
            await replacement.value
            #expect(store.canStartTransfer)
        }

        private nonisolated static var preview: ImportPreview {
            let result = ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 0, skippedMemories: 0)
            return ImportPreview(entryCount: 1, memoryCount: 0, spaceID: "space", estimate: result)
        }
    }
#endif
