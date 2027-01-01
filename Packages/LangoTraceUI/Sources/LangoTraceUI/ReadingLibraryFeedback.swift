import SwiftUI

struct ReadingLibraryFeedback: View {
    @ObservedObject var store: ReadingLibraryStore
    let onOpenDocument: (String) -> Void

    var body: some View {
        if store.loadState == .failed {
            ReadingRetryNotice(messageKey: "reading.library.refreshFailed") {
                Task { await store.reload() }
            }
        } else if store.loadState == .loading, store.documents.isEmpty {
            ProgressView()
        }
        if let id = store.failedDocumentID {
            ReadingRetryNotice(messageKey: "reading.document.openFailed") {
                onOpenDocument(id)
            }
        }
    }
}

struct ReadingRetryNotice: View {
    let messageKey: String
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(localizedString(messageKey), systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(LangoTraceDesign.ColorToken.stateError)
                .fixedSize(horizontal: false, vertical: true)
            Button(localizedString("reading.retry"), action: retry)
                .buttonStyle(.bordered)
                .accessibilityHint(localizedString(messageKey))
        }
    }
}
