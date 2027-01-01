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
    let state: MemoryReadState<[DepositedMemoryItem]>
    @Environment(\.memoryDepositActions) private var actions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MemoryReadError(state: state)
            if let items = state.value {
                if items.isEmpty, state.failure == nil {
                    LocalizedCompactPanel(
                        titleKey: "memory.deposited.empty.title",
                        textKey: "memory.deposited.empty.body",
                        systemImage: "checkmark.seal"
                    )
                } else {
                    ForEach(items) { item in
                        CompactPanel(title: item.text, text: item.note, systemImage: "checkmark.seal")
                    }
                }
            } else if state.failure == nil {
                ProgressView()
            }
        }
        .task(id: state.revision) { await state.refresh(actions.listDeposited) }
    }
}
