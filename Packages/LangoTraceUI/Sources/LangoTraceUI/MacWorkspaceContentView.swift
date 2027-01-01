import LangoTraceCore
import LangoTraceData
import SwiftUI

struct MacWorkspaceContentView: View {
    let selectedSection: MacWorkspaceSection
    let route: MacWorkspaceRoute
    let languageSpace: LanguageSpacePreview
    let entries: [LearningEntry]
    let selectedEntryID: String?
    let selectedEntry: LearningEntry?
    let selectedRendering: LearningRendering?
    let memoryItems: [MemoryItem]
    let languageSpaces: [LanguageSpace]
    let settingsCapabilities: [SettingsCapability]
    @ObservedObject var contentStore: LearningContentStore
    @ObservedObject var readingLibraryStore: ReadingLibraryStore
    let readingExplanationAction: ReadingExplanationAction
    let readingTTSAction: ReadingTTSAction
    let readingCacheStorage: (any ExplanationCacheStorage)?
    let practiceActions: PracticeActions
    let interfaceLanguagePreference: InterfaceLanguagePreference
    let appearancePreference: AppearancePreference
    let onAddLanguageSpace: (CreateLanguageSpaceInput) -> Void
    let onSelectLanguageSpace: (String) -> Void
    let onUpdateLanguageSpace: (String, UpdateLanguageSpaceInput) -> Void
    let onDeleteLanguageSpace: (String) -> Void
    let onInterfaceLanguagePreferenceChange: (InterfaceLanguagePreference) -> Void
    let onAppearancePreferenceChange: (AppearancePreference) -> Void
    let onShowTransfer: () -> Void
    let onShowEntry: (LearningEntry) -> Void
    let onRoute: (MacWorkspaceRoute) -> Void

    @Environment(\.companionFeatureEnabled) private var companionFeatureEnabled
    @Environment(\.memoryDepositActions) private var memoryDepositActions
    @State private var depositedMemoryFailure: MemoryDepositFailure?
    @State private var depositedMemory: [DepositedMemoryItem] = []

