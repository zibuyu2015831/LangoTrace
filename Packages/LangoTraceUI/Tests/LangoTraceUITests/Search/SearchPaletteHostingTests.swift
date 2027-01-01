#if os(macOS)
    import AppKit
    import LangoTraceCore
    @testable import LangoTraceUI
    import SwiftUI
    import Testing

    @MainActor
    @Suite("Search palette hosting")
    struct SearchPaletteHostingTests {
        @Test("Changing the space prepares a new session, changing only the locale does not")
        func sessionLifetime() async throws {
            let probe = PreparedSpaces()
            let actions = LocalSearchActions(
                search: { query, _, _ in .empty(query: query) },
                rebuildIndex: { spaceID in await probe.record(spaceID) }
            )
            func palette(_ id: String, _ language: String) -> some View {
                SearchPaletteView(spaceID: id, onSelect: { _ in }, onClose: {})
                    .environment(\.localSearchActions, actions)
                    .environment(\.locale, Locale(identifier: language))
            }
            _ = NSApplication.shared
            let frame = NSRect(x: 0, y: 0, width: 580, height: 400)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSHostingView(rootView: palette("en", "en"))
            window.contentView = host
            defer { window.contentView = nil }
            host.layoutSubtreeIfNeeded()
            try await probe.waitFor("en")
            host.rootView = palette("en", "zh-Hans")
            host.layoutSubtreeIfNeeded()
            await Task.yield()
            host.rootView = palette("ja", "zh-Hans")
            host.layoutSubtreeIfNeeded()
            try await probe.waitFor("ja")
            #expect(probe.spaces == ["en", "ja"])
        }
    }

    @MainActor
    private final class PreparedSpaces {
        private(set) var spaces: [String] = []

        func record(_ id: String) {
            spaces.append(id)
        }

        func waitFor(_ id: String) async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while !spaces.contains(id), ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(spaces.contains(id))
        }
    }
#endif
