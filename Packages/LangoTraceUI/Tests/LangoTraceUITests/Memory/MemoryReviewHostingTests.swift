#if os(macOS)
    import AppKit
    import LangoTraceCore
    import LangoTraceData
    @testable import LangoTraceUI
    import SwiftUI
    import Testing

    @MainActor
    @Suite("Memory review surfaces", .serialized)
    struct MemoryReviewHostingTests {
        enum Surface: CaseIterable { case phone, pad, mac }

        @Test("Memory pages read their own statistics without starting a session", arguments: Surface.allCases)
        func memoryPage(_ surface: Surface) async throws {
            _ = NSApplication.shared
            let frame = NSRect(x: 0, y: 0, width: 760, height: 620)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let first = makeContent("first")
            let second = makeContent("second")
            let probe = StatisticsProbe()
            var actions = MemoryReviewActions.disabled
            actions.statistics = { id in await probe.read(id) }
            actions.loadDueBatch = { _, _ in
                Issue.record("Showing statistics must not start a review")
                return []
            }
            func page(_ store: LearningContentStore, _ id: String) -> some View {
                content(surface, store: store, id: id)
                    .environment(\.memoryReviewActions, actions)
            }
            let host = NSHostingView(rootView: page(first, "first"))
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await waitForCount(1, in: first)
            first.memoryWorkspace.didReview()
            try await waitForCount(2, in: first)
            second.memoryWorkspace.didReview()
            host.rootView = page(second, "second")
            host.layoutSubtreeIfNeeded()
            try await waitForCount(3, in: second, needsCandidates: surface == .phone)
            #expect(probe.spaces == ["first", "first", "second"])
            #expect(second.memoryWorkspace.items.value == [])
            if case .phone = surface {
                #expect(second.memoryWorkspace.candidates.value == [])
            }
        }

        private func waitForCount(
            _ count: Int, in store: LearningContentStore, needsCandidates: Bool = false
        ) async throws {
            let state = store.memoryWorkspace.statistics
            let deadline = ContinuousClock.now + .seconds(2)
            while ContinuousClock.now < deadline {
                let ready = !needsCandidates || store.memoryWorkspace.candidates.value != nil
                if ready, state.value?.dueCount == count, store.memoryWorkspace.items.value != nil { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(state.value?.dueCount == count)
        }

        private func makeContent(_ id: String) -> LearningContentStore {
            LearningContentStore(repository: InMemoryLearningContentRepository(seedEntries: []), spaceID: id)
        }

        @ViewBuilder
        private func content(_ surface: Surface, store: LearningContentStore, id: String) -> some View {
            let space = LanguageSpacePreview(
                id: id, name: "English", nativeLanguage: "zh-Hans",
                targetLanguage: "English", targetLanguageCode: "en", level: .a1
            )
            let library = ReadingLibraryStore(languageSpace: space)
            switch surface {
            case .phone:
                MemoryView(
                    languageSpace: space, memoryItems: [], workspace: store.memoryWorkspace,
                    onLanguageSpaceAction: {}
                )
            case .pad:
                PadWorkspaceContentView(
                    route: .memory, languageSpace: space, entries: [], selectedEntry: nil, selectedRendering: nil,
                    memoryItems: [], languageSpaces: [], settingsCapabilities: [], contentStore: store,
                    readingLibraryStore: library, readingExplanationAction: { _ in throw CancellationError() },
                    readingTTSAction: { _ in .cancelled }, readingCacheStorage: nil, practiceActions: .disabled,
                    interfaceLanguagePreference: .system, appearancePreference: .system,
                    onAddLanguageSpace: { _ in }, onSelectLanguageSpace: { _ in }, onUpdateLanguageSpace: { _, _ in },
                    onDeleteLanguageSpace: { _ in }, onInterfaceLanguagePreferenceChange: { _ in },
                    onAppearancePreferenceChange: { _ in }, onRoute: { _ in }
                )
            case .mac:
                MacWorkspaceContentView(
                    selectedSection: .memory, route: .overview, languageSpace: space, entries: [],
                    selectedEntryID: nil, selectedEntry: nil, selectedRendering: nil, memoryItems: [],
                    languageSpaces: [], settingsCapabilities: [], contentStore: store, readingLibraryStore: library,
                    readingExplanationAction: { _ in throw CancellationError() }, readingTTSAction: { _ in .cancelled },
                    readingCacheStorage: nil, practiceActions: .disabled, interfaceLanguagePreference: .system,
                    appearancePreference: .system, onAddLanguageSpace: { _ in }, onSelectLanguageSpace: { _ in },
                    onUpdateLanguageSpace: { _, _ in }, onDeleteLanguageSpace: { _ in },
                    onInterfaceLanguagePreferenceChange: { _ in }, onAppearancePreferenceChange: { _ in },
                    onShowSearch: {}, onShowTransfer: {}, onShowEntry: { _ in }, onRoute: { _ in }
                )
            }
        }
    }

    @MainActor
    private final class StatisticsProbe {
        private(set) var spaces: [String] = []

        func read(_ spaceID: String) -> MemoryStatistics {
            spaces.append(spaceID)
            return MemoryStatistics(depositedThisWeek: 0, dueCount: spaces.count, masteredCount: 0)
        }
    }
#endif
