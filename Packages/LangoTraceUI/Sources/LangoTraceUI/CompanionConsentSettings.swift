import Foundation
import LangoTraceCore
import SwiftUI

/// All windows share the same two local preferences. Read the stores directly,
/// and invalidate outstanding controls even when a preference cycles back.
@MainActor
final class CompanionConsentSettings: ObservableObject {
    static let standard = CompanionConsentSettings()

    enum Status { case pending, allowed, off }

    struct Snapshot: Equatable {
        let memory: Control
        let topic: Control

        var pending: Control? {
            if memory.status == .pending { return memory }
            return topic.status == .pending ? topic : nil
        }
    }

    var snapshot: Snapshot {
        Snapshot(memory: control(.memory), topic: control(.topic))
    }

    struct Control: Equatable {
        let kind: CompanionConsentPreview.Kind
        let status: Status
        fileprivate let revision: UUID

        var titleKey: String {
            kind == .memory ? "settings.companion.memory" : "settings.companion.topic"
        }

        var statusKey: String {
            switch status {
            case .pending: "settings.companion.pending"
            case .allowed: "settings.companion.allowed"
            case .off: "settings.companion.off"
            }
        }

        var actionKey: String {
            status == .off ? "settings.companion.ask" : "settings.companion.disable"
        }
    }

    private let memory: any CompanionMemoryConsentStore
    private let topic: any CompanionTopicSourcingConsentStore
    @Published private var revision = UUID()

    init(
        memory: any CompanionMemoryConsentStore = UserDefaultsCompanionMemoryConsentStore(),
        topic: any CompanionTopicSourcingConsentStore = UserDefaultsCompanionTopicSourcingConsentStore()
    ) {
        self.memory = memory
        self.topic = topic
    }

    func control(_ kind: CompanionConsentPreview.Kind) -> Control {
        let status: Status = switch kind {
        case .memory:
            switch memory.consent {
            case .notDecided: .pending
            case .enabled: .allowed
            case .disabled: .off
            }
        case .topic:
            switch topic.consent {
            case .notDecided: .pending
            case .enabled: .allowed
            case .disabled: .off
            }
        }
        return Control(kind: kind, status: status, revision: revision)
    }

    /// Settings can revoke or request a new disclosure, never grant access.
    func apply(_ item: Control) {
        guard item == control(item.kind) else { return }
        switch item.kind {
        case .memory:
            if item.status == .off { memory.reset() } else { memory.consent = .disabled }
        case .topic:
            if item.status == .off { topic.reset() } else { topic.consent = .disabled }
        }
        revision = UUID()
    }

    func record(_ preview: CompanionConsentPreview, for item: Control, enabled: Bool) {
        guard item.kind == preview.kind, item.status == .pending, item == control(item.kind) else { return }
        switch item.kind {
        case .memory: memory.consent = enabled ? .enabled : .disabled
        case .topic: topic.consent = enabled ? .enabled : .disabled
        }
        revision = UUID()
    }
}
