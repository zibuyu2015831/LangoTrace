import LangoTraceCore
import SwiftUI

/// Keep sheet state local to one workspace, even when SwiftUI reuses the page.
struct MemoryReviewDashboard: View {
    let workspace: MemoryWorkspace

    var body: some View {
        ReviewEntry(workspace: workspace)
            .id(ObjectIdentifier(workspace))
    }
}

private struct ReviewEntry: View {
    let workspace: MemoryWorkspace
    @Environment(\.memoryReviewActions) private var actions
    @State private var isReviewing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MemoryReadError(state: workspace.statistics)
            if let statistics = workspace.statistics.value {
                MemoryStatisticsBar(statistics: statistics) { isReviewing = true }
            } else if workspace.statistics.failure == nil {
                ProgressView()
            }
        }
        .task(id: workspace.statistics.request) {
            await workspace.statistics.refresh(actions.statistics)
        }
        .sheet(isPresented: $isReviewing, onDismiss: workspace.didReview) {
            MemoryReviewSessionView(spaceID: workspace.spaceID, onClose: { isReviewing = false })
            #if os(macOS)
                .frame(minWidth: 360, idealWidth: 500, minHeight: 320, idealHeight: 540)
            #endif
        }
    }
}

private struct MemoryStatisticsBar: View {
    let statistics: MemoryStatistics
    let onStartReview: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 24) { counts }
                    .fixedSize()
                VStack(alignment: .leading, spacing: 8) { counts }
            }
            Button(action: onStartReview) {
                Label { LocalizedText("memory.review.start") } icon: {
                    Image(systemName: "play.circle")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(LangoTraceDesign.ColorToken.whiteInk)
            .background(LangoTraceDesign.ColorToken.accent)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .langoPanel()
    }

    @ViewBuilder
    private var counts: some View {
        count("memory.stats.deposited", statistics.depositedThisWeek)
        count("memory.stats.due", statistics.dueCount)
        count("memory.stats.mastered", statistics.masteredCount)
    }

    private func count(_ key: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number)
                .font(.title3.weight(.semibold))
                .foregroundStyle(LangoTraceDesign.ColorToken.textPrimary)
            LocalizedText(key)
                .font(.caption)
                .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}
