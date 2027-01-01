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
    let workspace: MemoryWorkspace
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
                if items.isEmpty, state.failure == nil {
                    emptyState
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(items, id: \.libraryID) { item in
                            CompactPanel(
                                title: item.text, text: item.note,
                                systemImage: item.libraryID == state.focusedID ? "magnifyingglass" : "checkmark.seal"
                            )
                        }
                    }
                }
                if let more = state.more { moreButton(more) }
            } else if state.failure == nil {
                ProgressView()
            }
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
