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

    private let environment: AppEnvironment
    private let interfaceLanguagePreferenceStore: UserDefaultsInterfaceLanguageStore
    private let appearancePreferenceStore: UserDefaultsAppearancePreferenceStore
    @StateObject private var session: AppSessionState
    @State private var settingsSceneStatus = SettingsStatusProjection()
    @State private var interfaceLanguagePreference: InterfaceLanguagePreference
    @State private var appearancePreference: AppearancePreference
    /// LM03-S1: Language Companion feature switch, mirrored from the UserDefaults
    /// store so toggling it re-renders the gated entries this session.
    @State private var companionFeatureEnabled: Bool

    init() {
        let environment = AppEnvironment.bootstrap()
        let store = UserDefaultsInterfaceLanguageStore()
        let appearanceStore = UserDefaultsAppearancePreferenceStore()
        self.environment = environment
        interfaceLanguagePreferenceStore = store
        appearancePreferenceStore = appearanceStore
        _session = StateObject(
            wrappedValue: AppSessionState(
                languageSpaceRepositoryFactory: environment.makeLanguageSpaceRepository
            )
        )
        _interfaceLanguagePreference = State(initialValue: store.preference)
        _appearancePreference = State(initialValue: appearanceStore.preference)
        _companionFeatureEnabled = State(initialValue: environment.companionFeatureStore.isEnabled)
        // Apply the chrome language before the first scene body resolves localized
        // strings. View `onAppear` runs after the first body evaluation, so this is
        // the only place that reliably covers the first render of every scene.
        LangoTraceInterfaceChrome.applyLanguage(store.preference)
    }

    var body: some Scene {
        mainWindowScene

        #if os(macOS)
            Settings {
                LangoTraceSettingsSceneView(
                    capabilities: settingsCapabilities,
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
        #endif
    }

    @SceneBuilder
    private var mainWindowScene: some Scene {
        #if os(macOS)
            WindowGroup {
                rootContent
            }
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
        .environment(\.aiProviderSettingsActions, environment.aiProviderSettingsActions)
        .environment(\.photoDisplayActions, environment.photoDisplayActions)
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
        .task {
            await session.restoreLanguageSpaceAsync()
        }
    }

    /// Persists the Language Companion feature switch and mirrors it into view
    /// state so the gated entries update immediately (LM03-S1, default OFF).
    private func setCompanionFeatureEnabled(_ newValue: Bool) {
        environment.companionFeatureStore.isEnabled = newValue
        companionFeatureEnabled = newValue
    }

    private var resolvedInterfaceLanguageCode: String {
        interfaceLanguagePreference.resolvedLanguageCode(
            systemLanguageCodes: Bundle.main.preferredLocalizations
        )
    }

    private var settingsCapabilities: [SettingsCapability] {
        environment.learningContentRepository.settingsCapabilities(
            for: session.currentLanguageSpace?.id ?? Self.settingsCapabilitiesPlaceholderSpaceID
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
