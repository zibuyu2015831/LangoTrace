import LangoTraceCore
import SwiftUI

/// Only a successful query returning zero rows means the log is empty.
public struct AIRequestLogActions: Sendable {
    public var recentEntries: @Sendable () async throws -> [AIRequestLogEntry]

    public init(recentEntries: @escaping @Sendable () async throws -> [AIRequestLogEntry]) {
        self.recentEntries = recentEntries
    }

    private enum LoadError: Error { case unavailable }

    public static let disabled = AIRequestLogActions { throw LoadError.unavailable }
}

@MainActor
final class AIRequestLogListModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded([AIRequestLogRowModel])
        case failed
    }

    @Published private(set) var state: State = .loading
    private var generation = 0

    func load(_ actions: AIRequestLogActions) async {
        guard !Task.isCancelled else { return }
        generation &+= 1
        let current = generation
        state = .loading
        do {
            let entries = try await actions.recentEntries()
            guard !Task.isCancelled, current == generation else { return }
            state = .loaded(entries.map(AIRequestLogRowModel.init))
        } catch {
            guard !Task.isCancelled, current == generation else { return }
            state = .failed
        }
    }
}

public extension EnvironmentValues {
    @Entry var aiRequestLogActions = AIRequestLogActions.disabled
}

/// Content-free presentation row for one logged request. There is no content
/// body to display — only time, capability, service, status and (if failed) a
/// coarse failure label.
struct AIRequestLogRowModel: Equatable, Identifiable {
    let id: String
    let capabilityLabel: String
    let providerLabel: String
    let statusLabel: String
    let failureLabel: String?
    let createdAt: Date

    init(entry: AIRequestLogEntry) {
        id = entry.id
        capabilityLabel = Self.capabilityLabel(entry.capability)
        providerLabel = entry.providerPresetID ?? "—"
        statusLabel = Self.statusLabel(entry.status)
        failureLabel = entry.failureBucket.map(Self.failureLabel)
        createdAt = entry.createdAt
    }

    static func capabilityLabel(_ capability: AIRequestCapability) -> String {
        switch capability {
        case .learningMaterialGeneration: localizedString("aiRequestLog.capability.learningMaterialGeneration")
        case .readingSelectionExplanation: localizedString("aiRequestLog.capability.readingSelectionExplanation")
        case .practiceBacktranslationReview: localizedString("aiRequestLog.capability.practiceBacktranslationReview")
        case .photoWritingAssist: localizedString("aiRequestLog.capability.photoWritingAssist")
        case .companionExtraction: localizedString("aiRequestLog.capability.companionExtraction")
        case .companionConversation: localizedString("aiRequestLog.capability.companionConversation")
        case .companionSummarization: localizedString("aiRequestLog.capability.companionSummarization")
        }
    }

    static func statusLabel(_ status: AIRequestLogStatus) -> String {
        switch status {
        case .success: localizedString("aiRequestLog.status.success")
        case .failed: localizedString("aiRequestLog.status.failed")
        case .cancelled: localizedString("aiRequestLog.status.cancelled")
        }
    }

    static func failureLabel(_ bucket: AIRequestLogFailureBucket) -> String {
        switch bucket {
        case .providerNotConfigured: localizedString("aiRequestLog.failure.providerNotConfigured")
        case .credentialMissing: localizedString("aiRequestLog.failure.credentialMissing")
        case .network: localizedString("aiRequestLog.failure.network")
        case .timeout: localizedString("aiRequestLog.failure.timeout")
        case .providerRejected: localizedString("aiRequestLog.failure.providerRejected")
        case .unsupported: localizedString("aiRequestLog.failure.unsupported")
        case .invalidResponse: localizedString("aiRequestLog.failure.invalidResponse")
        case .persistence: localizedString("aiRequestLog.failure.persistence")
        case .unknown: localizedString("aiRequestLog.failure.unknown")
        }
    }
}

/// Shared, real-data-driven request log list. Reachable from settings AI
/// Provider detail and the iPad/macOS inspectors. Renders only the content-free
/// row model; an empty store shows an explicit empty state, never placeholder
/// rows.
struct AIRequestLogListView: View {
    @Environment(\.aiRequestLogActions) private var actions
    @StateObject private var model = AIRequestLogListModel()
    @State private var retryCount = 0

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                localizedText("aiRequestLog.title")
            } icon: {
                Image(systemName: "list.bullet.rectangle")
            }
            .font(.headline)

            switch model.state {
            case .loading:
                ProgressView()
                    .accessibilityLabel(localizedText("aiRequestLog.loading"))
            case .failed:
                localizedText("aiRequestLog.readFailed")
                    .font(.callout)
                Button {
                    retryCount &+= 1
                } label: {
                    localizedText("aiRequestLog.retry")
                }
            case let .loaded(rows) where rows.isEmpty:
                localizedText("aiRequestLog.empty")
                    .font(.callout)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            case let .loaded(rows):
                ForEach(rows) { row in
                    rowView(row)
                }
            }
        }
        .langoPanel()
        .task(id: retryCount) {
            await model.load(actions)
        }
    }

    private func rowView(_ row: AIRequestLogRowModel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(row.capabilityLabel)
                    .font(.callout.weight(.medium))
                Spacer()
                Text(row.statusLabel)
                    .font(.caption)
                    .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
            }
            HStack(spacing: 8) {
                Text(row.providerLabel)
                Text(Self.timeFormatter.string(from: row.createdAt))
                if let failureLabel = row.failureLabel {
                    Text(failureLabel)
                }
            }
            .font(.caption)
            .foregroundStyle(LangoTraceDesign.ColorToken.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
