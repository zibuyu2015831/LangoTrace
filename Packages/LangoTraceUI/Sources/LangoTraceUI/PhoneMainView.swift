import LangoTraceCore
import LangoTraceData
import SwiftUI

struct PhoneMainView: View {
    let languageSpace: LanguageSpacePreview
    let languageSpaces: [LanguageSpace]
    @ObservedObject var contentStore: LearningContentStore
    @ObservedObject var readingLibraryStore: ReadingLibraryStore
    let readingExplanationAction: ReadingExplanationAction
    let readingTTSAction: ReadingTTSAction
    let readingCacheStorage: (any ExplanationCacheStorage)?
    let practiceActions: PracticeActions
    let photoWritingActions: PhotoWritingActions
    let interfaceLanguagePreference: InterfaceLanguagePreference
    let appearancePreference: AppearancePreference
    let onAddLanguageSpace: (CreateLanguageSpaceInput) -> Void
    let onSelectLanguageSpace: (String) -> Void
    let onUpdateLanguageSpace: (String, UpdateLanguageSpaceInput) -> Void
    let onDeleteLanguageSpace: (String) -> Void
    let onInterfaceLanguagePreferenceChange: (InterfaceLanguagePreference) -> Void
    let onAppearancePreferenceChange: (AppearancePreference) -> Void

    @Environment(\.memoryDepositActions) private var memoryDepositActions
    @State private var navModel = PhoneTabNavigationModel()
    @State private var presentedSheet: PhoneSheet?

