#if os(macOS)
    import Foundation
    import LangoTraceCore
    @testable import LangoTraceUI
    import Testing

    @MainActor
    struct ReviewTransferControlsTests {
        @Test("Progress is a nested explicit choice and never survives leaving migration")
        func modeChoices() {
            let store = PortableTransferStore(spaceID: "here")
            store.setReviewProgress(true)
            #expect(store.mode == .sameSpace)
            #expect(store.mode.exportName == "LangoTrace.json")
            store.setMigration(true)
            #expect(store.mode == .deviceMigration)
            #expect(store.mode.exportName == "LangoTrace-Migration.json")
            #expect(store.mode.exportDetailKey == "transfer.exportDetail")
            store.setReviewProgress(true)
            #expect(store.mode == .migrationWithReviews)
            #expect(store.mode.exportName == "LangoTrace-Migration-Reviews.json")
            #expect(store.mode.exportDetailKey == "transfer.reviewExport")
            #expect(store.mode.confirmationDetailKey == "transfer.reviewMerge")
            store.setMigration(false)
            store.setMigration(true)
            #expect(store.mode == .deviceMigration)
            #expect(store.mode.confirmationDetailKey == "transfer.mergeDetail")
            store.setReviewProgress(true)
            store.setReviewProgress(false)
            #expect(store.mode == .deviceMigration)
            store.setReviewProgress(true)
            store.reset()
            #expect(store.mode == .sameSpace)
        }

        @Test("A progress preview cannot be relabeled or applied as ordinary migration")
        func modeMismatchAndConfirmation() async throws {
            let pair = try #require(TransferLanguages(native: "zh-Hans", target: "en"))
            let store = PortableTransferStore(spaceID: "here", languages: pair)
            let estimate = ImportResult(importedEntries: 0, skippedEntries: 1, importedMemories: 1, skippedMemories: 2)
            let actions = PortableTransferActions(
                export: { target, write in
                    #expect(target.mode == .migrationWithReviews)
                    try write(Data([3]))
                },
                preview: { data, _ in
                    ImportPreview(
                        entryCount: 1, memoryCount: 3, spaceID: "there", estimate: estimate,
                        languages: pair, includesReviewProgress: data == Data([3])
                    )
                },
                merge: { data, target, expected in
                    #expect(target.mode == .migrationWithReviews && target.spaceID == "here")
                    #expect(data == Data([3]) && expected == estimate)
                    return estimate
                }
            )
            store.setMigration(true)
            await store.preview(using: actions) { Data([3]) }
            #expect(store.phase == .failed(.wrongMode))
            #expect(await !store.confirm(using: actions))
            store.setReviewProgress(true)
            await store.preview(using: actions) { Data([2]) }
            #expect(store.phase == .failed(.wrongMode))
            #expect(await !store.confirm(using: actions))
            await store.prepareExport(using: actions)
            store.setReviewProgress(false)
            #expect(store.mode == .migrationWithReviews && store.exportFile?.data == Data([3]))
            store.finishExport(success: false)
            #expect(store.mode == .migrationWithReviews && store.phase == .failed(.save))
            await store.prepareExport(using: actions)
            store.finishExport(success: true)
            #expect(store.phase == .exported(.migrationWithReviews))
            #expect(store.mode == .deviceMigration)
            store.setReviewProgress(true)
            await store.preview(using: actions) { Data([3]) }
            store.setMigration(false)
            store.setReviewProgress(false)
            #expect(store.mode == .migrationWithReviews && store.phase == .preview(estimate))
            #expect(await store.confirm(using: actions))
            #expect(store.mode == .deviceMigration)
            #expect(await !store.confirm(using: actions))
        }

        @Test("The single-file panel must reject ambiguous selections and reset on cancellation")
        func selectedFile() async throws {
            let file = URL(fileURLWithPath: #filePath)
            let bytes = try Data(contentsOf: file)
            #expect(try await PortableTransferFile.readSelection([file]) == bytes)
            for invalid in [[], [file, file]] {
                await #expect(throws: PortableTransferFailure.read) {
                    try await PortableTransferFile.readSelection(invalid)
                }
            }
            let source = try String(
                contentsOf: langoTraceUISourceFileURL(named: "ImportExport/PortableTransferView.swift"), encoding: .utf8
            )
            #expect(source.contains("allowsMultipleSelection: false"))
            #expect(source.contains("onCancellation: cancelFileSelection"))
        }

        @Test("All supported languages distinguish progress from ordinary transfer")
        func reviewCopy() {
            for code in InterfaceLanguagePreference.supportedLanguageCodes {
                let locale = Locale(identifier: code)
                let keys = [
                    "transfer.reviewToggle", "transfer.reviewExport", "transfer.reviewMerge", "transfer.reviewSaved",
                ]
                for key in keys {
                    let text = localizedString(key, locale: locale)
                    #expect(!text.isEmpty && text != key)
                }
                #expect(localizedString("transfer.reviewExport", locale: locale) !=
                    localizedString("transfer.exportDetail", locale: locale))
            }
        }

        @Test("The two side panels describe progress as optional")
        func sidePanels() {
            for key in ["mac.inspector.importExport.body", "pad.learningPanel.importExport.panel.body"] {
                let zh = localizedString(key, locale: Locale(identifier: "zh-Hans"))
                #expect(zh.contains("开启") && zh.contains("复习进度"))
            }
        }
    }
#endif
