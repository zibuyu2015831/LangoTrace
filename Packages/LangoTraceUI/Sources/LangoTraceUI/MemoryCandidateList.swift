import LangoTraceData
import SwiftUI

/// The host supplies candidates from its local learning content projection.
struct MemoryCandidateList: View {
    let items: [MemoryItem]
    let workspace: MemoryWorkspace
    @Environment(\.memoryDepositActions) private var actions
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionCaption(titleKey: "phone.memory.personal.title", subtitleKey: "phone.memory.personal.subtitle")
            if items.isEmpty {
                LocalizedCompactPanel(
                    titleKey: "memory.empty.title",
                    textKey: "memory.empty.body",
                    systemImage: "bookmark"
                )
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    MemoryReadError(state: workspace.candidates)
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(items) { item in
                            candidateRow(item)
                        }
                    }
                }
                .task(id: workspace.candidates.request) {
                    await workspace.candidates.refresh(actions.depositedCandidateIDs)
                }
            }
        }
    }

    private func candidateRow(_ item: MemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.text).font(.headline)
            if !item.note.isEmpty {
                Text(item.note)
                    .font(.callout)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
            if workspace.candidates.ids.contains(item.id) {
                Label { LocalizedText("memory.deposit.added") } icon: {
                    Image(systemName: "checkmark.seal.fill")
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            } else {
                if workspace.failedCandidateID == item.id {
                    Label { LocalizedText("memory.deposit.failed.body") } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(.callout)
                    .foregroundStyle(.secondary)
                }
                Button {
                    Task { await workspace.deposit(item.id, using: actions.depositCandidate) }
                } label: {
                    Label { LocalizedText("memory.deposit.action") } icon: {
                        Image(systemName: "plus.circle")
                    }
                    .font(.callout.weight(.semibold))
                    .frame(minHeight: LangoTraceDesign.Density.minimumTouchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(LangoTraceDesign.ColorToken.accent)
                .disabled(workspace.isDepositing || workspace.candidates.value == nil)
                .accessibilityLabel(Text("\(localizedString("memory.deposit.action", locale: locale)), \(item.text)"))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .langoPanel(padding: 16)
    }
}
