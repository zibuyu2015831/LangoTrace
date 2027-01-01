import LangoTraceCore
import SwiftUI

struct MemoryReadError: View {
    let failed: Bool
    let retry: () -> Void

    init(state: MemoryReadState<some Sendable>) {
        failed = state.failure != nil
        retry = state.invalidate
    }

    init(state: MemoryLibraryState) {
        failed = state.failure != nil
        retry = state.invalidate
    }

    var body: some View {
        if failed {
            VStack(alignment: .leading, spacing: 8) {
                Label { LocalizedText("memory.read.failed") } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                Button(action: retry) { LocalizedText("learningContent.retry") }
                    .buttonStyle(.bordered)
            }
        }
    }
}

struct DepositedMemoryList: View {
    let store: LearningContentStore

    var body: some View {
        MemoryLibraryContent(store: store)
            .id(ObjectIdentifier(store))
    }
}

private struct MemoryLibraryContent: View {
    let store: LearningContentStore
    @State private var source: MemorySourceRequest?
    private var workspace: MemoryWorkspace { store.memoryWorkspace }
    private var state: MemoryLibraryState { workspace.items }
    @Environment(\.memoryDepositActions) private var actions
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if textSize.isAccessibilitySize {
                filter.pickerStyle(.menu)
            } else {
                filter.pickerStyle(.segmented)
            }
            MemoryReadError(state: state)
            if let items = state.value {
                if let id = state.focusedID, items.first?.libraryID != id, state.failure == nil {
                    LocalizedText("memory.library.missing")
                        .foregroundStyle(.secondary)
                }
                if items.isEmpty, state.failure == nil, state.more == nil {
                    emptyState
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(items, id: \.libraryID) { item in
                            MemoryLibraryCard(item: item, workspace: workspace) { source = $0 }
                        }
                    }
                }
                if let more = state.more { moreButton(more) }
            } else if state.failure == nil {
                ProgressView()
            }
        }
        .sheet(item: $source) { request in
            MemorySourceSheet(request: request, store: store)
        }
        .onDisappear { workspace.focusedItemID = nil }
        .task(id: state.request) { await state.refresh(actions.listDeposited) }
    }

    private var filter: some View {
        Picker(selection: Binding(get: { state.filter }, set: { state.setFilter($0) })) {
            LocalizedText("memory.library.all").tag(MemoryPageRequest.Filter.all)
            LocalizedText("memory.stats.mastered").tag(MemoryPageRequest.Filter.mastered)
        } label: {
            LocalizedText("memory.library.filter")
        }
        .labelsHidden()
    }

    @ViewBuilder
    private var emptyState: some View {
        if state.filter == .mastered {
            LocalizedText("memory.library.noneKnown")
                .foregroundStyle(.secondary)
        } else {
            LocalizedCompactPanel(
                titleKey: "memory.deposited.empty.title",
                textKey: "memory.deposited.empty.body",
                systemImage: "checkmark.seal"
            )
        }
    }

    private func moreButton(_ id: UUID) -> some View {
        Button {
            Task { await state.loadMore(id, using: actions.listDeposited) }
        } label: {
            HStack {
                if state.loadingMore { ProgressView().controlSize(.small) }
                LocalizedText(state.moreFailed ? "memory.library.retryMore" : "memory.library.more")
            }
            .frame(maxWidth: .infinity, minHeight: LangoTraceDesign.Density.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(state.loadingMore)
    }
}

private struct MemoryLibraryCard: View {
    let item: DepositedMemoryItem
    let workspace: MemoryWorkspace
    let showSource: (MemorySourceRequest) -> Void
    @Environment(\.memoryReviewActions) private var actions
    @Environment(\.locale) private var locale

    private var state: MemoryLibraryState { workspace.items }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.libraryID == state.focusedID ? "magnifyingglass" : "checkmark.seal")
                .font(.headline)
                .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                .frame(width: 34, height: 34)
                .background(LangoTraceDesign.ColorToken.surfaceAccentMuted)
                .clipShape(Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(item.text).font(.headline)
                if !item.note.isEmpty {
                    Text(item.note)
                        .font(.callout)
                        .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                }
                if item.reviewState == .mastered {
                    resumeControls
                } else if let date = item.reviewDueAt {
                    VStack(alignment: .leading, spacing: 2) {
                        LocalizedText("memory.library.nextReview")
                        Text(date, format: .dateTime.year().month().day().hour().minute())
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityElement(children: .combine)
                }
                if let request = MemorySourceRequest(card: item, spaceID: workspace.spaceID) {
                    Button { showSource(request) } label: {
                        Label { LocalizedText("memory.library.viewSource") } icon: {
                            Image(systemName: "doc.text")
                        }
                        .multilineTextAlignment(.leading)
                        .font(.callout)
                        .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                    .accessibilityLabel(
                        Text("\(localizedString("memory.library.viewSource", locale: locale)), \(item.text)")
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .langoPanel(padding: 16)
    }

    @ViewBuilder
    private var resumeControls: some View {
        LocalizedText("memory.stats.mastered")
            .font(.caption)
            .foregroundStyle(.secondary)
        if state.resumeFailureID == item.libraryID {
            LocalizedText("memory.library.resumeFailed")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        Button {
            Task { await workspace.resume(item, using: actions.resumeReview) }
        } label: {
            HStack {
                if state.resumingID == item.libraryID { ProgressView().controlSize(.small) }
                LocalizedText("memory.library.resume")
                    .multilineTextAlignment(.leading)
            }
            .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!state.isCurrent || state.resumingID != nil)
        .accessibilityLabel(Text("\(localizedString("memory.library.resume", locale: locale)), \(item.text)"))
    }
}
