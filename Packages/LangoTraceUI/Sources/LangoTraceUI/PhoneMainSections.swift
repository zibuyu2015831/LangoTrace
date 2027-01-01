import LangoTraceCore
import LangoTraceData
import SwiftUI

struct PhoneRecordWorkspaceView: View {
    let languageSpace: LanguageSpacePreview
    let entries: [LearningEntry]
    let deposits: MemoryReadState<Set<String>>
    let practiceReadiness: [String: Bool]
    let renderingForEntry: (LearningEntry) -> LearningRendering?
    let onNewEntry: () -> Void
    let onPhotoWriting: () -> Void
    let onSearch: () -> Void
    let onLanguageSpaceAction: () -> Void
    var onSettingsAction: (() -> Void)?
    let onSelectEntry: (LearningEntry) -> Void

    @State private var selectedFilter: EntryTimelineFilter = .all

    var body: some View {
        PhonePage(
            titleKey: "tab.entries",
            languageSpace: languageSpace,
            onLanguageSpaceAction: onLanguageSpaceAction,
            onSettingsAction: onSettingsAction
        ) {
            HeroActionCard(
                languageSpace: languageSpace,
                onNewEntry: onNewEntry,
                onPhotoWriting: onPhotoWriting
            )
            HStack(spacing: 8) {
                Button(action: onSearch) {
                    Image(systemName: "magnifyingglass")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(localizedText("common.search"))
                FilterChipRow(selectedFilter: $selectedFilter)
            }
            MemoryReadError(state: deposits)
            let dayGroups = groupEntriesByDay(selectedFilter.filtered(
                entries, practiceReadiness: practiceReadiness, depositedEntryIDs: deposits.ids
            ))
            if entries.isEmpty {
                LocalizedCompactPanel(
                    titleKey: "timeline.empty.title",
                    textKey: "timeline.empty.body",
                    systemImage: "square.and.pencil"
                )
            } else if dayGroups.isEmpty {
                LocalizedCompactPanel(
                    titleKey: "timeline.filter.empty.title",
                    textKey: "timeline.filter.empty.body",
                    systemImage: "line.3.horizontal.decrease"
                )
            } else {
                LazyVStack(alignment: .leading, spacing: 20, pinnedViews: .sectionHeaders) {
                    ForEach(dayGroups) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                EntryCard(
                                    entry: entry,
                                    targetLanguage: languageSpace.targetLanguage,
                                    rendering: renderingForEntry(entry),
                                    action: { onSelectEntry(entry) }
                                )
                            }
                        } header: {
                            Text(sectionHeaderTitle(for: group.date))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                                .padding(.top, 4)
                        }
                    }
                }
            }
        }
    }

    private func sectionHeaderTitle(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return localizedString("timeline.section.today")
        } else if calendar.isDateInYesterday(date) {
            return localizedString("timeline.section.yesterday")
        } else {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
    }
}

private struct FilterChipRow: View {
    @Binding var selectedFilter: EntryTimelineFilter

    private var visibleFilters: [EntryTimelineFilter] {
        EntryTimelineFilter.allCases
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(visibleFilters, id: \.self) { filter in
                    FilterChipButton(
                        titleKey: filter.titleKey,
                        isSelected: selectedFilter == filter,
                        action: { selectedFilter = filter }
                    )
                }
            }
            .padding(.horizontal, 1)
        }
    }
}

