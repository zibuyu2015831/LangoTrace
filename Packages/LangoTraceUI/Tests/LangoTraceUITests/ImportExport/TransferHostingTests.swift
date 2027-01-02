#if os(macOS)
    import AppKit
    import LangoTraceCore
    @testable import LangoTraceUI
    import SwiftUI
    import Testing

    @MainActor
    struct TransferHostingTests {
        @Test("Escape cancels the active exporter in the mounted panel")
        func cancelExport() async throws {
            _ = NSApplication.shared
            let space = LanguageSpacePreview(
                id: "s", name: "English", nativeLanguage: "zh-Hans", targetLanguage: "en", level: .b1
            )
            let probe = Probe()
            let pending = AsyncStream<Void>.makeStream()
            defer { pending.continuation.finish() }
            let actions = PortableTransferActions(export: { _, _ in
                await MainActor.run { probe.started = true }
                for await _ in pending.stream { break }
                let cancelled = Task.isCancelled
                await MainActor.run { probe.cancelled = cancelled }
                throw CancellationError()
            }, prepare: { _, _ in throw CancellationError() })
            let root = PortableTransferView(space: space, onImported: { Issue.record("Unexpected import") })
                .environment(\.portableTransferActions, actions)
                .environment(\.locale, Locale(identifier: "en"))
                .buttonStyle(ProbeStyle(probe: probe))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 420, height: 680),
                styleMask: .borderless, backing: .buffered, defer: false
            )
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            window.contentView = host
            defer {
                window.contentView = nil
                probe.actions.removeAll()
            }
            func waitFor(_ condition: () -> Bool) async throws {
                let deadline = ContinuousClock.now + .seconds(2)
                while !condition(), ContinuousClock.now < deadline {
                    host.layoutSubtreeIfNeeded()
                    try await Task.sleep(for: .milliseconds(10))
                }
                try #require(condition())
            }
            try await waitFor { probe.actions.count == 2 }
            // Only the file choices inherit the probe style. The top one
            // prepares an export. The real cancel button keeps its own style.
            let first = try #require(probe.actions.min(by: { $0.key < $1.key }))
            probe.actions.removeAll()
            first.value()
            try await waitFor { probe.started }
            host.layoutSubtreeIfNeeded()
            let escape = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
            #expect(window.performKeyEquivalent(with: escape))
            try await waitFor { probe.cancelled && probe.actions.count == 2 }
            #expect(window.attachedSheet == nil)
        }

        @MainActor
        private final class Probe {
            var actions: [CGFloat: () -> Void] = [:]
            var started = false
            var cancelled = false
        }

        private struct ProbeStyle: PrimitiveButtonStyle {
            let probe: Probe

            func makeBody(configuration: Configuration) -> some View {
                configuration.label.background {
                    GeometryReader { proxy in
                        Color.clear.onAppear {
                            probe.actions[proxy.frame(in: .global).minY] = { configuration.trigger() }
                        }
                    }
                }
            }
        }
    }
#endif
