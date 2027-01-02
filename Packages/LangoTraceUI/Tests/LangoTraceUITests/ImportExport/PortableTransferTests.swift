#if os(macOS)
    import Foundation
    import LangoTraceCore
    @testable import LangoTraceUI
    import Synchronization
    import Testing

    @Suite("Portable file transfer")
    @MainActor
    struct PortableTransferTests {
        @Test("Sidebar and settings route to the real transfer view with user-selected file permission")
        func routesAndPermissions() throws {
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let view = try String(
                contentsOf: root.appendingPathComponent("Sources/LangoTraceUI/MacWorkspaceContentView.swift"),
                encoding: .utf8
            )
            let sources = root.appendingPathComponent("Sources/LangoTraceUI")
            let phone = try String(contentsOf: sources.appendingPathComponent("PhoneMainView.swift"), encoding: .utf8)
            let pad = try String(contentsOf: sources.appendingPathComponent("PadMainSections.swift"), encoding: .utf8)
            #expect(phone.contains("case .settings(.importExport):"))
            #expect(pad.contains("onRoute(.importExport)"))
            #expect(!pad.contains("UnavailableCapabilityView(content: .importExport)"))
            for source in [view, phone, pad] {
                #expect(source.contains(
                    "PortableTransferView(space: languageSpace, onImported: contentStore.reloadAfterImport)"
                ))
                #expect(!source.contains("MacPortableTransferView("))
            }
            #expect(!view.contains("unavailable(\"import-export\")"))
            #expect(!view.contains("macUnavailableView(kind: \"import-export\")"))
            let file = root.deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("LangoTraceApp/Supporting/LangoTrace-macOS.entitlements")
            let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
            let dictionary = try #require(values as? [String: Any])
            #expect(dictionary["com.apple.security.files.user-selected.read-write"] as? Bool == true)
            #expect(dictionary["com.apple.security.files.downloads.read-write"] == nil)
        }

        @Test("File reads preserve bytes and reject oversized input and directories")
        func readsBoundedLocalFile() async throws {
            let file = URL(fileURLWithPath: #filePath)
            let bytes = try Data(contentsOf: file)
            #expect(try await PortableTransferFile.readSelection([file], limit: bytes.count) == bytes)
            await #expect(throws: PortableTransferFailure.tooLarge) {
                try await PortableTransferFile.readSelection([file], limit: bytes.count - 1)
            }
            await #expect(throws: PortableTransferFailure.read) {
                try await PortableTransferFile.readSelection([file.deletingLastPathComponent()])
            }
        }

        @Test("A late file selection cannot resurrect an abandoned preview")
        func ignoresAbandonedPreview() async {
            let store = PortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, _ in
                    await store.reset()
                    return ImportPreview(entryCount: 1, memoryCount: 0, spaceID: "space")
                },
                merge: { _, _, _ in throw CancellationError() }
            )
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .idle)
            #expect(await !store.confirm())
        }

        @Test("A cancelled panel task never starts a file read or database export")
        func cancelledBeforeStarting() async {
            let touches = Mutex(0)
            let actions = PortableTransferActions.stub(
                export: { _, _ in touches.withLock { $0 += 1 } },
                preview: { _, _ in throw CancellationError() },
                merge: { _, _, _ in throw CancellationError() }
            )
            let store = PortableTransferStore(spaceID: "space")
            let task = Task { @MainActor in
                await store.preview(using: actions) {
                    touches.withLock { $0 += 1 }
                    return Data()
                }
                await store.prepareExport(using: actions)
            }
            task.cancel()
            await task.value
            #expect(touches.withLock { $0 } == 0)
            #expect(store.phase == .idle)
        }

        @Test("Both interface languages describe privacy, merge results and recovery")
        func bilingualTransferCopy() {
            let keys = [
                "export", "exportDetail", "save", "import", "importDetail", "choose", "preview", "counts",
                "mergeDetail", "confirm", "cancel", "working", "result", "exported", "unavailable", "wrongSpace",
                "tooLarge", "readFailed", "invalid", "saveFailed", "mergeFailed",
                "estimate", "previewChanged", "noChanges", "migration", "migrationHelp", "migrationImport",
                "migrationConfirm", "languageMismatch", "wrongMode",
            ]
            for suffix in keys {
                let key = "transfer." + suffix
                let english = localizedString(key, locale: Locale(identifier: "en"))
                let chinese = localizedString(key, locale: Locale(identifier: "zh-Hans"))
                #expect(english != key)
                #expect(chinese != key)
                #expect(english != chinese)
            }
        }

        @Test("Only confirmed preview bytes are imported, once, into the selected space")
        func previewAndConfirm() async {
            let calls = Mutex<[Data]>([])
            let estimate = ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 1, skippedMemories: 1)
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, space in
                    #expect(space.spaceID == "space" && space.mode == .sameSpace)
                    return ImportPreview(entryCount: 1, memoryCount: 2, spaceID: space.spaceID, estimate: estimate)
                },
                merge: { data, space, expected in
                    #expect(expected == estimate)
                    #expect(space.spaceID == "space" && space.mode == .sameSpace)
                    calls.withLock { $0.append(data) }
                    return ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 1, skippedMemories: 1)
                }
            )
            let store = PortableTransferStore(spaceID: "space")
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .preview(estimate))
            #expect(calls.withLock { $0.isEmpty })
            store.reset()
            #expect(await !store.confirm())
            await store.preview(using: actions) { Data([2]) }
            #expect(await store.confirm())
            #expect(await !store.confirm())
            #expect(calls.withLock { $0 } == [Data([2])])
            #expect(store.phase == .imported(added: 2, skipped: 1))
        }

        @Test("A reading-only preview can be confirmed and includes skipped documents in the result")
        func readingOnlyPreview() async {
            let estimate = ImportResult(
                importedEntries: 0, skippedEntries: 0, importedMemories: 0, skippedMemories: 0,
                importedReadingDocuments: 1, skippedReadingDocuments: 2
            )
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, target in
                    ImportPreview(
                        entryCount: 0, memoryCount: 0, spaceID: target.spaceID,
                        estimate: estimate, readingDocumentCount: 3
                    )
                },
                merge: { _, _, expected in
                    #expect(expected == estimate)
                    return estimate
                }
            )
            let store = PortableTransferStore(spaceID: "space")
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .preview(estimate))
            #expect(await store.confirm())
            #expect(store.phase == .imported(added: 1, skipped: 2))
        }

        @Test("Empty and fully skipped previews never trigger writes or block another selection")
        func noAdditions() async {
            let store = PortableTransferStore(spaceID: "space")
            for skipped in [0, 2] {
                let estimate = ImportResult(
                    importedEntries: 0, skippedEntries: skipped, importedMemories: 0, skippedMemories: 0
                )
                let actions = PortableTransferActions.stub(
                    export: { _, _ in },
                    preview: { _, space in
                        ImportPreview(entryCount: skipped, memoryCount: 0, spaceID: space.spaceID, estimate: estimate)
                    },
                    merge: { _, _, _ in
                        Issue.record("unexpected write")
                        throw CancellationError()
                    }
                )
                await store.preview(using: actions) { Data([1]) }
                #expect(store.phase == .preview(estimate))
                #expect(store.phase.allowsNewOperation)
                #expect(await !store.confirm())
            }
        }

        @Test("A changed destination clears confirmation and requires a new preview")
        func changedDestination() async {
            let store = PortableTransferStore(spaceID: "space")
            let estimate = ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 0, skippedMemories: 0)
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, space in
                    ImportPreview(entryCount: 1, memoryCount: 0, spaceID: space.spaceID, estimate: estimate)
                },
                merge: { _, _, _ in throw PortableTransferFailure.previewChanged }
            )
            await store.preview(using: actions) { Data([1]) }
            #expect(await !store.confirm())
            #expect(store.phase == .failed(.previewChanged))
            #expect(await !store.confirm())
            await store.preview(using: actions) { Data([2]) }
            #expect(store.phase == .preview(estimate))
        }

        @Test("Preview must match the selected SQLite space ID byte for byte")
        func exactSpaceIdentity() async {
            let store = PortableTransferStore(spaceID: "café")
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, _ in ImportPreview(entryCount: 1, memoryCount: 0, spaceID: "cafe\u{301}") },
                merge: { _, _, _ in throw CancellationError() }
            )
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .failed(.wrongSpace))
            #expect(await !store.confirm())
        }

        @Test("Wrong space, cancellation and invalid files leave no confirmation available")
        func rejectsWrongSpaceAndStaleWork() async {
            let actions = PortableTransferActions.stub(
                export: { _, _ in },
                preview: { _, _ in ImportPreview(entryCount: 1, memoryCount: 0, spaceID: "other") },
                merge: { _, _, _ in throw CancellationError() }
            )
            let store = PortableTransferStore(spaceID: "space")
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .failed(.wrongSpace))
            #expect(await !store.confirm())
            await store.preview(using: actions) { throw CancellationError() }
            #expect(store.phase == .idle)
            await store.preview(using: actions) { throw CocoaError(.fileReadCorruptFile) }
            #expect(store.phase == .failed(.read))
            #expect(await !store.confirm())
        }

        @Test("File mode errors have a different recovery path from language and file failures")
        func migrationErrors() {
            #expect(PortableTransferFailure(.wrongTransferMode) == .wrongMode)
            #expect(PortableTransferFailure(.languageMismatch) == .languageMismatch)
            #expect(PortableTransferFailure(.destinationUnavailable) == .unavailable)
            #expect(PortableTransferFailure(.previewChanged) == .previewChanged)
            #expect(PortableTransferFailure(.malformed) == .invalid)
        }

        @Test("Device migration is explicit, holds its target through confirmation and resets on exit")
        func deviceMigration() async throws {
            let pair = try #require(TransferLanguages(native: "zh-Hans", target: "en"))
            let store = PortableTransferStore(spaceID: "destination", languages: pair)
            let estimate = ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 0, skippedMemories: 0)
            let actions = PortableTransferActions.stub(
                export: { target, write in
                    #expect(target.spaceID == "destination" && target.mode == .deviceMigration)
                    try write(Data([1]))
                },
                preview: { _, target in
                    #expect(target.spaceID == "destination" && target.mode == .deviceMigration)
                    return ImportPreview(
                        entryCount: 1, memoryCount: 0, spaceID: "source", estimate: estimate, languages: pair
                    )
                },
                merge: { data, target, expected in
                    #expect(target.spaceID == "destination" && target.mode == .deviceMigration)
                    #expect(data == Data([2]) && expected == estimate)
                    return estimate
                }
            )
            #expect(store.mode == .sameSpace)
            store.selectMode(.deviceMigration)
            await store.prepareExport(using: actions)
            store.selectMode(.sameSpace)
            #expect(store.mode == .deviceMigration && store.phase == .saving)
            store.finishExport(success: true)
            await store.preview(using: actions) { Data([2]) }
            store.selectMode(.sameSpace)
            #expect(store.mode == .deviceMigration && store.phase == .preview(estimate))
            #expect(!store.phase.allowsNewOperation)
            #expect(await store.confirm())
            store.reset()
            #expect(store.mode == .sameSpace && store.phase == .idle)
        }

        @Test("Migration cannot confirm missing or mismatched language metadata")
        func migrationLanguageGuard() async throws {
            let pair = try #require(TransferLanguages(native: "zh-Hans", target: "en"))
            let store = PortableTransferStore(spaceID: "destination", languages: pair)
            let estimate = ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 0, skippedMemories: 0)
            store.selectMode(.deviceMigration)
            for languages in [nil, TransferLanguages(native: "zh-Hans", target: "ja")] {
                let actions = PortableTransferActions.stub(
                    export: { _, _ in },
                    preview: { _, _ in
                        ImportPreview(
                            entryCount: 1, memoryCount: 0, spaceID: "source", estimate: estimate, languages: languages
                        )
                    },
                    merge: { _, _, _ in throw CancellationError() }
                )
                await store.preview(using: actions) { Data([1]) }
                #expect(store.phase == .failed(.languageMismatch))
                #expect(await !store.confirm())
            }
        }

        @Test("Export is byte bounded and completion waits for the native panel")
        func exportLifecycle() async {
            let store = PortableTransferStore(spaceID: "space")
            let limits = Mutex<[Int]>([])
            let actions = PortableTransferActions.stub(
                export: { space, write in
                    #expect(space.spaceID == "space" && space.mode == .sameSpace)
                    limits.withLock { $0.append(space.exportByteLimit) }
                    try write(Data([1, 2]))
                    try write(Data([3]))
                },
                preview: { _, _ in throw CancellationError() },
                merge: { _, _, _ in throw CancellationError() }
            )
            await store.prepareExport(using: actions, limit: 2)
            #expect(store.phase == .failed(.tooLarge))
            #expect(store.exportFile == nil)
            await store.prepareExport(using: actions, limit: 3)
            #expect(limits.withLock { $0 } == [2, 3])
            #expect(store.exportFile?.data == Data([1, 2, 3]))
            #expect(store.phase == .saving)
            store.finishExport(success: true)
            #expect(store.phase == .exported(.sameSpace))
            #expect(store.exportFile == nil)
        }
    }
#endif
