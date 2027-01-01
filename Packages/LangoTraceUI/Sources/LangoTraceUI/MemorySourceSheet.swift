import LangoTraceCore
import LangoTraceData
import SwiftUI

/// Keep the sheet selection independent of card text and of the source body.
/// SQLite uses binary equality, even for canonically equivalent Swift strings.
struct MemorySourceRequest: Hashable, Identifiable {
    private let entryID: Data
    private let owner: Data
    var id: Self { self }

    init?(card: DepositedMemoryItem, spaceID: String) {
        guard let source = card.entryID, !source.isEmpty, !spaceID.isEmpty,
              card.spaceID.utf8.elementsEqual(spaceID.utf8) else { return nil }
        entryID = Data(source.utf8)
        owner = Data(spaceID.utf8)
    }

    func resolve(in entries: [LearningEntry], spaceID: String) -> LearningEntry? {
        guard owner.elementsEqual(spaceID.utf8) else { return nil }
        return entries.first { entryID.elementsEqual($0.id.utf8) && owner.elementsEqual($0.spaceID.utf8) }
    }
}

struct MemorySourceSheet: View {
    let request: MemorySourceRequest
    @ObservedObject var store: LearningContentStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                LocalizedText("memory.library.source")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Text(localizedString("common.close", locale: locale)))
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let entry = request.resolve(in: store.entries, spaceID: store.memoryWorkspace.spaceID) {
                        Text(entry.createdAt, format: .dateTime.year().month().day().hour().minute())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !entry.title.isEmpty {
                            Text(entry.title)
                                .font(.title2.weight(.semibold))
                                .accessibilityAddTraits(.isHeader)
                        }
                        Text(entry.body)
                            .font(.body)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                    } else {
                        LocalizedText("memory.library.sourceMissing")
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .padding(20)
        .background(LangoTraceDesign.ColorToken.surfaceBase)
        #if os(macOS)
            .frame(minWidth: 340, idealWidth: 520, minHeight: 260, idealHeight: 480)
        #endif
    }
}