private struct FilterChipButton: View {
    let titleKey: String
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.locale) private var locale

    var body: some View {
        Button(action: action) {
            LocalizedText(titleKey)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(
                    isSelected
                        ? LangoTraceDesign.ColorToken.whiteInk
                        : LangoTraceDesign.ColorToken.ink
                )
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    isSelected
                        ? LangoTraceDesign.ColorToken.accent
                        : LangoTraceDesign.ColorToken.surfaceBase
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
        .contentShape(Rectangle())
        .accessibilityLabel(Text(localizedString(titleKey, locale: locale)))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct PracticeView: View {
    let languageSpace: LanguageSpacePreview
    @ObservedObject var contentStore: LearningContentStore
    let onLanguageSpaceAction: () -> Void
    var onSettingsAction: (() -> Void)?
    let onPractice: (LearningEntry) -> Void
    var onCompanion: (() -> Void)?

    @Environment(\.companionFeatureEnabled) private var companionFeatureEnabled

    var body: some View {
        PhonePage(
            titleKey: "tab.practice",
            languageSpace: languageSpace,
            onLanguageSpaceAction: onLanguageSpaceAction,
            onSettingsAction: onSettingsAction
        ) {
            if companionFeatureEnabled, let onCompanion {
                CompanionEntryCard(action: onCompanion)
            }
            PracticeProgressReadError(store: contentStore)
            let entries = contentStore.practiceEntries
            if entries.isEmpty {
                LocalizedCompactPanel(
                    titleKey: "phone.practice.empty.title",
                    textKey: "phone.practice.empty.body",
                    systemImage: "waveform"
                )
            } else {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(entries) { entry in
                        if let projection = PracticeEntryCardProjection.make(
                            entry: entry,
                            rendering: contentStore.rendering(for: entry),
                            progress: contentStore.practiceProgress(for: entry.id)
                        ) {
                            PracticeEntryCard(projection: projection, action: { onPractice(entry) })
                        }
                    }
                }
            }
        }
        .task { await contentStore.refreshPracticeProgress() }
    }
}

private struct PracticeProgressReadError: View {
    @ObservedObject var store: LearningContentStore

    var body: some View {
        if store.practiceProgressLoadState == .failed {
            VStack(alignment: .leading, spacing: 8) {
                Label { LocalizedText("practice.progress.failed.title") } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .foregroundStyle(LangoTraceDesign.ColorToken.stateError)
                LocalizedText("practice.progress.failed.body")
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                Button {
                    Task { await store.refreshPracticeProgress() }
                } label: {
                    LocalizedText("learningContent.retry")
                }
                .buttonStyle(.bordered)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .langoPanel(padding: 16)
        }
    }
}

struct MemoryView: View {
    let languageSpace: LanguageSpacePreview
    let memoryItems: [MemoryItem]
    let workspace: MemoryWorkspace
    let onLanguageSpaceAction: () -> Void
    var onSettingsAction: (() -> Void)?

    @Environment(\.memoryDepositActions) private var memoryDepositActions
    @Environment(\.memoryReviewActions) private var memoryReviewActions
    @State private var isReviewing = false

    var body: some View {
        PhonePage(
            titleKey: "tab.memory",
            languageSpace: languageSpace,
            onLanguageSpaceAction: onLanguageSpaceAction,
            onSettingsAction: onSettingsAction
        ) {
            MemoryReadError(state: workspace.statistics)
            if let statistics = workspace.statistics.value {
                MemoryStatisticsBar(statistics: statistics, onStartReview: { isReviewing = true })
            }
            SectionHeader(titleKey: "phone.memory.deposited.title", subtitleKey: "phone.memory.deposited.subtitle")
            DepositedMemoryList(workspace: workspace)
            if workspace.depositFailure != nil {
                LocalizedCompactPanel(
                    titleKey: "memory.deposit.failed.title",
                    textKey: "memory.deposit.failed.body",
                    systemImage: "exclamationmark.triangle"
                )
            }
            SectionHeader(titleKey: "phone.memory.personal.title", subtitleKey: "phone.memory.personal.subtitle")
            MemoryReadError(state: workspace.candidates)
            if memoryItems.isEmpty {
                LocalizedCompactPanel(
                    titleKey: "memory.empty.title",
                    textKey: "memory.empty.body",
                    systemImage: "bookmark"
                )
            } else {
                ForEach(memoryItems) { item in
                    candidateRow(item)
                }
            }
        }
        .task(id: workspace.candidates.revision) {
            await workspace.candidates.refresh(memoryDepositActions.depositedCandidateIDs)
        }
        .task(id: workspace.statistics.revision) {
            await workspace.statistics.refresh(memoryReviewActions.statistics)
        }
        .sheet(isPresented: $isReviewing, onDismiss: workspace.didReview) {
            MemoryReviewSessionView(spaceID: languageSpace.id, onClose: { isReviewing = false })
        }
    }

    private func candidateRow(_ item: MemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CompactPanel(title: item.text, text: item.note, systemImage: "bookmark")
            if workspace.candidates.ids.contains(item.id) {
                Label(localizedString("memory.deposit.added"), systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(LangoTraceDesign.ColorToken.privacyLocal)
            } else {
                Button {
                    Task { await workspace.deposit(item.id, using: memoryDepositActions.depositCandidate) }
                } label: {
                    Label(localizedString("memory.deposit.action"), systemImage: "plus.circle")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                .disabled(workspace.isDepositing || workspace.candidates.value == nil)
            }
        }
    }
}

/// Shared low-pressure memory dashboard bar (E8): this-week deposited, due, and
/// mastered counts plus the "start review" entry. Used on all three platforms.
struct MemoryStatisticsBar: View {
    let statistics: MemoryStatistics
    let onStartReview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                statColumn(titleKey: "memory.stats.deposited", value: statistics.depositedThisWeek)
                statColumn(titleKey: "memory.stats.due", value: statistics.dueCount)
                statColumn(titleKey: "memory.stats.mastered", value: statistics.masteredCount)
            }
            Button(action: onStartReview) {
                Label(localizedString("memory.review.start"), systemImage: "play.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(LangoTraceDesign.ColorToken.whiteInk)
            .background(LangoTraceDesign.ColorToken.accent)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .langoPanel()
    }

    private func statColumn(titleKey: String, value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)")
                .font(.title3.weight(.semibold))
                .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
            localizedText(titleKey)
                .font(.caption)
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
        }
    }
}

struct SettingsView: View {
    let languageSpace: LanguageSpacePreview
    let capabilities: [SettingsCapability]
    let settingsStatus: SettingsStatusProjection
    let interfaceLanguagePreference: InterfaceLanguagePreference
    let appearancePreference: AppearancePreference
    let onLanguageSpaceAction: () -> Void
    let onSettingsAction: (() -> Void)?
    let onSelectCapability: (SettingsCapability.Kind) -> Void
    var onSelectLearnerProfile: (() -> Void)?
    var onAppearRefresh: () -> Void = {}
    @Environment(\.companionFeatureEnabled) private var companionFeatureEnabled

    var body: some View {
        PhonePage(
            titleKey: "tab.settings",
            languageSpace: languageSpace,
            onLanguageSpaceAction: onLanguageSpaceAction,
            onSettingsAction: onSettingsAction,
            showsContextHeader: false
        ) {
            if let onSelectLearnerProfile {
                LearnerProfileSettingsRow(action: onSelectLearnerProfile)
            }
            ForEach(capabilities) { capability in
                CapabilityStatusRow(
                    localizedTitleKey: capability.kind.localizedTitleKey,
                    localizedSummaryKey: settingsCapabilityDetailLocalizationKeys(for: capability.kind).summary,
                    status: capability.status,
                    systemImage: capability.kind.systemImage,
                    showsStatusBadge: false,
                    action: { onSelectCapability(capability.kind) }
                )
                .trailingValue(settingsRowValue(
                    for: capability.kind,
                    status: settingsStatus,
                    interfaceLanguage: interfaceLanguagePreference,
                    appearance: appearancePreference,
                    companionEnabled: companionFeatureEnabled
                ))
            }
        }
        .onAppear(perform: onAppearRefresh)
    }
}

/// Settings entry row for the learner profile overview (LM02). An independent
/// navigation item — deliberately not a `SettingsCapability` (the profile is not
/// a status-bearing configuration capability).
struct LearnerProfileSettingsRow: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "person.text.rectangle")
                    .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    localizedText("learnerProfile.title")
                        .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
                    localizedText("settings.learnerProfile.summary")
                        .font(.caption)
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
            // Mirror CapabilityStatusRow: card chrome inside the button label so the whole
            // card is tappable and the row matches every capability row in the settings list.
            .frame(maxWidth: .infinity, alignment: .leading)
            .langoPanel(padding: 16)
        }
        .buttonStyle(.plain)
    }
}

struct PhonePage<Content: View>: View {
    let titleKey: String
    let languageSpace: LanguageSpacePreview
    let onLanguageSpaceAction: () -> Void
    var onSettingsAction: (() -> Void)?
    var showsContextHeader = true
    @ViewBuilder let content: Content

    var body: some View {
        let page = ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                content
            }
            // Reclaim the large-title band but keep 20pt breathing room below the
            // navigation bar (design review: 0pt feels oppressive).
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 92)
        }
        .langoPageBackground()

        if showsContextHeader {
            page.phoneRootContextToolbar(
                titleKey: titleKey,
                languageSpace: languageSpace,
                onLanguageSpaceAction: onLanguageSpaceAction,
                onSettingsAction: onSettingsAction
            )
        } else {
            // SettingsView and other non-root consumers keep a plain inline title
            // with no language capsule / gear injected.
            page.navigationTitle(localizedText(titleKey))
        }
    }
}
