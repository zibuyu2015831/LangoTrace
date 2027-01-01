import LangoTraceCore
import SwiftUI

/// Shared low-pressure review session (E8): target text first, reveal note +
/// examples, then feedback. Fully local.
struct MemoryReviewSessionView: View {
    let spaceID: String
    let onClose: () -> Void

    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.locale) private var locale
    @Environment(\.memoryReviewActions) private var memoryReviewActions
    @StateObject private var store: MemoryReviewSessionViewModel

    init(spaceID: String, onClose: @escaping () -> Void) {
        self.spaceID = spaceID
        self.onClose = onClose
        _store = StateObject(wrappedValue: MemoryReviewSessionViewModel(spaceID: spaceID, actions: .disabled))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch store.phase {
                    case .loading:
                        ProgressView()
                    case .empty:
                        emptyState
                    case .reviewing:
                        if store.failure != nil { failureState }
                        reviewCard
                    case .finished:
                        finishedState
                    case .failed:
                        failureState
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(store.currentItem?.id)
            .scrollBounceBehavior(.basedOnSize)
        }
        .interactiveDismissDisabled(store.isMutating)
        .padding(24)
        .frame(maxWidth: 560, maxHeight: .infinity, alignment: .topLeading)
        .task {
            store.reconnect(memoryReviewActions)
            await store.load()
        }
    }

    private var header: some View {
        HStack {
            LocalizedText("memory.review.title")
                .font(.headline)
            Spacer()
            if store.phase == .reviewing {
                Text("\(store.reviewedCount + 1) / \(store.totalCount)")
                    .font(.caption)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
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
            .keyboardShortcut(.cancelAction)
            .disabled(store.isMutating)
            .accessibilityLabel(Text(localizedString("common.close", locale: locale)))
        }
    }

    private var emptyState: some View {
        LocalizedCompactPanel(
            titleKey: "memory.review.empty.title",
            textKey: "memory.review.empty.body",
            systemImage: "checkmark.circle"
        )
    }

    private var finishedState: some View {
        VStack(alignment: .leading, spacing: 12) {
            LocalizedCompactPanel(
                titleKey: "memory.review.finished.title",
                textKey: "memory.review.finished.body",
                systemImage: "sparkles"
            )
            if let continuation = store.continuation {
                Button {
                    Task { await store.continueReview(continuation) }
                } label: {
                    LocalizedText("memory.review.nextBatch")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }
            Button(action: onClose) {
                LocalizedText("memory.review.done")
                    .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
            }
            .buttonStyle(.plain)
            .foregroundStyle(LangoTraceDesign.ColorToken.accent)
        }
    }

    private var failureState: some View {
        VStack(alignment: .leading, spacing: 12) {
            LocalizedText(store.failure?.messageKey ?? "memory.review.loadFailed")
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            Button {
                Task { await store.retry() }
            } label: {
                LocalizedText(store.failure == .changed ? "memory.review.reload" : "learningContent.retry")
                    .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
            }
            .buttonStyle(.borderless)
            .disabled(store.isMutating)
        }
    }

    @ViewBuilder
    private var reviewCard: some View {
        if let item = store.currentItem {
            VStack(alignment: .leading, spacing: 16) {
                Text(item.text)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.isRevealed {
                    revealedDetail(item)
                    feedbackButtons(item)
                } else {
                    Button {
                        store.reveal()
                    } label: {
                        LocalizedText("memory.review.reveal")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(LangoTraceDesign.ColorToken.whiteInk)
                    .background(LangoTraceDesign.ColorToken.accent)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .disabled(store.isMutating)
                }
            }
            .langoPanel()
        }
    }

    private func revealedDetail(_ item: DepositedMemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.note)
                .font(.callout)
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if !item.exampleTarget.isEmpty {
                Text(item.exampleTarget)
                    .font(.callout)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
            }
            if !item.exampleNative.isEmpty {
                Text(item.exampleNative)
                    .font(.caption)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
        }
    }

    private func feedbackButtons(_ item: DepositedMemoryItem) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                feedbackButton("memory.review.needsAnotherLook") { await store.submit(.needsAnotherLook, for: item) }
                feedbackButton("memory.review.remembered") { await store.submit(.remembered, for: item) }
            }
            Button {
                Task { await store.master(item) }
            } label: {
                LocalizedText("memory.review.markMastered")
                    .frame(minHeight: 44)
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(LangoTraceDesign.ColorToken.accent)
            .disabled(store.isMutating)
        }
    }

    private func feedbackButton(_ titleKey: String, action: @escaping () async -> Void) -> some View {
        Button {
            Task { await action() }
        } label: {
            LocalizedText(titleKey)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .foregroundStyle(LangoTraceDesign.ColorToken.ink)
        .background(LangoTraceDesign.ColorToken.surfaceBase)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .disabled(store.isMutating)
    }
}
