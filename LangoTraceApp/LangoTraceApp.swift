import LangoTraceAI
import LangoTraceCore
import LangoTraceData
import LangoTraceSpeech
import LangoTraceSync
import LangoTraceUI
import SwiftUI

@main
struct LangoTraceApp: App {
    /// Placeholder language space ID used to resolve settings capabilities
    /// before any real language space has been restored or created.
    private static let settingsCapabilitiesPlaceholderSpaceID = "bootstrap"

    private let interfaceLanguagePreferenceStore: UserDefaultsInterfaceLanguageStore
    private let appearancePreferenceStore: UserDefaultsAppearancePreferenceStore
    @StateObject private var bootstrapState: AppBootstrapState
    @State private var settingsSceneStatus = SettingsStatusProjection()
    @State private var interfaceLanguagePreference: InterfaceLanguagePreference
    @State private var appearancePreference: AppearancePreference
    /// LM03-S1: Language Companion feature switch, mirrored from the UserDefaults
    /// store so toggling it re-renders the gated entries this session.
    @State private var companionFeatureEnabled: Bool

    init() {
        let store = UserDefaultsInterfaceLanguageStore()
        let appearanceStore = UserDefaultsAppearancePreferenceStore()
        interfaceLanguagePreferenceStore = store
        appearancePreferenceStore = appearanceStore
        _bootstrapState = StateObject(wrappedValue: AppBootstrapState())
        _interfaceLanguagePreference = State(initialValue: store.preference)
        _appearancePreference = State(initialValue: appearanceStore.preference)
        _companionFeatureEnabled = State(initialValue: false)
        // Apply the chrome language before the first scene body resolves localized
        // strings. View `onAppear` runs after the first body evaluation, so this is
        // the only place that reliably covers the first render of every scene.
        LangoTraceInterfaceChrome.applyLanguage(store.preference)
    }

    var body: some Scene {
        mainWindowScene

        #if os(macOS)
            Settings {
                Group {
                    if let environment = bootstrapState.environment,
                       let session = bootstrapState.session
                    {
                        settingsContent(environment: environment, session: session)
                    } else {
                        BootstrapGateView(phase: bootstrapState.phase, onRetry: {
                            Task { await bootstrapState.retry() }
                        })
                    }
                }
                .task {
                    await ensureBootstrap()
                }
            }
        #endif
    }

    @SceneBuilder
    private var mainWindowScene: some Scene {
        #if os(macOS)
            let session = bootstrapState.session
            let needsSetupSize = session?.phase != .main || session?.currentLanguageSpace == nil
            WindowGroup {
                rootContent
                    .frame(
                        minWidth: needsSetupSize ? 1100 : nil,
                        minHeight: needsSetupSize ? 720 : nil
                    )
            }
            .defaultSize(width: 1200, height: 760)
            .windowResizability(.contentSize)
            .commands {
                LangoTraceCommands()
            }
        #else
            WindowGroup {
                rootContent
            }
        #endif
    }

    private var rootContent: some View {
        Group {
            if let environment = bootstrapState.environment,
               let session = bootstrapState.session
            {
                readyRootContent(environment: environment, session: session)
            } else {
                BootstrapGateView(phase: bootstrapState.phase, onRetry: {
                    Task { await bootstrapState.retry() }
                })
            }
        }
        .task {
            await ensureBootstrap()
        }
    }

    static let learningMaterialPromptPresetOptions = LearningMaterialGenerationStyle.allCases.map { style in
        let name = switch style {
        case .natural: "natural"
        case .simple: "simple"
        case .spoken: "spoken"
        case .formal: "formal"
        }
        return LearningMaterialPromptPresetOption(
            id: style.rawValue,
            titleKey: "promptPreset.learningMaterial.\(name).title",
            summaryKey: "promptPreset.learningMaterial.\(name).summary"
        )
    }