    var body: some View {
        @Bindable var nav = navModel
        TabView(selection: $nav.selectedTab) {
            NavigationStack(path: $nav.entriesPath) {
                PhoneRecordWorkspaceView(
                    languageSpace: languageSpace,
                    entries: contentStore.timelineEntries,
                    sceneLabels: contentStore.sceneLabels,
                    sceneFilter: $contentStore.sceneFilter,
                    deposits: contentStore.memoryWorkspace.entries,
                    practiceReadiness: contentStore.practiceReadiness,
                    renderingForEntry: rendering(for:),
                    onNewEntry: { presentedSheet = .entryEditor },
                    onPhotoWriting: { presentedSheet = .photoWriting },
                    onSearch: { presentedSheet = .search },
                    onLanguageSpaceAction: { presentedSheet = .languageSpaceSwitcher },
                    onSettingsAction: { navModel.push(.settingsList, on: .entries) },
                    onSelectEntry: showEntryDetail
                )
                .phoneNavigationDestinations(for: .entries, context: self)
            }
            .tabItem {
                Label {
                    localizedText(PhoneRootTab.entries.localizedTitleKey)
                } icon: {
                    Image(systemName: "square.and.pencil")
                }
            }
            .tag(PhoneRootTab.entries)

            NavigationStack(path: $nav.readingPath) {
                ReadingLibraryView(
                    platform: .phone,
                    store: readingLibraryStore,
                    explanationAction: readingExplanationAction,
                    ttsAction: readingTTSAction,
                    cacheStorage: readingCacheStorage,
                    onOpenPhoneDocument: { documentID in
                        navModel.push(.readingDocument(documentID), on: .reading)
                    },
                    onLanguageSpaceAction: { presentedSheet = .languageSpaceSwitcher },
                    onSettingsAction: { navModel.push(.settingsList, on: .reading) }
                )
                .phoneNavigationDestinations(for: .reading, context: self)
            }
            .tabItem {
                Label {
                    localizedText(PhoneRootTab.reading.localizedTitleKey)
                } icon: {
                    Image(systemName: "book.pages")
                }
            }
            .tag(PhoneRootTab.reading)

            NavigationStack(path: $nav.practicePath) {
                PracticeView(
                    languageSpace: languageSpace,
                    contentStore: contentStore,
                    onLanguageSpaceAction: { presentedSheet = .languageSpaceSwitcher },
                    onSettingsAction: { navModel.push(.settingsList, on: .practice) },
                    onPractice: { entry in navModel.push(.practiceSentenceList(entry.id), on: .practice) },
                    onCompanion: { navModel.push(.companionChat(CompanionChatRouteSeed()), on: .practice) }
                )
                .phoneNavigationDestinations(for: .practice, context: self)
            }
            .tabItem {
                Label {
                    localizedText(PhoneRootTab.practice.localizedTitleKey)
                } icon: {
                    Image(systemName: "waveform")
                }
            }
            .tag(PhoneRootTab.practice)

            NavigationStack(path: $nav.memoryPath) {
                MemoryView(
                    languageSpace: languageSpace,
                    memoryItems: contentStore.memoryItems,
                    contentStore: contentStore,
                    onLanguageSpaceAction: { presentedSheet = .languageSpaceSwitcher },
                    onSettingsAction: { navModel.push(.settingsList, on: .memory) }
                )
                .phoneNavigationDestinations(for: .memory, context: self)
            }
            .tabItem {
                Label {
                    localizedText(PhoneRootTab.memory.localizedTitleKey)
                } icon: {
                    Image(systemName: "archivebox")
                }
            }
            .tag(PhoneRootTab.memory)
        }
        .phoneTabBarBackground()
        .task(id: contentStore.memoryWorkspace.entries.request) {
            await contentStore.memoryWorkspace.entries.refresh(memoryDepositActions.depositedEntryIDs)
        }
        .sheet(item: $presentedSheet) { sheet in
            switch sheet {
            case .entryEditor:
                EntryEditorView(languageSpace: languageSpace) { title, body in
                    let entry = try contentStore.createEntry(
                        title: title,
                        body: body,
                        source: .typedText
                    )
                    presentedSheet = nil
                    navModel.push(.entryDetail(entry.id), on: .entries)
                }
                .presentationDetents([.medium, .large])
            case .search:
                SearchPaletteView(
                    spaceID: languageSpace.id,
                    onSelect: { destination in
                        presentedSheet = nil
                        switch destination {
                        case let .entry(id):
                            if let entry = contentStore.entry(id: id) { contentStore.selectEntry(entry) }
                        case let .memoryItem(id):
                            contentStore.memoryWorkspace.focusedItemID = id
                        case let .readingDocument(id, query):
                            let originalTab = navModel.selectedTab
                            Task {
                                guard await readingLibraryStore.openDocument(
                                    id, platform: .phone, searchQuery: query,
                                    onCurrentFailure: {
                                        guard navModel.selectedTab == originalTab else { return }
                                        navModel.readingPath = []
                                        navModel.selectedTab = .reading
                                    }
                                ), navModel.selectedTab == originalTab else { return }
                                navModel.openSearchResult(.readingDocument(id))
                            }
                            return
                        }
                        navModel.openSearchResult(destination)
                    },
                    onClose: { presentedSheet = nil }
                )
            case .photoWriting:
                PhotoWritingView(languageSpace: languageSpace, actions: photoWritingActions) { body, imageData in
                    let coordinator = PhotoWritingSaveCoordinator(
                        createEntry: { title, body, source in
                            try contentStore.createEntry(title: title, body: body, source: source)
                        },
                        deleteEntry: { entryID in
                            try contentStore.deleteEntry(id: entryID)
                        },
                        importPhoto: photoWritingActions.importPhoto
                    )
                    let entry = try coordinator.save(body: body, imageData: imageData, spaceID: languageSpace.id)
                    presentedSheet = nil
                    navModel.push(.entryDetail(entry.id), on: .entries)
                } onDismiss: {
                    presentedSheet = nil
                }
            case .languageSpaceSwitcher:
                NavigationStack {
                    LanguageSpaceSwitcherSheet(
                        spaces: languageSpaces,
                        currentSpaceID: languageSpace.id,
                        onSelect: { id in
                            onSelectLanguageSpace(id)
                        },
                        onAdd: { input in
                            onAddLanguageSpace(input)
                        },
                        onManage: {
                            let currentTab = navModel.selectedTab
                            presentedSheet = nil
                            navModel.push(.settings(.languageSpace), on: currentTab)
                        }
                    )
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button {
                                presentedSheet = nil
                            } label: {
                                localizedText("common.close")
                            }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var entries: [LearningEntry] {
        contentStore.entries
    }

    private func entry(id: String) -> LearningEntry? {
        contentStore.entry(id: id)
    }

    private var sentenceAudioStates: [String: SentenceAudioPresentationState] {
        contentStore.sentenceAudioPlaybackStates
    }

    private func rendering(for entry: LearningEntry) -> LearningRendering? {
        contentStore.rendering(for: entry)
    }

    private func capability(kind: SettingsCapability.Kind) -> SettingsCapability? {
        contentStore.capability(kind: kind)
    }

    private func showEntryDetail(_ entry: LearningEntry) {
        contentStore.selectEntry(entry)
        navModel.push(.entryDetail(entry.id), on: .entries)
    }

    /// Returns the destination view for a given route, capturing the active tab
    /// so nested navigation closures push/replace on the correct per-tab stack.
    @ViewBuilder
    fileprivate func destination(for route: PhoneRoute, activeTab tab: PhoneRootTab) -> some View {
        switch route {
        case let .entryDetail(entryID):
            if let entry = entry(id: entryID) {
                EntryDetailStoreView(
                    languageSpace: languageSpace,
                    entryID: entry.id,
                    contentStore: contentStore,
                    titlePresentation: .objectNavigationTitle,
                    onPracticeSentence: { seed in navModel.push(.practiceSentence(seed), on: tab) },
                    onOpenReading: { entryID in navModel.push(.bilingualReading(entryID), on: tab) },
                    onCompanion: { entryID in
                        navModel.push(.companionChat(CompanionChatRouteSeed(sourceEntryID: entryID)), on: tab)
                    }
                )
            }
        case let .bilingualReading(entryID):
            if let entry = entry(id: entryID) {
                EntryReadingStoreView(
                    languageSpace: languageSpace,
                    entryID: entry.id,
                    contentStore: contentStore
                )
            }
        case let .practiceSentenceList(entryID):
            if let entry = entry(id: entryID) {
                PracticeSentenceListView(
                    entry: entry,
                    rendering: rendering(for: entry),
                    languageSpace: languageSpace,
                    sentenceAudioPlaybackStates: sentenceAudioStates,
                    practiceActions: practiceActions,
                    onListenSentence: { rendering, sentence, index in
                        Task {
                            await contentStore.handleSentenceAudioTap(
                                rendering: rendering,
                                sentence: sentence,
                                sentenceIndex: index,
                                languageSpace: languageSpace
                            )
                        }
                    },
                    onPracticeSentence: { seed in navModel.push(.practiceSentence(seed), on: tab) }
                )
            }
        case let .practiceSentence(seed):
            PracticeSessionView(
                languageSpaceID: languageSpace.id,
                routeSeed: seed,
                actions: practiceActions,
                onPlayDemo: {
                    await contentStore.handlePracticeDemoTap(routeSeed: seed, languageSpace: languageSpace)
                },
                onStopDemo: {
                    await contentStore.stopSentenceAudioPlayback()
                },
                onNavigateSentence: { nextSeed in
                    navModel.replaceCurrentRoute(with: .practiceSentence(nextSeed), on: tab)
                }
            )
            .id(seed.practiceRouteIdentity)
        case let .readingDocument(documentID):
            ReadingDocumentDetailView(
                platform: .phone,
                documentID: documentID,
                store: readingLibraryStore,
                explanationAction: readingExplanationAction,
                ttsAction: readingTTSAction
            )
        case .settings(.importExport):
            PhonePage(
                titleKey: "settings.importExport.title",
                languageSpace: languageSpace,
                onLanguageSpaceAction: { presentedSheet = .languageSpaceSwitcher },
                showsContextHeader: false
            ) {
                PortableTransferView(space: languageSpace, onImported: contentStore.reloadAfterImport)
                    .id(languageSpace.id)
            }
        case .settings(.languageSpace):
            LanguageSpaceManagementView(
                spaces: languageSpaces,
                currentSpaceID: languageSpace.id,
                onAdd: onAddLanguageSpace,
                onSelect: onSelectLanguageSpace,
                onUpdate: onUpdateLanguageSpace,
                onDelete: onDeleteLanguageSpace
            )
        case let .settings(kind):
            if let capability = capability(kind: kind) {
                SettingsCapabilityDetailView(
                    languageSpace: languageSpace,
                    capability: capability,
                    interfaceLanguagePreference: interfaceLanguagePreference,
                    appearancePreference: appearancePreference,
                    onInterfaceLanguagePreferenceChange: onInterfaceLanguagePreferenceChange,
                    onAppearancePreferenceChange: onAppearancePreferenceChange
                )
            }
        case .settingsList:
            SettingsView(
                languageSpace: languageSpace,
                capabilities: contentStore.settingsCapabilities,
                settingsStatus: contentStore.settingsStatus,
                interfaceLanguagePreference: interfaceLanguagePreference,
                appearancePreference: appearancePreference,
                onLanguageSpaceAction: { presentedSheet = .languageSpaceSwitcher },
                onSettingsAction: nil,
                onSelectCapability: { kind in navModel.push(.settings(kind), on: tab) },
                onSelectLearnerProfile: { navModel.push(.learnerProfile, on: tab) },
                onAppearRefresh: { Task { await contentStore.refreshSettingsStatus() } }
            )
        case .learnerProfile:
            LearnerProfileView(languageSpace: languageSpace)
        case let .companionChat(seed):
            CompanionChatView(languageSpace: languageSpace, seed: seed)
        }
    }
}

private extension View {
    func phoneTabBarBackground() -> some View {
        #if os(iOS)
            toolbarBackground(LangoTraceDesign.ColorToken.surfaceBase, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        #else
            self
        #endif
    }

    func phoneNavigationDestinations(
        for tab: PhoneRootTab,
        context: PhoneMainView
    ) -> some View {
        navigationDestination(for: PhoneRoute.self) { route in
            context.destination(for: route, activeTab: tab)
        }
    }
}
