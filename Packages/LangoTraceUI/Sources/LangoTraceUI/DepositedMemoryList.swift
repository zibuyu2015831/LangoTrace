import LangoTraceCore
import SwiftUI

struct MemoryReadError<Value: Sendable>: View {
    let state: MemoryReadState<Value>

    var body: some View {
        if state.failure != nil {
            VStack(alignment: .leading, spacing: 8) {
                Label { LocalizedText("memory.read.failed") } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                Button(action: state.invalidate) { LocalizedText("learningContent.retry") }
                    .buttonStyle(.bordered)
            }
        }
    }
}

struct DepositedMemoryList: View {
    let workspace: MemoryWorkspace
    private var state: MemoryReadState<[DepositedMemoryItem]> { workspace.items }
    @Environment(\.memoryDepositActions) private var actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MemoryReadError(state: state)
            if state.value != nil {
                let items = workspace.displayItems
                if items.isEmpty, state.failure == nil {
                    LocalizedCompactPanel(
                        titleKey: "memory.deposited.empty.title",
                        textKey: "memory.deposited.empty.body",
                        systemImage: "checkmark.seal"
                    )
                } else {
                    ForEach(items) { item in
                        CompactPanel(
                            title: item.text, text: item.note,
                            systemImage: item.id == workspace.focusedItemID ? "magnifyingglass" : "checkmark.seal"
                        )
                    }
                }
            } else if state.failure == nil {
                ProgressView()
            }
        }
        .onDisappear { workspace.focusedItemID = nil }
        .task(id: state.request) { await state.refresh(actions.listDeposited) }
    }
}
