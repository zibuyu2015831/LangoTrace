#if os(macOS)
    import LangoTraceCore
    import SwiftUI
    import UniformTypeIdentifiers

    struct MacPortableTransferView: View {
        let space: LanguageSpacePreview
        let onImported: () -> Void
        @Environment(\.portableTransferActions) private var actions
        @Environment(\.locale) private var locale
        @StateObject private var store: MacPortableTransferStore
        @State private var choosingFile = false
        @State private var savingFile = false
        @State private var operation: Task<Void, Never>?

        init(space: LanguageSpacePreview, onImported: @escaping () -> Void) {
            self.space = space
            self.onImported = onImported
            _store = StateObject(wrappedValue: MacPortableTransferStore(spaceID: space.id))
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                Label(space.name, systemImage: "globe")
                    .font(.headline)
                if let actions {
                    transferOptions(actions)
                    feedback(actions)
                } else {
                    message("mac.transfer.unavailable", icon: "exclamationmark.triangle")
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .fileExporter(
                isPresented: $savingFile,
                item: store.exportFile,
                contentTypes: [.json],
                defaultFilename: "LangoTrace.json",
                onCompletion: { result in
                    switch result {
                    case .success: store.finishExport(success: true)
                    case .failure: store.finishExport(success: false)
                    }
                },
                onCancellation: { store.reset() }
            )
            .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.json]) { result in
                guard let actions else { return }
                operation = Task {
                    await store.preview(using: actions) {
                        try await PortableTransferFile.read(result.get())
                    }
                }
            }
            .onDisappear {
                operation?.cancel()
                store.reset()
            }
        }

        private func transferOptions(_ actions: PortableTransferActions) -> some View {
            VStack(alignment: .leading, spacing: 20) {
                option("mac.transfer.export", detail: "mac.transfer.exportDetail", icon: "square.and.arrow.up") {
                    Button {
                        operation = Task {
                            await store.prepareExport(using: actions)
                            if !Task.isCancelled, store.phase == .saving { savingFile = true }
                        }
                    } label: { LocalizedText("mac.transfer.save") }
                }
                Divider()
                option("mac.transfer.import", detail: "mac.transfer.importDetail", icon: "square.and.arrow.down") {
                    Button { choosingFile = true } label: { LocalizedText("mac.transfer.choose") }
                }
            }
            .disabled(!store.phase.allowsNewOperation)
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
                LocalizedText(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                button()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        @ViewBuilder
        private func feedback(_ actions: PortableTransferActions) -> some View {
            switch store.phase {
            case .idle, .saving:
                EmptyView()
            case .preparing, .reading, .importing:
                ProgressView { LocalizedText("mac.transfer.working") }
                    .controlSize(.small)
            case let .preview(summary):
                VStack(alignment: .leading, spacing: 12) {
                    LocalizedText("mac.transfer.preview").font(.headline)
                    counts("mac.transfer.counts", summary.entryCount, summary.memoryCount)
                    LocalizedText("mac.transfer.mergeDetail").foregroundStyle(.secondary)
                    HStack {
                        Button { store.reset() } label: { LocalizedText("mac.transfer.cancel") }
                            .keyboardShortcut(.cancelAction)
                        Button {
                            operation = Task {
                                if await store.confirm(using: actions) { onImported() }
                            }
                        } label: { LocalizedText("mac.transfer.confirm") }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .langoPanel()
            case let .imported(added, skipped):
                Label { counts("mac.transfer.result", added, skipped) } icon: { Image(systemName: "checkmark.circle") }
            case .exported:
                message("mac.transfer.exported", icon: "checkmark.circle")
            case let .failed(reason):
                message(reason.messageKey, icon: "exclamationmark.triangle")
            }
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
            case .wrongSpace: "mac.transfer.wrongSpace"
            case .tooLarge: "mac.transfer.tooLarge"
            case .read: "mac.transfer.readFailed"
            case .invalid: "mac.transfer.invalid"
            case .save: "mac.transfer.saveFailed"
            case .merge: "mac.transfer.mergeFailed"
            }
        }
    }
#endif
