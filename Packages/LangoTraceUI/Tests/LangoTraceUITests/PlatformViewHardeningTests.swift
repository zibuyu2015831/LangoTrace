import Foundation
@testable import LangoTraceUI
import Testing

@Suite("Platform view hardening")
struct PlatformViewHardeningTests {
    @Test("Pad sidebar scrolls timeline content lazily while the footer stays pinned")
    func padSidebarScrollsTimelineContentLazilyWhileFooterStaysPinned() throws {
        let source = try source("PadMainSections.swift")
        let scrollIndex = try #require(source.range(of: "ScrollView {")?.lowerBound)
        let footerIndex = try #require(source.range(of: "LanguageSpaceFooter(")?.lowerBound)

        #expect(source.contains("LazyVStack(spacing: 10)"))
        // The footer is rendered after (outside) the scroll region.
        #expect(scrollIndex < footerIndex)
    }

    @Test("Entry list sections render lazily on phone and mac")
    func entryListSectionsRenderLazilyOnPhoneAndMac() throws {
        let phoneSections = try source("PhoneMainSections.swift")
        let macWorkspace = try source("MacWorkspaceContentView.swift")

        #expect(phoneSections.contains("LazyVStack(alignment: .leading, spacing: 20)"))
        #expect(macWorkspace.contains("LazyVStack(alignment: .leading, spacing: 12)"))
    }

    @Test("Reading phone home gets its single title from the shared root context toolbar")
    func readingPhoneHomeUsesSharedRootContextToolbar() throws {
        let source = try source("ReadingViews.swift")

        // Title now comes from the shared inline context toolbar (capsule + gear),
        // not a duplicate nav-bar large title or a hand-rolled title in the body.
        #expect(source.contains(".phoneRootContextToolbar("))
        #expect(source.contains("titleKey: \"tab.reading\""))
        #expect(!source.contains(".navigationTitle(localizedString(\"tab.reading\"))"))
        #expect(!source.contains(".font(.largeTitle.weight(.semibold))"))
        #expect(source.contains("reading.library.subtitle"))
    }

    @Test("Reading document detail honors Reduce Motion for panel animations")
    func readingDocumentDetailHonorsReduceMotion() throws {
        let source = try source("ReadingViews.swift")

        #expect(source.contains("@Environment(\\.accessibilityReduceMotion) private var reduceMotion"))
        #expect(source.contains("reduceMotion ? nil : .easeInOut(duration: 0.22)"))
        #expect(source.contains("reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity)"))
        #expect(!source.contains(".animation(.easeInOut(duration: 0.22)"))
    }

    @Test("Reading document editor uses its own title and localized source format")
    func readingDocumentEditorUsesOwnTitleAndLocalizedSourceFormat() throws {
        let source = try source("ReadingViews.swift")

        #expect(source.contains(".navigationTitle(localizedString(\"reading.document.editTitle\"))"))
        #expect(!source.contains("settings.languageSpace.management.editTitle"))
        #expect(source.contains("Text(sourceFormat.displayName)"))
        #expect(!source.contains("Text(sourceFormat.rawValue)"))
    }

    @Test("Compact learning panel close and copy controls meet the minimum touch target")
    func compactLearningPanelCloseAndCopyControlsMeetMinimumTouchTarget() throws {
        let source = try source("ReadingViewComponents.swift")

        #expect(source.contains(".accessibilityLabel(localizedString(\"common.close\"))"))
        #expect(source.contains("width: LangoTraceDesign.Density.minimumTouchTarget"))
    }

    @Test("Provider text fields expose their visual title to assistive tech")
    func providerTextFieldsExposeVisualTitleToAssistiveTech() throws {
        let source = try source("AIProviderSettingsComponents.swift")
        let fieldIndex = try #require(source.range(of: "TextField(\"\", text: $text)")?.lowerBound)
        let labelRange = try #require(
            source.range(of: ".accessibilityLabel(localizedText(titleKey))", range: fieldIndex ..< source.endIndex)
        )

        #expect(!labelRange.isEmpty)
    }

    @Test("Small onboarding and sidebar controls extend hit areas to the minimum touch target")
    func smallControlsExtendHitAreasToMinimumTouchTarget() throws {
        for file in ["OnboardingFormControls.swift", "PadSidebarControls.swift", "WelcomeTracePreviewCarousel.swift"] {
            let source = try source(file)
            #expect(source.contains("LangoTraceDesign.Density.minimumTouchTarget"), "\(file) lacks touch target fix")
        }
    }

    @Test("Photo writing exposes a retry action for picker load failures")
    func photoWritingExposesRetryActionForPickerLoadFailures() throws {
        let source = try source("PhotoWritingView.swift")

        #expect(source.contains("photoLoadState.canRetry"))
        #expect(source.contains("retryPhotoLoad()"))
        #expect(source.contains("photoWriting.photoLoadRetry"))
    }

    @Test("Reading metadata save keeps throwing failures visible and drafts retryable")
    func readingMetadataSaveKeepsFailuresVisibleAndDraftsRetryable() throws {
        let source = try source("ReadingViewComponents.swift")

        #expect(source.contains("let onSaveCollection: (String) async throws -> Void"))
        #expect(source.contains("let onSaveTag: (String) async throws -> Void"))
        #expect(source.contains("try await store.assignCollection(documentID: document.id, title: value)"))
        #expect(source.contains("try await store.tagDocument(documentID: document.id, name: value)"))
        #expect(!source.contains("try? await store.assignCollection"))
        #expect(!source.contains("try? await store.tagDocument"))
        #expect(source.contains("reading.library.metadata.error"))
        #expect(source.contains("catch"))
        #expect(localizedString("reading.library.metadata.error") != "reading.library.metadata.error")
    }

    @Test("Settings scene no-space boundary uses its own localization key")
    func settingsSceneNoSpaceBoundaryUsesOwnLocalizationKey() throws {
        let source = try source("LangoTraceSettingsSceneView.swift")

        #expect(source.contains("settings.noLanguageSpace.boundary"))
        #expect(!source.contains("settings.sync.detail"))
    }

    @Test("Settings capability detail never crashes on a missing language space")
    func settingsCapabilityDetailNeverCrashesOnMissingLanguageSpace() throws {
        let source = try source("SettingsCapabilityDetailView.swift")

        #expect(!source.contains("preconditionFailure"))
        #expect(source.contains("noLanguageSpaceBoundaryContent("))
    }

    private func source(_ name: String) throws -> String {
        try String(contentsOf: langoTraceUISourceFileURL(named: name), encoding: .utf8)
    }
}