    var body: some View {
        sectionContent
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch route {
        case .overview:
            overviewContent
        case let .entryDetail(entryID):
            entryDetail(entryID: entryID)
        case let .bilingualReading(entryID):
            bilingualReading(entryID: entryID)
        case .reading:
            ReadingLibraryView(
                platform: .mac,
                store: readingLibraryStore,
                explanationAction: readingExplanationAction,
                ttsAction: readingTTSAction,
                cacheStorage: readingCacheStorage
            )
        case let .practiceSentenceList(entryID):
            practiceSentenceList(entryID: entryID)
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
                    onRoute(.practiceSentence(nextSeed))
                }
            )
            .id(seed.practiceRouteIdentity)
        case let .settings(kind):
            settingDetail(kind: kind)
        case .learnerProfile:
            LearnerProfileView(languageSpace: languageSpace)
        case let .companionChat(seed):
            CompanionChatView(languageSpace: languageSpace, seed: seed)
        case .languageSpaceManagement:
            languageSpaceManagement
        case let .unavailable(kind):
            macUnavailableView(kind: kind)
        }
    }

    @ViewBuilder
    private var overviewContent: some View {
        switch selectedSection {
        case .today:
            todayContent
        case .entries:
            entriesContent
        case .reading:
            ReadingLibraryView(
                platform: .mac,
                store: readingLibraryStore,
                explanationAction: readingExplanationAction,
                ttsAction: readingTTSAction,
                cacheStorage: readingCacheStorage
            )
        case .practice:
            practiceContent
        case .memory:
            memoryContent
        case .importExport:
            #if os(macOS)
                MacPortableTransferView(space: languageSpace, onImported: contentStore.retryLoading)
                    .id(languageSpace.id)
            #else
                UnavailableCapabilityView(content: .importExport)
            #endif
        case .settings:
            settingsContent
        }
    }

    private var todayContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let selectedEntry {
                entryDetailView(for: selectedEntry)
            } else {
                LocalizedCompactPanel(
                    titleKey: "mac.today.empty.title",
                    textKey: "mac.today.empty.body",
                    systemImage: "square.and.pencil"
                )
            }
            HStack(alignment: .top, spacing: 14) {
                CapabilityStatusRow(
                    localizedTitleKey: "mac.searchFilter.title",
                    localizedSummaryKey: "mac.searchFilter.summary",
                    status: .unavailable,
                    systemImage: "magnifyingglass",
                    action: { onRoute(.unavailable("search")) }
                )
                CapabilityStatusRow(
                    localizedTitleKey: "mac.bulkImport.title",
                    localizedSummaryKey: "mac.bulkImport.summary",
                    status: .ready,
                    systemImage: "tray.and.arrow.down",
                    action: onShowTransfer
                )
            }
        }
    }

    private var entriesContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "mac.entries.library.title", subtitleKey: "mac.entries.library.subtitle")
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(entries) { entry in
                    EntryTimelineRow(
                        entry: entry,
                        rendering: contentStore.rendering(for: entry),
                        targetLanguage: languageSpace.targetLanguage,
                        isSelected: entry.id == selectedEntryID,
                        action: { onShowEntry(entry) }
                    )
                }
            }
        }
    }

    private var practiceContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "mac.practice.section.title", subtitleKey: "mac.practice.section.subtitle")
            if companionFeatureEnabled {
                CompanionEntryCard(action: { onRoute(.companionChat(CompanionChatRouteSeed())) })
            }
            ForEach(entries) { entry in
                let items = contentStore.practiceItems(for: entry)
                if items.isEmpty {
                    CapabilityStatusRow(
                        title: entry.title,
                        localizedSummaryKey: "mac.practice.noRendering.summary",
                        status: .unavailable,
                        systemImage: "waveform",
                        action: nil
                    )
                } else {
                    practiceItems(items, for: entry)
                }
            }
        }
    }

    private func practiceItems(_ items: [PracticeItem], for entry: LearningEntry) -> some View {
        ForEach(items) { item in
            CapabilityStatusRow(
                title: item.title,
                summary: "\(entry.title) · \(item.summary)",
                status: .ready,
                systemImage: "waveform",
                action: { onRoute(.practiceSentenceList(entry.id)) }
            )
        }
    }

    private var memoryContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "mac.memory.section.title", subtitleKey: "mac.memory.section.subtitle")
            SectionHeader(titleKey: "phone.memory.deposited.title", subtitleKey: "phone.memory.deposited.subtitle")
            if depositedMemoryFailure != nil {
                LocalizedCompactPanel(
                    titleKey: "memory.deposit.failed.title",
                    textKey: "memory.deposit.failed.body",
                    systemImage: "exclamationmark.triangle"
                )
            } else if depositedMemory.isEmpty {
                LocalizedCompactPanel(
                    titleKey: "memory.deposited.empty.title",
                    textKey: "memory.deposited.empty.body",
                    systemImage: "checkmark.seal"
                )
            } else {
                ForEach(depositedMemory) { item in
                    CompactPanel(title: item.text, text: item.note, systemImage: "checkmark.seal")
                }
            }
            MemoryLayerSummaryView(memoryItems: memoryItems)
            ForEach(memoryItems) { item in
                CompactPanel(title: item.text, text: item.note, systemImage: "bookmark")
            }
            UnavailableCapabilityView(content: .vectorIndex)
        }
        .task(id: languageSpace.id) {
            do {
                depositedMemory = try await memoryDepositActions.listDeposited(languageSpace.id)
                depositedMemoryFailure = nil
            } catch let failure as MemoryDepositFailure {
                depositedMemory = []
                depositedMemoryFailure = failure
            } catch {
                depositedMemory = []
                depositedMemoryFailure = .other
            }
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(titleKey: "mac.settings.section.title", subtitleKey: "mac.settings.section.subtitle")
            LearnerProfileSettingsRow(action: { onRoute(.learnerProfile) })
            ForEach(settingsCapabilities) { capability in
                CapabilityStatusRow(
                    localizedTitleKey: capability.kind.localizedTitleKey,
                    localizedSummaryKey: settingsCapabilityDetailLocalizationKeys(for: capability.kind).summary,
                    status: capability.status,
                    systemImage: capability.kind.systemImage,
                    showsStatusBadge: false,
                    action: {
                        if capability.kind == .languageSpace {
                            onRoute(.languageSpaceManagement)
                        } else if capability.kind == .importExport {
                            onShowTransfer()
                        } else {
                            onRoute(.settings(capability.kind))
                        }
                    }
                )
                .trailingValue(companionTrailingValue(for: capability.kind))
            }
        }
    }

    /// Only the companion row carries a trailing value on this surface (its on/off state);
    /// the other capability rows here intentionally stay value-less, as before.
    private func companionTrailingValue(for kind: SettingsCapability.Kind) -> String? {
        guard kind == .companion else { return nil }
        return localizedString(
            companionFeatureEnabled ? "settings.value.companion.enabled" : "settings.value.companion.disabled"
        )
    }

    private var languageSpaceManagement: some View {
        LanguageSpaceManagementView(
            spaces: languageSpaces,
            currentSpaceID: languageSpace.id,
            onAdd: onAddLanguageSpace,
            onSelect: onSelectLanguageSpace,
            onUpdate: onUpdateLanguageSpace,
            onDelete: onDeleteLanguageSpace
        )
    }

    @ViewBuilder
    private func entryDetail(entryID: String) -> some View {
        if let entry = entries.first(where: { $0.id == entryID }) {
            entryDetailView(for: entry)
        } else {
            LocalizedCompactPanel(
                titleKey: "mac.entryMissing.title",
                textKey: "mac.entryMissing.body",
                systemImage: "exclamationmark.circle"
            )
        }
    }

    private func entryDetailView(for entry: LearningEntry) -> some View {
        EntryDetailStoreView(
            languageSpace: languageSpace,
            entryID: entry.id,
            contentStore: contentStore,
            titlePresentation: .embeddedHeader,
            onPracticeSentence: { onRoute(.practiceSentence($0)) },
            onOpenReading: { onRoute(.bilingualReading($0)) },
            onCompanion: { onRoute(.companionChat(CompanionChatRouteSeed(sourceEntryID: $0))) }
        )
    }

    @ViewBuilder
    private func bilingualReading(entryID: String) -> some View {
        if let entry = entries.first(where: { $0.id == entryID }) {
            EntryReadingStoreView(
                languageSpace: languageSpace,
                entryID: entry.id,
                contentStore: contentStore
            )
        } else {
            LocalizedCompactPanel(
                titleKey: "mac.entryMissing.title",
                textKey: "mac.entryMissing.body",
                systemImage: "exclamationmark.circle"
            )
        }
    }

    @ViewBuilder
    private func practiceSentenceList(entryID: String) -> some View {
        if let entry = entries.first(where: { $0.id == entryID }) {
            PracticeSentenceListView(
                entry: entry,
                rendering: contentStore.rendering(for: entry),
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
                onPracticeSentence: { onRoute(.practiceSentence($0)) }
            )
        } else {
            LocalizedCompactPanel(
                titleKey: "mac.practiceUnavailable.title",
                textKey: "mac.practiceUnavailable.body",
                systemImage: "waveform"
            )
        }
    }

    @ViewBuilder
    private func settingDetail(kind: SettingsCapability.Kind) -> some View {
        if let capability = settingsCapabilities.first(where: { $0.kind == kind }) {
            SettingsCapabilityDetailView(
                languageSpace: languageSpace,
                capability: capability,
                interfaceLanguagePreference: interfaceLanguagePreference,
                appearancePreference: appearancePreference,
                presentation: .embeddedInExistingScroll,
                onInterfaceLanguagePreferenceChange: onInterfaceLanguagePreferenceChange,
                onAppearancePreferenceChange: onAppearancePreferenceChange
            )
        } else {
            LocalizedCompactPanel(
                titleKey: "mac.settingMissing.title",
                textKey: "mac.settingMissing.body",
                systemImage: "gearshape"
            )
        }
    }

    private func macUnavailableView(kind: String) -> some View {
        let content = MacUnavailableContent(kind: kind)
        return UnavailableCapabilityView(content: content.content)
    }

    private var sentenceAudioStates: [String: SentenceAudioPresentationState] {
        contentStore.sentenceAudioPlaybackStates
    }
}