    private func readyRootContent(environment: AppEnvironment, session: AppSessionState) -> some View {
        LangoTraceRootView(
            phase: session.phase,
            languageSpace: session.currentLanguageSpace,
            languageSpaces: session.languageSpaces,
            learningContentRepository: environment.learningContentRepository,
            learningMaterialGenerationActions: environment.learningMaterialGenerationActions,
            sentenceAudioPlaybackActions: environment.sentenceAudioPlaybackActions,
            readingLibraryActions: environment.readingLibraryActions,
            readingExplanationAction: environment.readingExplanationAction,
            readingTTSAction: environment.readingTTSAction,
            readingCacheStorage: environment.readingCacheStorage,
            practiceActions: environment.practiceActions,
            photoWritingActions: environment.photoWritingActions,
            loadSettingsStatus: environment.loadSettingsStatus,
            loadLearningContentProjection: environment.loadLearningContentProjection,
            interfaceLanguagePreference: interfaceLanguagePreference,
            appearancePreference: appearancePreference,
            launchRecoveryFailed: session.recoveryState == .failed,
            onboardingDraft: Binding(
                get: { session.onboardingDraft },
                set: { session.onboardingDraft = $0 }
            ),
            onWelcomeFinished: session.completeWelcome,
            onRetryLaunchRecovery: {
                Task { await session.restoreLanguageSpaceAsync() }
            },
            onCreateLanguageSpace: session.createLanguageSpace,
            onAddLanguageSpace: session.addLanguageSpace,
            onSelectLanguageSpace: session.selectLanguageSpace,
            onUpdateLanguageSpace: session.updateLanguageSpace,
            onDeleteLanguageSpace: session.deleteLanguageSpace,
            onInterfaceLanguagePreferenceChange: { preference in
                applyInterfaceLanguagePreference(preference)
            },
            onAppearancePreferenceChange: { preference in
                applyAppearancePreference(preference)
            }
        )
        .environment(\.locale, Locale(identifier: resolvedInterfaceLanguageCode))
        .environment(\.promptPresetPreferenceRepository, environment.promptPresetPreferenceRepository)
        .environment(\.learningMaterialPromptPresetOptions, Self.learningMaterialPromptPresetOptions)
        .environment(\.aiProviderSettingsActions, environment.aiProviderSettingsActions)
        .environment(\.photoDisplayActions, environment.photoDisplayActions)
        .environment(\.aiRequestPreviewActions, environment.aiRequestPreviewActions)
        .environment(\.aiRequestLogActions, environment.aiRequestLogActions)
        .environment(\.portableTransferActions, environment.portableTransferActions)
        .environment(\.localSearchActions, environment.localSearchActions)
        .environment(\.memoryDepositActions, environment.memoryDepositActions)
        .environment(\.memoryReviewActions, environment.memoryReviewActions)
        .environment(\.learnerProfileActions, environment.learnerProfileActions)
        .environment(\.readingLookupCaptureAction, environment.readingLookupCaptureAction)
        .environment(\.readingBandLevelSource, environment.readingBandLevelSource)
        .environment(\.companionChatActions, environment.companionChatActions)
        .environment(\.companionFeatureEnabled, companionFeatureEnabled)
        .environment(\.setCompanionFeatureEnabled, setCompanionFeatureEnabled)
        .preferredColorScheme(appearancePreference.preferredColorScheme)
    }

    /// Persists the Language Companion feature switch and mirrors it into view
    /// state so the gated entries update immediately (LM03-S1, default OFF).
    private func setCompanionFeatureEnabled(_ newValue: Bool) {
        bootstrapState.environment?.companionFeatureStore.isEnabled = newValue
        companionFeatureEnabled = newValue
    }

    private func ensureBootstrap() async {
        await bootstrapState.start()
        if let environment = bootstrapState.environment {
            companionFeatureEnabled = environment.companionFeatureStore.isEnabled
        }
    }

    private var resolvedInterfaceLanguageCode: String {
        interfaceLanguagePreference.resolvedLanguageCode(
            systemLanguageCodes: Bundle.main.preferredLocalizations
        )
    }

