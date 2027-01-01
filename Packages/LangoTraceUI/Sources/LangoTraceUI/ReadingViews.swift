import LangoTraceCore
import SwiftUI
import UniformTypeIdentifiers

struct ReadingLibraryView: View {
    let platform: ReadingPlatformRole
    @ObservedObject var store: ReadingLibraryStore
    let explanationAction: ReadingExplanationAction
    let ttsAction: ReadingTTSAction
    let cacheStorage: (any ExplanationCacheStorage)?
    var onOpenPhoneDocument: ((String) -> Void)?
    var onLanguageSpaceAction: (() -> Void)?
    var onSettingsAction: (() -> Void)?
    @StateObject private var documentStore: ReadingDocumentStore
    @State private var importTitle = ""
    @State private var importBody = ""
    @State private var isImportSheetPresented = false
    @State private var isFileImporterPresented = false
    @State private var filePickerSession: Int?
    @State private var collectionDrafts: [String: String] = [:]
    @State private var tagDrafts: [String: String] = [:]
    @State private var isInspectorFolded = false
    @Environment(\.readingLookupCaptureAction) private var readingLookupCaptureAction
    @Environment(\.readingBandLevelSource) private var readingBandLevelSource

    init(
        platform: ReadingPlatformRole,
        store: ReadingLibraryStore,
        explanationAction: @escaping ReadingExplanationAction,
        ttsAction: @escaping ReadingTTSAction,
        cacheStorage: (any ExplanationCacheStorage)? = nil,
        onOpenPhoneDocument: ((String) -> Void)? = nil,
        onLanguageSpaceAction: (() -> Void)? = nil,
        onSettingsAction: (() -> Void)? = nil
    ) {
        self.platform = platform
        self.store = store
        self.explanationAction = explanationAction
        self.ttsAction = ttsAction
        self.cacheStorage = cacheStorage
        self.onOpenPhoneDocument = onOpenPhoneDocument
        self.onLanguageSpaceAction = onLanguageSpaceAction
        self.onSettingsAction = onSettingsAction
        _documentStore = StateObject(wrappedValue: ReadingDocumentStore(
            documentID: store.selectedDocument?.id ?? "",
            spaceID: store.languageSpace.id,
            contentRevision: store.selectedDocument?.contentRevision ?? 1,
            nativeLanguageCode: store.languageSpace.nativeLanguageCode,
            targetLanguageCode: store.languageSpace.targetLanguageCode,
            proficiencyLevelCode: store.languageSpace.level.rawValue,
            explanationAction: explanationAction,
            ttsAction: ttsAction,
            cacheStorage: cacheStorage
        ))
    }

