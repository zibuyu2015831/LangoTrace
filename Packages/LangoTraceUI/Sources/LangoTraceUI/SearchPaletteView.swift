import LangoTraceCore
import SwiftUI

/// Shared local-search palette used by the macOS command palette overlay and the
/// iPhone and iPad search sheets (E9). Renders grouped, space-scoped results from the
/// fully local FTS index; selecting a hit calls `onSelect`. The footer discloses
/// that search is scoped to the current language space.
struct SearchPaletteView: View {
    let spaceID: String
    let onSelect: (SearchDestination) -> Void
    let onClose: () -> Void

    var body: some View {
        SearchPaletteSession(spaceID: spaceID, onSelect: onSelect, onClose: onClose)
            .id(spaceID)
    }
}

private struct SearchPaletteSession: View {
    let spaceID: String
    let onSelect: (SearchDestination) -> Void
    let onClose: () -> Void

    @Environment(\.locale) private var locale
    @Environment(\.localSearchActions) private var localSearchActions
    @StateObject private var store: SearchPaletteStore

    @FocusState private var queryFieldFocused: Bool

    init(spaceID: String, onSelect: @escaping (SearchDestination) -> Void, onClose: @escaping () -> Void) {
        self.spaceID = spaceID
        self.onSelect = onSelect
        self.onClose = onClose
        _store = StateObject(wrappedValue: SearchPaletteStore(spaceID: spaceID, actions: .disabled))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            queryField
            Divider()
            content
            Divider()
            footer
        }
        .frame(maxWidth: 640)
        .background(LangoTraceDesign.ColorToken.elevatedPaper)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task {
            store.reconnect(localSearchActions)
            await store.prepare()
        }
        .onChange(of: store.isReady, initial: true) { _, ready in
            queryFieldFocused = ready
        }
        .onDisappear { store.close() }
        #if os(macOS)
            .onExitCommand(perform: onClose)
            .onMoveCommand { direction in
                switch direction {
                case .down: store.moveSelectionDown()
                case .up: store.moveSelectionUp()
                default: break
                }
            }
        #endif
    }

    private func select(_ hit: SearchHit) {
        guard let target = store.destination(for: hit) else { return }
        onSelect(target)
    }

    private var queryField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            TextField(localizedString("search.placeholder", locale: locale), text: queryBinding)
                .textFieldStyle(.plain)
                .focused($queryFieldFocused)
                .disabled(!store.isReady)
                .onSubmit {
                    if let hit = store.selectedHit {
                        select(hit)
                    }
                }
            if store.isIndexing || store.isSearching {
                ProgressView().controlSize(.small)
            }
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(localizedString("common.close", locale: locale))
        }
        .padding(14)
    }

    @ViewBuilder
    private var content: some View {
        if store.preparationFailed {
            preparationFailure
        } else if store.searchFailed {
            searchFailure
        } else if store.showsZeroState {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(store.results.groups, id: \.kind) { group in
                            groupView(group)
                        }
                    }
                    .padding(14)
                }
                .onChange(of: store.selectedHitID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
            .frame(maxHeight: 360)
        }
    }

    private func groupView(_ group: SearchResultGroup) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LocalizedText(groupTitleKey(group.kind))
                .font(.caption.weight(.semibold))
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            ForEach(group.hits) { hit in
                Button {
                    select(hit)
                } label: {
                    hitRow(hit)
                }
                .buttonStyle(.plain)
                .background(
                    hit.id == store.selectedHitID
                        ? LangoTraceDesign.ColorToken.accent.opacity(0.12)
                        : Color.clear
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityAddTraits(hit.id == store.selectedHitID ? .isSelected : [])
                .id(hit.id)
            }
        }
    }

    private func hitRow(_ hit: SearchHit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hit.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
                .lineLimit(1)
            if !hit.snippet.isEmpty {
                Text(hit.snippet)
                    .font(.caption)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var emptyState: some View {
        LocalizedText("search.zeroState")
            .font(.callout)
            .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
    }

    private var preparationFailure: some View {
        VStack(alignment: .leading, spacing: 10) {
            LocalizedText("search.prepareFailed")
                .font(.callout)
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            Button {
                Task { await store.retryPreparation() }
            } label: {
                LocalizedText("search.prepareRetry")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }

    private var searchFailure: some View {
        VStack(alignment: .leading, spacing: 10) {
            LocalizedText("search.failed")
                .font(.callout)
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            Button {
                Task { await store.retrySearch() }
            } label: {
                LocalizedText("search.retry")
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
    }

    private var footer: some View {
        LocalizedText("search.scope.currentSpace")
            .font(.caption)
            .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            .padding(12)
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { store.query },
            set: { store.updateQuery($0) }
        )
    }

    private func groupTitleKey(_ kind: SearchObjectKind) -> String {
        switch kind {
        case .entry: "search.group.entry"
        case .readingDocument: "search.group.reading"
        case .memoryItem: "search.group.memory"
        }
    }
}
