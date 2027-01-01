import LangoTraceCore
import SwiftUI

/// Scroll callbacks update plain state. Only the latest bookmark crosses into the library store.
@MainActor
final class ReadingViewportSession {
    private var layout: ReadingViewportLayout?
    private var source: ReadingSourceVersion?
    private var visible = CGRect.zero
    private var interacted = false
    private var openedAtSearchMatch = false
    private var pending: ReadingPosition?
    private var completedAt: Date?
    private var save: ((ReadingPosition) -> Void)?
    private var timer: Task<Void, Never>?

    func install(
        _ layout: ReadingViewportLayout,
        source: ReadingSourceVersion,
        saved: ReadingPosition?,
        searchAnchor: ReadingPosition.Anchor? = nil,
        save: @escaping (ReadingPosition) -> Void
    ) -> CGFloat? {
        let first = self.layout == nil
        self.layout = layout
        self.source = source
        self.save = save
        completedAt = completedAt ?? saved?.completedAt
        if first, !interacted, let searchAnchor, source.matches(searchAnchor) {
            openedAtSearchMatch = true
            let target = ReadingPosition(percent: saved?.percent ?? 0, anchor: searchAnchor, completedAt: nil)
            return layout.restore(target, source: source)
        }
        if first, !interacted, let saved {
            return layout.restore(saved, source: source)
        }
        capture()
        return nil
    }

    func interact() {
        interacted = true
    }

    func observe(_ rect: CGRect) {
        visible = rect
        capture()
    }

    func flush() {
        timer?.cancel()
        timer = nil
        if let pending {
            self.pending = nil
            save?(pending)
        }
    }

    private func capture() {
        guard let source, let layout, let mark = layout.position(in: visible, source: source) else { return }
        // Initial layout and programmatic restoration must not replace a saved bookmark with the top.
        guard interacted || (!openedAtSearchMatch && layout.fits(in: visible) && completedAt == nil) else { return }
        completedAt = completedAt ?? mark.completedAt
        pending = ReadingPosition(percent: mark.percent, anchor: mark.anchor, completedAt: completedAt)
        guard timer == nil else { return }
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }
}

private struct ReadingFramePreference: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func readingFrame(id: String) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ReadingFramePreference.self,
                    value: [id: proxy.frame(in: .named("reading-content"))]
                )
            }
        }
    }
}

struct ReadingProgressScroll<Content: View>: View {
    @ObservedObject var store: ReadingLibraryStore
    let document: ReadingLibraryDocumentContent?
    let presentation: ReadingDocumentPresentation?
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let document, let presentation {
            PositionedReader(
                store: store, document: document, presentation: presentation,
                token: store.readingOpenToken, content: content
            )
            .id(ReadingSourceVersion(document))
            .id(store.readingOpenToken)
        } else {
            ScrollView { content() }
        }
    }
}

private struct PositionedReader<Content: View>: View {
    let store: ReadingLibraryStore
    let document: ReadingLibraryDocumentContent
    let presentation: ReadingDocumentPresentation
    let token: Int
    let content: () -> Content
    @State private var frames: [String: CGRect] = [:]
    @State private var scroll = ScrollPosition(edge: .top)
    @State private var session = ReadingViewportSession()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ScrollView {
            content().coordinateSpace(name: "reading-content")
        }
        .scrollPosition($scroll)
        .onPreferenceChange(ReadingFramePreference.self) { [binding = $frames] value in
            binding.wrappedValue = value
        }
        .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, rect in
            if scroll.isPositionedByUser { session.interact() }
            session.observe(rect)
        }
        .onScrollPhaseChange { _, phase in
            if phase == .tracking || phase == .interacting || phase == .decelerating {
                session.interact()
            }
        }
        .task(id: frames) { await installLayout() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.flush() }
        }
        .onDisappear { session.flush() }
    }

    private func installLayout() async {
        guard !frames.isEmpty, frames.count == presentation.blocks.count else { return }
        // Native text views report their resolved heights after the first SwiftUI layout pass.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let ordered = presentation.blocks.compactMap { frames[$0.id] }
        let lengths = presentation.blocks.map(\.text.count)
        guard let layout = ReadingViewportLayout(frames: ordered, lengths: lengths) else { return }
        let source = ReadingSourceVersion(document)
        let searchAnchor = store.takeSearchAnchor(for: source, token: token)
        let target = session.install(
            layout, source: source, saved: document.readingPosition, searchAnchor: searchAnchor
        ) { [store] position in
            store.saveReadingProgress(position, for: source)
        }
        if let target { scroll.scrollTo(y: target) }
    }
}