    var body: some View {
        Group {
            switch platform {
            case .phone:
                phoneLibraryHome
            case .pad, .mac:
                desktopLibraryAndReader
            }
        }
        .task {
            documentStore.reconnectLookupCapture(readingLookupCaptureAction)
            documentStore.reconnectBandSource(readingBandLevelSource)
            await documentStore.evaluateBandForDocumentOpen()
            await store.reload()
        }
        .onChange(of: store.spaceGeneration) {
            isFileImporterPresented = false
            filePickerSession = nil
            isImportSheetPresented = false
            importTitle = ""
            importBody = ""
            collectionDrafts = [:]
            tagDrafts = [:]
        }
        .sheet(isPresented: $isImportSheetPresented) {
            ReadingImportSheetView(
                importTitle: $importTitle,
                importBody: $importBody,
                isImporting: store.importState == .loading,
                errorTextKey: store.importState == .failed ? "reading.import.error.generic" : nil,
                onCancel: {
                    isImportSheetPresented = false
                },
                onSave: {
                    let session = store.spaceGeneration
                    Task { [importTitle, importBody] in
                        guard session == store.spaceGeneration else { return }
                        do {
                            try await store.importPastedText(title: importTitle, body: importBody)
                            self.importTitle = ""
                            self.importBody = ""
                            isImportSheetPresented = false
                        } catch {
                            // Keep the sheet and draft; store.importState drives the error line.
                        }
                    }
                }
            )
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.plainText, UTType(filenameExtension: "md") ?? .plainText],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case let .success(urls):
                guard let url = urls.first, let session = filePickerSession else { return }
                filePickerSession = nil
                Task {
                    guard session == store.spaceGeneration else { return }
                    do {
                        try await store.importFile(url: url)
                    } catch {
                        // The store owns the visible failure state. Keep this
                        // callback from turning a failed import into a silent no-op.
                    }
                }
            case let .failure(error):
                guard let session = filePickerSession else { return }
                filePickerSession = nil
                store.handleFileImportFailure(for: session, error: error)
            }
        }
        .task(id: documentStoreSyncKey) {
            syncDocumentStore()
        }
        .sheet(isPresented: editorPresentedBinding) {
            if let document = store.selectedDocument {
                ReadingDocumentEditorSheet(
                    title: draftTitleBinding,
                    draftBody: draftBodyBinding,
                    saveState: documentStore.saveState,
                    saveFailure: documentStore.saveFailure,
                    canSave: documentStore.canSaveDraft,
                    sourceFormat: document.sourceFormat,
                    onCancel: { documentStore.cancelEditing() },
                    onSave: { Task { await documentStore.saveEdits(document, in: store, platform: platform) } }
                )
            }
        }
    }

    private var phoneLibraryHome: some View {
        ReadingPhoneLibraryHomeView(
            store: store,
            isImportSheetPresented: $isImportSheetPresented,
            isFileImporterPresented: filePickerBinding,
            onLanguageSpaceAction: onLanguageSpaceAction,
            onSettingsAction: onSettingsAction,
            onOpenDocument: { documentID in
                Task {
                    guard await store.openDocument(documentID, platform: .phone) else { return }
                    onOpenPhoneDocument?(documentID)
                }
            }
        )
    }

    private var desktopLibraryAndReader: some View {
        let layout = ReadingLayoutModel.platform(platform)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 0) {
                libraryWorkbenchPane(layout: layout)
                Divider()
                readerWorkbenchPane(layout: layout)
                if layout.showsPersistentInspector, !effectiveFolded(layout: layout) {
                    Divider()
                    inspectorWorkbenchPane(layout: layout)
                }
            }
            .background(LangoTraceDesign.ColorToken.surfaceBase)

            VStack(spacing: 0) {
                libraryPane
                Divider()
                readerPane
                if layout.showsPersistentInspector, !effectiveFolded(layout: layout) {
                    Divider()
                    inspectorPane
                }
            }
        }
    }

    private func effectiveFolded(layout: ReadingLayoutModel) -> Bool {
        layout.canFoldInspector && isInspectorFolded
    }

    private func libraryWorkbenchPane(layout: ReadingLayoutModel) -> some View {
        libraryPane
            .frame(width: layout.workspaceStyle == .balancedWorkbench ? 316 : 292)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(LangoTraceDesign.ColorToken.surfaceSidebar)
    }

    private func readerWorkbenchPane(layout: ReadingLayoutModel) -> some View {
        let folded = effectiveFolded(layout: layout)
        return ReadingProgressScroll(
            store: store, document: store.selectedDocument, presentation: store.selectedPresentation
        ) {
            readerWorkbenchBody(layout: layout)
                .padding(.horizontal, layout.workspaceStyle == .balancedWorkbench ? 28 : 24)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LangoTraceDesign.ColorToken.surfaceBase)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if folded {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isInspectorFolded = false
                    }
                } label: {
                    Image(systemName: "sidebar.right")
                        .font(.body)
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                        .padding(10)
                        .background(LangoTraceDesign.ColorToken.surfacePanel)
                        .clipShape(.circle)
                }
                .buttonStyle(.plain)
                .padding(.top, 20)
                .padding(.trailing, 16)
                .accessibilityLabel(localizedString("reading.inspector.expand"))
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if folded,
               let selection = documentStore.selectedSelection,
               documentStore.compactLearningPanelState != .hidden
            {
                ReadingCompactLearningPanel(
                    selection: selection,
                    explanationResult: documentStore.explanationResult,
                    explanationState: documentStore.explanationState,
                    audioState: documentStore.audioState,
                    panelState: documentStore.compactLearningPanelState,
                    explanationSource: documentStore.explanationSource,
                    currentExplanationMode: documentStore.currentExplanationMode,
                    onSwitchMode: { documentStore.switchExplanationMode($0) },
                    onExplain: { documentStore.explainSelection() },
                    onListen: { documentStore.playSelectionSentence() },
                    onClear: { documentStore.clearSelection() },
                    onRegenerate: { documentStore.regenerateExplanation() }
                )
            }
        }
    }

    private func inspectorWorkbenchPane(layout: ReadingLayoutModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if layout.canFoldInspector {
                HStack {
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isInspectorFolded = true
                        }
                    } label: {
                        Image(systemName: "sidebar.right")
                            .font(.body)
                            .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localizedString("reading.inspector.fold"))
                }
                .padding(.top, 16)
                .padding(.horizontal, 16)
            }
            inspectorPane
                .padding(.horizontal, 16)
                .padding(.vertical, layout.canFoldInspector ? 8 : 20)
        }
        .frame(width: layout.workspaceStyle == .balancedWorkbench ? 292 : 268)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(LangoTraceDesign.ColorToken.surfaceInspector)
    }

    private var libraryPane: some View {
        ReadingLibraryPane(
            store: store,
            platform: platform,
            isImportSheetPresented: $isImportSheetPresented,
            isFileImporterPresented: filePickerBinding,
            collectionDrafts: $collectionDrafts,
            tagDrafts: $tagDrafts,
            onOpenDocument: { documentID in
                Task { await store.openDocument(documentID, platform: platform) }
            }
        )
    }

    @ViewBuilder
    private var readerPane: some View {
        if let document = store.selectedDocument {
            if let presentation = store.selectedPresentation {
                ReadingProgressScroll(store: store, document: document, presentation: presentation) {
                    readerContent(document: document, presentation: presentation, includeOuterPadding: true)
                }
            } else {
                ReadingReaderEmptyState()
            }
        } else {
            ReadingReaderEmptyState()
        }
    }

    @ViewBuilder
    private func readerWorkbenchBody(layout: ReadingLayoutModel) -> some View {
        if let document = store.selectedDocument {
            if let presentation = store.selectedPresentation {
                readerContent(document: document, presentation: presentation, includeOuterPadding: false)
            } else {
                ReadingReaderEmptyState()
                    .frame(
                        maxWidth: layout.workspaceStyle == .balancedWorkbench ? 780 : 720,
                        minHeight: layout.workspaceStyle == .balancedWorkbench ? 460 : 420,
                        alignment: .center
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ReadingReaderEmptyState()
                .frame(
                    maxWidth: layout.workspaceStyle == .balancedWorkbench ? 780 : 720,
                    minHeight: layout.workspaceStyle == .balancedWorkbench ? 460 : 420,
                    alignment: .center
                )
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func readerContent(
        document: ReadingLibraryDocumentContent,
        presentation: ReadingDocumentPresentation,
        includeOuterPadding: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            ReadingDocumentHeader(document: document) {
                documentStore.beginEditing(document: document)
            }
            ReadingDocumentCanvas(
                presentation: presentation,
                selectedSelection: documentStore.selectedSelection,
                explainedSentenceIDs: documentStore.explainedSentenceIDs,
                onSelectFragment: { text, block, offset, length in
                    documentStore.selectTextFragment(
                        selectedText: text,
                        blockID: block.id,
                        characterOffset: offset,
                        characterLength: length,
                        sentencePresentations: block.sentences,
                        blockText: block.text
                    )
                },
                onClearSelection: {
                    documentStore.clearSelection()
                }
            )
        }
        .padding(includeOuterPadding ? 24 : 28)
        .frame(maxWidth: presentation.style.readingWidth.points + 56, alignment: .leading)
        .background(LangoTraceDesign.ColorToken.surfacePanel)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(LangoTraceDesign.ColorToken.borderSubtle)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var inspectorPane: some View {
        ReadingInspectorPane(
            selection: documentStore.selectedSelection,
            explanationResult: documentStore.explanationResult,
            explanationState: documentStore.explanationState,
            audioState: documentStore.audioState,
            explanationSource: documentStore.explanationSource,
            currentExplanationMode: documentStore.currentExplanationMode,
            onSwitchMode: { documentStore.switchExplanationMode($0) },
            onExplain: { documentStore.explainSelection() },
            onListen: { documentStore.playSelectionSentence() },
            onRegenerate: { documentStore.regenerateExplanation() }
        )
    }

    private var documentStoreSyncKey: String {
        let selectedID = store.selectedDocument?.id ?? "none"
        let revision = store.selectedDocument?.contentRevision ?? 0
        let space = store.languageSpace
        return "\(space.id)|\(space.nativeLanguageCode)|\(space.targetLanguageCode)|\(space.level.rawValue)|\(selectedID)|\(revision)"
    }

    private var filePickerBinding: Binding<Bool> {
        Binding(
            get: { isFileImporterPresented },
            set: { presented in
                if presented { filePickerSession = store.spaceGeneration }
                isFileImporterPresented = presented
            }
        )
    }

    private var editorPresentedBinding: Binding<Bool> {
        Binding(
            get: { documentStore.isEditorPresented },
            set: { presented in
                if !presented {
                    documentStore.cancelEditing()
                }
            }
        )
    }

    private var draftTitleBinding: Binding<String> {
        Binding(
            get: { documentStore.draftTitle },
            set: { documentStore.updateDraft(title: $0, body: documentStore.draftBody) }
        )
    }

    private var draftBodyBinding: Binding<String> {
        Binding(
            get: { documentStore.draftBody },
            set: { documentStore.updateDraft(title: documentStore.draftTitle, body: $0) }
        )
    }

    private func syncDocumentStore() {
        documentStore.updateLanguageContext(
            spaceID: store.languageSpace.id,
            nativeLanguageCode: store.languageSpace.nativeLanguageCode,
            targetLanguageCode: store.languageSpace.targetLanguageCode,
            proficiencyLevelCode: store.languageSpace.level.rawValue
        )
        if let document = store.selectedDocument {
            documentStore.replaceDocument(
                documentID: document.id,
                spaceID: document.spaceID,
                contentRevision: document.contentRevision
            )
        } else {
            documentStore.replaceDocument(documentID: "", spaceID: store.languageSpace.id, contentRevision: 1)
        }
    }
}

struct ReadingDocumentDetailView: View {
    let platform: ReadingPlatformRole
    let documentID: String
    @ObservedObject var store: ReadingLibraryStore
    let explanationAction: ReadingExplanationAction
    let ttsAction: ReadingTTSAction
    @StateObject private var documentStore: ReadingDocumentStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.readingLookupCaptureAction) private var readingLookupCaptureAction
    @Environment(\.readingBandLevelSource) private var readingBandLevelSource

    init(
        platform: ReadingPlatformRole,
        documentID: String,
        store: ReadingLibraryStore,
        explanationAction: @escaping ReadingExplanationAction,
        ttsAction: @escaping ReadingTTSAction
    ) {
        self.platform = platform
        self.documentID = documentID
        self.store = store
        self.explanationAction = explanationAction
        self.ttsAction = ttsAction
        _documentStore = StateObject(wrappedValue: ReadingDocumentStore(
            documentID: documentID,
            spaceID: store.languageSpace.id,
            contentRevision: store.selectedDocument?.contentRevision ?? 1,
            nativeLanguageCode: store.languageSpace.nativeLanguageCode,
            targetLanguageCode: store.languageSpace.targetLanguageCode,
            proficiencyLevelCode: store.languageSpace.level.rawValue,
            explanationAction: explanationAction,
            ttsAction: ttsAction
        ))
    }

    var body: some View {
        Group {
            if activeDocument != nil {
                if let presentation = activePresentation {
                    ScrollViewReader { proxy in
                        ReadingProgressScroll(store: store, document: activeDocument, presentation: presentation) {
                            VStack(alignment: .leading, spacing: 20) {
                                ReadingDocumentCanvas(
                                    presentation: presentation,
                                    selectedSelection: documentStore.selectedSelection,
                                    explainedSentenceIDs: documentStore.explainedSentenceIDs,
                                    onSelectFragment: { text, block, offset, length in
                                        documentStore.selectTextFragment(
                                            selectedText: text,
                                            blockID: block.id,
                                            characterOffset: offset,
                                            characterLength: length,
                                            sentencePresentations: block.sentences,
                                            blockText: block.text
                                        )
                                    },
                                    onClearSelection: {
                                        documentStore.clearSelection()
                                    }
                                )
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 16)
                            .frame(maxWidth: presentation.style.readingWidth.points, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .onChange(of: documentStore.selectedSelection?.blockID) { _, blockID in
                            guard let blockID else { return }
                            withAnimation(panelAnimation) {
                                // Scroll to the containing block so selected text remains
                                // visible above the compact learning panel. safeAreaInset
                                // already reserves the panel height in the safe area, so
                                // scrollTo(.bottom) lands just above the panel edge.
                                proxy.scrollTo(blockID, anchor: .bottom)
                            }
                        }
                    }
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if store.failedDocumentID == documentID {
                ReadingRetryNotice(messageKey: "reading.document.openFailed") {
                    Task { await store.openDocument(documentID, platform: platform) }
                }
                .padding()
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .langoPageBackground()
        .navigationTitle(activeDocument?.title ?? localizedString("tab.reading"))
        .readingInlineTitleDisplayMode()
        .task(id: documentID) {
            if activeDocument?.id != documentID, store.failedDocumentID != documentID {
                await store.openDocument(documentID, platform: platform)
            }
        }
        .task {
            documentStore.reconnectLookupCapture(readingLookupCaptureAction)
            documentStore.reconnectBandSource(readingBandLevelSource)
            await documentStore.evaluateBandForDocumentOpen()
        }
        .task(id: detailDocumentSyncKey) {
            syncDetailDocumentStore()
        }
        .toolbar {
            if let document = activeDocument {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        documentStore.beginEditing(document: document)
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel(localizedString("reading.document.edit"))
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let selection = documentStore.selectedSelection,
               documentStore.compactLearningPanelState != .hidden
            {
                ReadingCompactLearningPanel(
                    selection: selection,
                    explanationResult: documentStore.explanationResult,
                    explanationState: documentStore.explanationState,
                    audioState: documentStore.audioState,
                    panelState: documentStore.compactLearningPanelState,
                    explanationSource: documentStore.explanationSource,
                    currentExplanationMode: documentStore.currentExplanationMode,
                    onSwitchMode: { documentStore.switchExplanationMode($0) },
                    onExplain: { documentStore.explainSelection() },
                    onListen: { documentStore.playSelectionSentence() },
                    onClear: { documentStore.clearSelection() },
                    onRegenerate: { documentStore.regenerateExplanation() }
                )
                .transition(panelTransition)
                .animation(panelAnimation, value: documentStore.compactLearningPanelState)
            }
        }
        .animation(panelAnimation, value: documentStore.selectedSelection != nil)
        .sheet(isPresented: editorPresentedBinding) {
            if let document = activeDocument {
                ReadingDocumentEditorSheet(
                    title: draftTitleBinding,
                    draftBody: draftBodyBinding,
                    saveState: documentStore.saveState,
                    saveFailure: documentStore.saveFailure,
                    canSave: documentStore.canSaveDraft,
                    sourceFormat: document.sourceFormat,
                    onCancel: { documentStore.cancelEditing() },
                    onSave: { Task { await documentStore.saveEdits(document, in: store, platform: platform) } }
                )
            }
        }
    }

    private var panelAnimation: Animation? {
        reduceMotion ? nil : .easeInOut(duration: 0.22)
    }

    private var panelTransition: AnyTransition {
        reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity)
    }

    private var activeDocument: ReadingLibraryDocumentContent? {
        guard store.selectedDocument?.id == documentID else { return nil }
        return store.selectedDocument
    }

    private var activePresentation: ReadingDocumentPresentation? {
        guard activeDocument != nil else { return nil }
        return store.selectedPresentation
    }

    private var detailDocumentSyncKey: String {
        let revision = activeDocument?.contentRevision ?? 0
        let space = store.languageSpace
        return "\(space.id)|\(space.nativeLanguageCode)|\(space.targetLanguageCode)|\(space.level.rawValue)|\(documentID)|\(revision)"
    }

    private var editorPresentedBinding: Binding<Bool> {
        Binding(
            get: { documentStore.isEditorPresented },
            set: { presented in
                if !presented {
                    documentStore.cancelEditing()
                }
            }
        )
    }

    private var draftTitleBinding: Binding<String> {
        Binding(
            get: { documentStore.draftTitle },
            set: { documentStore.updateDraft(title: $0, body: documentStore.draftBody) }
        )
    }

    private var draftBodyBinding: Binding<String> {
        Binding(
            get: { documentStore.draftBody },
            set: { documentStore.updateDraft(title: documentStore.draftTitle, body: $0) }
        )
    }

    private func syncDetailDocumentStore() {
        documentStore.updateLanguageContext(
            spaceID: store.languageSpace.id,
            nativeLanguageCode: store.languageSpace.nativeLanguageCode,
            targetLanguageCode: store.languageSpace.targetLanguageCode,
            proficiencyLevelCode: store.languageSpace.level.rawValue
        )
        if let document = activeDocument {
            documentStore.replaceDocument(
                documentID: document.id,
                spaceID: document.spaceID,
                contentRevision: document.contentRevision
            )
        }
    }
}

private struct ReadingPhoneLibraryHomeView: View {
    @ObservedObject var store: ReadingLibraryStore
    @Binding var isImportSheetPresented: Bool
    @Binding var isFileImporterPresented: Bool
    let onLanguageSpaceAction: (() -> Void)?
    let onSettingsAction: (() -> Void)?
    let onOpenDocument: (String) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                ReadingLibraryFeedback(store: store, onOpenDocument: onOpenDocument)
                if showsEmptyLibraryState {
                    if store.importState == .failed { importFailureNote }
                    ReadingEmptyLibraryCard(
                        onPaste: { isImportSheetPresented = true },
                        onImportFile: { isFileImporterPresented = true }
                    )
                    .disabled(store.importState == .loading)
                } else {
                    actionsBar
                        .disabled(store.importState == .loading)
                    if store.importState == .failed {
                        importFailureNote
                    }
                    searchField
                    filterControls
                    documentList
                    deletedDocuments
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 28)
        }
        .langoPageBackground()
        .phoneRootContextToolbar(
            titleKey: "tab.reading",
            languageSpace: store.languageSpace,
            onLanguageSpaceAction: onLanguageSpaceAction ?? {},
            onSettingsAction: onSettingsAction
        )
    }

    private var header: some View {
        // Inline title carries the page identity; this subtitle introduces the library.
        Text(localizedString("reading.library.subtitle"))
            .font(.body)
            .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
    }

    private var actionsBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                pasteButton
                importFileButton
            }
            VStack(alignment: .leading, spacing: 10) {
                pasteButton
                importFileButton
            }
        }
    }

    private var pasteButton: some View {
        Button {
            isImportSheetPresented = true
        } label: {
            Label(localizedString("reading.library.import.paste"), systemImage: "doc.on.clipboard")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var importFileButton: some View {
        Button {
            isFileImporterPresented = true
        } label: {
            Label(localizedString("reading.library.import.file"), systemImage: "doc.badge.plus")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var importFailureNote: some View {
        Label {
            LocalizedText("reading.import.error.generic")
        } icon: {
            Image(systemName: "exclamationmark.triangle")
        }
        .font(.footnote)
        .foregroundStyle(LangoTraceDesign.ColorToken.stateError)
    }

    private var searchField: some View {
        TextField(
            localizedString("reading.library.search.placeholder"),
            text: Binding(
                get: { store.searchText },
                set: { value in
                    store.updateSearchText(value)
                }
            )
        )
        .langoTextFieldStyle()
    }

    private var filterControls: some View {
        ReadingLibraryFilterControls(store: store)
    }

    @ViewBuilder
    private var documentList: some View {
        if store.filteredDocuments.isEmpty {
            if store.loadState == .idle {
                ContentUnavailableView(
                    localizedString("reading.library.empty.title"),
                    systemImage: "book.closed",
                    description: Text(localizedString("reading.library.empty.body"))
                )
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(store.filteredDocuments, id: \.id) { document in
                    ReadingLibraryDocumentRow(
                        document: document,
                        onOpen: { onOpenDocument(document.id) },
                        onToggleFavorite: {
                            Task {
                                await store.setFavorite(
                                    documentID: document.id,
                                    isFavorite: !document.isFavorite
                                )
                            }
                        }
                    )
                    .onAppear {
                        guard store.canLoadMore, store.filteredDocuments.last?.id == document.id else { return }
                        Task { await store.loadMore() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var deletedDocuments: some View {
        if !store.deletedDocuments.isEmpty {
            DisclosureGroup(localizedString("reading.library.deleted")) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(store.deletedDocuments, id: \.id) { document in
                        HStack {
                            Text(document.title)
                                .font(.callout)
                            Spacer()
                            Button {
                                Task { await store.restore(document.id) }
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(localizedString("reading.library.restore"))
                        }
                        .padding(.vertical, 4)
                        .onAppear {
                            guard store.canLoadMoreDeleted,
                                  store.deletedDocuments.last?.id == document.id
                            else { return }
                            Task { await store.loadMoreDeleted() }
                        }
                    }
                }
                .padding(.top, 8)
            }
            .padding(.top, 4)
        }
    }

    private var showsEmptyLibraryState: Bool {
        store.loadState == .idle && store.documents.isEmpty
            && store.deletedDocuments.isEmpty
            && store.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && store.selectedCollectionFilter == nil
            && store.selectedTagFilter == nil
    }
}

private struct ReadingDocumentHeader: View {
    let document: ReadingLibraryDocumentContent
    var onEdit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Text(document.title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 8) {
                    Text(document.sourceFormat.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(LangoTraceDesign.ColorToken.surfaceMuted)
                        .clipShape(.capsule)
                    if let onEdit {
                        Button(action: onEdit) {
                            Image(systemName: "square.and.pencil")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel(localizedString("reading.document.edit"))
                    }
                }
            }

            HStack(spacing: 8) {
                Label(storeLine, systemImage: "globe")
                    .font(.caption)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
        }
    }

    private var storeLine: String {
        document.targetLanguageCode.uppercased()
    }
}

private struct ReadingDocumentEditorSheet: View {
    @Binding var title: String
    @Binding var draftBody: String
    let saveState: ReadingAsyncState
    let saveFailure: ReadingDocumentSaveFailure?
    let canSave: Bool
    let sourceFormat: ReadingSourceFormat
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                TextField(localizedString("entryEditor.titleField"), text: $title)
                    .langoTextFieldStyle()
                TextEditor(text: $draftBody)
                    .scrollContentBackground(.hidden)
                    .padding(12)
                    .frame(minHeight: 320)
                    .background(LangoTraceDesign.ColorToken.surfacePanel)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                HStack {
                    Text(sourceFormat.displayName)
                        .font(.caption)
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    Spacer()
                    if let saveFailure {
                        LocalizedText(saveFailure.messageKey)
                            .font(.caption)
                            .foregroundStyle(LangoTraceDesign.ColorToken.stateError)
                    }
                }
            }
            .disabled(saveState == .loading)
            .interactiveDismissDisabled(saveState == .loading)
            .padding(20)
            .navigationTitle(localizedString("reading.document.editTitle"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(localizedString("common.cancel"), action: onCancel)
                        .disabled(saveState == .loading)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(localizedString("common.save"), action: onSave)
                        .disabled(saveState == .loading || !canSave)
                }
            }
        }
    }
}

private struct ReadingDocumentCanvas: View {
    let presentation: ReadingDocumentPresentation
    let selectedSelection: ReadingSelectionContext?
    var explainedSentenceIDs: Set<String> = []
    var onSelectFragment: (String, ReadingBlockPresentation, Int, Int) -> Void
    var onClearSelection: () -> Void
    @State private var blockHeights: [String: CGFloat] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: presentation.style.paragraphSpacing) {
            ForEach(presentation.blocks, id: \.id) { block in
                Group {
                    if block.sentences.isEmpty {
                        ReadingBlockView(block: block, style: presentation.style)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                    } else {
                        selectableBlock(block)
                    }
                }
                .readingFrame(id: block.id)
                .id(block.id)
            }
        }
    }

    private func selectableBlock(_ block: ReadingBlockPresentation) -> some View {
        let committedRange = selectedSelection.flatMap {
            $0.blockID == block.id ? $0.nativeRange(in: block.text) : nil
        }
        let explainedRanges = block.sentences
            .filter { explainedSentenceIDs.contains($0.id) }
            .compactMap { $0.selection.nativeRange(in: block.text) }

        return ReadingSelectableTextView(
            blockText: block.text,
            blockKind: block.kind,
            inlineRuns: block.inlineRuns,
            lineSpacing: presentation.style.lineSpacing,
            committedHighlightRange: committedRange,
            explainedSentenceRanges: explainedRanges,
            onSelectionChange: { text, offset, length in
                onSelectFragment(text, block, offset, length)
            },
            onSelectionCleared: {
                onClearSelection()
            },
            height: Binding(
                get: { blockHeights[block.id, default: 44] },
                set: { blockHeights[block.id] = $0 }
            )
        )
        .frame(height: blockHeights[block.id, default: 44])
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ReadingEmptyLibraryCard: View {
    let onPaste: () -> Void
    let onImportFile: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "book.closed")
                        .font(.title3)
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    Text(localizedString("reading.library.empty.title"))
                        .font(.title3.weight(.semibold))
                }
                Text(localizedString("reading.library.empty.body"))
                    .font(.body)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
            VStack(alignment: .leading, spacing: 10) {
                Button(action: onPaste) {
                    Label(localizedString("reading.library.import.paste"), systemImage: "doc.on.clipboard")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(LangoTraceDesign.ColorToken.primaryActionFill)
                .controlSize(.large)

                Button(action: onImportFile) {
                    Label(localizedString("reading.library.import.file"), systemImage: "doc.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LangoTraceDesign.ColorToken.surfaceBase)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(LangoTraceDesign.ColorToken.borderSubtle)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct ReadingReaderEmptyState: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: "text.book.closed")
                        .font(.title3)
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    Text(localizedString("reading.library.empty.title"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
                }
                Text(localizedString("reading.inspector.body"))
                    .font(.body)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LangoTraceDesign.ColorToken.surfacePanel)
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(LangoTraceDesign.ColorToken.borderSubtle)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private extension View {
    func readingInlineTitleDisplayMode() -> some View {
        #if os(iOS)
            navigationBarTitleDisplayMode(.inline)
        #else
            self
        #endif
    }
}