    private func settingsContent(environment: AppEnvironment, session: AppSessionState) -> some View {
        LangoTraceSettingsSceneView(
            capabilities: environment.learningContentRepository.settingsCapabilities(
                for: session.currentLanguageSpace?.id ?? Self.settingsCapabilitiesPlaceholderSpaceID
            ),
            settingsStatus: settingsSceneStatus,
            languageSpace: session.currentLanguageSpace,
            languageSpaces: session.languageSpaces,
            interfaceLanguagePreference: interfaceLanguagePreference,
            appearancePreference: appearancePreference,
            onAddLanguageSpace: session.addLanguageSpace,
            onSelectLanguageSpace: session.selectLanguageSpace,
            onUpdateLanguageSpace: session.updateLanguageSpace,
            onDeleteLanguageSpace: session.deleteLanguageSpace,
            onInterfaceLanguagePreferenceChange: { preference in
                applyInterfaceLanguagePreference(preference)
            },
            onAppearancePreferenceChange: { preference in
                applyAppearancePreference(preference)
            }
        )
        .environment(\.locale, Locale(identifier: resolvedInterfaceLanguageCode))
        .environment(\.promptPresetPreferenceRepository, environment.promptPresetPreferenceRepository)
        .environment(\.learningMaterialPromptPresetOptions, Self.learningMaterialPromptPresetOptions)
        .environment(\.aiProviderSettingsActions, environment.aiProviderSettingsActions)
        .environment(\.aiRequestPreviewActions, environment.aiRequestPreviewActions)
        .environment(\.aiRequestLogActions, environment.aiRequestLogActions)
        .environment(\.localSearchActions, environment.localSearchActions)
        .environment(\.memoryDepositActions, environment.memoryDepositActions)
        .environment(\.memoryReviewActions, environment.memoryReviewActions)
        .environment(\.learnerProfileActions, environment.learnerProfileActions)
        .environment(\.readingLookupCaptureAction, environment.readingLookupCaptureAction)
        .environment(\.readingBandLevelSource, environment.readingBandLevelSource)
        .environment(\.companionChatActions, environment.companionChatActions)
        .environment(\.companionFeatureEnabled, companionFeatureEnabled)
        .environment(\.setCompanionFeatureEnabled, setCompanionFeatureEnabled)
        .preferredColorScheme(appearancePreference.preferredColorScheme)
        .task { settingsSceneStatus = await environment.loadSettingsStatus() }
    }

    private var settingsCapabilities: [SettingsCapability] {
        guard let environment = bootstrapState.environment else { return [] }
        return environment.learningContentRepository.settingsCapabilities(
            for: bootstrapState.session?.currentLanguageSpace?.id ?? Self.settingsCapabilitiesPlaceholderSpaceID
        )
    }

    private func applyInterfaceLanguagePreference(_ preference: InterfaceLanguagePreference) {
        interfaceLanguagePreferenceStore.preference = preference
        interfaceLanguagePreference = preference
        // Keep the chrome resolver in sync even when the main window (and its
        // onChange path) is not currently in the hierarchy, e.g. the macOS
        // Settings scene changing the language while the main window is closed.
        LangoTraceInterfaceChrome.applyLanguage(preference)
    }

    private func applyAppearancePreference(_ preference: AppearancePreference) {
        guard appearancePreference != preference else {
            return
        }
        appearancePreferenceStore.preference = preference
        appearancePreference = preference
    }
}

private extension AppearancePreference {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system:
            nil
        case .light:
            .light
        case .dark:
            .dark
        }
    }
}

private struct BootstrapGateView: View {
    let phase: AppBootstrapPhase
    let onRetry: () -> Void

    var body: some View {
        Group {
            switch phase {
            case .idle, .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .ready:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed:
                ContentUnavailableView {
                    Label {
                        Text(LocalizedStringKey("launchRecovery.failed.title"))
                    } icon: {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                    }
                } description: {
                    Text(LocalizedStringKey("launchRecovery.failed.message"))
                } actions: {
                    Button(LocalizedStringKey("launchRecovery.retry"), action: onRetry)
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(minWidth: 320, minHeight: 240)
    }
}

#if os(macOS)
    private struct LangoTraceCommands: Commands {
        @Environment(\.openSettings) private var openSettings

        var body: some Commands {
            CommandGroup(replacing: .newItem) {
                Button("New Entry") {
                    post(LangoTraceAppCommand.newEntry)
                }
                .keyboardShortcut("n", modifiers: .command)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    post(LangoTraceAppCommand.showSettings)
                    openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandMenu("Workspace") {
                Button("Search") {
                    post(LangoTraceAppCommand.search)
                }
                .keyboardShortcut("f", modifiers: .command)

                Divider()

                Button("Toggle Sidebar") {
                    post(LangoTraceAppCommand.toggleSidebar)
                }
                .keyboardShortcut("[", modifiers: [.command, .option])

                Button("Toggle Inspector") {
                    post(LangoTraceAppCommand.toggleInspector)
                }
                .keyboardShortcut("]", modifiers: [.command, .option])
            }
        }

        private func post(_ command: Notification.Name) {
            NotificationCenter.default.post(name: command, object: nil)
        }
    }
#endif
