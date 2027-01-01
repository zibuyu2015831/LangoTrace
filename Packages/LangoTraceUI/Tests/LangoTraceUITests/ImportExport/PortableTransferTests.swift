#if os(macOS)
    import Foundation
    import LangoTraceCore
    @testable import LangoTraceUI
    import Synchronization
    import Testing

    @Suite("Mac portable file transfer")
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
            #expect(view.contains("MacPortableTransferView("))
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
            #expect(try await PortableTransferFile.read(file, limit: bytes.count) == bytes)
            await #expect(throws: PortableTransferFailure.tooLarge) {
                try await PortableTransferFile.read(file, limit: bytes.count - 1)
            }
            await #expect(throws: PortableTransferFailure.read) {
                try await PortableTransferFile.read(file.deletingLastPathComponent())
            }
        }

        @Test("A late file selection cannot resurrect an abandoned preview")
        func ignoresAbandonedPreview() async {
            let store = MacPortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions(
                export: { _, _ in },
                preview: { _ in
                    await store.reset()
                    return ImportPreview(entryCount: 1, memoryCount: 0, spaceID: "space")
                },
                merge: { _, _ in throw CancellationError() }
            )
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .idle)
            #expect(await !store.confirm(using: actions))
        }

        @Test("Both interface languages describe privacy, merge results and recovery")
        func bilingualTransferCopy() {
            let keys = [
                "export", "exportDetail", "save", "import", "importDetail", "choose", "preview", "counts",
                "mergeDetail", "confirm", "cancel", "working", "result", "exported", "unavailable", "wrongSpace",
                "tooLarge", "readFailed", "invalid", "saveFailed", "mergeFailed",
            ]
            for suffix in keys {
                let key = "mac.transfer." + suffix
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
            let actions = PortableTransferActions(
                export: { _, _ in },
                preview: { _ in ImportPreview(entryCount: 1, memoryCount: 2, spaceID: "space") },
                merge: { data, space in
                    #expect(space == "space")
                    calls.withLock { $0.append(data) }
                    return ImportResult(importedEntries: 1, skippedEntries: 0, importedMemories: 1, skippedMemories: 1)
                }
            )
            let store = MacPortableTransferStore(spaceID: "space")
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .preview(ImportPreview(entryCount: 1, memoryCount: 2, spaceID: "space")))
            #expect(calls.withLock { $0.isEmpty })
            store.reset()
            #expect(await !store.confirm(using: actions))
            await store.preview(using: actions) { Data([2]) }
            #expect(await store.confirm(using: actions))
            #expect(await !store.confirm(using: actions))
            #expect(calls.withLock { $0 } == [Data([2])])
            #expect(store.phase == .imported(added: 2, skipped: 1))
        }

        @Test("Wrong space, cancellation and invalid files leave no confirmation available")
        func rejectsWrongSpaceAndStaleWork() async {
            let actions = PortableTransferActions(
                export: { _, _ in },
                preview: { _ in ImportPreview(entryCount: 1, memoryCount: 0, spaceID: "other") },
                merge: { _, _ in throw CancellationError() }
            )
            let store = MacPortableTransferStore(spaceID: "space")
            await store.preview(using: actions) { Data([1]) }
            #expect(store.phase == .failed(.wrongSpace))
            #expect(await !store.confirm(using: actions))
            await store.preview(using: actions) { throw CancellationError() }
            #expect(store.phase == .idle)
            await store.preview(using: actions) { throw CocoaError(.fileReadCorruptFile) }
            #expect(store.phase == .failed(.read))
            #expect(await !store.confirm(using: actions))
        }

        @Test("Export is byte bounded and completion waits for the native panel")
        func exportLifecycle() async {
            let store = MacPortableTransferStore(spaceID: "space")
            let actions = PortableTransferActions(
                export: { space, write in
                    #expect(space == "space")
                    try write(Data([1, 2]))
                    try write(Data([3]))
                },
                preview: { _ in throw CancellationError() },
                merge: { _, _ in throw CancellationError() }
            )
            await store.prepareExport(using: actions, limit: 2)
            #expect(store.phase == .failed(.tooLarge))
            #expect(store.exportFile == nil)
            await store.prepareExport(using: actions, limit: 3)
            #expect(store.exportFile?.data == Data([1, 2, 3]))
            #expect(store.phase == .saving)
            store.finishExport(success: true)
            #expect(store.phase == .exported)
            #expect(store.exportFile == nil)
        }
    }
#endif
