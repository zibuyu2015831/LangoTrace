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
        @State private var operation: Task<Void, Never>?

        init(space: LanguageSpacePreview, onImported: @escaping () -> Void) {
            self.space = space
            self.onImported = onImported
            _store = StateObject(wrappedValue: PortableTransferStore(
                spaceID: space.id,
                languages: TransferLanguages(native: space.nativeLanguageCode, target: space.targetLanguageCode)
            ))
        }

        private var migrating: Bool { store.mode == .deviceMigration }

        private var destination: some View {
            VStack(alignment: .leading, spacing: 4) {
                Label(space.name, systemImage: "globe").font(.headline)
                if migrating {
                    let native = LearningLanguage.find(code: space.nativeLanguageCode)?.nativeName
                        ?? space.nativeLanguage
                    let target = LearningLanguage.find(code: space.targetLanguageCode)?.nativeName
                        ?? space.targetLanguage
                    Text(verbatim: "\(native) → \(target)").foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                destination
                if let actions {
                    feedback(actions)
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
                defaultFilename: migrating ? "LangoTrace-Migration.json" : "LangoTrace.json",
                onCompletion: { result in
                    switch result {
                    case .success: store.finishExport(success: true)
                    case .failure: store.finishExport(success: false)
                    }
                },
                onCancellation: { store.reset() }
            )
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
                guard let actions, selectionActive else { return }
                selectionActive = false
                operation = Task {
                    await store.preview(using: actions) {
                        try await PortableTransferFile.read(result.get())
                    }
                }
            }
            .onDisappear {
                selectionActive = false
                operation?.cancel()
                store.reset()
            }
        }

        private func transferOptions(_ actions: PortableTransferActions) -> some View {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { migrating },
                        set: { store.selectMode($0 ? .deviceMigration : .sameSpace) }
                    )) { LocalizedText("transfer.migration") }
                        .toggleStyle(.switch)
                    if migrating {
                        LocalizedText("transfer.migrationHelp")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Divider()
                option("transfer.export", detail: "transfer.exportDetail", icon: "square.and.arrow.up") {
                    Button {
                        operation = Task {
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
                        selectionActive = true
                        choosingFile = true
                    } label: { LocalizedText("transfer.choose") }
                }
            }
            .disabled(choosingFile)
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
                    .foregroundStyle(.secondary)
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
        private func feedback(_ actions: PortableTransferActions) -> some View {
            switch store.phase {
            case .idle, .saving:
                EmptyView()
            case .preparing, .reading, .importing:
                ProgressView { LocalizedText("transfer.working") }
                    .controlSize(.small)
            case let .preview(estimate):
                preview(estimate, actions: actions)
            case let .imported(added, skipped):
                Label { counts("transfer.result", added, skipped) } icon: { Image(systemName: "checkmark.circle") }
            case .exported:
                message("transfer.exported", icon: "checkmark.circle")
            case let .failed(reason):
                message(reason.messageKey, icon: "exclamationmark.triangle")
            }
        }

        private func preview(_ estimate: ImportResult, actions: PortableTransferActions) -> some View {
            VStack(alignment: .leading, spacing: 12) {
                LocalizedText(estimate.hasAdditions ? "transfer.preview" : "transfer.noChanges")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                counts(
                    "transfer.counts", estimate.importedEntries + estimate.skippedEntries,
                    estimate.importedMemories + estimate.skippedMemories
                )
                counts("transfer.estimate", estimate.added, estimate.skipped).fontWeight(.medium)
                if estimate.hasAdditions {
                    LocalizedText("transfer.mergeDetail").foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack { confirmationButtons(actions) }.fixedSize(horizontal: true, vertical: false)
                        VStack(alignment: .leading) { confirmationButtons(actions) }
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
        private func confirmationButtons(_ actions: PortableTransferActions) -> some View {
            Button { store.reset() } label: { LocalizedText("transfer.cancel") }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
            Button {
                operation = Task {
                    if await store.confirm(using: actions) { onImported() }
                }
            } label: { LocalizedText(migrating ? "transfer.migrationConfirm" : "transfer.confirm") }
                .buttonStyle(.borderedProminent)
        }

        private func counts(_ key: String, _ first: Int, _ second: Int) -> Text {
            Text(verbatim: String(format: localizedString(key, locale: locale), locale: locale, first, second))
        }

        private func message(_ key: String, icon: String) -> some View {
            Label { LocalizedText(key) } icon: { Image(systemName: icon) }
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
