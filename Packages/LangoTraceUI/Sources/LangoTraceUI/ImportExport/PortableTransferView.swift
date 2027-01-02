#if os(macOS) || os(iOS)
    import LangoTraceCore
    import SwiftUI
    import UniformTypeIdentifiers

    struct PortableTransferView: View {
        let space: LanguageSpacePreview
        let onImported: () -> Void
        var body: some View {
            PortableTransferPanel(space: space, onImported: onImported)
                .id([space.id, space.nativeLanguageCode, space.targetLanguageCode].map { Data($0.utf8) })
        }
    }

    private struct PortableTransferPanel: View {
        let space: LanguageSpacePreview
        let onImported: () -> Void
        @Environment(\.portableTransferActions) private var actions
        @Environment(\.locale) private var locale
        @StateObject private var store: PortableTransferStore
        @State private var choosingFile = false
        @State private var selectionActive = false
        @State private var savingFile = false

        init(space: LanguageSpacePreview, onImported: @escaping () -> Void) {
            self.space = space
            self.onImported = onImported
            _store = StateObject(wrappedValue: PortableTransferStore(
                spaceID: space.id,
                languages: TransferLanguages(native: space.nativeLanguageCode, target: space.targetLanguageCode)
            ))
        }

        private var migrating: Bool { store.mode.isMigration }

        private var destination: some View {
            VStack(alignment: .leading, spacing: 4) {
                Label(space.name, systemImage: "globe").font(.headline)
                if migrating {
                    let native = LearningLanguage.find(code: space.nativeLanguageCode)?.nativeName
                        ?? space.nativeLanguage
                    let target = LearningLanguage.find(code: space.targetLanguageCode)?.nativeName
                        ?? space.targetLanguage
                    Text(verbatim: "\(native) → \(target)").foregroundStyle(LangoTraceDesign.ColorToken.mutedInk)
                }
            }
            .accessibilityElement(children: .combine)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                destination
                if let actions {
                    feedback
                    if store.phase.allowsNewOperation {
                        transferOptions(actions)
                    }
                } else {
                    message("transfer.unavailable", icon: "exclamationmark.triangle")
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .fileExporter(
                isPresented: $savingFile,
                item: store.exportFile,
                contentTypes: [.json],
                defaultFilename: store.mode.exportName,
                onCompletion: { result in
                    switch result {
                    case .success: store.finishExport(success: true)
                    case .failure: store.finishExport(success: false)
                    }
                },
                onCancellation: { store.cancelExport() }
            )
            .fileImporter(
                isPresented: $choosingFile,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false,
                onCompletion: { result in
                    guard let actions, selectionActive else { return }
                    selectionActive = false
                    store.startOperation {
                        await store.preview(using: actions) {
                            try await PortableTransferFile.readSelection(result.get())
                        }
                    }
                },
                onCancellation: cancelFileSelection
            )
            .onDisappear {
                selectionActive = false
                store.reset()
            }
        }

        private func cancelFileSelection() {
            guard selectionActive else { return }
            selectionActive = false
            store.reset()
        }

        private func transferOptions(_ actions: PortableTransferActions) -> some View {
            VStack(alignment: .leading, spacing: 20) {
                TransferModeOptions(store: store)
                Divider()
                option("transfer.export", detail: store.mode.exportDetailKey, icon: "square.and.arrow.up") {
                    Button {
                        guard store.canStartTransfer, !selectionActive else { return }
                        store.startOperation {
                            await store.prepareExport(using: actions)
                            if !Task.isCancelled, store.phase == .saving { savingFile = true }
                        }
                    } label: { LocalizedText("transfer.save") }
                }
                Divider()
                option(
                    "transfer.import", detail: migrating ? "transfer.migrationImport" : "transfer.importDetail",
                    icon: "square.and.arrow.down"
                ) {
                    Button {
                        guard store.canStartTransfer, !selectionActive else { return }
                        selectionActive = true
                        choosingFile = true
                    } label: { LocalizedText("transfer.choose") }
                }
            }
            .disabled(choosingFile || selectionActive)
            .langoPanel()
        }

        private func option(
            _ title: String, detail: String, icon: String, @ViewBuilder button: () -> some View
        ) -> some View {
            VStack(alignment: .leading, spacing: 10) {
                Label { LocalizedText(title) } icon: {
                    Image(systemName: icon).foregroundStyle(LangoTraceDesign.ColorToken.accent)
                }
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                LocalizedText(detail)
                    .foregroundStyle(LangoTraceDesign.ColorToken.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                #if os(iOS)
                    button().buttonStyle(.bordered).controlSize(.large)
                #else
                    button()
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        @ViewBuilder
        private var feedback: some View {
            switch store.phase {
            case .idle, .saving:
                EmptyView()
            case .preparing, .reading, .importing:
                VStack(alignment: .leading, spacing: 12) {
                    ProgressView { LocalizedText("transfer.working") }
                        .controlSize(.small)
                    Button(role: .cancel) { store.cancelOperation() } label: { LocalizedText("transfer.cancel") }
                        .keyboardShortcut(.cancelAction)
                        .buttonStyle(.bordered)
                    #if os(iOS)
                        .controlSize(.large)
                    #endif
                }
                .fixedSize(horizontal: false, vertical: true)
            case .cancelling:
                ProgressView { LocalizedText("transfer.cancelling") }
                    .controlSize(.small)
                    .fixedSize(horizontal: false, vertical: true)
            case .cancelled:
                message("transfer.cancelled", icon: "xmark.circle")
            case let .preview(estimate):
                preview(estimate)
            case let .imported(added, skipped):
                Label { counts("transfer.result", added, skipped) } icon: { Image(systemName: "checkmark.circle") }
            case let .exported(savedMode):
                message(
                    savedMode.includesReviewProgress ? "transfer.reviewSaved" : "transfer.exported",
                    icon: "checkmark.circle"
                )
            case let .failed(reason):
                message(reason.messageKey, icon: "exclamationmark.triangle")
            }
        }

        private func preview(_ estimate: ImportResult) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                LocalizedText(estimate.hasAdditions ? "transfer.preview" : "transfer.noChanges")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                counts(
                    "transfer.counts", estimate.importedEntries + estimate.skippedEntries,
                    estimate.importedMemories + estimate.skippedMemories,
                    estimate.importedReadingDocuments + estimate.skippedReadingDocuments
                )
                counts("transfer.estimate", estimate.added, estimate.skipped).fontWeight(.medium)
                if estimate.hasAdditions {
                    LocalizedText(store.mode.confirmationDetailKey)
                        .foregroundStyle(LangoTraceDesign.ColorToken.mutedInk)
                    ViewThatFits(in: .horizontal) {
                        HStack { confirmationButtons }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) { confirmationButtons }
                    }
                    #if os(iOS)
                    .controlSize(.large)
                    #endif
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .langoPanel()
        }

        @ViewBuilder
        private var confirmationButtons: some View {
            Button { store.reset() } label: { LocalizedText("transfer.cancel") }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
            Button {
                store.startOperation {
                    if await store.confirm() { onImported() }
                }
            } label: { LocalizedText(migrating ? "transfer.migrationConfirm" : "transfer.confirm") }
                .buttonStyle(.borderedProminent)
        }

        private func counts(_ key: String, _ first: Int, _ second: Int) -> Text {
            Text(verbatim: String(format: localizedString(key, locale: locale), locale: locale, first, second))
        }

        private func counts(_ key: String, _ first: Int, _ second: Int, _ third: Int) -> Text {
            Text(verbatim: String(format: localizedString(key, locale: locale), locale: locale, first, second, third))
        }

        private func message(_ key: String, icon: String) -> some View {
            Label { LocalizedText(key) } icon: { Image(systemName: icon) }
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    struct TransferModeOptions: View {
        @ObservedObject var store: PortableTransferStore

        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(isOn: Binding(
                    get: { store.mode.isMigration },
                    set: { store.setMigration($0) }
                )) {
                    LocalizedText("transfer.migration").frame(maxWidth: .infinity, alignment: .leading)
                }
                if store.mode.isMigration {
                    Toggle(isOn: Binding(
                        get: { store.mode.includesReviewProgress },
                        set: { store.setReviewProgress($0) }
                    )) {
                        LocalizedText("transfer.reviewToggle").frame(maxWidth: .infinity, alignment: .leading)
                    }
                    LocalizedText("transfer.migrationHelp")
                        .foregroundStyle(LangoTraceDesign.ColorToken.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .tint(LangoTraceDesign.ColorToken.accent)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private extension PortableTransferFailure {
        var messageKey: String {
            switch self {
            case .wrongSpace: "transfer.wrongSpace"
            case .wrongMode: "transfer.wrongMode"
            case .languageMismatch: "transfer.languageMismatch"
            case .tooLarge: "transfer.tooLarge"
            case .read: "transfer.readFailed"
            case .invalid: "transfer.invalid"
            case .save: "transfer.saveFailed"
            case .merge: "transfer.mergeFailed"
            case .previewChanged: "transfer.previewChanged"
            case .unavailable: "transfer.unavailable"
            }
        }
    }
#endif
